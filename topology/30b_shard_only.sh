#!/usr/bin/env bash
# [stub] A shard-only subterm (yt-cluster scope-subterms.md, "A shard-only subterm"): a
# transaction whose first statement writes a table routed to some nodes only gets its
# subterm from the leader shard-only, named in the grants after it; a node outside
# those nodes, which never holds a row of it, does not wait for it in natural order.
# A later statement whose rows go further turns it normal, while no later subterm
# wrote that statement's table; else the statement is refused, 40001 YT-E1958.
#
# so_e is routed to az east; so_all and so_free are on every node. E, an east node
# that is not the leader, opens each so_e transaction; W and W2 are nodes outside
# east, neither the leader nor a spare.
#
#   S1  while E holds a so_e transaction open, W commits writes of so_all: every node
#       outside east holds them while it is still open, and none of them logs the open
#       subterm as never arrived ([natural-order]); an east node does (the gap is real)
#   S2  amendment: E's transaction writes so_e, then so_free, which no later subterm
#       wrote, while W writes so_all: it commits; so_e's row on east only, so_free's on
#       every node
#   S3  refusal: E's transaction writes so_e, W commits a write of so_all meanwhile,
#       then E's writes so_all: refused 40001 YT-E1958, none of its rows anywhere
#   S4  the retry, at once: the same transaction commits (a refusal makes the node
#       set's first statements normal for a while)
#   S5  under concurrent writes (W and W2 writing so_all all along) E's transactions
#       of each kind, a 40001 retried: every one commits; every node holds the same
#       so_all and so_free, both east nodes the same so_e, no node outside east a row of it
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== shard-only subterm: a table on some nodes only, its open subterm not waited on elsewhere =="

TMP="$(mktemp -d)"
cleanup() {
	set +e
	local n
	jobs -p | xargs -r kill 2>/dev/null
	for n in "${NODES[@]}"; do
		q "$n" "drop table if exists so_e; drop table if exists so_all; drop table if exists so_free;" >/dev/null 2>&1
		for t in so_e so_all so_free; do cfg_delete "$n" "public.$t" A >/dev/null 2>&1 || true; done
	done
	rm -rf "$TMP"
}
trap cleanup EXIT

qx() { # qx <node> <sql> [statement_timeout] -> psql's output WITH its errors
	local node="$1" sql="$2" to="${3:-60s}"
	printf '%s\n' "$sql" | rh "docker exec -i -u postgres \
-e PGOPTIONS='-c lock_timeout=30s -c statement_timeout=$to' $node \
psql -X -tAq -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -d $YX_DB 2>&1" 2>&1 || true
}
err_of() {
	printf '%s\n' "$1" | { grep -m1 -E 'ERROR:|FATAL:|PANIC:|psql: error|server closed the connection|connection to server' || true; }
}
cwc() { err_of "$(qx "$1" "begin; $2; commit;" "${3:-60s}")"; }
qt() {
	printf '%s\n' "$2" | rh "docker exec -i -u postgres \
-e PGOPTIONS='-c lock_timeout=20s -c statement_timeout=30s' $1 \
psql -X -tAq -d $YX_DB 2>/dev/null" 2>/dev/null || true
}
leader_node() { # the node whose own yt_info('O') ends in "Leader"
	local n
	for n in "${NODES[@]}"; do
		case "$(info "$n" O cluster)" in *Leader) printf '%s' "$n"; return;; esac
	done
}
host_now() { rh "date +%s" 2>/dev/null | tail -1; }
# never_arrived <node> <since> <until>: [natural-order] give-ups it logged in that window
never_arrived() {
	rh "docker logs --since $2 --until $3 $1 2>&1 | grep -c '\[natural-order\] subterm .* never arrived'" 2>/dev/null || true
}
# held <node> <table> <where> -> rows
held() { qt "$1" "select count(*) from $2 where $3"; }
dig() { qt "$1" "select coalesce(md5(string_agg(id::text||':'||v, ',' order by id)), 'empty') from $2 where id > 0"; }

