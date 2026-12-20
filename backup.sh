#!/bin/bash

###############################################################################
# backup.sh - Linux backup tool
# Backs up include paths into a timestamped directory with selectable
# structure, archive type, optional AES-256 encryption and verified retention.
###############################################################################

set -euo pipefail

VERSION="2.0.1"

SCRIPT_NAME="backup"
DESTINATION=""
MODE="single"
MODE_SET=false
DEPTH=""
DEPTH_SET=false
PATH_STYLE="absolute"
PATH_STYLE_SET=false
ARCHIVE=""
ARCHIVE_SET=false
PASSWORD=false
ENCRYPT_FILENAMES=""
MIN_FREE=""
SMALLER_SIZE=""
LARGER_SIZE=""
NEWER_DATE=""
OLDER_DATE=""
NEWER_FLAG_USED=false
OLDER_FLAG_USED=false
SMALLER_FLAG_USED=false
LARGER_FLAG_USED=false
DRY_RUN=false
VERBOSE=true
KEEP_LAST=""
KEEP_HOURLY=""
KEEP_DAILY=""
KEEP_WEEKLY=""
KEEP_MONTHLY=""
KEEP_YEARLY=""
SETTINGS_CONFIG=""

# Settings-file values are parsed into CFG_* variables first, then merged only
# where no command-line flag was supplied. This keeps CLI precedence per key.
CFG_MODE=""
CFG_MODE_SET=false
CFG_DEPTH=""
CFG_DEPTH_SET=false
CFG_PATH_STYLE=""
CFG_PATH_STYLE_SET=false
CFG_ARCHIVE=""
CFG_ARCHIVE_SET=false
CFG_PASSWORD=""
CFG_PASSWORD_SET=false
CFG_ENCRYPT_FILENAMES=""
CFG_ENCRYPT_SET=false
CFG_MIN_FREE=""
CFG_MIN_FREE_SET=false
CFG_SMALLER=""
CFG_SMALLER_SET=false
CFG_LARGER=""
CFG_LARGER_SET=false
CFG_NEWER=""
CFG_NEWER_SET=false
CFG_OLDER=""
CFG_OLDER_SET=false
CFG_KEEP_LAST=""
CFG_KEEP_LAST_SET=false
CFG_KEEP_HOURLY=""
CFG_KEEP_HOURLY_SET=false
CFG_KEEP_DAILY=""
CFG_KEEP_DAILY_SET=false
CFG_KEEP_WEEKLY=""
CFG_KEEP_WEEKLY_SET=false
CFG_KEEP_MONTHLY=""
CFG_KEEP_MONTHLY_SET=false
CFG_KEEP_YEARLY=""
CFG_KEEP_YEARLY_SET=false
CFG_DRY_RUN=""
CFG_DRY_RUN_SET=false
CFG_QUIET=""
CFG_QUIET_SET=false
CFG_INCLUDE_PATHS=()
CFG_EXCLUDE_PATHS=()

CLI_PATHS_USED=false
CLI_MODE_SET=false
CLI_DEPTH_SET=false
CLI_PATH_STYLE_SET=false
CLI_ARCHIVE_SET=false
CLI_PASSWORD_SET=false
CLI_ENCRYPT_SET=false
CLI_MIN_FREE_SET=false
CLI_SMALLER_SET=false
CLI_LARGER_SET=false
CLI_NEWER_SET=false
CLI_OLDER_SET=false
CLI_KEEP_LAST_SET=false
CLI_KEEP_HOURLY_SET=false
CLI_KEEP_DAILY_SET=false
CLI_KEEP_WEEKLY_SET=false
CLI_KEEP_MONTHLY_SET=false
CLI_KEEP_YEARLY_SET=false
CLI_DRY_RUN_SET=false
CLI_QUIET_SET=false

INCLUDE_PATHS=()
EXCLUDE_PATHS=()
INCLUDE_ROOTS=()
EXCLUDE_ROOTS=()

BACKUP_START_TIME=""
ROOT=""
ROOT_NAME=""
STATE_DIR=""
DATA_DIR=""
INFO_DIR=""
STAGE_DIR=""
LOG_FILE=""
TMP_DIR=""
ENTRIES_FILE=""
MANIFEST_FILE=""
FILE_LIST_FILE=""
SYMLINKS_FILE=""
SYMLINK_LIST=""
CHECKSUM_FILE=""
EXT=""
SEVENZIP=""
PASS=""
PASSWORD_SET=false
ORIG_ARGS=()
TOTAL_FILES=0
TOTAL_BYTES=0
ESTIMATE_BYTES=0
JOBS_TOTAL=0
LIST_SEQ=0
CURRENT_PID=""
NICE_PREFIX=()

declare -A CHILDREN=()
declare -A DIRECT_FILES=()
declare -A HAS_FILES=()
declare -A MOUNT_POINTS=()
JOB_OUT=()
JOB_LIST=()
JOB_LABEL=()
JOB_TOTAL=()
JOB_BYTES=()
JOB_CWD=()

###############################################################################
# Output helpers
###############################################################################

error_exit() {
    echo "ERROR: $1" >&2
    if [ -n "${ROOT:-}" ] && [ -d "$ROOT" ]; then
        : > "$ROOT/.incomplete"
        if [ -n "${LOG_FILE:-}" ] && [ -f "$LOG_FILE" ]; then
            if [ -n "${INFO_DIR:-}" ] && [ -d "$INFO_DIR" ]; then
                cp -- "$LOG_FILE" "$INFO_DIR/backup.log" 2>/dev/null || true
            else
                cp -- "$LOG_FILE" "$ROOT/backup.log" 2>/dev/null || true
            fi
        fi
        echo "Partial backup kept at: $ROOT" >&2
    fi
    exit 1
}

verbose() {
    if [ "$VERBOSE" = true ]; then
        echo "$1"
    fi
}

log_message() {
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    if [ -n "$LOG_FILE" ]; then
        echo "$timestamp $1" >> "$LOG_FILE" 2>/dev/null || true
    fi
}

# Log to file and show on terminal
step() {
    log_message "$1"
    echo "$1"
}

warn() {
    log_message "WARNING: $1"
    echo "WARNING: $1" >&2
}

normalize_path() {
    local path="${1%/}"
    [ -z "$path" ] && path="/"
    echo "$path"
}

usage() {
    cat << EOF
Usage: $SCRIPT_NAME <destination> [OPTIONS]

Back up include paths into
<destination>/YYYY-MM-DD_HHMMSS_backup.

MODES
  --mode single              One archive of everything (default).
  --mode per-path            One archive per include path.
  --mode recursive           Archive subdirectories down to --depth; a
                             timestamped archive holds loose files at each
                             descended directory.
  --depth <0-6>              Depth for recursive mode (default 1).
                             0 equals --mode per-path. Deeper levels are
                             skipped silently. Maximum 6.
  --path-style absolute      Mirrored absolute paths under data/ (default).
  --path-style relative      data/path-1/, data/path-2/, ... instead.

ARCHIVE TYPE
  --archive tar|tar.gz|tar.bz2|tar.xz|zip|7z
                             Default tar.gz, or 7z when --password is used
                             and --archive is omitted. Normal compression.
                             With --password only 7z is allowed.

ENCRYPTION
  --password                 Prompt twice (input shown as *).
                             backup_info is encrypted too. AES-256.
  --encrypt-filenames        Hide names (default with --password).
  --no-encrypt-filenames     Keep names readable, still AES-256 for data.

INCLUDE SELECTION
  --include <path>           Repeatable; a file is accepted as one archive.
  --exclude <path>           Repeatable; do not back up.
  --settings <file>          YAML settings file; CLI scalars override it.
                             Alias: --paths.
  --exclude-from <file>      One exclude path per line.
  --smaller <MB>             Only files smaller than <MB>.
  --larger <MB>              Only files larger than <MB>.
  --newer [YYYY-MM-DD HH:MM|days]
                             Only files newer than date/days. Without a
                             value: use the latest complete backup.
  --older <YYYY-MM-DD HH:MM|days>
                             Only files older than date/days.

RETENTION
  --keep-last <n>            Keep the n most recent backups.
  --keep-hourly <n>          Keep n most recent backups per hour.
  --keep-daily <n>           Keep n most recent backups per day.
  --keep-weekly <n>          Keep n most recent backups per week.
  --keep-monthly <n>         Keep n most recent backups per month.
  --keep-yearly <n>          Keep n most recent backups per year.
                             Policies combine by intersection. Only
                             complete, verified backups count or get pruned.

SAFETY / OUTPUT
  --min-free <size|percent>  Abort below this free space. Percent must be
                             100% or more. Default 105% with a 1 GiB floor.
  -n, --dry-run              Run all checks and print the plan, write nothing.
  -q, --quiet                Fewer progress lines.
  -h, --help                 Show this help.

OUTPUT TREE
  <root>/data/...             backup data (data/data.* in single mode)
  <root>/backup_info/         log, file list, manifest, symlinks, hashes
  <root>/.complete            written after verification
  <root>/.incomplete          present while running

NOTES
  - Must run as root. Setting BACKUP_ALLOW_NONROOT=1 skips that check.
  - Free space is estimated from the selected files and per-file overhead.
  - A lock file in .backup-state prevents parallel runs into the same destination.
  - Archive contents are compared with file-list.txt before completion.
  - Timestamp collisions produce root_2, root_3, ...
  - Mountpoints are not crossed; skipped ones are logged.
  - Symlinks are not followed; they are listed in backup_info/symlinks.txt.
  - CACHEDIR.TAG directories are skipped and logged.
  - Compression runs under nice/ionice when available.
  - With a password the info files are individually AES-256 encrypted.
  - Losing the password means losing the backup; there is no recovery.
  - 7z lists are treated literally (-spd); newlines in names are unsupported.
  - Single/per-path members are relative to the include parent; recursive
    members are relative to the archived folder. Extract from the archive's
    intended root, or from / to restore originals.
  - Loose archives contain only the direct files of their folder.

PRECEDENCE
  Built-in defaults < settings file < command-line flags.
  Scalar CLI flags always override the settings file, including related
  paired keys (for example, --larger replaces a file's smaller value and
  --password replaces a file's archive value).
  Include/exclude paths come from one source only: settings file or
  --include/--exclude, never both.

EXAMPLES
  $SCRIPT_NAME /mnt/usb --include /home/bob/Documents
  $SCRIPT_NAME /mnt/usb --include /home/bob/Pictures --mode recursive \\
      --depth 1 --path-style relative --archive 7z --password
  $SCRIPT_NAME /mnt/usb --settings /etc/backup.yaml --dry-run
  $SCRIPT_NAME /mnt/usb --include /home/bob --exclude /home/bob/Tmp \\
      --newer 30 --keep-last 5

YAML KEYS
  include, exclude, mode, depth, path_style, archive,
  password, encrypt_filenames, min_free, smaller, larger,
  newer (value optional), older,
  keep_last, keep_hourly, keep_daily, keep_weekly, keep_monthly, keep_yearly,
  dry_run, quiet
  Keys may use underscores or the dashed CLI spelling. A newer: key without
  a value uses the latest complete backup. Inline comments and quoted values
  are supported.
EOF
}

###############################################################################
# Validation helpers
###############################################################################

check_sudo() {
    if [ "${BACKUP_ALLOW_NONROOT:-0}" = "1" ]; then
        return 0
    fi
    if [ "$EUID" -ne 0 ]; then
        error_exit "This script must be run with sudo"
    fi
}

check_dependencies() {
    local deps=(flock find stat date readlink du df wc grep sort sed cut
        mktemp rm mv head tail tr awk nproc sha256sum xargs tac findmnt comm)
    local missing=()

    case "$ARCHIVE" in
        tar) deps+=(tar) ;;
        tar.gz) deps+=(tar gzip) ;;
        tar.bz2) deps+=(tar bzip2) ;;
        tar.xz) deps+=(tar xz) ;;
        zip) deps+=(zip unzip) ;;
    esac
    if [ "$ARCHIVE" = "7z" ]; then
        SEVENZIP=$(command -v 7z || command -v 7zz || command -v 7za || true)
        [ -n "$SEVENZIP" ] || error_exit "7z/7zz/7za is required for 7z archives"
    fi

    local cmd
    for cmd in "${deps[@]}"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done

    if command -v readlink >/dev/null 2>&1; then
        if ! readlink -f / >/dev/null 2>&1; then
            error_exit "'readlink' lacks -f (GNU coreutils required)"
        fi
    fi

    if [ ${#missing[@]} -gt 0 ]; then
        error_exit "Missing required commands: ${missing[*]}"
    fi

    stat -c %s / >/dev/null 2>&1 || error_exit "GNU stat is required (stat -c)"
    find / -maxdepth 0 -printf '' >/dev/null 2>&1 || error_exit "GNU find is required (find -printf)"
    df --output=avail / >/dev/null 2>&1 || error_exit "GNU df is required (df --output)"
    date -d @0 +%s >/dev/null 2>&1 || error_exit "GNU date is required (date -d)"
    case "$ARCHIVE" in
        tar|tar.gz|tar.bz2|tar.xz)
            tar --help 2>/dev/null | grep -- '--ignore-failed-read' >/dev/null \
                || error_exit "GNU tar with --ignore-failed-read is required"
            ;;
    esac

    # Background-friendly defaults for overnight runs.
    command -v nice >/dev/null 2>&1 && NICE_PREFIX+=(nice -n 10) || true
    command -v ionice >/dev/null 2>&1 && NICE_PREFIX+=(ionice -c2 -n7) || true
}

