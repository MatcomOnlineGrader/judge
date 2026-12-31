#!/usr/bin/env bash
#
# Nightly backup, run on the server from cron through monitor.sh (see
# backup/README.md): dumps the database, then runs the resticprofile backup in
# profiles.yaml, which takes one snapshot of the dump, the media and the
# problems' tests and drops the snapshots the retention policy no longer keeps.

set -euo pipefail
cd "$(dirname "$0")"

echo "🚀 Starting backup"

# The dump is made on the host, so the backup container never sees the database.
# It is deleted when the backup ends.
dump=$(mktemp -d)
trap 'rm -rf "$dump"' EXIT

database=$(docker ps -q --filter name=prod-database)
[[ -n $database ]] || { echo "❌ The database container isn't running" >&2; exit 1; }
echo "💾 Dumping the database"
docker exec "$database" pg_dump -U judge -d judge --no-owner >"$dump/judge.sql"

JUDGE_DATABASE_DUMP=$dump ./run.sh resticprofile backup
