#!/bin/bash

# This ensures env variables are present even in the minimal service execution context
if [ -f /etc/environment ]; then
    source /etc/environment
fi

LOG_SCRIPT="/opt/helpers/log.sh" # Path to external script used for logging
MESSAGE="" # Message to be spoken during the call

# --- Helper function for errors ---
# Prints to stderr, logs the error, and exits with the given status (default 1).
error_exit() {
    local message="ERROR: $1"
    local status=${2:-1}

    # 1. Print error to Standard Error (>&2) for immediate visibility
    echo "$message" >&2

    # 2. Log the error using the external log script
    "$LOG_SCRIPT" -m "$message" -p "$0"

    # 3. Exit with the appropriate non-zero status code
    exit "$status"
}

HELP_TEXT=$(cat <<EOF
Usage:
./call.sh "Message text"
./call.sh [-h|--help]

Calls your phone via Twilio and speaks the given message using text-to-speech.
This script also logs success or failure using the external log.sh helper.

Arguments:
  message   Message text to be spoken during the call (required)

Options:
  -h, --help   Show this help message and exit

Behavior:
  - Places a voice call using the Twilio API
  - The message is read aloud using Twilio's <Say> text-to-speech
  - Logs success and failure using log.sh
  - Exits with nonzero status when:
      * curl fails
      * message is missing
      * any required environment variable is missing
      * server returns non-201 HTTP response

Examples:
./call.sh "Backup finished"
./call.sh "Door is still open!"

Environment:
  TWILIO_ACCOUNT_SID   - required; your Twilio Account SID
  TWILIO_AUTH_TOKEN    - required; your Twilio Auth Token
  TWILIO_FROM          - required; your Twilio phone number (e.g. +15551234567)
  TWILIO_TO            - required; destination phone number (e.g. +15557654321)
EOF
)

show_help() {
    echo "$HELP_TEXT"
}

# --- Parse arguments ---
if [[ $# -eq 0 ]]; then
    show_help
    error_exit "Missing required arguments. Run with -h for usage." 1
fi

case "$1" in
    -h|--help)
        show_help
        exit 0
        ;;
    -*)
        show_help
        error_exit "Unknown option: $1" 1
        ;;
    *)
        MESSAGE="$1"
        ;;
esac

# --- Validation ---
if [[ -z "$MESSAGE" ]]; then
    error_exit "Message is required." 1
fi
if [[ -z "$TWILIO_ACCOUNT_SID" ]]; then
    error_exit "Environment variable TWILIO_ACCOUNT_SID is not defined." 1
fi
if [[ -z "$TWILIO_AUTH_TOKEN" ]]; then
    error_exit "Environment variable TWILIO_AUTH_TOKEN is not defined." 1
fi
if [[ -z "$TWILIO_FROM" ]]; then
    error_exit "Environment variable TWILIO_FROM is not defined." 1
fi
if [[ -z "$TWILIO_TO" ]]; then
    error_exit "Environment variable TWILIO_TO is not defined." 1
fi

TWILIO_API_URL="https://api.twilio.com/2010-04-01/Accounts/$TWILIO_ACCOUNT_SID/Calls.json"

# --- Escape the message for embedding into TwiML XML ---
ESCAPED_MESSAGE="${MESSAGE//&/&amp;}"
ESCAPED_MESSAGE="${ESCAPED_MESSAGE//</&lt;}"
ESCAPED_MESSAGE="${ESCAPED_MESSAGE//>/&gt;}"
ESCAPED_MESSAGE="${ESCAPED_MESSAGE//\"/&quot;}"

TWIML="<Response><Say>${ESCAPED_MESSAGE}</Say></Response>"

# Send request; capture response body and HTTP status code separately
# -s: Silent mode, --data-urlencode: safely form-encode the TwiML payload
RESPONSE=$(/usr/bin/curl -s -w $'\n%{http_code}' \
  --retry 3 \
  --retry-delay 2 \
  --retry-all-errors \
  -X POST \
  -u "$TWILIO_ACCOUNT_SID:$TWILIO_AUTH_TOKEN" \
  --data-urlencode "To=$TWILIO_TO" \
  --data-urlencode "From=$TWILIO_FROM" \
  --data-urlencode "Twiml=$TWIML" \
  "$TWILIO_API_URL")

CURL_EXIT_STATUS=$?

# --- Check 1: Did the curl command itself fail? ---
if [ $CURL_EXIT_STATUS -ne 0 ]; then
    error_exit "curl command failed with exit code $CURL_EXIT_STATUS. Check network connectivity or absolute path to curl." $CURL_EXIT_STATUS
fi

# Split response into body (all but last line) and HTTP status code (last line)
HTTP_CODE="${RESPONSE##*$'\n'}"
BODY="${RESPONSE%$'\n'*}"

# --- Check 2: Was the HTTP response code a success? ---
# Twilio returns 201 Created when a call is successfully queued
if [[ "$HTTP_CODE" == "201" ]]; then
    LOG_MSG="SUCCESS: Placed call to $TWILIO_TO (Message: '$MESSAGE')"
    "$LOG_SCRIPT" -m "$LOG_MSG" -p "$0"
    exit 0
else
    # Try to extract Twilio's error message from the JSON response body
    TWILIO_ERROR=$(echo "$BODY" | grep -o '"message": *"[^"]*"' | head -n 1 | cut -d'"' -f4)
    if [[ -n "$TWILIO_ERROR" ]]; then
        error_exit "Could not place call (HTTP $HTTP_CODE): $TWILIO_ERROR" 1
    else
        error_exit "Could not place call (HTTP $HTTP_CODE). Check Twilio credentials and phone numbers." 1
    fi
fi