validate_destination() {
    if [ -z "$DESTINATION" ]; then
        error_exit "Destination path is required"
    fi
    if [ ! -e "$DESTINATION" ]; then
        error_exit "Destination does not exist: $DESTINATION"
    fi
    if [ ! -d "$DESTINATION" ]; then
        error_exit "Destination is not a directory: $DESTINATION"
    fi
    if [ ! -w "$DESTINATION" ]; then
        error_exit "Destination is not writable: $DESTINATION"
    fi
    DESTINATION=$(readlink -f "$DESTINATION")
}

# Check immediate available space only; the exact estimate follows the scan.
check_free_space_floor() {
    local avail floor
    avail=$(df -B1 --output=avail "$DESTINATION" | tail -n 1 | tr -d ' ')
    if ! [[ "$avail" =~ ^[0-9]+$ ]]; then
        error_exit "Could not determine free space on $DESTINATION"
    fi
    floor=16777216
    if [ -n "$MIN_FREE" ] && [ "${MIN_FREE: -1}" != "%" ]; then
        local requested
        requested=$(parse_size "$MIN_FREE") || error_exit "Invalid --min-free value: $MIN_FREE"
        if [ "$requested" -gt "$floor" ]; then
            floor=$requested
        fi
    fi
    if [ "$avail" -lt "$floor" ]; then
        error_exit "Not enough free space: $avail bytes available, at least $floor required"
    fi
    log_message "Free space check: $avail bytes available (floor $floor)"
}

parse_size() {
    local value="$1"
    local number unit
    if ! [[ "$value" =~ ^([0-9]+)([KkMmGgTt]?)$ ]]; then
        return 1
    fi
    number="${BASH_REMATCH[1]}"
    unit="${BASH_REMATCH[2]}"
    case "$unit" in
        K|k) number=$((number * 1024)) ;;
        M|m) number=$((number * 1024 * 1024)) ;;
        G|g) number=$((number * 1024 * 1024 * 1024)) ;;
        T|t) number=$((number * 1024 * 1024 * 1024 * 1024)) ;;
        "") ;;
    esac
    echo "$number"
}

###############################################################################
# Password
###############################################################################

read_password_once() {
    local prompt="$1"
    local pw=""
    local ch
    printf '%s' "$prompt" >&2
    while true; do
        IFS= read -rsn1 ch || break
        case "$ch" in
            "")
                break
                ;;
            $'\x7f'|$'\b')
                if [ -n "$pw" ]; then
                    pw=${pw%?}
                    printf '\b \b' >&2
                fi
                ;;
            *)
                pw+=$ch
                printf '*' >&2
                ;;
        esac
    done
    printf '\n' >&2
    printf '%s' "$pw"
}

prompt_password() {
    local first second attempt
    attempt=0
    while [ "$attempt" -lt 3 ]; do
        first=$(read_password_once "Password: ")
        second=$(read_password_once "Repeat password: ")
        if [ "$first" = "$second" ]; then
            PASS="$first"
            PASSWORD_SET=true
            log_message "Password set"
            return 0
        fi
        attempt=$((attempt + 1))
        echo "Passwords do not match, try again ($attempt/3)" >&2
    done
    error_exit "Passwords did not match"
}

###############################################################################
# Lock
###############################################################################

prepare_state_dir() {
    STATE_DIR="$DESTINATION/.backup-state"
    if [ -L "$STATE_DIR" ]; then
        error_exit "State path is a symlink: $STATE_DIR"
    fi
    if [ -e "$STATE_DIR" ]; then
        [ -d "$STATE_DIR" ] || error_exit "State path is not a directory: $STATE_DIR"
    else
        mkdir -m 1777 -- "$STATE_DIR" || error_exit "Cannot create state directory: $STATE_DIR"
    fi
    chmod 1777 "$STATE_DIR" 2>/dev/null || true
}

acquire_lock() {
    prepare_state_dir
    local lock_file="$STATE_DIR/lock"
    [ -L "$lock_file" ] && error_exit "Lock file is a symlink: $lock_file"
    [ -e "$lock_file" ] || : > "$lock_file"
    chmod 666 "$lock_file" 2>/dev/null || true
    exec 9>>"$lock_file"
    if ! flock -n 9; then
        error_exit "Another backup is already running in $DESTINATION"
    fi
    log_message "Lock acquired"
}

###############################################################################
# Argument parsing
###############################################################################

parse_args() {
    if [ $# -eq 0 ]; then
        usage
        exit 1
    fi
    if [[ "$1" == "--help" || "$1" == "-h" ]]; then
        usage
        exit 0
    fi

    DESTINATION="$1"
    shift

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --include)
                [ -n "${2:-}" ] || error_exit "--include requires a path"
                INCLUDE_PATHS+=("$(normalize_path "$2")")
                CLI_PATHS_USED=true
                shift 2
                ;;
            --exclude)
                [ -n "${2:-}" ] || error_exit "--exclude requires a path"
                EXCLUDE_PATHS+=("$(normalize_path "$2")")
                CLI_PATHS_USED=true
                shift 2
                ;;
            --exclude-from)
                [ -n "${2:-}" ] || error_exit "--exclude-from requires a file"
                [ -f "$2" ] || error_exit "Exclude file does not exist: $2"
                CLI_PATHS_USED=true
                while IFS= read -r line || [ -n "$line" ]; do
                    line="${line#"${line%%[![:space:]]*}"}"
                    line="${line%"${line##*[![:space:]]}"}"
                    [[ -z "$line" || "$line" =~ ^# ]] && continue
                    EXCLUDE_PATHS+=("$(normalize_path "$line")")
                done < "$2"
                shift 2
                ;;
            --settings|--paths)
                [ -n "${2:-}" ] || error_exit "$1 requires a config file"
                SETTINGS_CONFIG="$2"
                shift 2
                ;;
            --mode)
                [ -n "${2:-}" ] || error_exit "--mode requires a value"
                case "$2" in
                    single|per-path|recursive) MODE="$2"; MODE_SET=true; CLI_MODE_SET=true ;;
                    *) error_exit "Invalid --mode: $2" ;;
                esac
                shift 2
                ;;
            --depth)
                [ -n "${2:-}" ] || error_exit "--depth requires a value"
                [[ "$2" =~ ^[0-6]$ ]] || error_exit "--depth must be 0-6"
                DEPTH="$2"
                DEPTH_SET=true
                CLI_DEPTH_SET=true
                shift 2
                ;;
            --path-style)
                [ -n "${2:-}" ] || error_exit "--path-style requires a value"
                case "$2" in
                    absolute|relative) PATH_STYLE="$2"; PATH_STYLE_SET=true; CLI_PATH_STYLE_SET=true ;;
                    *) error_exit "Invalid --path-style: $2" ;;
                esac
                shift 2
                ;;
            --archive)
                [ -n "${2:-}" ] || error_exit "--archive requires a value"
                case "$2" in
                    tar|tar.gz|tar.bz2|tar.xz|zip|7z) ARCHIVE="$2" ;;
                    *) error_exit "Invalid --archive: $2" ;;
                esac
                ARCHIVE_SET=true
                CLI_ARCHIVE_SET=true
                shift 2
                ;;
            --password)
                PASSWORD=true
                CLI_PASSWORD_SET=true
                shift
                ;;
            --encrypt-filenames)
                ENCRYPT_FILENAMES=true
                CLI_ENCRYPT_SET=true
                shift
                ;;
            --no-encrypt-filenames)
                ENCRYPT_FILENAMES=false
                CLI_ENCRYPT_SET=true
                shift
                ;;
            --min-free)
                [ -n "${2:-}" ] || error_exit "--min-free requires a value"
                if [[ "$2" =~ ^[0-9]+%$ ]]; then
                    MIN_FREE="$2"
                else
                    parse_size "$2" >/dev/null || error_exit "Invalid --min-free: $2"
                    MIN_FREE="$2"
                fi
                CLI_MIN_FREE_SET=true
                shift 2
                ;;
            --smaller)
                [ "$SMALLER_FLAG_USED" = true ] && error_exit "--smaller used twice"
                [ "$LARGER_FLAG_USED" = true ] && error_exit "Cannot combine --smaller and --larger"
                SMALLER_FLAG_USED=true
                CLI_SMALLER_SET=true
                [ -n "${2:-}" ] || error_exit "--smaller requires a size"
                [[ "$2" =~ ^[0-9]+\.?[0-9]*$ ]] || error_exit "--smaller needs a positive number"
                SMALLER_SIZE="$2"
                shift 2
                ;;
            --larger)
                [ "$LARGER_FLAG_USED" = true ] && error_exit "--larger used twice"
                [ "$SMALLER_FLAG_USED" = true ] && error_exit "Cannot combine --larger and --smaller"
                LARGER_FLAG_USED=true
                CLI_LARGER_SET=true
                [ -n "${2:-}" ] || error_exit "--larger requires a size"
                [[ "$2" =~ ^[0-9]+\.?[0-9]*$ ]] || error_exit "--larger needs a positive number"
                LARGER_SIZE="$2"
                shift 2
                ;;
            --newer)
                [ "$NEWER_FLAG_USED" = true ] && error_exit "--newer used twice"
                [ "$OLDER_FLAG_USED" = true ] && error_exit "Cannot combine --newer and --older"
                NEWER_FLAG_USED=true
                CLI_NEWER_SET=true
                if [ -z "${2:-}" ] || [[ "${2:-}" == --* ]]; then
                    NEWER_DATE=""
                    shift
                elif [[ "$2" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] && [[ "${3:-}" =~ ^[0-9]{2}:[0-9]{2}$ ]]; then
                    NEWER_DATE="$2 $3"
                    shift 3
                else
                    NEWER_DATE="$2"
                    shift 2
                fi
                ;;
            --older)
                [ "$OLDER_FLAG_USED" = true ] && error_exit "--older used twice"
                [ "$NEWER_FLAG_USED" = true ] && error_exit "Cannot combine --older and --newer"
                OLDER_FLAG_USED=true
                CLI_OLDER_SET=true
                if [ -z "${2:-}" ] || [[ "${2:-}" == --* ]]; then
                    error_exit "--older requires a date or days value"
                elif [[ "$2" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] && [[ "${3:-}" =~ ^[0-9]{2}:[0-9]{2}$ ]]; then
                    OLDER_DATE="$2 $3"
                    shift 3
                else
                    OLDER_DATE="$2"
                    shift 2
                fi
                ;;
            --keep-last|--keep-hourly|--keep-daily|--keep-weekly|--keep-monthly|--keep-yearly)
                local flag_name="$1"
                [ -n "${2:-}" ] || error_exit "$flag_name requires a value"
                [[ "$2" =~ ^[0-9]+$ ]] && [ "$2" -gt 0 ] || error_exit "$flag_name requires a positive integer"
                case "$flag_name" in
                    --keep-last) KEEP_LAST="$2"; CLI_KEEP_LAST_SET=true ;;
                    --keep-hourly) KEEP_HOURLY="$2"; CLI_KEEP_HOURLY_SET=true ;;
                    --keep-daily) KEEP_DAILY="$2"; CLI_KEEP_DAILY_SET=true ;;
                    --keep-weekly) KEEP_WEEKLY="$2"; CLI_KEEP_WEEKLY_SET=true ;;
                    --keep-monthly) KEEP_MONTHLY="$2"; CLI_KEEP_MONTHLY_SET=true ;;
                    --keep-yearly) KEEP_YEARLY="$2"; CLI_KEEP_YEARLY_SET=true ;;
                esac
                shift 2
                ;;
            --dry-run|-n)
                DRY_RUN=true
                CLI_DRY_RUN_SET=true
                shift
                ;;
            --quiet|-q)
                VERBOSE=false
                CLI_QUIET_SET=true
                shift
                ;;
            *)
                error_exit "Unknown option: $1"
                ;;
        esac
    done
}

