#!/usr/bin/env bash
# [split-three] A three-node cluster split 2/1, the lone node the leader or a follower, at
# each min_cluster_size (yt-cluster-lite issue #6, beside 23c_split_two.sh). Runs on a
# fixture of its own:
#
#   YX_NODES="n1 n2 n3" YX_AZ="n1=top,n2=top,n3=top" YX_TIER="top=0" YX_SPARE_NODES="" \
#     ./00_build.sh && ./10_up.sh && ./23d_split_three.sh; ./90_down.sh
#
# Two tables: `st_strict` (cluster_commit=nodes>=2) and `st_perm` (nodes>=1: the origin
# alone, the others by fan-out). The lone node is the one cut off (partition detaches it),
# so the pair keeps its own link. Each side writes keys of its own and the same 10 keys
# with its own value to st_perm, and 10 writes to st_strict; then the heal, and a restart
# of every ytserv if the copies still differ.
#
# What each case expects:
#   - the lone node takes a cluster write only when it is the leader and min_cluster_size
#     is 1: a node needs min_cluster_size nodes up, capped at a majority, and a lone
#     follower of three cannot elect itself;
#   - the pair takes them at every min_cluster_size (a majority is up), electing a leader
#     first when the leader was the lone node;
#   - after the heal every node holds the same rows, or the keys written on both sides
#     are reported in yt_alert - never two copies left silent; a lone leader that wrote
#     (min 1) is found by the new leader's split-brain scan (an alert of source `split`).
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== split-three: a three-node cluster split 2/1 (nodes ${NODES[*]}) =="
[ "${#NODES[@]}" -eq 3 ] || { echo "  SKIP needs a three-node fixture (YX_NODES=\"n1 n2 n3\"), not ${#NODES[@]}"; exit 0; }

