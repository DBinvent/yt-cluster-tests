#!/usr/bin/env bash
# demo/lite/prepare.sh: before the camera rolls - on the hier fixture (up, 15_store.sh run): a table
# `demo` (id, who, note) on u1..u3 under sync, its A row for the upper cluster's zone, the nodes
# restarted to take it; then the smoke leaf `sl0` - a container with a SQLite file whose app
# (../../hier/yt-sqlite-load app) captures `demo` and asks to join: the cluster holds it until the
# director approves it on camera. What the director needs goes to $DEMO_STATE.
source "$(dirname "${BASH_SOURCE[0]}")/../../hier/env.sh" >/dev/null 2>&1
source "$(dirname "${BASH_SOURCE[0]}")/../../topology/skv_lib.sh" >/dev/null 2>&1
set +euo pipefail
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; HIER="$H/../../hier"
STATE="${DEMO_STATE:-${TMPDIR:-/tmp}/ytdemo.env}"
EXT="${YT_SQLITE_EXT:-$LITE_ROOT/yt-sqlite/target/release/libyt.so}"
ALL=("${NODES[@]}")
put_file() {
	if [ "$YX_HOST" = local ]; then docker cp "$1" "$2:$3"
	else scp -q "$1" "$YX_HOST:/tmp/yx-demo.$2" && rh "docker cp /tmp/yx-demo.$2 $2:$3; rm -f /tmp/yx-demo.$2"; fi
}
in_cluster upper; UL="$L"
[ -n "$UL" ] || { echo "prepare: the upper cluster has no leader - is the fixture up (10_up.sh, 15_store.sh)?"; exit 1; }
CAV="$(q "$UL" "select yt_info('X')" | python3 -c "
import json, sys
try: rows = json.load(sys.stdin)
except Exception: sys.exit(0)
v = [int(r['name'][4:]) for r in rows if r.get('name', '').startswith('@ca/') and r['name'][4:].isdigit()]
print(max(v) if v else '')")"
ROOT="$(info "$UL" X "@ca/$CAV")"
case "$ROOT" in SHA256:*) ;; *) echo "prepare: the upper leader $UL holds no CA: [$ROOT]"; exit 1 ;; esac
CFG="$("$REPO_ROOT"/target/release/ytctl --encode-table-cfg "az=top" 2>/dev/null | tail -1)"
[ -n "$CFG" ] || { echo "prepare: ytctl --encode-table-cfg az=top gave nothing ($REPO_ROOT/target/release/ytctl)"; exit 1; }

# the table, the same on every cluster node, under sync
for n in "${CL_UPPER[@]}"; do
	q "$n" "drop table if exists public.demo; create table public.demo (id int primary key, who text not null, note text not null);" >/dev/null
done
NODES=("${CL_UPPER[@]}"); register_table public.demo "$CFG"; NODES=("${ALL[@]}")
restart_all 30 >/dev/null 2>&1; await_clusters >/dev/null 2>&1
in_cluster upper; UL="$L"

# the smoke leaf: its file, its app, its request to join
hosts=""; for n in "${CL_UPPER[@]}"; do hosts="${hosts:+$hosts,}http://$n:$YX_PORT"; done
LU="$(python3 -c 'import uuid; print(uuid.uuid4())')"
rh "docker rm -f sl0 >/dev/null 2>&1; docker run -d --name sl0 --hostname sl0 --network $YX_NET --entrypoint sleep $YX_IMAGE infinity >/dev/null"
put_file "$HIER/yt-sqlite-load" sl0 /usr/local/bin/yt-sqlite-load && rh "docker exec sl0 chmod 755 /usr/local/bin/yt-sqlite-load"
put_file "$EXT" sl0 /usr/local/lib/libyt.so
# the leaf's screen: a SQLite prompt as an app would talk to its file (sqlite-prompt)
put_file "$H/sqlite-prompt" sl0 /usr/local/bin/sqlite-prompt
APP="mkdir -p /var/lib/ytt/w; exec yt-sqlite-load app --db /var/lib/ytt/leaf.db --dir /var/lib/ytt/w --uuid $LU"
APP="$APP --upper $hosts --root $ROOT --cluster-db $YX_DB --tables demo"
APP="$APP --create 'CREATE TABLE IF NOT EXISTS demo (id int PRIMARY KEY, who text NOT NULL, note text NOT NULL)'"
APP="$APP > /var/lib/ytt/log 2>&1"
printf '%s\n' "$APP" | rh "docker exec -i sl0 sh -c 'cat > /tmp/app.sh'"
rh "docker exec -d sl0 sh /tmp/app.sh"
FP=""
for _ in $(seq 1 60); do
	FP="$(rh "docker exec sl0 cat /var/lib/ytt/w/status 2>/dev/null" | sed -n 's/^fingerprint=//p')"
	[ -n "$FP" ] && break; sleep 2
done
[ -n "$FP" ] || { echo "prepare: sl0 did not link: $(rh "docker exec sl0 tail -3 /var/lib/ytt/log" 2>&1 | tr '\n' ' ')"; exit 1; }
printf 'LU=%s\nFP=%s\nUL=%s\n' "$LU" "$FP" "$UL" > "$STATE"
echo "prepare: demo table on ${CL_UPPER[*]}, sl0 linked and waiting ($LU, $FP)"