validate_args() {
    if [ "$DEPTH_SET" = true ]; then
        if [ "$MODE_SET" = false ]; then
            MODE="recursive"
        elif [ "$MODE" != "recursive" ]; then
            error_exit "--depth requires --mode recursive (or no --mode)"
        fi
    elif [ "$MODE" = "recursive" ]; then
        DEPTH=1
    fi

    if [ "$PASSWORD" = true ]; then
        if [ "$ARCHIVE_SET" = true ] && [ "$ARCHIVE" != "7z" ]; then
            error_exit "--password requires --archive 7z (7z is the only encrypted format supported)"
        fi
        ARCHIVE=7z
        if [ -z "$ENCRYPT_FILENAMES" ]; then
            ENCRYPT_FILENAMES=true
        fi
    else
        if [ "$ENCRYPT_FILENAMES" = true ]; then
            error_exit "--encrypt-filenames requires --password"
        fi
        ENCRYPT_FILENAMES=false
        if [ "$ARCHIVE_SET" = false ]; then
            ARCHIVE="tar.gz"
        fi
    fi

    if [ -z "$ARCHIVE" ]; then
        ARCHIVE="tar.gz"
    fi

    case "$ARCHIVE" in
        tar) EXT="tar" ;;
        tar.gz) EXT="tar.gz" ;;
        tar.bz2) EXT="tar.bz2" ;;
        tar.xz) EXT="tar.xz" ;;
        zip) EXT="zip" ;;
        7z) EXT="7z" ;;
    esac

    if [ "$MODE" = "single" ] && [ "$PATH_STYLE" = "relative" ]; then
        log_message "Note: --path-style is ignored in single mode"
    fi

    if [ "$SMALLER_FLAG_USED" = true ] && [ "$LARGER_FLAG_USED" = true ]; then
        error_exit "Cannot combine --smaller and --larger"
    fi
    if [ "$NEWER_FLAG_USED" = true ] && [ "$OLDER_FLAG_USED" = true ]; then
        error_exit "Cannot combine --newer and --older"
    fi

    if [ -n "$MIN_FREE" ]; then
        if [[ "$MIN_FREE" =~ ^[0-9]+%$ ]]; then
            local pct="${MIN_FREE%\%}"
            [ "$pct" -ge 100 ] || error_exit "--min-free percent cannot be below 100%"
        else
            parse_size "$MIN_FREE" >/dev/null || error_exit "Invalid --min-free value: $MIN_FREE"
        fi
    fi
}

###############################################################################
# YAML config
###############################################################################

strip_yaml_comment() {
    local s="$1" out="" ch quote="" i
    for ((i = 0; i < ${#s}; i++)); do
        ch="${s:i:1}"
        if [ -n "$quote" ]; then
            out+="$ch"
            if [ "$ch" = "\\" ] && [ "$quote" = '"' ] && ((i + 1 < ${#s})); then
                ((i++))
                out+="${s:i:1}"
            elif [ "$ch" = "$quote" ]; then
                quote=""
            fi
            continue
        fi
        case "$ch" in
            '"'|"'") quote="$ch"; out+="$ch" ;;
            '#')
                if ((i == 0)) || [[ "${s:i-1:1}" == [[:space:]] ]]; then
                    break
                fi
                out+="$ch"
                ;;
            *) out+="$ch" ;;
        esac
    done
    printf '%s' "$out"
}

clean_yaml_value() {
    local value
    value=$(strip_yaml_comment "$1")
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    if [ ${#value} -ge 2 ]; then
        case "$value" in
            \"*\") value="${value:1:${#value}-2}" ;;
            \'*\') value="${value:1:${#value}-2}" ;;
        esac
    fi
    printf '%s' "$value"
}

yaml_require_value() {
    [ -n "$2" ] || error_exit "$1 requires a value in YAML"
}

yaml_bool_value() {
    case "$1" in
        true|yes|1|on) printf 'true' ;;
        false|no|0|off) printf 'false' ;;
        *) return 1 ;;
    esac
}

apply_yaml_scalar() {
    local key="$1" value="$2" bool

    case "$key" in
        mode)
            yaml_require_value "$key" "$value"
            case "$value" in
                single|per-path|recursive) CFG_MODE="$value"; CFG_MODE_SET=true ;;
                *) error_exit "Invalid mode in YAML: $value" ;;
            esac
            ;;
        depth)
            yaml_require_value "$key" "$value"
            [[ "$value" =~ ^[0-6]$ ]] || error_exit "Invalid depth in YAML: $value"
            CFG_DEPTH="$value"; CFG_DEPTH_SET=true
            ;;
        path_style)
            yaml_require_value "$key" "$value"
            case "$value" in
                absolute|relative) CFG_PATH_STYLE="$value"; CFG_PATH_STYLE_SET=true ;;
                *) error_exit "Invalid path_style in YAML: $value" ;;
            esac
            ;;
        archive)
            yaml_require_value "$key" "$value"
            case "$value" in
                tar|tar.gz|tar.bz2|tar.xz|zip|7z) CFG_ARCHIVE="$value"; CFG_ARCHIVE_SET=true ;;
                *) error_exit "Invalid archive in YAML: $value" ;;
            esac
            ;;
        password)
            bool=$(yaml_bool_value "$value") \
                || error_exit "Invalid password in YAML: $value"
            CFG_PASSWORD="$bool"; CFG_PASSWORD_SET=true
            ;;
        encrypt_filenames)
            bool=$(yaml_bool_value "$value") \
                || error_exit "Invalid encrypt_filenames in YAML: $value"
            CFG_ENCRYPT_FILENAMES="$bool"; CFG_ENCRYPT_SET=true
            ;;
        min_free)
            yaml_require_value "$key" "$value"
            if [[ "$value" =~ ^[0-9]+%$ ]]; then
                CFG_MIN_FREE="$value"
            else
                parse_size "$value" >/dev/null || error_exit "Invalid min_free in YAML: $value"
                CFG_MIN_FREE="$value"
            fi
            CFG_MIN_FREE_SET=true
            ;;
        smaller)
            yaml_require_value "$key" "$value"
            [[ "$value" =~ ^[0-9]+\.?[0-9]*$ ]] || error_exit "Invalid smaller in YAML: $value"
            CFG_SMALLER="$value"; CFG_SMALLER_SET=true
            ;;
        larger)
            yaml_require_value "$key" "$value"
            [[ "$value" =~ ^[0-9]+\.?[0-9]*$ ]] || error_exit "Invalid larger in YAML: $value"
            CFG_LARGER="$value"; CFG_LARGER_SET=true
            ;;
        newer)
            # An empty value means "use the latest complete backup", same as --newer.
            CFG_NEWER="$value"; CFG_NEWER_SET=true
            ;;
        older)
            yaml_require_value "$key" "$value"
            CFG_OLDER="$value"; CFG_OLDER_SET=true
            ;;
        keep_last|keep_hourly|keep_daily|keep_weekly|keep_monthly|keep_yearly)
            yaml_require_value "$key" "$value"
            [[ "$value" =~ ^[0-9]+$ ]] && [ "$value" -gt 0 ] \
                || error_exit "Invalid $key in YAML: $value"
            case "$key" in
                keep_last) CFG_KEEP_LAST="$value"; CFG_KEEP_LAST_SET=true ;;
                keep_hourly) CFG_KEEP_HOURLY="$value"; CFG_KEEP_HOURLY_SET=true ;;
                keep_daily) CFG_KEEP_DAILY="$value"; CFG_KEEP_DAILY_SET=true ;;
                keep_weekly) CFG_KEEP_WEEKLY="$value"; CFG_KEEP_WEEKLY_SET=true ;;
                keep_monthly) CFG_KEEP_MONTHLY="$value"; CFG_KEEP_MONTHLY_SET=true ;;
                keep_yearly) CFG_KEEP_YEARLY="$value"; CFG_KEEP_YEARLY_SET=true ;;
            esac
            ;;
        dry_run)
            bool=$(yaml_bool_value "$value") \
                || error_exit "Invalid dry_run in YAML: $value"
            CFG_DRY_RUN="$bool"; CFG_DRY_RUN_SET=true
            ;;
        quiet)
            bool=$(yaml_bool_value "$value") \
                || error_exit "Invalid quiet in YAML: $value"
            CFG_QUIET="$bool"; CFG_QUIET_SET=true
            ;;
        *) warn "Unknown YAML key ignored: $key" ;;
    esac
}

