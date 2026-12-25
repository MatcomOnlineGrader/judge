#!/usr/bin/env bash
#
# Nightly backup, run on the server from cron (see backup/README.md): dumps the
# database, then runs the resticprofile backup in profiles.yaml, which takes one
# snapshot of the dump, the media and the problems' tests, drops the snapshots
# the retention policy no longer keeps and pings Healthchecks.io.

set -euo pipefail
cd "$(dirname "$0")"

echo "🚀 Starting backup"

# The dump is made on the host, so the backup container never sees the database.
# It is deleted when the backup ends. If it fails, resticprofile still runs: its
# run-before hook (check-dump.sh) then finds no dump and fails the backup before
# any snapshot is taken, which pings the failure to Healthchecks.io.
dump=$(mktemp -d)
trap 'rm -rf "$dump"' EXIT

dump_database() {
    local database
    database=$(docker ps -q --filter name=prod-database)
    [[ -n $database ]] || { echo "❌ The database container isn't running" >&2; return 1; }
    echo "💾 Dumping the database"
    docker exec "$database" pg_dump -U judge -d judge --no-owner >"$dump/judge.sql.partial" &&
        mv "$dump/judge.sql.partial" "$dump/judge.sql"
}
dump_database || echo "❌ The database dump failed" >&2

JUDGE_DATABASE_DUMP=$dump ./run.sh resticprofile backup
