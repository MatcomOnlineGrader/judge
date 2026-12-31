#!/usr/bin/env bash
#
# Runs a job and reports it to Healthchecks.io: pings /start before it, and
# after it the check's URL when it succeeded or /fail when it didn't. The pings
# are sent from outside the job, so a failure is reported wherever it happens.
# When not even this script can run or reach the network (the server is down),
# Healthchecks.io alerts because no ping arrives.
#
#   backup/monitor.sh BACKUP backup/backup.sh
#   backup/monitor.sh CHECK backup/run.sh resticprofile check
#
# The first argument picks the ping URL, HEALTHCHECKS_<NAME>_URL in the secrets
# folder's healthchecks.env. Without that URL the job runs but pings nothing.
# Exits with the job's status.

# No "set -e": a failed job must still be reported, and a failed ping must not
# stop the job.
set -uo pipefail

if (($# < 2)); then
    echo "Usage: $0 NAME COMMAND [ARGUMENT...]" >&2
    exit 2
fi
name=$1
shift

secrets=${JUDGE_BACKUP_SECRETS:-$HOME/.server/judge/backup}
url=$(sed -n "s/^HEALTHCHECKS_${name}_URL=//p" "$secrets/healthchecks.env" 2>/dev/null)
[[ -n $url ]] || echo "⚠️ No HEALTHCHECKS_${name}_URL in $secrets/healthchecks.env: pinging nothing" >&2

ping_healthchecks() {
    [[ -n $url ]] || return 0
    curl -fsS --max-time 10 --retry 5 -o /dev/null "$url$1" ||
        echo "⚠️ The ping to Healthchecks.io failed" >&2
}

ping_healthchecks /start
"$@"
status=$?
if ((status == 0)); then
    ping_healthchecks ""
else
    echo "❌ The job failed with status $status" >&2
    ping_healthchecks /fail
fi
exit "$status"