# Apply settings-file values only where no command-line flag took precedence.
merge_settings_config() {
    if [ ${#CFG_INCLUDE_PATHS[@]} -gt 0 ]; then
        INCLUDE_PATHS=("${CFG_INCLUDE_PATHS[@]}")
    fi
    if [ ${#CFG_EXCLUDE_PATHS[@]} -gt 0 ]; then
        EXCLUDE_PATHS=("${CFG_EXCLUDE_PATHS[@]}")
    fi

    if [ "$CLI_PASSWORD_SET" = false ] && [ "$CFG_PASSWORD_SET" = true ] \
        && [ "$CFG_PASSWORD" = true ]; then
        PASSWORD=true
    fi

    if [ "$CLI_MODE_SET" = false ] && [ "$CLI_DEPTH_SET" = false ] \
        && [ "$CFG_MODE_SET" = true ]; then
        MODE="$CFG_MODE"; MODE_SET=true
    fi
    if [ "$CLI_DEPTH_SET" = false ] && [ "$CFG_DEPTH_SET" = true ]; then
        if [ "$CLI_MODE_SET" = true ] || [ "$CFG_MODE_SET" = true ]; then
            if [ "$MODE" = "recursive" ]; then
                DEPTH="$CFG_DEPTH"; DEPTH_SET=true
            else
                echo "Note: depth ignored because mode is $MODE"
            fi
        else
            DEPTH="$CFG_DEPTH"; DEPTH_SET=true
        fi
    fi

    if [ "$CLI_PATH_STYLE_SET" = false ] && [ "$CFG_PATH_STYLE_SET" = true ]; then
        PATH_STYLE="$CFG_PATH_STYLE"; PATH_STYLE_SET=true
    fi

    # --password always selects 7z, so an archive from the file must not block it.
    if [ "$CLI_ARCHIVE_SET" = false ] && [ "$PASSWORD" = false ] \
        && [ "$CFG_ARCHIVE_SET" = true ]; then
        ARCHIVE="$CFG_ARCHIVE"; ARCHIVE_SET=true
    fi

    if [ "$CLI_ENCRYPT_SET" = false ] && [ "$CFG_ENCRYPT_SET" = true ]; then
        ENCRYPT_FILENAMES="$CFG_ENCRYPT_FILENAMES"
    fi

    if [ "$CLI_MIN_FREE_SET" = false ] && [ "$CFG_MIN_FREE_SET" = true ]; then
        MIN_FREE="$CFG_MIN_FREE"
    fi

    if [ "$CLI_SMALLER_SET" = false ] && [ "$CLI_LARGER_SET" = false ]; then
        if [ "$CFG_SMALLER_SET" = true ] && [ "$CFG_LARGER_SET" = true ]; then
            error_exit "Cannot combine smaller and larger in YAML"
        elif [ "$CFG_SMALLER_SET" = true ]; then
            SMALLER_SIZE="$CFG_SMALLER"; SMALLER_FLAG_USED=true
        elif [ "$CFG_LARGER_SET" = true ]; then
            LARGER_SIZE="$CFG_LARGER"; LARGER_FLAG_USED=true
        fi
    fi

    if [ "$CLI_NEWER_SET" = false ] && [ "$CLI_OLDER_SET" = false ]; then
        if [ "$CFG_NEWER_SET" = true ] && [ "$CFG_OLDER_SET" = true ]; then
            error_exit "Cannot combine newer and older in YAML"
        elif [ "$CFG_NEWER_SET" = true ]; then
            NEWER_FLAG_USED=true; NEWER_DATE="$CFG_NEWER"
        elif [ "$CFG_OLDER_SET" = true ]; then
            OLDER_FLAG_USED=true; OLDER_DATE="$CFG_OLDER"
        fi
    fi

    if [ "$CLI_KEEP_LAST_SET" = false ] && [ "$CFG_KEEP_LAST_SET" = true ]; then KEEP_LAST="$CFG_KEEP_LAST"; fi
    if [ "$CLI_KEEP_HOURLY_SET" = false ] && [ "$CFG_KEEP_HOURLY_SET" = true ]; then KEEP_HOURLY="$CFG_KEEP_HOURLY"; fi
    if [ "$CLI_KEEP_DAILY_SET" = false ] && [ "$CFG_KEEP_DAILY_SET" = true ]; then KEEP_DAILY="$CFG_KEEP_DAILY"; fi
    if [ "$CLI_KEEP_WEEKLY_SET" = false ] && [ "$CFG_KEEP_WEEKLY_SET" = true ]; then KEEP_WEEKLY="$CFG_KEEP_WEEKLY"; fi
    if [ "$CLI_KEEP_MONTHLY_SET" = false ] && [ "$CFG_KEEP_MONTHLY_SET" = true ]; then KEEP_MONTHLY="$CFG_KEEP_MONTHLY"; fi
    if [ "$CLI_KEEP_YEARLY_SET" = false ] && [ "$CFG_KEEP_YEARLY_SET" = true ]; then KEEP_YEARLY="$CFG_KEEP_YEARLY"; fi

    if [ "$CLI_DRY_RUN_SET" = false ] && [ "$CFG_DRY_RUN_SET" = true ] \
        && [ "$CFG_DRY_RUN" = true ]; then
        DRY_RUN=true
    fi
    if [ "$CLI_QUIET_SET" = false ] && [ "$CFG_QUIET_SET" = true ]; then
        if [ "$CFG_QUIET" = true ]; then VERBOSE=false; else VERBOSE=true; fi
    fi
}

parse_settings_config() {
    local config_file="$1"
    [ -f "$config_file" ] || error_exit "Config file does not exist: $config_file"

    local section="" line key value
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line#$'\xEF\xBB\xBF'}"
        [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
        line=$(strip_yaml_comment "$line")
        line="${line%"${line##*[![:space:]]}"}"
        line="${line#"${line%%[![:space:]]*}"}"
        [ -n "$line" ] || continue

        if [[ "$line" =~ ^(settings|paths):[[:space:]]*$ ]]; then
            section=""
            continue
        fi

        if [[ "$line" =~ ^-[[:space:]]+(.*)$ ]]; then
            value=$(clean_yaml_value "${BASH_REMATCH[1]}")
            [ -n "$value" ] || continue
            case "$section" in
                include) CFG_INCLUDE_PATHS+=("$(normalize_path "$value")") ;;
                exclude) CFG_EXCLUDE_PATHS+=("$(normalize_path "$value")") ;;
                "") CFG_INCLUDE_PATHS+=("$(normalize_path "$value")") ;;
            esac
            continue
        fi

        if [[ "$line" =~ ^([A-Za-z0-9_-]+):[[:space:]]*(.*)$ ]]; then
            key="${BASH_REMATCH[1],,}"
            key="${key//-/_}"
            value=$(clean_yaml_value "${BASH_REMATCH[2]}")
            section="$key"
            case "$key" in
                include)
                    if [ -n "$value" ]; then
                        CFG_INCLUDE_PATHS+=("$(normalize_path "$value")")
                    fi
                    ;;
                exclude)
                    if [ -n "$value" ]; then
                        CFG_EXCLUDE_PATHS+=("$(normalize_path "$value")")
                    fi
                    ;;
                *)
                    apply_yaml_scalar "$key" "$value"
                    ;;
            esac
        fi
    done < "$config_file"
}

###############################################################################
# Date helpers (kept from 1.x)
###############################################################################

get_last_backup_date() {
    local newest="" name
    while IFS= read -r name; do
        is_old_backup_name "$name" || continue
        if [ -z "$newest" ] || [[ "$name" > "$newest" ]]; then
            newest="$name"
        fi
    done < <(find "$DESTINATION" -maxdepth 1 -type d \
        -name '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]_backup*' \
        -exec test -e '{}/.complete' \; -printf '%f\n' 2>/dev/null | sort)

    if [ -n "$newest" ]; then
        echo "${newest:0:10} ${newest:11:2}:${newest:13:2}:${newest:15:2}"
    fi
}

parse_date_value() {
    local value="$1"
    local comparison="$2"

    if [ -z "$value" ]; then
        if [ "$comparison" = "older" ]; then
            error_exit "--older requires a date or days value"
        fi
        local last
        last=$(get_last_backup_date)
        [ -n "$last" ] && echo "$last"
        return 0
    fi

    if [[ "$value" =~ ^[0-9]+\.?[0-9]*$ ]]; then
        date -d "$value days ago" '+%Y-%m-%d %H:%M:%S' 2>/dev/null \
            || error_exit "Invalid days value: $value"
    elif [[ "$value" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}[[:space:]]+[0-9]{2}:[0-9]{2}$ ]]; then
        echo "$value:00"
    else
        error_exit "Invalid date format: $value (expected YYYY-MM-DD HH:MM or days)"
    fi
}

date_to_timestamp() {
    local result
    result=$(date -d "$1" +%s 2>/dev/null) || { echo 0; return; }
    [ -n "$result" ] && echo "$result" || echo 0
}

###############################################################################
# Filters
###############################################################################

get_file_timestamp() {
    stat -c %Y -- "$1" 2>/dev/null || echo 0
}

matches_size_constraint() {
    local file="$1"
    [ -z "$SMALLER_SIZE" ] && [ -z "$LARGER_SIZE" ] && return 0
    local bytes size_mb
    bytes=$(stat -c %s -- "$file" 2>/dev/null || echo 0)
    [[ "$bytes" =~ ^[0-9]+$ ]] || return 1
    size_mb=$(awk -v b="$bytes" 'BEGIN { printf "%.2f", b/1024/1024 }')
    if [ -n "$SMALLER_SIZE" ]; then
        awk -v a="$size_mb" -v b="$SMALLER_SIZE" 'BEGIN { exit !(a < b) }' || return 1
    fi
    if [ -n "$LARGER_SIZE" ]; then
        awk -v a="$size_mb" -v b="$LARGER_SIZE" 'BEGIN { exit !(a > b) }' || return 1
    fi
    return 0
}

matches_age_constraint() {
    local file="$1"
    [ "$NEWER_FLAG_USED" = false ] && [ "$OLDER_FLAG_USED" = false ] && return 0
    local ts cmp
    ts=$(get_file_timestamp "$file")

    if [ "$NEWER_FLAG_USED" = true ] && [ -n "$NEWER_DATE" ]; then
        cmp=$(date_to_timestamp "$NEWER_DATE")
        [ "$cmp" = "0" ] && return 0
        [ "$ts" -gt "$cmp" ] || return 1
    fi
    if [ "$OLDER_FLAG_USED" = true ] && [ -n "$OLDER_DATE" ]; then
        cmp=$(date_to_timestamp "$OLDER_DATE")
        [ "$cmp" = "0" ] && return 0
        [ "$ts" -lt "$cmp" ] || return 1
    fi
    return 0
}

