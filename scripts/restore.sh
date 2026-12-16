#!/bin/bash

# Database and Media Restore Script
# Replaces the database, the media files and the problems' tests in the Docker
# containers with a backup: nothing of the current data remains. The backup
# files are checked before anything is deleted.
# Usage: ./scripts/restore.sh [FOLDER_PATH]
# Example: ./scripts/restore.sh ~/Downloads
#
# It restores into the dev containers. For production, name its containers:
#   DB_CONTAINER_NAME=prod-database API_CONTAINER_NAME=prod-api ./scripts/restore.sh FOLDER

set -euo pipefail  # Exit on error, undefined variables, and pipe failures

# Configuration
DB_CONTAINER_NAME="${DB_CONTAINER_NAME:-dev-database}"
API_CONTAINER_NAME="${API_CONTAINER_NAME:-dev-api}"
DB_NAME="judge"
DB_USER="judge"
SQL_FILE="judge.sql"
MEDIA_FILE="media.tar.gz"
PROBLEMS_FILE="problems.tar.gz"
# Where the api container keeps them (MEDIA_ROOT and PROBLEMS_FOLDER)
MEDIA_FOLDER="/var/www/judge/media"
PROBLEMS_FOLDER="/problems"

# Get folder path from command line argument or use current directory
RESTORE_FOLDER="${1:-.}"

# Expand tilde to home directory if present
RESTORE_FOLDER="${RESTORE_FOLDER/#\~/$HOME}"

