#!/usr/bin/env bash
# [split-two] A two-node cluster split in two, and what each side does with its writes
# (yt-cluster-lite issue #6). Runs on a fixture of its own:
#
#   YX_NODES="n1 n2" YX_AZ="n1=top,n2=top" YX_TIER="top=0" YX_SPARE_NODES="" \
#     ./00_build.sh && ./10_up.sh && ./23c_split_two.sh; ./90_down.sh
#
# Two tables: `st_strict` with cluster_commit=nodes>=2 (the origin and one more node),
# `st_perm` with nodes>=1 (the origin alone, the others by fan-out). Node n2 is cut off
# from n1; each side then writes 100 keys of its own and the same 20 keys with its own
# value to st_perm, and 20 writes to st_strict. Then the heal, and later a restart of
# both ytservs.
#
#   P1  min_cluster_size 2 (a cluster of two is not one of one): while split, neither side
#       takes a cluster write - st_strict nor st_perm; after the heal both nodes hold the
#       same rows
#   P2  min_cluster_size 1 (one node may go on alone, and a lone node of two elects itself):
#       a write a side took while split reaches the other side after the heal, the split is
#       found (an alert of source `split`), and a key both sides wrote holds one value or is
#       reported - never two copies left silent
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== split-two: a two-node cluster cut in two (nodes ${NODES[*]}) =="
[ "${#NODES[@]}" -eq 2 ] || { echo "  SKIP needs a two-node fixture (YX_NODES=\"n1 n2\"), not ${#NODES[@]}"; exit 0; }
A="${NODES[0]}"; B="${NODES[1]}"

qx() { # qx <node> <sql> -> psql's output with its errors, bounded
	printf '%s\n' "$2" | rh "docker exec -i -u postgres \
-e PGOPTIONS='-c lock_timeout=20s -c statement_timeout=${3:-60s}' $1 \
psql -X -tAq -d $YX_DB 2>&1" 2>&1 || true
}
leader_node() { # the node whose own yt_info('O') ends in "Leader"
	local n
	for n in "${NODES[@]}"; do
		case "$(info "$n" O cluster)" in *Leader) printf '%s' "$n"; return;; esac
	done
}
start_ytserv() { # its ytserv started as node-entrypoint.sh starts it
	rh "docker exec -i $1 sh -c 'cat > /tmp/ytserv-again.sh'" <<'EOS'
env=/dev/null; [ -f /run/yt/ytserv.env ] && env=/run/yt/ytserv.env
exec su postgres -s /bin/bash -c "set -a; . $env; set +a; exec /usr/local/bin/yt-cluster/${YT_SERVER_BIN:-ytserv} '${DB_URL:-postgresql://postgres@localhost/${DB}?host=/var/run/postgresql}' ${CFG_TABLE:-public.yt_config}" > /proc/1/fd/1 2>&1
EOS
	rh "docker exec -d $1 sh /tmp/ytserv-again.sh"
}
restart_ytservs() { # every ytserv stopped and started again, PostgreSQL and the WAL kept
	local n
	for n in "${NODES[@]}"; do rh "docker exec $n pkill -f yt-cluster/ytserv >/dev/null 2>&1; true"; done
	sleep 2
	for n in "${NODES[@]}"; do start_ytserv "$n"; done
	sleep 30
}
# writes <node> <table> <first id> <count> <value>: one cluster transaction a key;
# prints how many committed and the first error
writes() {
	local n="$1" t="$2" from="$3" cnt="$4" v="$5" i sql="" out
	for i in $(seq "$from" $((from + cnt - 1))); do
		sql+="begin; insert into $t values ($i, '$v') on conflict (id) do update set v = excluded.v; select yt_complete(true); commit;
"
	done
	out="$(qx "$n" "$sql" 120s)"
	# committed = the rows of the range holding this batch's value (psql -q prints no COMMIT);
	# the harness runs under `set -euo pipefail`: a grep that finds nothing must not end it
	local c e
	c="$(q "$n" "select count(*) from $t where id between $from and $((from + cnt - 1)) and v = '$v'" || true)"
	e="$(printf '%s\n' "$out" | grep -m1 -E 'ERROR|FATAL' || true)"
	printf '%s committed of %s' "${c:-0}" "$cnt"
	[ -z "$e" ] || printf '; first error: %s' "${e:0:200}"
}
counts() { # <table> -> "n1=<rows> n2=<rows>"
	local n out=""
	for n in "${NODES[@]}"; do out+="$n=$(q "$n" "select count(*) from $1") "; done
	printf '%s' "${out% }"
}
digest() { q "$1" "select coalesce(md5(string_agg(id || ':' || v, ',' order by id)), '-') from $2"; }
alerts_of() { local c; c="$(q "$1" "select count(*) from yt_alert where ts > now() - interval '30 minutes' and (subject like '%$2%' or detail like '%$2%')" 2>/dev/null || true)"; printf '%s' "${c:-0}"; }

