# helpers
A collection of helper scripts for Linux systems.
More detailed descriptions of individual tools are included within the tools themselves. Just use the `-h` or `--help` flag for any tool, or inspect the script directly.

## Available Tools

Below is a list of helper tools included in this repository along with a brief description of each:

- **backup.sh** - Backup management script to archive files based on retention policies
- **call.sh** - Calls your phone with a custom spoken message; Twilio is used here
- **dirsize.sh** - Displays disk usage of directories in a human-friendly format
- **getvid.sh** - Downloads video content from a given URL; yt-dlp is used here
- **helpers.sh** - This is just to list all available helper tools like you see them here in this list
- **log.sh** - Centralized logging functions for consistent log formatting
- **mailme.sh** - Emails you a message from shell scripts; works with any SMTP provider (Gmail by default)
- **notify.sh** - Sends notifications on your phone from shell scripts; ntfy is used here
- **off.sh** - Interactive menu with customizable power-off options
- **pack.sh** - Creates compressed archives of specified files or directories
- **search.sh** - Searches files and text patterns across directories
- **sysinfo.sh** - Outputs system information
- **unpack.sh** - Extracts compressed archives into target locations

## Backup settings file

`backup.sh` accepts a YAML settings file via `--settings <file>` (alias `--paths`). It can hold include/exclude paths and scalar backup options (including `password: true`, `dry_run: true` and `quiet: true`). Precedence is: built-in defaults, then the settings file, then command-line flags; a CLI flag replaces the corresponding value and its mutually exclusive counterpart from the file. Keys accept underscores or dashed CLI spellings, and `newer:` may be empty to use the latest complete backup. Paths must come from one source only: either the settings file or CLI `--include`/`--exclude`/`--exclude-from`, never both. See `utils/config/backup/settings.yaml.example`.

## Deployment

1. **Execute**

```bash
# As a user (without sudo), clone the repo to a temporary user location
git clone https://github.com/samo-sato/helpers.git ~/helpers

# As a user with sudo privileges, move the repo to /opt/ and run the install script
sudo mv ~/helpers /opt/helpers
sudo /opt/helpers/utils/install.sh

# This will:
# - Create symlinks to helper scripts in /usr/local/bin/ so they can be run by name
# - Add a hook to allow updating the local repo during regular OS upgrades
# - Create /var/log/helpers/ directory and make it writable for anyone
```

2. **Configure environment variables:**
- Make `NTFY_TOPIC` value unique enough to not get spammed
- `MAILME_*` values are your SMTP login and the recipient. Defaults target Gmail (`smtp.gmail.com:587`); for another provider copy `utils/config/mailme/settings.ini.example` to `settings.ini` and set `SMTP_HOST` and `SMTP_PORT` (STARTTLS, usually 587)
- `MAILME_PASSWORD` is usually an app-specific password rather than your real one (Gmail: Google Account → Security → 2-Step Verification → App passwords)
- Twilio values can be found in your Twilio console
```bash
sudo nano /etc/environment
# Add:
NTFY_TOPIC="your-unique-topic-name"
MAILME_USER="yourname@gmail.com" # SMTP login, also used as sender address
MAILME_PASSWORD="your-app-password"
MAILME_TO="recipient@example.com" # Where mailme.sh sends messages
TWILIO_ACCOUNT_SID="your-twilio-account-sid"
TWILIO_AUTH_TOKEN="your-twilio-auth-token"
TWILIO_FROM="your-twilio-phone-number" # e.g. +15551234567
TWILIO_TO="your-phone-number" # e.g. +15557654321
# Save and exit
```
- Then, as Linux user, log out and log back in to load new environment variables to your shell

3. **Test the helper scripts**
- Run any helper tool with `-h` or `--help` to see usage and examples.
