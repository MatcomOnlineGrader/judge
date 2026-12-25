#!/usr/bin/env bash
#
# Sets up a development machine to use backup/run.sh and backup/download.sh:
# copies restic-password and rclone.conf from the server and checks that they
# open the repository. healthchecks.env isn't copied, so nothing run here pings
# Healthchecks.io.
#
#   backup/setup-local.sh root@SERVER
#
# Running it again replaces the local copies with the server's.

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
server=${1:?usage: setup-local.sh root@SERVER (the production server ssh address)}
secrets=${JUDGE_BACKUP_SECRETS:-$HOME/.server/judge/backup}

mkdir -p "$secrets"
chmod 700 "$secrets"

echo "🔑 Copying the secrets from the server"
scp -q "$server:.server/judge/backup/rclone.conf" "$server:.server/judge/backup/restic-password" "$secrets/"
chmod 600 "$secrets/rclone.conf" "$secrets/restic-password"

echo "🔍 Checking that the password opens the repository"
"$here/run.sh" restic cat config >/dev/null

echo "🎉 Done. Try: backup/run.sh restic snapshots"