path_in_list() {
    local path="$1" list_name="$2"
    local item
    if [ "$list_name" = "exclude" ]; then
        for item in "${EXCLUDE_ROOTS[@]}"; do
            if [ "$item" = "/" ]; then
                [[ "$path" == /* ]] && return 0
            fi
            if [ "$path" = "$item" ] || [[ "$path" == "$item"/* ]]; then
                return 0
            fi
        done
    else
        for item in "${INCLUDE_ROOTS[@]}"; do
            if [ "$item" = "/" ]; then
                [[ "$path" == /* ]] && return 0
            fi
            if [ "$path" = "$item" ] || [[ "$path" == "$item"/* ]]; then
                return 0
            fi
        done
    fi
    return 1
}

is_old_backup_name() {
    [[ "$1" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{6}_backup(_[0-9]+)?$ ]]
}

is_in_destination_top() {
    local dir
    dir=$(dirname "$1")
    [ "$dir" = "$DESTINATION" ]
}

###############################################################################
# Scan
###############################################################################

json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\b'/\\b}"
    s="${s//$'\f'/\\f}"
    printf '%s' "$s"
}

manifest_add() {
    local type="$1" path="$2" target="${3:-}"
    local size="${4:-}" mtime="${5:-}" mode="${6:-}" target_json=""
    if [ -z "$size" ]; then
        local meta
        meta=$(stat -c '%s %Y %a' -- "$path" 2>/dev/null || echo "0 0 0")
        read -r size mtime mode <<< "$meta"
    fi
    [ -n "$target" ] && target_json=",\"target\":\"$(json_escape "$target")\""
    printf '{"type":"%s","path":"%s","size":%s,"mtime":%s,"mode":"%s"%s}\n' \
        "$type" "$(json_escape "$path")" "$size" "$mtime" "$mode" "$target_json" >> "$MANIFEST_FILE"
}

emit_entry() {
    local type="$1" path="$2" target="${3:-}"
    local size=0 mtime=0 mode=0 meta
    if [ "$type" = "F" ] || [ "$type" = "D" ] || [ "$type" = "L" ] || [ "$type" = "M" ]; then
        meta=$(stat -c '%s %Y %a' -- "$path" 2>/dev/null || echo "0 0 0")
        read -r size mtime mode <<< "$meta"
    fi

    if [ "$type" = "F" ]; then
        printf 'F\t%s\t%s\n' "$path" "$size" >> "$ENTRIES_FILE"
        printf '%s\n' "$path" >> "$FILE_LIST_FILE"
        TOTAL_FILES=$((TOTAL_FILES + 1))
        [[ "$size" =~ ^[0-9]+$ ]] || size=0
        TOTAL_BYTES=$((TOTAL_BYTES + size))
        manifest_add F "$path" "" "$size" "$mtime" "$mode"
        if [ $((TOTAL_FILES % 500)) -eq 0 ]; then
            verbose "Scanning files... $TOTAL_FILES found"
        fi
    elif [ "$type" = "D" ] || [ "$type" = "M" ]; then
        printf '%s\t%s\n' "$type" "$path" >> "$ENTRIES_FILE"
        manifest_add "$type" "$path" "" 0 "$mtime" "$mode"
    elif [ "$type" = "L" ]; then
        printf 'L\t%s\t%s\n' "$path" "$target" >> "$ENTRIES_FILE"
        manifest_add L "$path" "$target" "$size" "$mtime" "$mode"
    fi
}

scan_dir() {
    local dir="$1" root="$2" idx="$3" rootdev="$4"
    local child dev base

    emit_entry D "$dir"

    if [ ! -r "$dir" ] || [ ! -x "$dir" ]; then
        warn "Skipped unreadable directory: $dir"
        return
    fi

    if [ -f "$dir/CACHEDIR.TAG" ]; then
        warn "Skipped cache directory: $dir"
        return
    fi

    shopt -s nullglob dotglob
    local glob_root="$dir"
    [ "$glob_root" = "/" ] && glob_root=""
    for child in "$glob_root"/*; do
        base="${child##*/}"

        if path_in_list "$child" exclude; then
            continue
        fi
        if is_in_destination_top "$child"; then
            if { is_old_backup_name "$base" && [ -d "$child" ] \
                && { [ -e "$child/.complete" ] || [ -e "$child/.incomplete" ]; }; } \
                || [ "$base" = ".backup-state" ] || [ "$base" = ".backup.lock" ] \
                || [[ "$base" == .backup-*.log ]]; then
                continue
            fi
        fi

        if [ -L "$child" ]; then
            local target
            target=$(readlink -- "$child" 2>/dev/null || echo "?")
            emit_entry L "$child" "$target"
            log_message "Symlink skipped: $child -> $target"
            continue
        fi

        if [ "$child" != "$root" ] && [ -n "${MOUNT_POINTS[$child]:-}" ]; then
            emit_entry M "$child"
            warn "Skipped mountpoint: $child"
            continue
        fi

        dev=$(stat -c %d -- "$child" 2>/dev/null || echo "$rootdev")
        if [ "$dev" != "$rootdev" ]; then
            emit_entry M "$child"
            warn "Skipped mountpoint: $child"
            continue
        fi

        if [ -d "$child" ]; then
            scan_dir "$child" "$root" "$idx" "$rootdev"
        elif [ -f "$child" ]; then
            if matches_size_constraint "$child" && matches_age_constraint "$child"; then
                emit_entry F "$child"
            fi
        else
            warn "Skipped special file: $child"
        fi
    done
}

scan_includes() {
    local include rootdev mnt
    local idx=0

    while IFS= read -r mnt; do
        [ -n "$mnt" ] && MOUNT_POINTS["$mnt"]=1
    done < <(findmnt -rn -o TARGET 2>/dev/null || true)

    for include in "${INCLUDE_PATHS[@]}"; do
        INCLUDE_ROOTS+=("$include")
    done

    for include in "${INCLUDE_ROOTS[@]}"; do
        local saved_len=${#EXCLUDE_ROOTS[@]}
        if [ "$include" != "$DESTINATION" ] && [[ "$DESTINATION" == "$include"/* ]]; then
            EXCLUDE_ROOTS+=("$DESTINATION")
        fi
        if [ -L "$include" ]; then
            emit_entry L "$include" "$(readlink -- "$include" 2>/dev/null || echo "?")"
        elif [ -f "$include" ]; then
            if matches_size_constraint "$include" && matches_age_constraint "$include"; then
                emit_entry F "$include"
            fi
        elif [ -d "$include" ]; then
            rootdev=$(stat -c %d -- "$include" 2>/dev/null || echo 0)
            scan_dir "$include" "$include" "$idx" "$rootdev"
        else
            warn "Include path vanished during scan: $include"
        fi
        EXCLUDE_ROOTS=("${EXCLUDE_ROOTS[@]:0:saved_len}")
        idx=$((idx + 1))
    done
}

###############################################################################
# Planning
###############################################################################

now_ms() {
    date +%s%3N
}

base_name() {
    local b="${1##*/}"
    [ -z "$b" ] && b="root"
    printf '%s' "$b"
}

archive_out_for() {
    local idx="$1" dir="$2" name="$3"
    if [ "$PATH_STYLE" = "absolute" ]; then
        local rel="${dir#/}"
        if [ -z "$rel" ]; then
            printf 'data/%s' "$name"
        else
            printf 'data/%s/%s' "$rel" "$name"
        fi
    else
        local rel="${dir#"${INCLUDE_ROOTS[$idx]}"}"
        rel="${rel#/}"
        if [ -n "$rel" ]; then
            printf 'data/path-%d/%s/%s' "$((idx + 1))" "$rel" "$name"
        else
            printf 'data/path-%d/%s' "$((idx + 1))" "$name"
        fi
    fi
}

# Archive next to the include root, not inside a directory named like it.
root_archive_out() {
    local idx="$1" source="$2" name="$3"
    if [ "$PATH_STYLE" = "absolute" ]; then
        local rel="${source#/}"
        if [ -z "$rel" ]; then
            printf 'data/%s' "$name"
        else
            printf 'data/%s/%s' "$(dirname "$rel")" "$name"
        fi
    else
        printf 'data/path-%d/%s' "$((idx + 1))" "$name"
    fi
}

add_job() {
    local out="$1" label="$2" list="$3" total="$4" bytes="$5" cwd="$6"
    JOB_OUT+=("$out")
    JOB_LABEL+=("$label")
    JOB_LIST+=("$list")
    JOB_TOTAL+=("$total")
    JOB_BYTES+=("$bytes")
    JOB_CWD+=("$cwd")
}

make_job_list() {
    local out_file="$1" mode="$2" source="$3" idx="$4"
    local inc_base
    if [ "$mode" = "file" ]; then
        printf '%s\n' "${source##*/}" > "$out_file"
        stat -c %s -- "$source" 2>/dev/null > "$out_file.bytes" || echo 0 > "$out_file.bytes"
    elif [ "$mode" = "loose" ]; then
        awk -F'\t' -v d="$source" -v bf="$out_file.bytes" '
            $1=="F" && (d == "/" ? $2 ~ /^\/[^\/]+$/ : index($2, d"/") == 1 && substr($2, length(d) + 2) !~ /\//) {
                print (d=="/" ? substr($2,2) : substr($2, length(d) + 2))
                bytes += $3
            }
            END { print bytes + 0 > bf }' "$ENTRIES_FILE" > "$out_file"
    elif [ "$mode" = "recursive" ]; then
        awk -F'\t' -v d="$source" -v bf="$out_file.bytes" '
            $1=="F" && (d == "/" ? index($2, "/") == 1 : index($2, d"/") == 1) {
                print (d=="/" ? substr($2,2) : substr($2, length(d) + 2))
                bytes += $3
            }
            END { print bytes + 0 > bf }' "$ENTRIES_FILE" > "$out_file"
    else
        inc_base=$(base_name "${INCLUDE_ROOTS[$idx]}")
        local inc_root="${INCLUDE_ROOTS[$idx]}"
        awk -F'\t' -v d="$source" -v r="$inc_root" -v p="$inc_base" -v bf="$out_file.bytes" '
            $1=="F" && (d == "/" ? index($2, "/") == 1 : index($2, d"/") == 1) {
                rel = substr($2, length(r) + 2)
                print p "/" rel
                bytes += $3
            }
            END { print bytes + 0 > bf }' "$ENTRIES_FILE" > "$out_file"
    fi
    wc -l < "$out_file"
}

add_list_job() {
    local idx="$1" source="$2" out="$3" label="$4" member_mode="${5:-tree}"
    local list="$TMP_DIR/list.$LIST_SEQ"
    local total bytes cwd
    total=$(make_job_list "$list" "$member_mode" "$source" "$idx")
    [ "$total" -eq 0 ] && return 0
    bytes=$(cat "$list.bytes" 2>/dev/null || echo 0)
    if [ "$member_mode" = "recursive" ] || [ "$member_mode" = "loose" ]; then
        cwd="$source"
    else
        cwd=$(dirname "${INCLUDE_ROOTS[$idx]}")
    fi
    LIST_SEQ=$((LIST_SEQ + 1))
    add_job "$out" "$label" "$list" "$total" "$bytes" "$cwd"
}

add_file_job() {
    local idx="$1" source="$2" out="$3" label="$4"
    local list="$TMP_DIR/list.$LIST_SEQ"
    local total bytes cwd
    total=$(make_job_list "$list" file "$source" "$idx")
    bytes=$(cat "$list.bytes" 2>/dev/null || echo 0)
    cwd=$(dirname "$source")
    LIST_SEQ=$((LIST_SEQ + 1))
    add_job "$out" "$label" "$list" "$total" "$bytes" "$cwd"
}

plan_descend() {
    local idx="$1" dir="$2" depth="$3"
    local child loose

    if [ "$depth" -eq "$DEPTH" ]; then
        if [ -n "${HAS_FILES[$dir]:-}" ]; then
            if [ "$depth" -eq 0 ]; then
                add_list_job "$idx" "$dir" \
                    "$(root_archive_out "$idx" "$dir" "$(base_name "$dir").$EXT")" "$dir/" recursive
            else
                add_list_job "$idx" "$dir" \
                    "$(archive_out_for "$idx" "$dir" "$(base_name "$dir").$EXT")" "$dir/" recursive
            fi
        fi
        return
    fi

    if [ -n "${DIRECT_FILES[$dir]:-}" ]; then
        loose=$(now_ms)
        add_list_job "$idx" "$dir" \
            "$(archive_out_for "$idx" "$dir" "${loose}_loose_files.$EXT")" "$dir/" loose
    fi

    local children="${CHILDREN[$dir]:-}"
    while IFS= read -r child; do
        [ -z "$child" ] && continue
        [ -n "${HAS_FILES[$child]:-}" ] || continue
        plan_descend "$idx" "$child" $((depth + 1))
    done <<< "$children"
}

build_plan() {
    LIST_SEQ=0
    local idx include list total

    if [ "$MODE" = "single" ]; then
        STAGE_DIR="$TMP_DIR/stage"
        mkdir -- "$STAGE_DIR"
        list="$TMP_DIR/list.$LIST_SEQ"
        : > "$list"
        local -A USED_BASE=()
        local unique n
        for idx in "${!INCLUDE_ROOTS[@]}"; do
            include="${INCLUDE_ROOTS[$idx]}"
            unique=$(base_name "$include")
            n=2
            while [ -n "${USED_BASE[$unique]:-}" ]; do
                unique="$(base_name "$include")_$n"
                n=$((n + 1))
            done
            USED_BASE[$unique]=1
            ln -s -- "$include" "$STAGE_DIR/$unique"
            if [ -f "$include" ] && [ ! -L "$include" ]; then
                printf '%s\n' "$unique" >> "$list"
            elif [ -d "$include" ]; then
                awk -F'\t' -v d="$include" -v p="$unique" '
                    $1=="F" && (d == "/" ? index($2, "/") == 1 : index($2, d"/") == 1) {
                        rel = substr($2, length(d) + 2)
                        print p "/" rel
                    }' "$ENTRIES_FILE" >> "$list"
            fi
        done
        total=$(wc -l < "$list")
        LIST_SEQ=$((LIST_SEQ + 1))
        add_job "data/data.$EXT" "(all includes)" "$list" "$total" "$TOTAL_BYTES" "$STAGE_DIR"
        JOBS_TOTAL=1
        return
    fi

    for idx in "${!INCLUDE_ROOTS[@]}"; do
        include="${INCLUDE_ROOTS[$idx]}"
        if [ -L "$include" ]; then
            # Symlink includes are represented only by their stub.
            :
        elif [ -f "$include" ]; then
            add_file_job "$idx" "$include" \
                "$(root_archive_out "$idx" "$include" "$(basename "$include").$EXT")" \
                "$include"
        elif [ -d "$include" ]; then
            if [ "$MODE" = "recursive" ]; then
                plan_descend "$idx" "$include" 0
            else
                # per-path: whole include root in one archive
                add_list_job "$idx" "$include" \
                    "$(root_archive_out "$idx" "$include" "${include##*/}.$EXT")" \
                    "$include/"
            fi
        fi
    done

    JOBS_TOTAL=${#JOB_OUT[@]}
}

build_tree_index() {
    local type path dir parent
    while IFS=$'\t' read -r type path _; do
        case "$type" in
            D)
                dir=$(dirname "$path")
                [ "$dir" = "$path" ] && continue
                if [ -n "${CHILDREN[$dir]:-}" ]; then
                    CHILDREN[$dir]+=$'\n'
                fi
                CHILDREN[$dir]+="$path"
                ;;
            F)
                dir=$(dirname "$path")
                if [ -n "${DIRECT_FILES[$dir]:-}" ]; then
                    DIRECT_FILES[$dir]+=$'\n'
                fi
                DIRECT_FILES[$dir]+="$path"
                HAS_FILES[$dir]=1
                ;;
        esac
    done < "$ENTRIES_FILE"

    # Propagate "contains files" from children to parents, bottom-up.
    while IFS=$'\t' read -r type path _; do
        [ "$type" = "D" ] || continue
        [ -n "${HAS_FILES[$path]:-}" ] || continue
        parent=$(dirname "$path")
        [ "$parent" = "$path" ] && continue
        HAS_FILES[$parent]=1
    done < <(grep '^D	' "$ENTRIES_FILE" | tac)
}

print_plan() {
    local i
    echo "Going to archive:"
    for i in "${!JOB_OUT[@]}"; do
        echo "  ${JOB_LABEL[$i]}"
    done
    printf 'Planned archives: %d, files: %d\n' "${#JOB_OUT[@]}" "$TOTAL_FILES"
}

###############################################################################
# Space and root
###############################################################################

estimate_required_bytes() {
    local pct=105
    local overhead=$((ESTIMATE_BYTES / 20))
    [ "$overhead" -lt 16777216 ] && overhead=16777216
    local required=$((ESTIMATE_BYTES + overhead))
    if [ -n "$MIN_FREE" ]; then
        if [[ "$MIN_FREE" =~ ^([0-9]+)%$ ]]; then
            pct="${BASH_REMATCH[1]}"
            required=$((ESTIMATE_BYTES * pct / 100))
        else
            local absolute
            absolute=$(parse_size "$MIN_FREE")
            if [ "$absolute" -gt "$required" ]; then
                required=$absolute
            fi
        fi
    fi
    echo "$required"
}

check_free_space_estimate() {
    local avail required
    avail=$(df -B1 --output=avail "$DESTINATION" | tail -n 1 | tr -d ' ')
    ESTIMATE_BYTES=$((TOTAL_BYTES + TOTAL_FILES * 1024))
    required=$(estimate_required_bytes)
    log_message "Space check: need $required bytes, $avail available"
    printf 'Free space check: %s available, estimated backup size %s, required %s\n' \
        "$(human_size "$avail")" "$(human_size "$ESTIMATE_BYTES")" "$(human_size "$required")"
    if [ "$avail" -lt "$required" ]; then
        error_exit "Not enough free space (need $required bytes, have $avail)"
    fi
}

human_size() {
    awk -v b="$1" 'BEGIN {
        split("B KiB MiB GiB TiB", u, " "); i = 1
        while (b >= 1024 && i < 5) { b /= 1024; i++ }
        if (i == 1) printf "%d %s", b, u[i]; else printf "%.1f %s", b, u[i]
    }'
}

generate_root_name() {
    local stamp name n=2
    stamp=$(date '+%Y-%m-%d_%H%M%S')
    name="${stamp}_backup"
    while [ -e "$DESTINATION/$name" ]; do
        name="${stamp}_backup_$n"
        n=$((n + 1))
    done
    ROOT_NAME="$name"
    ROOT="$DESTINATION/$ROOT_NAME"
}

create_root() {
    mkdir -m 755 -- "$ROOT"
    : > "$ROOT/.incomplete"
    DATA_DIR="$ROOT/data"
    mkdir -m 755 -- "$DATA_DIR"
    INFO_DIR="$ROOT/backup_info"
    mkdir -m 755 -- "$INFO_DIR"
}

write_symlinks_list() {
    local type path target
    printf '# path -> target\n' > "$SYMLINK_LIST"
    [ -s "$SYMLINKS_FILE" ] || return 0
    while IFS=$'\t' read -r type path target; do
        [ "$type" = "L" ] || continue
        printf '%s -> %s\n' "$path" "$target" >> "$SYMLINK_LIST"
        log_message "Symlink recorded: $path -> $target"
    done < "$SYMLINKS_FILE"
}

###############################################################################
# Archiving
###############################################################################

ENC_ARGS=()
VERIFY_ENC_ARGS=()

prepare_encryption_args() {
    if [ "$PASSWORD_SET" = true ]; then
        if [ -z "$PASS" ]; then
            VERIFY_ENC_ARGS+=("-p=")
        else
            VERIFY_ENC_ARGS+=("-p$PASS")
        fi
        if [ "${ENCRYPT_FILENAMES:-false}" = true ]; then
            ENC_ARGS+=("-mhe=on")
        else
            ENC_ARGS+=("-mhe=off")
        fi
    fi
}

thread_count() {
    nproc 2>/dev/null || echo 1
}

soft_rc_ok() {
    case "$ARCHIVE" in
        tar|tar.gz|tar.bz2|tar.xz|7z) [ "$1" -le 1 ] ;;
        *) [ "$1" -eq 0 ] ;;
    esac
}

