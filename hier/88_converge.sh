#!/usr/bin/env bash
# [converge] diff-data's verdict on the upper cluster after the load (87_load.sh): every schema of
# the load's database compared, u1 against u2 and u1 against u3 - the SQL diff_data writes to make
# the target's rows the reference's holds no INSERT, UPDATE or DELETE: the copies converged. The
# leaves (pg, Turso or SQLite) are compared by 87_load.sh's dumps; diff_data reads PostgreSQL.
#
# diff_data (the diff-data project's command line: DIFF_DATA_BIN, else ../../diff-data/target/
# release/diff_data, built on this host) runs in u1 over its unix socket. The nodes' PostgreSQL
# takes no login from the network (../topology/node-entrypoint.sh), so u2's and u3's copies come to
# u1 instead: each one's load schemas, pg_dump'ed on the docker host straight into a scratch
# database of u1's (conv_u2, conv_u3) - dropped at the end. Their sync triggers do not come along:
# the yt extension is not in a scratch database, and the triggers are not data.
#
#   C1 diff_data is in u1
#   C2 u2's and u3's load schemas copied into u1's scratch databases
#   C3 each schema of the load (common, s_*), u2 and u3 against u1: diff_data ran, and its SQL
#      changes nothing
#   C4 and a difference is seen: one balance changed in u2's copy, diff_data writes its UPDATE - so
#      C3's "nothing" is a comparison's, not a silent one
#
# Needs 87_load.sh run on this fixture, its cluster still up (90_down.sh not yet run).
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
# its own steps decide pass or fail (check): one failed command is a FAIL line, not the end
set +e
echo "== converge: diff-data between the cluster nodes after the load =="
pass=0; fail=0

DD_BIN="${DIFF_DATA_BIN:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/diff-data/target/release/diff_data}"
[ -x "$DD_BIN" ] || { bad "no $DD_BIN: cargo build --release in diff-data"; summary; }
# put_file <local file> <container> <path> (as 87_load.sh's)
put_file() {
	if [ "$YX_HOST" = local ]; then docker cp "$1" "$2:$3"
	else scp -q "$1" "$YX_HOST:/tmp/yx-conv.$2" && rh "docker cp /tmp/yx-conv.$2 $2:$3; rm -f /tmp/yx-conv.$2"; fi
}
REF="${CL_UPPER[0]}"
SOCK="host=/var/run/postgresql&user=postgres"

# ── C1: the tool in the reference node ─────────────────────────────────────────
put_file "$DD_BIN" "$REF" /usr/local/bin/diff_data
check "C1 diff_data is in $REF" "ok" "$(rh "docker exec $REF sh -c 'test -x /usr/local/bin/diff_data && echo ok'" 2>/dev/null)"

SCHEMAS=($(q "$REF" "select nspname from pg_namespace where nspname = 'common' or nspname like 's\\_%' order by 1"))
[ "${#SCHEMAS[@]}" -gt 0 ] || { bad "C2 no schema of the load in $YX_DB on $REF: run 87_load.sh first"; summary; }
NS="$(printf -- "-n %s " "${SCHEMAS[@]}")"

# ── C2: the other nodes' copies, into scratch databases of the reference's ─────
for t in "${CL_UPPER[@]:1}"; do
	db="conv_$t"
	q "$REF" "drop database if exists $db" postgres >/dev/null
	q "$REF" "create database $db" postgres >/dev/null
	rh "docker exec -u postgres $t pg_dump --no-owner --no-privileges $NS -d $YX_DB | docker exec -i -u postgres $REF psql -q -d $db" >/dev/null 2>&1
	want="$(q "$t" "select count(*) from pg_tables where schemaname = any (string_to_array('${SCHEMAS[*]}', ' '))")"
	got="$(q "$REF" "select count(*) from pg_tables where schemaname = any (string_to_array('${SCHEMAS[*]}', ' '))" "$db")"
	check "C2 $t's load schemas copied into $REF's $db ($want tables)" "$want" "$got"
done

# ── C3: every schema of the load, each node's copy against the reference ────────
for s in "${SCHEMAS[@]}"; do
	# common.big: a million rows and no timestamp column - compared row by row, not refused
	x=""; [ "$s" = common ] && x="--exclude-table big"
	for t in "${CL_UPPER[@]:1}"; do
		out="$(rh "docker exec -i -u postgres $REF sh" <<EOF 2>&1
diff_data -r 'postgresql:///$YX_DB?$SOCK' -t 'postgresql:///conv_$t?$SOCK' --reference-schema $s \
	--include-delete --single-file -o /tmp/conv-$s-$t.sql $x > /tmp/conv-$s-$t.log 2>&1
echo "rc=\$?"
echo "stmts=\$(grep -ciE '^[[:space:]]*(insert|update|delete)[[:space:]]' /tmp/conv-$s-$t.sql 2>/dev/null)"
EOF
)"
		rc="$(printf '%s\n' "$out" | sed -n 's/^rc=//p')"; n="$(printf '%s\n' "$out" | sed -n 's/^stmts=//p')"
		if [ "$rc" != 0 ]; then
			bad "C3 $s, $t against $REF: diff_data exited ${rc:-?} - $(rh "docker exec $REF tail -2 /tmp/conv-$s-$t.log" 2>/dev/null | tr '\n' ' ')"
		else
			check "C3 $s, $t against $REF: nothing to change (INSERT, UPDATE, DELETE)" "0" "${n:-0}"
		fi
	done
done

# ── C4: a difference made in a copy is found ─────────────────────────────────
t="${CL_UPPER[1]}"; s=""
for x in "${SCHEMAS[@]}"; do [ "$x" != common ] && { s="$x"; break; }; done
if [ -n "$s" ]; then
	q "$REF" "update $s.accounts set abalance = abalance + 1 where aid = 1" "conv_$t" >/dev/null
	out="$(rh "docker exec -i -u postgres $REF sh" <<EOF 2>&1
diff_data -r 'postgresql:///$YX_DB?$SOCK' -t 'postgresql:///conv_$t?$SOCK' --reference-schema $s \
	--include-delete --single-file -o /tmp/conv-c4.sql > /tmp/conv-c4.log 2>&1
echo "rc=\$?"
echo "stmts=\$(grep -ciE '^[[:space:]]*(insert|update|delete)[[:space:]]' /tmp/conv-c4.sql 2>/dev/null)"
EOF
)"
	n="$(printf '%s\n' "$out" | sed -n 's/^stmts=//p')"
	check "C4 $s.accounts row 1 changed in $t's copy: diff_data writes a statement for it" "1" "$([ "${n:-0}" -ge 1 ] && echo 1 || echo 0)"
else bad "C4 no s_* schema to change a row in"; fi

# ── the scratch databases go again ──────────────────────────────────────────────
for t in "${CL_UPPER[@]:1}"; do q "$REF" "drop database if exists conv_$t" postgres >/dev/null; done
summary