STRICT="$("$REPO_ROOT"/target/release/ytctl --encode-table-cfg 'cluster_commit=nodes>=2' 2>/dev/null | tail -1)"
PERM="$("$REPO_ROOT"/target/release/ytctl --encode-table-cfg 'cluster_commit=nodes>=1' 2>/dev/null | tail -1)"
[ -n "$STRICT" ] && [ -n "$PERM" ] || { bad "ytctl --encode-table-cfg gave nothing (is $REPO_ROOT built?)"; summary; }

trap 'heal >/dev/null 2>&1' EXIT

# case <name> <min_cluster_size>: a fresh pair of tables, the split, the writes, the heal
run_case() {
	local name="$1" min="$2" n L
	echo "-- $name: min_cluster_size $min"
	for n in "${NODES[@]}"; do cfg_write "$n" min_cluster_size C "$min"; done
	for n in "${NODES[@]}"; do
		q "$n" "drop table if exists st_strict, st_perm;
		        create table st_strict (id bigint primary key, v text);
		        create table st_perm (id bigint primary key, v text);" >/dev/null
	done
	register_table public.st_strict "$STRICT"
	register_table public.st_perm "$PERM"
	restart_ytservs   # the A rows are read at start, and min_cluster_size with them
	L="$(leader_node)"
	echo "  leader before the split: ${L:-none}"
	wait_writable "$A" "$B" public.st_perm -1000 v || { bad "$name: st_perm not writable before the split"; return; }
	wait_writable "$A" "$B" public.st_strict -2000 v || { bad "$name: st_strict not writable before the split"; return; }

	partition "$A" -- "$B"
	sleep 25   # each side sees the other gone (ping_err_cnt_off, the ping period)
	echo "  split: $A sees [$(info "$A" O cluster)], $B sees [$(info "$B" O cluster)]"
	PA_NEW="$(writes "$A" st_perm 1001 100 "$A")"
	PB_NEW="$(writes "$B" st_perm 2001 100 "$B")"
	PA_SAME="$(writes "$A" st_perm 1 20 "$A")"
	PB_SAME="$(writes "$B" st_perm 1 20 "$B")"
	SA="$(writes "$A" st_strict 3001 20 "$A")"
	SB="$(writes "$B" st_strict 4001 20 "$B")"
	echo "  while split, st_perm: $A new keys $PA_NEW | $B new keys $PB_NEW"
	echo "  while split, st_perm: $A shared keys $PA_SAME | $B shared keys $PB_SAME"
	echo "  while split, st_strict: $A $SA | $B $SB"
	echo "  rows while split: st_perm $(counts st_perm), st_strict $(counts st_strict)"

	heal
	local i conv="" same=""
	for i in $(seq 1 18); do   # up to 3 minutes
		sleep 10
		if [ "$(digest "$A" st_perm)" = "$(digest "$B" st_perm)" ] \
			&& [ "$(digest "$A" st_strict)" = "$(digest "$B" st_strict)" ]; then
			conv="$((i * 10)) s"; break
		fi
	done
	echo "  after the heal (${conv:-not the same in 180 s}): st_perm $(counts st_perm), st_strict $(counts st_strict), leader ${L:-?} -> $(leader_node)"
	if [ -z "$conv" ]; then
		restart_ytservs
		for i in $(seq 1 12); do
			sleep 10
			[ "$(digest "$A" st_perm)" = "$(digest "$B" st_perm)" ] && [ "$(digest "$A" st_strict)" = "$(digest "$B" st_strict)" ] && { same="after the restart"; break; }
		done
		echo "  after a restart of both ytservs: st_perm $(counts st_perm), st_strict $(counts st_strict) ${same:-still not the same}"
	fi
	echo "  alerts naming st_perm: $A $(alerts_of "$A" st_perm), $B $(alerts_of "$B" st_perm)"
}