# ── who is who ───────────────────────────────────────────────────────────────
await_cluster || true
L="$(leader_node)"
[ -n "$L" ] || { sleep 20; L="$(leader_node)"; }
[ -n "$L" ] || { bad "no leader"; summary; }
EAST=(); OUT=()
for n in "${NODES[@]}"; do
	if [ "${NODE_AZ[$n]:-}" = east ]; then EAST+=("$n"); else OUT+=("$n"); fi
done
[ "${#EAST[@]}" -ge 2 ] && [ "${#OUT[@]}" -ge 2 ] || { bad "needs two east nodes and two others (east: ${EAST[*]})"; summary; }
E=""; for n in "${EAST[@]}"; do [ "$n" != "$L" ] && { E="$n"; break; }; done
WS=(); for n in "${OUT[@]}"; do [ "$n" != "$L" ] && ! is_spare_node "$n" && WS+=("$n"); done
[ -n "$E" ] && [ "${#WS[@]}" -ge 2 ] || { bad "no east writer or two other writers (leader $L)"; summary; }
W="${WS[0]}"; W2="${WS[1]}"
echo "  leader $L; E $E (east: ${EAST[*]}); W $W, W2 $W2 (outside east: ${OUT[*]})"

# ── setup ────────────────────────────────────────────────────────────────────
for n in "${NODES[@]}"; do
	q "$n" "drop table if exists so_e; drop table if exists so_all; drop table if exists so_free;
	        create table so_e (id bigint primary key, v text not null);
	        create table so_all (id bigint primary key, v text not null);
	        create table so_free (id bigint primary key, v text not null);" >/dev/null
done
AZCFG="$("$REPO_ROOT"/target/release/ytctl --encode-table-cfg 'az=east' | tail -1 || true)"
[ -n "$AZCFG" ] || { bad "ytctl --encode-table-cfg produced nothing (is $REPO_ROOT built?)"; summary; }
register_table public.so_e "$AZCFG"
register_table public.so_all
register_table public.so_free
restart_all
await_cluster || true
L="$(leader_node)"
[ -n "$L" ] || { sleep 20; L="$(leader_node)"; }
if [ "$L" = "$E" ] || [ "$L" = "$W" ] || [ "$L" = "$W2" ]; then
	# the restart elected one of them: pick again
	E=""; for n in "${EAST[@]}"; do [ "$n" != "$L" ] && { E="$n"; break; }; done
	WS=(); for n in "${OUT[@]}"; do [ "$n" != "$L" ] && ! is_spare_node "$n" && WS+=("$n"); done
	W="${WS[0]}"; W2="${WS[1]}"
	echo "  after the restart: leader $L; E $E; W $W, W2 $W2"
fi
E2=""; for n in "${EAST[@]}"; do [ "$n" != "$E" ] && { E2="$n"; break; }; done
wait_writable "$W" "$E" public.so_all -1000 || true
wait_writable "$W" "$E" public.so_free -2000 || true
wait_writable "$E" "$E2" public.so_e -3000 || true

# ── S1: the open subterm of east is not waited on outside it ────────────────
echo "-- S1: E holds a so_e transaction open, W writes so_all"
t0="$(host_now)"
qx "$E" "begin; insert into so_e values (1, 's1'); select pg_sleep(8); commit;" 60s > "$TMP/s1.out" &
HOLD=$!
sleep 2
errs=""
for i in 1 2 3 4 5; do
	e="$(cwc "$W" "insert into so_all values ($((100 + i)), 's1')" 20s)"
	[ -n "$e" ] && errs="$errs [$((100 + i)): $e]"
done
check "S1 W's five writes of so_all commit while E's transaction is open" "" "$errs"
missing=""
for _ in $(seq 1 15); do
	missing=""
	for n in "${OUT[@]}"; do
		[ "$(held "$n" so_all "id between 101 and 105")" = 5 ] || missing="$missing $n"
	done
	[ -z "$missing" ] && break
	sleep 0.2