archive_job() {
    local idx="$1"
    local out="$ROOT/${JOB_OUT[$idx]}"
    local list="${JOB_LIST[$idx]}"
    local total="${JOB_TOTAL[$idx]}"
    local cwd="${JOB_CWD[$idx]}"
    local part="$out.part"
    local cap="$TMP_DIR/out.$idx"
    local pid rc=0 last=0 pct=0
    local -a deref=()
    [ "$MODE" = "single" ] && deref=(-h)

    mkdir -p -- "$(dirname "$out")"
    : > "$cap"

    log_message "Archive list: $list ($(wc -l < "$list") entries), output: ${JOB_OUT[$idx]}"

    printf 'Archiving %d of %d: %s
' $((idx + 1)) "$JOBS_TOTAL" "${JOB_LABEL[$idx]}"

    case "$ARCHIVE" in
        tar)
            ( cd "$cwd" && exec "${NICE_PREFIX[@]}" tar -cvf "$part" --ignore-failed-read \
                --warning=no-file-changed "${deref[@]}" \
                -T "$list" ) > "$cap" 2>&1 &
            ;;
        tar.gz)
            local prog="gzip -6"
            if command -v pigz >/dev/null 2>&1; then
                prog="pigz -6 -p $(thread_count)"
            fi
            ( cd "$cwd" && exec "${NICE_PREFIX[@]}" tar -cvf "$part" --ignore-failed-read \
                --warning=no-file-changed "${deref[@]}" \
                --use-compress-program="$prog" \
                -T "$list" ) > "$cap" 2>&1 &
            ;;
        tar.bz2)
            ( cd "$cwd" && exec "${NICE_PREFIX[@]}" tar -cjvf "$part" --ignore-failed-read \
                --warning=no-file-changed "${deref[@]}" \
                -T "$list" ) > "$cap" 2>&1 &
            ;;
        tar.xz)
            ( cd "$cwd" && exec "${NICE_PREFIX[@]}" tar -cJvf "$part" --ignore-failed-read \
                --warning=no-file-changed "${deref[@]}" \
                -T "$list" ) > "$cap" 2>&1 &
            ;;
        zip)
            ( cd "$cwd" && exec "${NICE_PREFIX[@]}" zip -@ "$part" < "$list" ) > "$cap" 2>&1 &
            ;;
        7z)
            local threads
            threads=$(thread_count)
            if [ "$PASSWORD_SET" = true ] && [ -n "$PASS" ]; then
                ( cd "$cwd" && exec "${NICE_PREFIX[@]}" "$SEVENZIP" a -bsp1 -bb0 -spd -ssc- -sccUTF-8 -mmt="$threads" -mx=5 \
                    -p "${ENC_ARGS[@]}" "$part" -i@"$list" < <(printf '%s
' "$PASS") ) > "$cap" 2>&1 &
            elif [ "$PASSWORD_SET" = true ]; then
                ( cd "$cwd" && exec "${NICE_PREFIX[@]}" "$SEVENZIP" a -bsp1 -bb0 -spd -ssc- -sccUTF-8 -mmt="$threads" -mx=5 \
                    -p= "${ENC_ARGS[@]}" "$part" -i@"$list" ) > "$cap" 2>&1 &
            else
                ( cd "$cwd" && exec "${NICE_PREFIX[@]}" "$SEVENZIP" a -bsp1 -bb0 -spd -ssc- -sccUTF-8 -mmt="$threads" -mx=5 \
                    "${ENC_ARGS[@]}" "$part" -i@"$list" ) > "$cap" 2>&1 &
            fi
            ;;
    esac
    pid=$!
    CURRENT_PID=$pid

    while kill -0 "$pid" 2>/dev/null; do
        sleep 1
        case "$ARCHIVE" in
            tar|tar.gz|tar.bz2|tar.xz)
                pct=$(awk -v c="$(grep -vc '^tar:' "$cap" 2>/dev/null || true)" -v t="$total" \
                    'BEGIN { if (t > 0) printf "%d", (c * 100 / t) }')
                ;;
            zip)
                pct=$(grep -c 'adding:' "$cap" 2>/dev/null || true)
                [ -n "$pct" ] && pct=$((pct * 100 / total))
                ;;
            7z)
                pct=$(tr '\r' '\n' < "$cap" 2>/dev/null | grep -o '[0-9]\+%' | tail -n 1 | tr -d '%')
                ;;
        esac
        [ -z "${pct:-}" ] && pct=0
        if [ "$pct" -gt 100 ]; then pct=100; fi
        if [ $((JOBS_TOTAL * total)) -gt 0 ] && [ "$pct" -ne "$last" ]; then
            printf '  %s (archive %d/%d, %d%%)\n' "${JOB_LABEL[$idx]}" \
                $((idx + 1)) "$JOBS_TOTAL" "$pct"
            last=$pct
        fi
    done

    wait "$pid" || rc=$?
    CURRENT_PID=""
    if [ "$rc" -eq 1 ] && [ -s "$cap" ]; then
        while IFS= read -r line; do log_message "archive warning: $line"; done < "$cap"
    fi
    if ! soft_rc_ok "$rc"; then
        if [ -s "$cap" ]; then
            while IFS= read -r line; do log_message "archive error: $line"; done < "$cap"
        fi
        fail_after_root "Archive failed ($ARCHIVE): ${JOB_OUT[$idx]} (exit $rc)"
    fi
    mv -- "$part" "$out"
    local archive_size
    archive_size=$(stat -c %s -- "$out" 2>/dev/null || echo 0)
    log_message "Archive size: ${JOB_OUT[$idx]} $(human_size "$archive_size")"
}

