#!/usr/bin/env bash
# demo/approvals/prepare.sh: demo 2's services, on this machine,
# in $DEMO_DIR - a scratch directory of its own:
#   a PostgreSQL (port $DEMO_PG_PORT, its socket in $DEMO_DIR): signon's tables and rppd's, one database
#   rppd built with `--features approvals`: its embedded etcd on 127.0.0.1:$DEMO_ETCD_PORT, logins on
#     signon's accounts, the queue `pay` gated; the function pay_release (pay_release.py) on /q/pay
#   apv setup: the rules, the levels, the gate, root and the role requester
# Writes $DEMO_DIR/env for run.sh. stop.sh stops them.
#
#   DEMO_DIR=... RPPD_BIN=.../rppd RPPD_SQL=<rppd's rppd-pg-c/pg_setup.sql> \
#     DEMO_PYTHONPATH=<site-packages with psycopg2 and rppd's etcd3 client> bash prepare.sh
set -u
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
D="${DEMO_DIR:?a scratch directory}"
PGBIN="${PGBIN:-$(ls -d /usr/lib/postgresql/*/bin | sort -V | tail -1)}"
PORT="${DEMO_PG_PORT:-55432}"; EP="${DEMO_ETCD_PORT:-8891}"; IDP="${DEMO_IDP:-127.0.0.1:8892}"
APV="${APV_BIN:-$H/target/release/apv}"; RPPD="${RPPD_BIN:?rppd built with --features approvals}"
RPPD_SQL="${RPPD_SQL:?rppd-pg-c/pg_setup.sql of an rppd checkout}"
[ -x "$APV" ] || { echo "no apv: cargo build --release in $H"; exit 1; }
mkdir -p "$D"
DB="postgresql://postgres@localhost/demo?host=$D&port=$PORT"
psql_() { "$PGBIN/psql" -X -q -h "$D" -p "$PORT" -U postgres -d demo "$@"; }

# PostgreSQL: a fresh cluster each time
[ -d "$D/pg" ] && "$PGBIN/pg_ctl" -D "$D/pg" -m fast -w stop >/dev/null 2>&1
rm -rf "$D/pg"
"$PGBIN/initdb" -D "$D/pg" -U postgres --auth=trust -E UTF8 >/dev/null || exit 1
"$PGBIN/pg_ctl" -D "$D/pg" -o "-k $D -p $PORT -c listen_addresses=''" -l "$D/pg.log" -w start >/dev/null 2>&1 </dev/null || exit 1
"$PGBIN/createdb" -h "$D" -p "$PORT" -U postgres demo || exit 1

# rppd and its etcd: started, its tables made; the function put in; started again, to load it. Its
# database user from USER: with PGUSER set, rppd 0.2.21 takes it in place of every argument
start_rppd() {
	: > "$D/rppd.out"
	( cd "$D" && ETCDS_AUTH_DB_URL="$DB" ETCDS_PEER_TOKEN="${DEMO_PEER_TOKEN:-the demo cluster shared secret}" \
		PYTHONPATH="${DEMO_PYTHONPATH:-}" PYTHONUNBUFFERED=1 \
		setsid nohup env -u PGUSER -u PGPASSWORD USER=postgres "$RPPD" "$DB" "localhost:$EP" --name=demo > "$D/rppd.out" 2> "$D/rppd.log" & echo $! > "$D/rppd.pid" )
	# its pid from the port it listens on: setsid may fork, so $! is not always rppd's
	for _ in $(seq 1 100); do
		if (exec 3<>"/dev/tcp/127.0.0.1/$EP") 2>/dev/null; then
			ss -ltnpH "sport = :$EP" | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2 > "$D/rppd.pid"
			return 0
		fi
		sleep 0.2
	done
	echo "rppd did not open 127.0.0.1:$EP - $D/rppd.log:"; tail -5 "$D/rppd.log"; return 1
}
# stopped and gone, its port free: a new one would otherwise find the port taken
stop_rppd() {
	local p; p="$(cat "$D/rppd.pid" 2>/dev/null)"
	[ -n "$p" ] && kill "$p" 2>/dev/null
	for _ in $(seq 1 50); do
		{ [ -z "$p" ] || ! kill -0 "$p" 2>/dev/null; } && ! (exec 3<>"/dev/tcp/127.0.0.1/$EP") 2>/dev/null && return 0
		sleep 0.2
	done
	echo "rppd ($p) or another process still holds 127.0.0.1:$EP"; return 1
}
# rppd standalone makes no tables of its own (ytserv does, in a cluster): its setup script's tables,
# in public - its triggers and C functions are the extension's, left out (they fail here, unneeded:
# the queue fires the function, no table does); rppd brings the columns up to rppd.yaml at its start
sed 's/@extschema@/public/g' "$RPPD_SQL" | psql_ >/dev/null 2>&1
[ "$(psql_ -tAc "select to_regclass('public.rppd_function') is not null")" = t ] || { echo "no rppd_function from $RPPD_SQL"; exit 1; }
psql_ -v code="$(cat "$H/pay_release.py")" <<'SQL' || exit 1
insert into public.rppd_function (code, checksum, schema_table) values (:'code', 'na', '/q/pay');
SQL
stop_rppd || exit 1; start_rppd || exit 1

APV_DB="$DB" APV_ETCD="http://127.0.0.1:$EP" "$APV" setup || exit 1
cat > "$D/env" <<ENV
APV_DB='$DB'
APV_ETCD='http://127.0.0.1:$EP'
APV_IDP='http://$IDP'
APV_LISTEN='$IDP'
APV_BIN='$APV'
DEMO_DIR='$D'
ENV
echo "prepared: $D/env"
