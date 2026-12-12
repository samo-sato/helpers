#!/bin/bash

# This ensures env variables are present even in the minimal service execution context
if [ -f /etc/environment ]; then
    source /etc/environment
fi

CONFIG_FILE="/opt/helpers/utils/config/mailme/settings.ini" # Optional non-secret settings
LOG_SCRIPT="/opt/helpers/log.sh" # Path to external script used for logging
SMTP_HOST="smtp.gmail.com" # Default SMTP server
SMTP_PORT="587" # Default SMTP port (STARTTLS)
SUBJECT="Notification" # Default subject
MESSAGE="" # Message body

# --- Helper function for errors ---
# Prints to stderr, logs the error, and exits with the given status (default 1).
error_exit() {
    local message="ERROR: $1"
    local status=${2:-1}

    echo "$message" >&2
    "$LOG_SCRIPT" -m "$message" -p "$0"
    exit "$status"
}

HELP_TEXT=$(cat <<EOF2
Usage:
./mailme.sh -s "Subject" -m "Message text"
echo "Message text" | ./mailme.sh -s "Subject"

Sends an email to yourself via SMTP (Gmail by default) using curl.
This script also logs success or failure using the external log.sh helper.

Options:
  -s    Subject (optional; default: "Notification")
  -m    Message text (optional; if omitted, text is read from stdin)
  -h    Show this help message and exit

Behavior:
  - Sends a plain text UTF-8 email from MAILME_USER to MAILME_TO
  - Connects with STARTTLS and authenticates with an app password
  - Logs success and failure using log.sh (the password is never logged)
  - Exits with nonzero status when:
      * a required environment variable is missing
      * message is empty
      * curl fails or the SMTP server rejects the email

Examples:
./mailme.sh -s "Backup done" -m "Finished without errors"
df -h | ./mailme.sh -s "Disk report"

Environment (set in /etc/environment):
  MAILME_USER      – required; SMTP login, also used as sender (e.g. Gmail address)
  MAILME_PASSWORD  – required; SMTP/app password (spaces are ignored)
  MAILME_TO        – required; recipient address

Optional config file:
  $CONFIG_FILE
  Keys: SMTP_HOST, SMTP_PORT (see settings.ini.example)
EOF2
)

show_help() {
    echo "$HELP_TEXT"
}

# --- Show help if no args and no piped input ---
if [[ $# -eq 0 && -t 0 ]]; then
    show_help
    error_exit "Missing required arguments. Run with -h for usage." 1
fi

# --- Parse options ---
while getopts "s:m:h" opt; do
  case $opt in
    s) SUBJECT="$OPTARG" ;;
    m) MESSAGE="$OPTARG" ;;
    h) show_help; exit 0 ;;
    *) show_help; exit 1 ;;
  esac
done

# --- Load optional config (parsed, not sourced) ---
if [[ -f "$CONFIG_FILE" ]]; then
    while IFS='=' read -r key value; do
        value="${value%%#*}"
        value="${value//[[:space:]]/}"
        key="${key//[[:space:]]/}"
        case "$key" in
            SMTP_HOST) [[ -n "$value" ]] && SMTP_HOST="$value" ;;
            SMTP_PORT) [[ -n "$value" ]] && SMTP_PORT="$value" ;;
        esac
    done < <(grep -E '^[[:space:]]*(SMTP_HOST|SMTP_PORT)[[:space:]]*=' "$CONFIG_FILE")
fi

# --- Read message from stdin if not given ---
if [[ -z "$MESSAGE" && ! -t 0 ]]; then
    MESSAGE=$(cat)
fi

# --- Validation ---
[[ -z "$MESSAGE" ]] && error_exit "Message is required (-m or stdin)." 1
[[ -z "$MAILME_USER" ]] && error_exit "Environment variable MAILME_USER is not defined." 1
[[ -z "$MAILME_PASSWORD" ]] && error_exit "Environment variable MAILME_PASSWORD is not defined." 1
[[ -z "$MAILME_TO" ]] && error_exit "Environment variable MAILME_TO is not defined." 1
[[ "$SUBJECT" == *$'\n'* || "$MAILME_TO" == *$'\n'* ]] && error_exit "Subject and recipient must not contain newlines." 1

PASSWORD="${MAILME_PASSWORD//[[:space:]]/}"

# --- Build the email ---
TMP_MAIL=$(mktemp) || error_exit "Could not create temporary file." 1
trap 'rm -f "$TMP_MAIL"' EXIT

SUBJECT_B64=$(printf '%s' "$SUBJECT" | base64 -w0)
{
    printf 'From: %s\r\n' "$MAILME_USER"
    printf 'To: %s\r\n' "$MAILME_TO"
    printf 'Subject: =?UTF-8?B?%s?=\r\n' "$SUBJECT_B64"
    printf 'Date: %s\r\n' "$(date -R)"
    printf 'Message-ID: <%s.%s@mailme>\r\n' "$(date +%s)" "$RANDOM$RANDOM"
    printf 'MIME-Version: 1.0\r\n'
    printf 'Content-Type: text/plain; charset=UTF-8\r\n'
    printf 'Content-Transfer-Encoding: base64\r\n'
    printf '\r\n'
    printf '%s\n' "$MESSAGE" | base64 | sed 's/$/\r/'
} > "$TMP_MAIL"

# --- Send ---
# Credentials are passed to curl through stdin so they never appear in the process list
esc_user=${MAILME_USER//\\/\\\\}; esc_user=${esc_user//\"/\\\"}
esc_pass=${PASSWORD//\\/\\\\};    esc_pass=${esc_pass//\"/\\\"}

CURL_ERR=$(printf 'user = "%s:%s"\n' "$esc_user" "$esc_pass" | /usr/bin/curl -sS \
    --retry 3 \
    --retry-delay 2 \
    --retry-all-errors \
    --ssl-reqd \
    --url "smtp://$SMTP_HOST:$SMTP_PORT" \
    --mail-from "$MAILME_USER" \
    --mail-rcpt "$MAILME_TO" \
    --upload-file "$TMP_MAIL" \
    -K - 2>&1 >/dev/null)
CURL_EXIT_STATUS=$?

if [ $CURL_EXIT_STATUS -ne 0 ]; then
    error_exit "curl failed with exit code $CURL_EXIT_STATUS: ${CURL_ERR//$PASSWORD/***}" $CURL_EXIT_STATUS
fi

"$LOG_SCRIPT" -m "SUCCESS: Sent email (Subject: '$SUBJECT', To: '$MAILME_TO')" -p "$0"
exit 0
