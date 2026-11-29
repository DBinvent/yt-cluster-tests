#!/usr/bin/env bash
# [colenc] Transparent column encryption, the cluster's side (yt-cluster secrets.md, P7): the YT
# extension's audit table, and the leader's approval of the column encryption's jobs.
#
#   C1  yt_audit is on every node, and its owner writes a row
#   C2  yt_audit is append only: a role granted UPDATE, DELETE and TRUNCATE on it is refused each
#   C3  a colenc job without the params ytproxy writes is refused (YT-E1941)
#   C4  a colenc job whose requester's level is below the kind's is refused (YT-E1942)
#   C5  a colenc job ytproxy did not sign - its signer no approved store member - is refused
#
# ytproxy's own side - the sealing, the opening, the batches - is its unit tests' (feature colenc,
# a PostgreSQL behind it): a cluster job is approved here only for a signed row.
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== column encryption: the audit table and the jobs' approval =="
JT=public.yt_job
PROBE=yt_audit_probe
qt() {
	printf '%s\n' "$2" | rh "docker exec -i -u postgres \
-e PGOPTIONS='-c lock_timeout=20s -c statement_timeout=30s' $1 \
psql -X -tAq -d $YX_DB 2>/dev/null" 2>/dev/null || true
}
leader_now() {
	local n v
	for n in "${NODES[@]}"; do
		v="$(info "$n" O cluster)"
		case "$v" in *", Leader"|*", Leader, discrepancy"*) printf '%s' "$n"; return 0 ;; esac
	done
}
job_new() { # job_new <node> <kind> <table> <params> [id]
	local out i
	for i in 1 2 3; do
		out="$(qt "$1" "begin; insert into $JT (id, kind, tabl, params) values (${5:-default}, '$2', '$3', '$4') returning id; \
			select yt_complete(true); commit;" | head -1)"
		[[ "$out" =~ ^[0-9]+$ ]] && { printf '%s' "$out"; return 0; }
		sleep 5
	done
	printf '%s' "$out"
}
job_wait() { # job_wait <secs> <node> <id> <state>
	local i v=""
	for i in $(seq 1 $(( $1 / 5 ))); do
		v="$(qt "$2" "select state || ' ' || coalesce(reason, '') from $JT where id = $3")"
		case "$v" in "$4"*) break ;; failed*|refused*|cancelled*|approved*|running*) break ;; esac
		sleep 5
	done
	printf '%s' "$v"
}
cleanup() {
	set +e
	local n
	for n in "${NODES[@]}"; do
		q "$n" "drop role if exists $PROBE;" >/dev/null 2>&1
		q "$n" "drop trigger if exists zytsync_public_yt_job_trigger on $JT;
		        drop trigger if exists zytsynct_public_yt_job on $JT;
		        delete from $JT where kind like 'colenc_%';" >/dev/null 2>&1
		cfg_delete "$n" "$JT" A >/dev/null 2>&1 || true
	done
}
trap cleanup EXIT
cleanup

# ── C1, C2: the audit table ─────────────────────────────────────────────────
have=0
for n in "${NODES[@]}"; do
	[ "$(qt "$n" "select to_regclass('public.yt_audit') is not null")" = t ] && have=$((have + 1))
done
check "C1 yt_audit is on every node" "${#NODES[@]}" "$have"
N="${NODES[0]}"
check "C1 its owner writes a row" "1" \
	"$(qt "$N" "insert into public.yt_audit (who, action, subject) values ('probe', 'decrypt', '$YX_DB.public.t.c') returning 1")"
q "$N" "drop role if exists $PROBE; create role $PROBE;
        grant select, insert, update, delete, truncate on public.yt_audit to $PROBE;" >/dev/null
for stmt in "update public.yt_audit set who = 'x'" "delete from public.yt_audit" "truncate public.yt_audit"; do
	out="$(printf '%s\n' "set role $PROBE;" "$stmt;" | rh "docker exec -i -u postgres $N psql -X -tA -d $YX_DB 2>&1" 2>&1 || true)"
	case "$out" in *"yt_audit is append only"*) ok "C2 refused to a role that is not the owner: $stmt" ;;
		*) bad "C2 not refused: $stmt: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)" ;; esac
done
check "C2 the owner's row is there still" "1" "$(qt "$N" "select count(*) from public.yt_audit where who = 'probe'")"
q "$N" "delete from public.yt_audit where who = 'probe';" >/dev/null 2>&1 || true

# ── C3-C5: the leader's approval of a colenc job ────────────────────────────
register_table "$JT" ""
restart_all
await_cluster
L="$(leader_now)"
[ -n "$L" ] || { bad "no leader"; summary; }
echo "  leader $L"
T="$YX_DB.public.colenc_t"
ID="$(job_new "$L" colenc_apply "$T" "column=note")"
r="$(job_wait 120 "$L" "$ID" refused)"
case "$r" in refused*YT-E1941*) ok "C3 refused without ytproxy's params - ${r#refused }" ;; *) bad "C3 not refused as YT-E1941: [$r]" ;; esac
PROXY=44444444-5555-6666-7777-888888888888
# every param ytproxy writes, its own id and a fresh time among them: only the level, then the
# signature, is what refuses
NOW="$(date +%s)"
JID=$(( NOW * 1000000 + 11 ))
ID="$(job_new "$L" colenc_apply "$T" "id=$JID;column=note;by=ann;level=3;proxy=$PROXY;at=$NOW;sig=3044" "$JID")"
r="$(job_wait 120 "$L" "$ID" refused)"
case "$r" in refused*YT-E1942*) ok "C4 refused at a level below the kind's - ${r#refused }" ;; *) bad "C4 not refused as YT-E1942: [$r]" ;; esac
JID=$(( NOW * 1000000 + 12 ))
ID="$(job_new "$L" colenc_rotate "$T" "id=$JID;column=note;by=ann;level=6;proxy=$PROXY;at=$NOW;sig=3044" "$JID")"
r="$(job_wait 120 "$L" "$ID" refused)"
case "$r" in refused*) ok "C5 refused a row ytproxy did not sign - ${r#refused }" ;; *) bad "C5 a forged row not refused: [$r]" ;; esac
summary
