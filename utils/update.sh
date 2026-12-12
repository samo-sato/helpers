#!/bin/bash

# Must run as root: writes symlinks to /usr/local/bin
if [[ $EUID -ne 0 ]]; then
    echo "Error: This script must be run with sudo (as root)." >&2
    exit 1
fi

HELPERS_DIR="/opt/helpers"

# Create log about this update
"$HELPERS_DIR/log.sh" -m "Helper update run"

# Go to helpers repo
cd "$HELPERS_DIR" || exit 1

# Run git as the repo owner to avoid "dubious ownership" errors and root-owned files in .git
REPO_OWNER="$(stat -c %U "$HELPERS_DIR")"
run_git() {
    if [[ "$REPO_OWNER" == "root" ]]; then
        git "$@"
    else
        sudo -u "$REPO_OWNER" git "$@"
    fi
}

# Fetch latest changes from GitHub and reset to match remote
if ! run_git fetch origin main; then
    echo "Error: git fetch failed, repo not updated." >&2
    "$HELPERS_DIR/log.sh" -m "ERROR: Helper update failed: git fetch failed"
    exit 1
fi
run_git reset --hard origin/main

# Make sure all helper scripts are executable, even if committed without the exec bit
chmod +x "$HELPERS_DIR"/*.sh "$HELPERS_DIR"/utils/*.sh "$HELPERS_DIR"/utils/scripts/*.sh

# Path to the symlink creation script
SYMLINK_SCRIPT="$HELPERS_DIR/utils/scripts/create-symlinks.sh"

# Run the script if it exists, otherwise exit with an error
if [[ -f "$SYMLINK_SCRIPT" ]]; then
    bash "$SYMLINK_SCRIPT"
else
    echo "Error: symlink creation script not found at $SYMLINK_SCRIPT"
    exit 1
fi
