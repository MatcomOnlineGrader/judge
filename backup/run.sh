#!/usr/bin/env bash
#
# Runs resticprofile, restic or rclone inside the backup image (backup/Dockerfile):
#
#   backup/run.sh resticprofile check
#   backup/run.sh restic snapshots
#   backup/run.sh rclone lsf dropbox:
#
# The container sees only:
#   /secrets   the secrets folder (restic-password, rclone.conf, *.env)
#   /database  JUDGE_DATABASE_DUMP, read-only, when it is set (backup.sh)
#   /media     the media folder of the production varwww volume, read-only,
#              when that volume exists on this machine
#   /problems  the production problems volume, read-only, when it exists
#   /restore   JUDGE_RESTORE, mounted when it is set (download.sh)
#   /cache     a docker volume with restic's cache
#
# It is not on the app's docker network and gets no database credentials.
#
# Environment:
#   JUDGE_BACKUP_SECRETS  secrets folder (default ~/.server/judge/backup)
#   JUDGE_DATABASE_DUMP   folder with the judge.sql to back up
#   JUDGE_RESTORE         folder to restore into

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
secrets=${JUDGE_BACKUP_SECRETS:-$HOME/.server/judge/backup}
# The volumes of the production compose project (scripts/setup-server.sh).
varwww=prod_varwww
problems=prod_problems

if [[ ! -d $secrets ]]; then
    echo "❌ No secrets folder at $secrets (see backup/README.md)." >&2
    exit 1
fi

docker build -q -t judge-backup "$here" >/dev/null
# A change to the Dockerfile or profiles.yaml leaves the previous image untagged;
# delete it so rebuilds never pile up.
docker image prune -f --filter dangling=true --filter label=judge-backup=true >/dev/null

args=(
    --rm -i
    # restic groups snapshots by host name, so every machine must use the same one.
    --hostname judge
    -v "$secrets:/secrets"
    -v judge-backup-cache:/cache
)
[[ -t 0 && -t 1 ]] && args+=(-t)
# healthchecks.env (server only) holds the Healthchecks.io ping URLs.
for env in "$secrets"/*.env; do
    [[ -f $env ]] && args+=(--env-file "$env")
done
[[ -n ${JUDGE_DATABASE_DUMP:-} ]] && args+=(-v "$JUDGE_DATABASE_DUMP:/database:ro")
if docker volume inspect "$varwww" >/dev/null 2>&1; then
    args+=(--mount "type=volume,src=$varwww,dst=/media,volume-subpath=media,readonly")
fi
if docker volume inspect "$problems" >/dev/null 2>&1; then
    args+=(--mount "type=volume,src=$problems,dst=/problems,readonly")
fi
if [[ -n ${JUDGE_RESTORE:-} ]]; then
    mkdir -p "$JUDGE_RESTORE"
    args+=(-v "$JUDGE_RESTORE:/restore")
fi

exec docker run "${args[@]}" judge-backup "$@"