run_archives() {
    local i
    for i in "${!JOB_OUT[@]}"; do
        archive_job "$i"
    done
}

verify_job_contents() {
    local idx="$1"
    local out="$ROOT/${JOB_OUT[$idx]}"
    local list="${JOB_LIST[$idx]}"
    local expected="$TMP_DIR/expected.$idx"
    local actual="$TMP_DIR/actual.$idx"
    local missing extra

    sed 's#^/##' "$list" | sort -u > "$expected"
    case "$ARCHIVE" in
        tar)
            tar -tf "$out" 2>/dev/null | sed 's#^/##' | sort -u > "$actual"
            ;;
        tar.gz)
            tar -tzf "$out" 2>/dev/null | sed 's#^/##' | sort -u > "$actual"
            ;;
        tar.bz2)
            tar -tjf "$out" 2>/dev/null | sed 's#^/##' | sort -u > "$actual"
            ;;
        tar.xz)
            tar -tJf "$out" 2>/dev/null | sed 's#^/##' | sort -u > "$actual"
            ;;
        zip)
            unzip -Z1 "$out" 2>/dev/null | sed 's#^/##' | sort -u > "$actual"
            ;;
        7z)
            "$SEVENZIP" l -slt -bb0 "${VERIFY_ENC_ARGS[@]}" "$out" 2>/dev/null \
                | sed -n 's/^Path = //p' | tail -n +2 | sed 's#^/##' | sort -u > "$actual"
            ;;
    esac

    missing=$(comm -23 "$expected" "$actual" | wc -l)
    extra=$(comm -13 "$expected" "$actual" | wc -l)
    if [ "$missing" -gt 0 ] || [ "$extra" -gt 0 ]; then
        log_message "Content mismatch in ${JOB_OUT[$idx]}: $missing missing, $extra unexpected"
        comm -23 "$expected" "$actual" | head -n 5 | while IFS= read -r line; do
            log_message "Missing from archive: $line"
        done
        fail_after_root "Content verification failed: ${JOB_OUT[$idx]} ($missing missing, $extra unexpected)"
    fi
}

verify_job() {
    local out="$ROOT/${JOB_OUT[$1]}"
    local rc=0
    case "$ARCHIVE" in
        tar) tar -tf "$out" >/dev/null 2>&1 || rc=$? ;;
        tar.gz) tar -tzf "$out" >/dev/null 2>&1 || rc=$? ;;
        tar.bz2) tar -tjf "$out" >/dev/null 2>&1 || rc=$? ;;
        tar.xz) tar -tJf "$out" >/dev/null 2>&1 || rc=$? ;;
        zip) unzip -tqq "$out" >/dev/null 2>&1 || rc=$? ;;
        7z) "$SEVENZIP" t -bb0 "${VERIFY_ENC_ARGS[@]}" "$out" >/dev/null 2>&1 || rc=$? ;;
    esac
    if ! soft_rc_ok "$rc"; then
        fail_after_root "Verification failed: ${JOB_OUT[$1]} (exit $rc)"
    fi
    verify_job_contents "$1"
}

run_verification() {
    local i
    verbose "Verifying archives..."
    for i in "${!JOB_OUT[@]}"; do
        verify_job "$i"
    done
}

total_data_bytes() {
    find "$DATA_DIR" -type f -printf '%s\n' 2>/dev/null | awk '{ s += $1 } END { print s + 0 }'
}

write_checksums() {
    ( cd "$ROOT" && find data -type f -print0 | sort -z | xargs -0 sha256sum -- > "$CHECKSUM_FILE" )
    ( cd "$ROOT" && sha256sum -c --quiet "$CHECKSUM_FILE" >/dev/null ) \
        || fail_after_root "Checksum verification failed"
}

###############################################################################
# Info package
###############################################################################

encrypt_info_file() {
    local name="$1"
    local rc=0
    [ "$PASSWORD_SET" = true ] || return 0
    if [ -n "$PASS" ]; then
        ( cd "$INFO_DIR" && "$SEVENZIP" a -bb0 -p "${ENC_ARGS[@]}" "$name.7z" "$name" \
            < <(printf '%s\n' "$PASS") >/dev/null ) || rc=$?
    else
        ( cd "$INFO_DIR" && "$SEVENZIP" a -bb0 -p= "${ENC_ARGS[@]}" "$name.7z" "$name" >/dev/null ) || rc=$?
    fi
    soft_rc_ok "$rc" || fail_after_root "Could not encrypt backup_info/$name (exit $rc)"
    "$SEVENZIP" t -bb0 "${VERIFY_ENC_ARGS[@]}" "$INFO_DIR/$name.7z" >/dev/null 2>&1 \
        || fail_after_root "Could not verify backup_info/$name.7z"
    rm -f -- "$INFO_DIR/$name"
}

write_info() {
    cp -- "$LOG_FILE" "$INFO_DIR/backup.log" || fail_after_root "Could not copy backup.log"
    cp -- "$FILE_LIST_FILE" "$INFO_DIR/file-list.txt" || fail_after_root "Could not copy file-list.txt"
    cp -- "$MANIFEST_FILE" "$INFO_DIR/manifest.jsonl" || fail_after_root "Could not copy manifest.jsonl"
    cp -- "$SYMLINK_LIST" "$INFO_DIR/symlinks.txt" || fail_after_root "Could not copy symlinks.txt"

    encrypt_info_file backup.log
    encrypt_info_file file-list.txt
    encrypt_info_file manifest.jsonl
    encrypt_info_file symlinks.txt

    ( cd "$ROOT" && { find data -type f -print0
        find backup_info -maxdepth 1 -type f ! -name 'data.sha256' -print0; } \
        | sort -z | xargs -0 sha256sum -- > "$INFO_DIR/data.sha256" ) \
        || fail_after_root "Could not create data.sha256"
    ( cd "$ROOT" && sha256sum -c --quiet "$INFO_DIR/data.sha256" >/dev/null ) \
        || fail_after_root "Checksum verification failed"

    encrypt_info_file data.sha256
}

###############################################################################
# Failure and signal handling
###############################################################################

fail_after_root() {
    log_message "ERROR: $1"
    echo "ERROR: $1" >&2
    if [ -n "$ROOT" ] && [ -d "$ROOT" ]; then
        : > "$ROOT/.incomplete"
        echo "Partial backup kept at: $ROOT" >&2
        if [ -n "$LOG_FILE" ] && [ -f "$LOG_FILE" ]; then
            if [ -n "$INFO_DIR" ] && [ -d "$INFO_DIR" ]; then
                cp -- "$LOG_FILE" "$INFO_DIR/backup.log" 2>/dev/null || true
            else
                cp -- "$LOG_FILE" "$ROOT/backup.log" 2>/dev/null || true
            fi
        fi
    fi
    exit 1
}

on_signal() {
    trap - INT TERM
    echo >&2
    if [ -n "$CURRENT_PID" ]; then
        kill "$CURRENT_PID" 2>/dev/null || true
        wait "$CURRENT_PID" 2>/dev/null || true
        CURRENT_PID=""
    fi
    if [ -n "$ROOT" ] && [ -d "$ROOT" ]; then
        : > "$ROOT/.incomplete"
        if [ -n "$LOG_FILE" ] && [ -f "$LOG_FILE" ]; then
            if [ -n "$INFO_DIR" ] && [ -d "$INFO_DIR" ]; then
                cp -- "$LOG_FILE" "$INFO_DIR/backup.log" 2>/dev/null || true
            else
                cp -- "$LOG_FILE" "$ROOT/backup.log" 2>/dev/null || true
            fi
        fi
        echo "Interrupted. Partial backup kept at: $ROOT" >&2
    fi
    [ -n "$TMP_DIR" ] && rm -rf -- "$TMP_DIR"
    exit 130
}

###############################################################################
# Retention
###############################################################################

parse_backup_dir_timestamp() {
    local name="$1"
    if [[ ! "$name" =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})_([0-9]{2})([0-9]{2})([0-9]{2})_backup(_[0-9]+)?$ ]]; then
        return 1
    fi
    date -d "${BASH_REMATCH[1]}-${BASH_REMATCH[2]}-${BASH_REMATCH[3]} ${BASH_REMATCH[4]}:${BASH_REMATCH[5]}:${BASH_REMATCH[6]}" +%s 2>/dev/null
}

get_all_backups() {
    local dir name ts
    while IFS= read -r dir; do
        name="${dir##*/}"
        is_old_backup_name "$name" || continue
        [ -e "$dir/.complete" ] || continue
        ts=$(parse_backup_dir_timestamp "$name") || continue
        [ -n "$ts" ] || continue
        printf '%s|%s\n' "$ts" "$dir"
    done < <(find "$DESTINATION" -mindepth 1 -maxdepth 1 -type d 2>/dev/null) | sort -t'|' -k1 -rn
}

apply_keep_last() {
    local count="$1" backups="$2" keep="$3"
    [ -z "$count" ] && return 0
    head -n "$count" "$backups" >> "$keep"
}

apply_time_based_retention() {
    local period="$1" count="$2" backups="$3" keep="$4"
    [ -z "$count" ] && return 0

    local remaining
    remaining=$(mktemp)
    awk -F'|' 'NR==FNR { kept[$2]=1; next } !($2 in kept)' "$keep" "$backups" > "$remaining" || true

    local current="" bucket
    bucket=$(mktemp)
    local ts path key
    while IFS='|' read -r ts path; do
        key=$(date -d "@$ts" "+%Y-%m-%d %H" 2>/dev/null) || continue
        case "$period" in
            hourly) key=$(date -d "@$ts" '+%Y-%m-%d %H') ;;
            daily) key=$(date -d "@$ts" '+%Y-%m-%d') ;;
            weekly) key=$(date -d "@$ts" '+%Y-%V') ;;
            monthly) key=$(date -d "@$ts" '+%Y-%m') ;;
            yearly) key=$(date -d "@$ts" '+%Y') ;;
        esac
        if [ "$key" != "$current" ]; then
            [ -n "$current" ] && head -n "$count" "$bucket" >> "$keep"
            current="$key"
            : > "$bucket"
        fi
        printf '%s|%s\n' "$ts" "$path" >> "$bucket"
    done < "$remaining"
    [ -n "$current" ] && head -n "$count" "$bucket" >> "$keep"
    rm -f -- "$remaining" "$bucket"
}

remove_backup_dir() {
    if rm --help 2>/dev/null | grep -- '--one-file-system' >/dev/null; then
        rm -rf --one-file-system -- "$1"
    else
        warn "rm lacks --one-file-system; refusing recursive delete: $1"
        return 1
    fi
}

