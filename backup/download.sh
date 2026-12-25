#!/usr/bin/env bash
#
# Downloads one backup snapshot, decrypted, to this machine and checks it:
#
#   backup/download.sh [SNAPSHOT] [FOLDER]
#
# SNAPSHOT defaults to the latest one (list them with: backup/run.sh restic
# snapshots). FOLDER defaults to ~/Downloads/judge-backup and ends up with:
#
#   database/judge.sql   the database dump
#   media/...            the media files
#   problems/...         the problems' tests
#
# scripts/restore.sh FOLDER (and scripts/setup-server.sh --restore FOLDER) loads
# it. restic checks every downloaded file against the snapshot, then this script
# checks that the dump is complete. Downloading into the same folder again only
# fetches what changed, and deletes files that aren't in the snapshot, so the
# folder always matches it exactly.
#
# Run backup/setup-local.sh (development machine) or backup/setup.sh (server)
# once before.

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
snapshot=${1:-latest}
folder=${2:-$HOME/Downloads/judge-backup}

mkdir -p "$folder"
folder=$(cd "$folder" && pwd)

# --delete removes what isn't in the snapshot, so only ever point it at a folder
# that holds nothing but an earlier download.
for entry in "$folder"/* "$folder"/.[!.]*; do
    [[ -e $entry ]] || continue
    case $(basename "$entry") in
    database | media | problems) ;;
    *)
        echo "❌ $folder holds other files ($(basename "$entry")). Use an empty folder." >&2
        exit 1
        ;;
    esac
done

echo "⬇️ Downloading snapshot $snapshot into $folder"
JUDGE_RESTORE=$folder "$here/run.sh" restic restore "$snapshot" --target /restore --delete --verify

dump=$folder/database/judge.sql
if [[ ! -s $dump || $(tail -c 200 "$dump") != *'PostgreSQL database dump complete'* ]]; then
    echo "❌ $dump is missing or has no 'dump complete' trailer" >&2
    exit 1
fi

echo "🎉 Snapshot downloaded and checked:"
echo "   database  $(du -sh "$folder/database" | cut -f1)"
echo "   media     $(du -sh "$folder/media" | cut -f1), $(find "$folder/media" -type f | wc -l | xargs) files"
echo "   problems  $(du -sh "$folder/problems" | cut -f1), $(find "$folder/problems" -type f | wc -l | xargs) files"