done
open=0; kill -0 "$HOLD" 2>/dev/null && open=1
check "S1 every node outside east holds W's five rows" "" "$missing"
check "S1 ...while E's so_e transaction is still open" "1" "$open"
wait "$HOLD" || true
check "S1 E's so_e transaction commits" "" "$(err_of "$(cat "$TMP/s1.out")")"
sleep 3
t1="$(host_now)"
for n in "${OUT[@]}"; do
	check "S1 $n (outside east) logged no subterm as never arrived" "0" "$(never_arrived "$n" "$t0" "$t1")"
done
east_waited=0
for n in "${EAST[@]}"; do
	c="$(never_arrived "$n" "$t0" "$t1")"
	echo "  $n (east): $c [natural-order] give-up(s)"
	[ "${c:-0}" -gt 0 ] && east_waited=1
done
check "S1 the gap was real: an east node waited for the open subterm" "1" "$east_waited"
for n in "${EAST[@]}"; do
	check "S1 east node $n holds so_e row 1" "1" "$(held "$n" so_e "id = 1")"
done
for n in "${OUT[@]}"; do
	check "S1 $n (outside east) holds no so_e row" "0" "$(held "$n" so_e "id > 0")"
done

# ── S2: an amendment ─────────────────────────────────────────────────────────
echo "-- S2: E writes so_e, then so_free (no later subterm wrote it)"
qx "$E" "begin; insert into so_e values (2, 's2'); select pg_sleep(2); insert into so_free values (2, 's2'); commit;" 60s > "$TMP/s2.out" &
S2=$!
sleep 0.5
check "S2 W's write of so_all meanwhile commits" "" "$(cwc "$W" "insert into so_all values (201, 's2')" 20s)"
wait "$S2" || true
check "S2 E's transaction, amended, commits" "" "$(err_of "$(cat "$TMP/s2.out")")"
sleep 3
for n in "${NODES[@]}"; do
	check "S2 $n holds so_free row 2" "1" "$(held "$n" so_free "id = 2")"
done
for n in "${EAST[@]}"; do
	check "S2 east node $n holds so_e row 2" "1" "$(held "$n" so_e "id = 2")"
done
for n in "${OUT[@]}"; do
	check "S2 $n (outside east) holds no so_e row" "0" "$(held "$n" so_e "id > 0")"
done

# ── S3: a refusal ────────────────────────────────────────────────────────────
echo "-- S3: E writes so_e, W writes so_all, then E writes so_all"
qx "$E" "begin; insert into so_e values (3, 's3'); select pg_sleep(3); insert into so_all values (300, 's3-e'); commit;" 60s > "$TMP/s3.out" &
S3=$!
sleep 0.5
check "S3 W's write of so_all meanwhile commits" "" "$(cwc "$W" "insert into so_all values (301, 's3-w')" 20s)"
wait "$S3" || true
e3="$(err_of "$(cat "$TMP/s3.out")")"
echo "  E: $e3"
check "S3 E's statement leaving east after a later write of its table is refused 40001" "1" \
	"$(printf '%s' "$e3" | grep -c 'ERROR:  40001:' || true)"
check "S3 ...naming YT-E1958" "1" "$(printf '%s' "$e3" | grep -c 'YT-E1958' || true)"
sleep 3
for n in "${NODES[@]}"; do
	check "S3 $n holds none of the refused transaction's rows" "0 0" \
		"$(held "$n" so_e "id = 3") $(held "$n" so_all "id = 300")"
	check "S3 $n holds W's row" "1" "$(held "$n" so_all "id = 301")"
done

# ── S4: the retry ────────────────────────────────────────────────────────────
echo "-- S4: the same transaction again"
check "S4 the retry commits" "" "$(cwc "$E" "insert into so_e values (3, 's4'); insert into so_all values (300, 's4')" 30s)"
sleep 3
for n in "${NODES[@]}"; do
	check "S4 $n holds so_all row 300" "1" "$(held "$n" so_all "id = 300")"