# ── P1 ─────────────────────────────────────────────────────────────
run_case P1 2
check "P1 $A takes no st_perm write while split (a cluster of two is not one of one)" "0" "${PA_NEW%% *}"
check "P1 $B takes no st_perm write while split" "0" "${PB_NEW%% *}"
check "P1 $A takes no st_strict write while split" "0" "${SA%% *}"
check "P1 $B takes no st_strict write while split" "0" "${SB%% *}"
check "P1 after the heal both nodes hold the same st_perm rows" "$(digest "$A" st_perm)" "$(digest "$B" st_perm)"
check "P1 after the heal both nodes hold the same st_strict rows" "$(digest "$A" st_strict)" "$(digest "$B" st_strict)"

# ── P2 ─────────────────────────────────────────────────────────────
run_case P2 1
P2A="$(q "$A" "select count(*) from st_perm where id > 1000")"
P2B="$(q "$B" "select count(*) from st_perm where id > 1000")"
check "P2 every new key a side took while split is on both nodes after the heal" "$P2A" "$P2B"
NA="$(q "$A" "select count(*) from st_perm where id between 1 and 20")"
DIFF="$( { q "$A" "select id || ':' || v from st_perm where id between 1 and 20 order by id"; } | sort > /tmp/st_a.$$; \
	{ q "$B" "select id || ':' || v from st_perm where id between 1 and 20 order by id"; } | sort > /tmp/st_b.$$; \
	comm -3 /tmp/st_a.$$ /tmp/st_b.$$ | wc -l; rm -f /tmp/st_a.$$ /tmp/st_b.$$)"
SA=0
for _i in $(seq 1 12); do
	SA=$(( $(q "$A" "select count(*) from yt_alert where source = 'split' and ts > now() - interval '30 minutes'" 2>/dev/null || echo 0) \
		+ $(q "$B" "select count(*) from yt_alert where source = 'split' and ts > now() - interval '30 minutes'" 2>/dev/null || echo 0) ))
	[ "$SA" -gt 0 ] && break
	sleep 10
done
[ "$SA" -gt 0 ] && ok "P2 the split is found after the heal: a split-brain alert names the term two led ($SA)" \
	|| bad "P2 both sides led and wrote, and no split-brain alert names it"
if [ "$DIFF" = "0" ]; then
	ok "P2 the 20 keys both sides wrote hold one value on both nodes ($NA rows)"
elif [ "$(alerts_of "$A" st_perm)" != "0" ] || [ "$(alerts_of "$B" st_perm)" != "0" ]; then
	ok "P2 the keys both sides wrote differ ($DIFF lines) and are reported in yt_alert"
else
	bad "P2 the keys both sides wrote differ ($DIFF lines) and nothing reports them"
fi

for n in "${NODES[@]}"; do cfg_write "$n" min_cluster_size C 2; done
summary
