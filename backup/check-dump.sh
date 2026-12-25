#!/bin/sh
#
# The backup's run-before hook: fails, so no snapshot is taken, unless the
# database dump backup.sh made is there and complete. A dump that failed halfway
# has no "dump complete" trailer.

set -eu

dump=${1:?usage: check-dump.sh FILE}

if [ ! -s "$dump" ]; then
    echo "❌ No database dump at $dump: run backup/backup.sh, not resticprofile backup" >&2
    exit 1
fi
case $(tail -c 200 "$dump") in
*'PostgreSQL database dump complete'*) ;;
*)
    echo "❌ $dump has no 'dump complete' trailer" >&2
    exit 1
    ;;
esac
echo "💾 Database dump is complete ($(du -h "$dump" | cut -f1))"