done
for n in "${EAST[@]}"; do
	check "S4 east node $n holds so_e row 3" "1" "$(held "$n" so_e "id = 3")"
done

# ── S5: under concurrent writes ──────────────────────────────────────────────
echo "-- S5: W and W2 write so_all all along; E's transactions of each kind"
writer() { # writer <node> <first id> <count>
	local i e bad_w=0
	for i in $(seq 0 $(($3 - 1))); do
		e="$(cwc "$1" "insert into so_all values ($(($2 + i)), '$1')" 20s)"
		[ -n "$e" ] && { bad_w=$((bad_w + 1)); echo "$1 $(($2 + i)): $e" >> "$TMP/s5.writers"; }
	done
	echo "$bad_w" > "$TMP/s5.$1"
}
writer "$W" 1000 60 & PW=$!
writer "$W2" 2000 60 & PW2=$!
retried=0; failed=""
run_e() { # run_e <id> <statements>: retried on 40001, up to 5 times
	local k out e
	for k in 1 2 3 4 5; do
		out="$(qx "$E" "begin; $2; commit;" 30s)"
		e="$(err_of "$out")"
		[ -z "$e" ] && return 0
		case "$e" in *"ERROR:  40001:"*) retried=$((retried + 1)); sleep 0.2; continue ;; esac
		failed="$failed [$1: $e]"; return 1
	done
	failed="$failed [$1: 40001 five times: $e]"; return 1
}
for r in $(seq 0 5); do
	b=$((5000 + r * 10))
	run_e "$b only" "insert into so_e values ($b, 'only'); select pg_sleep(0.5)" || true
	run_e "$((b + 1)) free" "insert into so_e values ($((b + 1)), 'free'); select pg_sleep(0.3); insert into so_free values ($((b + 1)), 'free')" || true
	run_e "$((b + 2)) all" "insert into so_e values ($((b + 2)), 'all'); select pg_sleep(0.3); insert into so_all values ($((b + 2)), 'all')" || true
done
wait "$PW" "$PW2" || true
check "S5 every transaction of E commits (40001 retried $retried time(s))" "" "$failed"
check "S5 every write of W and W2 commits" "0 0" "$(cat "$TMP/s5.$W" 2>/dev/null) $(cat "$TMP/s5.$W2" 2>/dev/null)"
[ -s "$TMP/s5.writers" ] && head -5 "$TMP/s5.writers"
# every node's copy compared, once they settle
for t in so_all so_free; do
	ref=""; same=0
	for _ in $(seq 1 30); do
		ref="$(dig "$E" "$t")"; same=1
		for n in "${NODES[@]}"; do [ "$(dig "$n" "$t")" = "$ref" ] || { same=0; break; }; done
		[ "$same" = 1 ] && break
		sleep 2
	done
	check "S5 every node holds the same $t ($(held "$E" "$t" "id > 0") rows)" "1" "$same"
	[ "$same" = 1 ] || for n in "${NODES[@]}"; do echo "     $n: $(held "$n" "$t" "id > 0") rows, $(dig "$n" "$t")"; done
done
check "S5 every acknowledged so_all row is there (W, W2: 120; S1-S4: 8; E: 6)" "134" "$(held "$E" so_all "id > 0")"
check "S5 every so_free row is there (S2: 1; E: 6)" "7" "$(held "$E" so_free "id > 0")"
check_same "S5 both east nodes hold the same so_e" "${EAST[0]}" "${EAST[1]}" \
	"select md5(string_agg(id::text||':'||v, ',' order by id)) from so_e where id > 0" 21 so_e
check "S5 every so_e row is there (S1-S4: 3; E: 18)" "21" "$(held "${EAST[0]}" so_e "id > 0")"
for n in "${OUT[@]}"; do
	check "S5 $n (outside east) holds no so_e row" "0" "$(held "$n" so_e "id > 0")"
done
summary
