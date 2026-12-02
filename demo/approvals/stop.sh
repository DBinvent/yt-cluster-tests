#!/usr/bin/env bash
# demo/approvals/stop.sh: stops what prepare.sh started in $DEMO_DIR - rppd and the PostgreSQL
D="${DEMO_DIR:?}"; PGBIN="${PGBIN:-$(ls -d /usr/lib/postgresql/*/bin | sort -V | tail -1)}"
[ -s "$D/rppd.pid" ] && kill "$(cat "$D/rppd.pid")" 2>/dev/null; sleep 1
"$PGBIN/pg_ctl" -D "$D/pg" -m fast -w stop >/dev/null 2>&1
echo "stopped: $D"