delete_old_backups() {
    if [ -z "$KEEP_LAST" ] && [ -z "$KEEP_HOURLY" ] && [ -z "$KEEP_DAILY" ] \
        && [ -z "$KEEP_WEEKLY" ] && [ -z "$KEEP_MONTHLY" ] && [ -z "$KEEP_YEARLY" ]; then
        return 0
    fi

    step "Applying retention policies..."
    local all keep
    all=$(mktemp)
    keep=$(mktemp)
    get_all_backups > "$all"

    if [ "$DRY_RUN" = true ] && [ -n "$ROOT" ]; then
        printf '%s|%s\n' "$(date +%s)" "$ROOT" >> "$all"
        sort -t'|' -k1 -rn "$all" -o "$all"
    elif [ -n "$ROOT" ] && [ "$DRY_RUN" = false ] && ! grep -Fq "|$ROOT" "$all"; then
        # The new root has no .complete yet; always count it as retained.
        printf '%s|%s\n' "$(date +%s)" "$ROOT" >> "$all"
        sort -t'|' -k1 -rn "$all" -o "$all"
    fi

    if [ ! -s "$all" ]; then
        verbose "No backups for retention"
        rm -f -- "$all" "$keep"
        return 0
    fi

    : > "$keep"
    apply_keep_last "$KEEP_LAST" "$all" "$keep"
    apply_time_based_retention hourly "$KEEP_HOURLY" "$all" "$keep"
    apply_time_based_retention daily "$KEEP_DAILY" "$all" "$keep"
    apply_time_based_retention weekly "$KEEP_WEEKLY" "$all" "$keep"
    apply_time_based_retention monthly "$KEEP_MONTHLY" "$all" "$keep"
    apply_time_based_retention yearly "$KEEP_YEARLY" "$all" "$keep"

    local kept_paths to_delete count
    kept_paths=$(mktemp)
    cut -d'|' -f2- "$keep" | sort -u > "$kept_paths"
    to_delete=$(mktemp)
    cut -d'|' -f2- "$all" | sort -u | grep -Fxv -f "$kept_paths" > "$to_delete" || true
    count=$(wc -l < "$to_delete")

    if [ "$count" -eq 0 ]; then
        verbose "Nothing to delete"
        rm -f -- "$all" "$keep" "$kept_paths" "$to_delete"
        return 0
    fi

    local path
    while IFS= read -r path; do
        [ -z "$path" ] && continue
        if [ "$DRY_RUN" = true ]; then
            echo "DRY RUN: Would delete: ${path##*/}"
            log_message "DRY RUN: Would delete: ${path##*/}"
        else
            if remove_backup_dir "$path" 2>/dev/null; then
                echo "Deleted: ${path##*/}"
                log_message "Deleted: ${path##*/}"
            else
                warn "Failed to delete: ${path##*/}"
            fi
        fi
    done < "$to_delete"

    rm -f -- "$all" "$keep" "$kept_paths" "$to_delete"
}

###############################################################################
# Main
###############################################################################

main() {
    BACKUP_START_TIME=$(date +%s)

    if [ $# -eq 0 ]; then
        usage
        exit 1
    fi
    if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
        usage
        exit 0
    fi

    step "Checking options..."
    ORIG_ARGS=("$@")
    parse_args "$@"

    if [ -n "$SETTINGS_CONFIG" ] && [ "$CLI_PATHS_USED" = true ]; then
        error_exit "Cannot use --settings together with --include, --exclude or --exclude-from"
    fi

    if [ -n "$SETTINGS_CONFIG" ]; then
        step "Reading paths config..."
        parse_settings_config "$SETTINGS_CONFIG"
        merge_settings_config
    fi

    validate_args

    step "Checking environment..."
    check_sudo
    check_dependencies

    step "Checking destination..."
    validate_destination
    acquire_lock

    step "Checking free space..."
    check_free_space_floor

    TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/backup.XXXXXX")
    trap on_signal INT TERM
    trap 'if [ -n "$ROOT" ] && [ -d "$ROOT" ] && [ ! -e "$ROOT/.complete" ]; then
        : > "$ROOT/.incomplete"
        if [ -n "${LOG_FILE:-}" ] && [ -f "$LOG_FILE" ]; then
            if [ -n "${INFO_DIR:-}" ] && [ -d "$INFO_DIR" ]; then
                [ -f "$INFO_DIR/backup.log" ] || cp -- "$LOG_FILE" "$INFO_DIR/backup.log" 2>/dev/null || true
            else
                cp -- "$LOG_FILE" "$ROOT/backup.log" 2>/dev/null || true
            fi
        fi
    fi
    if [ -n "$LOG_FILE" ]; then
        log_message "########## Backup script ended ##########"; rm -f -- "$LOG_FILE"; fi
        rm -rf -- "$TMP_DIR"' EXIT

    LOG_FILE="$STATE_DIR/backup-$$.log"
    [ -L "$LOG_FILE" ] && error_exit "Temporary log is a symlink: $LOG_FILE"
    : > "$LOG_FILE"
    log_message "########## Backup script started (v$VERSION) ##########"
    if [ "$MODE" = "single" ] && [ "$PATH_STYLE" = "relative" ]; then
        echo "Note: --path-style is ignored in single mode"
    fi

    if [ ${#INCLUDE_PATHS[@]} -eq 0 ]; then
        error_exit "At least one include path is required (--include or --settings)"
    fi

    step "Checking include paths..."
    local include abs
    declare -A SEEN=()
    local -a UNIQUE=()
    for include in "${INCLUDE_PATHS[@]}"; do
        if [ -L "$include" ]; then
            abs="$(readlink -f -- "$(dirname "$include")")/$(basename "$include")"
        else
            abs=$(readlink -f -- "$include" 2>/dev/null || echo "$include")
        fi
        if [ ! -e "$abs" ] && [ ! -L "$abs" ]; then
            error_exit "Include path does not exist: $include"
        fi
        if [ ! -r "$abs" ]; then
            error_exit "Include path is not readable: $include"
        fi
        if [ -n "${SEEN[$abs]:-}" ]; then
            warn "Duplicate include path ignored: $include"
            continue
        fi
        SEEN[$abs]=1
        UNIQUE+=("$abs")
    done
    # Drop includes already covered by another include, except the destination
    # itself (which is excluded from ancestor scans and must remain explicit).
    local -a REDUCED=()
    local other skip
    for include in "${UNIQUE[@]}"; do
        skip=false
        if [ "$include" != "$DESTINATION" ]; then
            for other in "${UNIQUE[@]}"; do
                [ "$other" = "$include" ] && continue
                if [[ "$include" == "$other"/* ]]; then
                    warn "Nested include ignored: $include (covered by $other)"
                    skip=true
                    break
                fi
            done
        fi
        [ "$skip" = false ] && REDUCED+=("$include")
    done
    INCLUDE_PATHS=("${REDUCED[@]}")

    step "Preparing exclusions..."
    for include in "${EXCLUDE_PATHS[@]}"; do
        abs=$(readlink -f -- "$include" 2>/dev/null || echo "$include")
        if [ ! -e "$abs" ]; then
            warn "Exclude path does not exist: $include"
            continue
        fi
        EXCLUDE_ROOTS+=("$abs")
    done
    # Never back up the destination when it sits inside an include. The
    # exclusion is applied per include below so an include that is itself
    # the destination still gets scanned.
    local dest_included=false
    for include in "${INCLUDE_PATHS[@]}"; do
        [ "$include" = "$DESTINATION" ] && dest_included=true
    done
    [ "$dest_included" = true ] && log_message "Destination is an include; old backups are skipped by name"

    if [ "$NEWER_FLAG_USED" = true ]; then
        if [ -n "$NEWER_DATE" ]; then
            NEWER_DATE=$(parse_date_value "$NEWER_DATE" newer)
        else
            NEWER_DATE=$(parse_date_value "" newer)
            if [ -z "$NEWER_DATE" ]; then
                log_message "No previous backup found, --newer ignored"
                NEWER_FLAG_USED=false
            fi
        fi
    fi
    if [ "$OLDER_FLAG_USED" = true ]; then
        OLDER_DATE=$(parse_date_value "$OLDER_DATE" older)
    fi

    step "Scanning files..."
    ENTRIES_FILE="$TMP_DIR/entries"
    MANIFEST_FILE="$TMP_DIR/manifest.jsonl"
    FILE_LIST_FILE="$TMP_DIR/file-list.txt"
    SYMLINKS_FILE="$TMP_DIR/symlinks"
    SYMLINK_LIST="$TMP_DIR/symlinks.txt"
    CHECKSUM_FILE="$TMP_DIR/data.sha256"
    : > "$ENTRIES_FILE"; : > "$MANIFEST_FILE"; : > "$FILE_LIST_FILE"; : > "$SYMLINKS_FILE"

    INCLUDE_ROOTS=()
    scan_includes
    grep '^L	' "$ENTRIES_FILE" > "$SYMLINKS_FILE" 2>/dev/null || true

    if [ "$TOTAL_FILES" -eq 0 ]; then
        error_exit "No files to back up (check include paths and filters)"
    fi
    printf 'Scanned %d files (%s)\n' "$TOTAL_FILES" "$(human_size "$TOTAL_BYTES")"

    build_tree_index
    build_plan

    if [ "$JOBS_TOTAL" -eq 0 ]; then
        error_exit "Nothing to archive"
    fi

    print_plan
    check_free_space_estimate
    generate_root_name
    printf 'Output root: %s\n' "$ROOT"

    if [ "$DRY_RUN" = true ]; then
        echo "DRY RUN: no files written"
        delete_old_backups
        return 0
    fi

    if [ "$PASSWORD" = true ]; then
        step "Reading password..."
        prompt_password
    fi
    prepare_encryption_args

    umask 022

    step "All checks passed. Starting backup at $ROOT"
    create_root
    log_message "Output root: $ROOT"
    log_message "Mode: $MODE${DEPTH:+ depth=$DEPTH} style=$PATH_STYLE archive=$ARCHIVE"
    log_message "Flags: $(masked_command_line "${ORIG_ARGS[@]}")"
    log_message "Versions: $(tool_versions)"

    write_symlinks_list

    run_archives
    step "Verifying backup..."
    run_verification
    write_checksums

    local backup_size duration end
    backup_size=$(total_data_bytes)
    log_message "Backup size: $(human_size "$backup_size") in $JOBS_TOTAL archive(s); source size: $(human_size "$TOTAL_BYTES")"
    printf 'Backup size: %s in %d archive(s); source size: %s\n' \
        "$(human_size "$backup_size")" "$JOBS_TOTAL" "$(human_size "$TOTAL_BYTES")"

    end=$(date +%s)
    duration=$((end - BACKUP_START_TIME))
    log_message "Duration: ${duration} seconds"
    printf 'Backed up %d files, %s, %d archive(s), %d seconds\n' \
        "$TOTAL_FILES" "$(human_size "$TOTAL_BYTES")" "$JOBS_TOTAL" "$duration"

    step "Writing backup info..."
    write_info

    delete_old_backups

    mv -- "$ROOT/.incomplete" "$ROOT/.complete"
    step "Done: $ROOT"
}

masked_command_line() {
    local arg out=""
    for arg in "$@"; do
        out+=" $arg"
    done
    printf '%s' "${out# }"
}

tool_versions() {
    printf 'backup=%s' "$VERSION"
    command -v 7z >/dev/null 2>&1 && printf ' 7z=yes'
    command -v 7zz >/dev/null 2>&1 && printf ' 7zz=yes'
    command -v 7za >/dev/null 2>&1 && printf ' 7za=yes'
    command -v pigz >/dev/null 2>&1 && printf ' pigz=yes'
    printf ' archive=%s' "$ARCHIVE"
}

main "$@"
