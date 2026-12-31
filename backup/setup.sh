#!/usr/bin/env bash
#
# Sets up the backups on the server:
#
#   1. checks that ~/.server/judge/backup/rclone.conf reaches Dropbox;
#   2. creates the repository (judge-backup in the Dropbox app's folder) with a
#      new random restic-password when there is none, or checks that
#      restic-password opens the existing one;
#   3. checks for healthchecks.env, which holds the Healthchecks.io ping URLs;
#      without it the jobs run but ping nothing;
#   4. with --cron, adds the nightly backup and the weekly check to root's
#      crontab.
#
# Running it again skips what already exists. It never starts a backup: run
# backup/monitor.sh BACKUP backup/backup.sh for that. scripts/setup-server.sh
# --backups runs it.

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
secrets=${JUDGE_BACKUP_SECRETS:-$HOME/.server/judge/backup}
logs=/var/log/judge-backup

install -d -m 700 "$secrets"

if [[ ! -f $secrets/rclone.conf ]]; then
    echo "❌ Copy rclone.conf to $secrets/rclone.conf (chmod 600), see backup/README.md." >&2
    exit 1
fi

echo "🔍 Building the image and checking the Dropbox access"
"$here/run.sh" rclone lsf dropbox: --max-depth 1 >/dev/null

if [[ -z $("$here/run.sh" rclone lsf dropbox:judge-backup/config 2>/dev/null) ]]; then
    if [[ ! -f $secrets/restic-password ]]; then
        echo "🔑 Creating the repository password"
        (umask 077 && openssl rand -base64 33 | tr -d '\n' >"$secrets/restic-password")
        echo "   Save it in the password manager: cat $secrets/restic-password"
    fi
    echo "📦 Creating the repository"
    "$here/run.sh" restic init >/dev/null
else
    if [[ ! -f $secrets/restic-password ]]; then
        echo "❌ Copy restic-password to $secrets/restic-password (chmod 600)." >&2
        exit 1
    fi
    if ! "$here/run.sh" restic cat config >/dev/null 2>&1; then
        echo "❌ $secrets/restic-password doesn't open the repository." >&2
        exit 1
    fi
    echo "📦 The repository already exists and the password opens it"
fi

if [[ -f $secrets/healthchecks.env ]]; then
    echo "🩺 Healthchecks.io pings: $(grep -c '^HEALTHCHECKS_.*_URL=' "$secrets/healthchecks.env") URLs in healthchecks.env"
else
    echo "⚠️ No $secrets/healthchecks.env: the backup and check won't ping Healthchecks.io."
fi

if [[ ${1:-} == --cron ]]; then
    install -d -m 700 "$logs"
    # cron runs on the server's clock, so the backup runs at the server's hour
    # for midnight US Eastern time (computed today: an hour later for the few
    # weeks a year when only one of the two observes daylight saving time). The
    # check runs two hours after it, on Sundays.
    hour=$(date -d 'TZ="America/New_York" 00:00' +%-H)
    check_hour=$(((hour + 2) % 24))
    echo "⏰ Backup every night at $hour:00, check on Sundays at $check_hour:00 (server time)"
    backup="0 $hour * * * $here/monitor.sh BACKUP $here/backup.sh > $logs/backup.log 2>&1"
    check="0 $check_hour * * 0 $here/monitor.sh CHECK $here/run.sh resticprofile check > $logs/check.log 2>&1"
    # Drops the backup jobs that are already there and adds these.
    { crontab -l 2>/dev/null | grep -v -E 'backup\.sh|resticprofile check' || true; echo "$backup"; echo "$check"; } | crontab -
fi

echo "🎉 Done. Start a backup with: $here/monitor.sh BACKUP $here/backup.sh"