# Convert to absolute path
RESTORE_FOLDER=$(realpath "$RESTORE_FOLDER")

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Logging functions (write to stderr so they don't pollute command substitution)
log_info() {
    echo -e "${GREEN}[INFO]${NC} $1" >&2
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1" >&2
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

# Function to locate a backup file in the restore folder. Accepts both the
# plain name (judge.sql) and the day-rotated name backup.sh produces
# (judge.<weekday>.sql). Prints the full path of the file found.
find_backup_file() {
    local filename="$1"
    local stem="${filename%%.*}"
    local ext="${filename#*.}"
    local matches=()

    if [[ -f "$RESTORE_FOLDER/$filename" ]]; then
        matches=("$RESTORE_FOLDER/$filename")
    else
        shopt -s nullglob
        matches=("$RESTORE_FOLDER/$stem".[1-7]."$ext")
        shopt -u nullglob
    fi

    if [[ ${#matches[@]} -eq 0 ]]; then
        log_error "Required file '$filename' (or '$stem.<N>.$ext') not found in '$RESTORE_FOLDER'!"
        exit 1
    fi

    if [[ ${#matches[@]} -gt 1 ]]; then
        log_error "Multiple backups match '$stem.<N>.$ext' in '$RESTORE_FOLDER'; keep only one:"
        printf '  %s\n' "${matches[@]}" >&2
        exit 1
    fi

    log_info "Found file: ${matches[0]}"
    echo "${matches[0]}"
}

# Function to get container ID
get_container_id() {
    local container_name="$1"
    local container_id
    
    container_id=$(docker ps -q --filter "name=$container_name" 2>/dev/null)

    if [[ -z "$container_id" ]]; then
        log_error "Container '$container_name' not found or not running!"
        exit 1
    fi

    if [[ $(echo "$container_id" | wc -l) -gt 1 ]]; then
        log_error "Multiple containers match '$container_name'; refusing to guess."
        exit 1
    fi
    
    echo "$container_id"
}

# Function to execute PostgreSQL command
execute_psql() {
    local container_id="$1"
    local command="$2"
    local database="${3:-postgres}"

    docker exec "$container_id" psql -v ON_ERROR_STOP=1 -h localhost -U $DB_USER -d "$database" -c "$command"
}

# Runs before anything is deleted, so a cut or damaged backup stops the
# restore while the current data is still intact. pg_dump ends every complete
# dump with a "dump complete" comment.
check_backup_files() {
    local archive

    log_info "Checking the backup files..."
    if ! tail -c 1000 "$SQL_PATH" | grep -q "PostgreSQL database dump complete"; then
        log_error "$(basename "$SQL_PATH") is incomplete: it lacks pg_dump's closing line."
        exit 1
    fi
    for archive in "$MEDIA_PATH" "$PROBLEMS_PATH"; do
        if ! gzip -t "$archive"; then
            log_error "$(basename "$archive") is damaged."
            exit 1
        fi
    done
}

# Replaces the database with the dump. The dump loads in one transaction that
# stops at the first error, so the result is either the whole backup or an
# empty database, and no client sees half-loaded tables meanwhile.
restore_database() {
    local container_id="$1"

    # FORCE disconnects the clients (the api, a grader) first
    log_info "Replacing database '$DB_NAME'..."
    execute_psql "$container_id" "DROP DATABASE IF EXISTS $DB_NAME WITH (FORCE);"
    execute_psql "$container_id" "CREATE DATABASE $DB_NAME OWNER $DB_USER;"

    log_info "Loading $(basename "$SQL_PATH") (this takes a while)..."
    docker exec -i "$container_id" psql -q -v ON_ERROR_STOP=1 --single-transaction \
        -U $DB_USER -d $DB_NAME -f - <"$SQL_PATH" >/dev/null

    log_info "Database restored."
}

# Replaces everything in a folder of the api container with an archive's
# contents. The folder is emptied, not removed: /problems is a volume's mount
# point. Without the emptying, files deleted since the backup would remain,
# and the grader runs every file in a problem's inputs and outputs folders.
replace_folder() {
    local container_id="$1"
    local folder="$2"
    local archive="$3"

    log_info "Replacing $folder with $(basename "$archive")..."
    docker exec "$container_id" sh -c "mkdir -p '$folder' && find '$folder' -mindepth 1 -maxdepth 1 -exec rm -rf {} +"
    docker exec -i "$container_id" tar -xzf - -C "$folder" <"$archive"
}

# Main execution
main() {
    log_info "Starting restoration process..."
    log_info "Using restore folder: $RESTORE_FOLDER"

    # Check if restore folder exists
    if [[ ! -d "$RESTORE_FOLDER" ]]; then
        log_error "Restore folder '$RESTORE_FOLDER' does not exist!"
        exit 1
    fi

    # Find and check every file before changing anything
    SQL_PATH=$(find_backup_file "$SQL_FILE")
    MEDIA_PATH=$(find_backup_file "$MEDIA_FILE")
    PROBLEMS_PATH=$(find_backup_file "$PROBLEMS_FILE")
    check_backup_files

    # Get container IDs
    DB_CONTAINER_ID=$(get_container_id "$DB_CONTAINER_NAME")
    API_CONTAINER_ID=$(get_container_id "$API_CONTAINER_NAME")

    log_info "Found database container: $DB_CONTAINER_ID"
    log_info "Found API container: $API_CONTAINER_ID"

    restore_database "$DB_CONTAINER_ID"
    replace_folder "$API_CONTAINER_ID" "$MEDIA_FOLDER" "$MEDIA_PATH"
    replace_folder "$API_CONTAINER_ID" "$PROBLEMS_FOLDER" "$PROBLEMS_PATH"

    # Each gunicorn worker caches query results and whole pages in its own
    # memory (LocMemCache), some for a day, so a running api would keep
    # serving the old data
    log_info "Restarting the api, so it forgets what it cached from the old data..."
    docker restart "$API_CONTAINER_ID" >/dev/null

    log_info "All restoration tasks completed successfully!"
}

# Show usage if help is requested
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    echo "Usage: $0 [FOLDER_PATH]"
    echo ""
    echo "Restore database and media files from the specified folder."
    echo ""
    echo "Arguments:"
    echo "  FOLDER_PATH    Path to folder containing restore files (default: current directory)"
    echo ""
    echo "Environment (the containers to restore into):"
    echo "  DB_CONTAINER_NAME    default: dev-database (production: prod-database)"
    echo "  API_CONTAINER_NAME   default: dev-api (production: prod-api)"
    echo ""
    echo "Required files in folder (plain or day-rotated, e.g. judge.2.sql):"
    echo "  - $SQL_FILE"
    echo "  - $MEDIA_FILE" 
    echo "  - $PROBLEMS_FILE"
    echo ""
    echo "Examples:"
    echo "  $0                    # Use current directory"
    echo "  $0 ~/Downloads        # Use Downloads folder"
    echo "  $0 /path/to/backups   # Use specific path"
    exit 0
fi

# Run main function
main "$@"