qx() { # qx <node> <sql> [statement_timeout] -> psql's output with its errors, bounded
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
# writes <node> <table> <first id> <count> <value> -> "<committed> committed of <count>[; first error: ...]"
writes() {
	local n="$1" t="$2" from="$3" cnt="$4" v="$5" i sql="" out
	for i in $(seq "$from" $((from + cnt - 1))); do
		sql+="begin; insert into $t values ($i, '$v') on conflict (id) do update set v = excluded.v; select yt_complete(true); commit;
"
	done
	out="$(qx "$n" "$sql" 30s)"
	# committed = the rows of the range holding this batch's value (psql -q prints no COMMIT);
	# the harness runs under `set -euo pipefail`: a grep that finds nothing must not end it
	local c e
	c="$(q "$n" "select count(*) from $t where id between $from and $((from + cnt - 1)) and v = '$v'" || true)"
	e="$(printf '%s\n' "$out" | grep -m1 -E 'ERROR|FATAL' || true)"
	printf '%s committed of %s' "${c:-0}" "$cnt"
	[ -z "$e" ] || printf '; first error: %s' "${e:0:200}"
}
counts() { local n out=""; for n in "${NODES[@]}"; do out+="$n=$(q "$n" "select count(*) from $1") "; done; printf '%s' "${out% }"; }
digest() { q "$1" "select coalesce(md5(string_agg(id || ':' || v, ',' order by id)), '-') from $2"; }
all_same() { # all_same <table>: every node's rows the same
	local d0 n; d0="$(digest "${NODES[0]}" "$1")"
	for n in "${NODES[@]}"; do [ "$(digest "$n" "$1")" = "$d0" ] || return 1; done
}
alerts_of() { local c; c="$(q "$1" "select count(*) from yt_alert where ts > now() - interval '30 minutes' and (subject like '%$2%' or detail like '%$2%')" 2>/dev/null || true)"; printf '%s' "${c:-0}"; }

STRICT="$("$REPO_ROOT"/target/release/ytctl --encode-table-cfg 'cluster_commit=nodes>=2' 2>/dev/null | tail -1)"
PERM="$("$REPO_ROOT"/target/release/ytctl --encode-table-cfg 'cluster_commit=nodes>=1' 2>/dev/null | tail -1)"
[ -n "$STRICT" ] && [ -n "$PERM" ] || { bad "ytctl --encode-table-cfg gave nothing (is $REPO_ROOT built?)"; summary; }
trap 'heal >/dev/null 2>&1' EXIT

# run_case <leader|follower> <min_cluster_size>: the lone node is the leader, or a follower.
# Each case writes ids of its own (CASE * 100000 on): the tables are dropped and made again
# between cases, and a leader that saw an id written in an earlier case refuses a write of it
# as one it has not applied (YT-E1861) - the earlier case's history, not this case's split
CASE=0
run_case() {
	local who="$1" min="$2" name n L LONE PAIR=() i conv="" same="" base o
	CASE=$((CASE + 1)); o=$((CASE * 100000))
	name="$who-alone,min$min"
	echo "-- $name"
	for n in "${NODES[@]}"; do cfg_write "$n" min_cluster_size C "$min"; done
	for n in "${NODES[@]}"; do
		q "$n" "drop table if exists st_strict, st_perm;
		        create table st_strict (id bigint primary key, v text);
		        create table st_perm (id bigint primary key, v text);" >/dev/null
	done
	register_table public.st_strict "$STRICT"
	register_table public.st_perm "$PERM"
	restart_ytservs
	L="$(leader_node)"
	[ -n "$L" ] || { sleep 20; L="$(leader_node)"; }
	[ -n "$L" ] || { bad "$name: no leader before the split"; return; }
	if [ "$who" = leader ]; then LONE="$L"; else
		for n in "${NODES[@]}"; do [ "$n" != "$L" ] && { LONE="$n"; break; }; done
	fi
	for n in "${NODES[@]}"; do [ "$n" != "$LONE" ] && PAIR+=("$n"); done
	wait_writable "${PAIR[0]}" "$LONE" public.st_perm -1000 v || { bad "$name: st_perm not writable before the split"; return; }
	wait_writable "${PAIR[0]}" "$LONE" public.st_strict -2000 v || { bad "$name: st_strict not writable before the split"; return; }

	partition "${PAIR[@]}" -- "$LONE"
	sleep 25
	for n in "${NODES[@]}"; do echo "  split: $n sees [$(info "$n" O cluster)]"; done
	local P="${PAIR[0]}"
	LN="$(writes "$LONE" st_perm $((o + 1001)) 30 "$LONE")"
	PN="$(writes "$P" st_perm $((o + 2001)) 30 "$P")"
	LS="$(writes "$LONE" st_perm $((o + 1)) 10 "$LONE")"
	PS="$(writes "$P" st_perm $((o + 1)) 10 "$P")"
	LX="$(writes "$LONE" st_strict $((o + 3001)) 10 "$LONE")"
	PX="$(writes "$P" st_strict $((o + 4001)) 10 "$P")"
	echo "  while split, the lone $LONE: st_perm new $LN | shared $LS | st_strict $LX"
	echo "  while split, the pair's $P: st_perm new $PN | shared $PS | st_strict $PX"
	echo "  leader while split: $(leader_node); rows: st_perm $(counts st_perm), st_strict $(counts st_strict)"

	heal
	for i in $(seq 1 12); do
		sleep 10
		all_same st_perm && all_same st_strict && { conv="$((i * 10)) s"; break; }
	done
	echo "  after the heal (${conv:-not the same in 120 s}): st_perm $(counts st_perm), st_strict $(counts st_strict), leader $(leader_node)"
	if [ -z "$conv" ]; then
		restart_ytservs
		for i in $(seq 1 9); do sleep 10; all_same st_perm && all_same st_strict && { same=1; break; }; done
		echo "  after a restart of every ytserv: st_perm $(counts st_perm), st_strict $(counts st_strict) ${same:+the same}"
	fi

	if [ "$min" -gt 1 ] || [ "$who" = follower ]; then
		check "$name: the lone $LONE takes no st_perm write" "0" "${LN%% *}"
		check "$name: the lone $LONE takes no st_strict write" "0" "${LX%% *}"
	fi
	check "$name: the pair takes its st_perm writes" "30" "${PN%% *}"
	check "$name: the pair takes its st_strict writes" "10" "${PX%% *}"
	if [ "$min" -le 1 ] && [ "$who" = leader ] && [ "${LN%% *}" != "0" ]; then
		local sa=0
		for i in $(seq 1 12); do
			for n in "${NODES[@]}"; do sa=$((sa + $(q "$n" "select count(*) from yt_alert where source = 'split' and ts > now() - interval '30 minutes'" 2>/dev/null || echo 0))); done
			[ "$sa" -gt 0 ] && break
			sleep 10
		done
		[ "$sa" -gt 0 ] && ok "$name: the second leader's writes are found and reported (source split)" \
			|| bad "$name: the second leader wrote and no split-brain alert names it"
	fi
	if all_same st_perm && all_same st_strict; then
		ok "$name: after the heal every node holds the same rows"
	else
		base=0; for n in "${NODES[@]}"; do base=$((base + $(alerts_of "$n" st_perm))); done
		if [ "$base" -gt 0 ]; then
			ok "$name: the copies differ after the heal and are reported in yt_alert ($base)"
		else
			bad "$name: the copies differ after the heal and nothing reports them"
		fi
	fi
}

for min in 3 2 1; do
	run_case leader "$min"
	run_case follower "$min"
done
for n in "${NODES[@]}"; do cfg_write "$n" min_cluster_size C 3; done
summary
