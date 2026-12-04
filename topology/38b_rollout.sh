#!/usr/bin/env bash
# [rollout] A schema roll's gate (YT Cluster sge_worker.md §5 "The gate", sge's rollout.md): the
# roll judged before any node but a trial changes - its diff the scripts' own file, else a trial on
# a paused follower; backward compatible, it rolls in turn, and while it is open a write that sets a
# column it adds is refused and one that leaves it alone commits on every node; not compatible, it
# is refused, or forced all at once with the writes to its tables paused.
#
# ## What is asserted
#
# R1 compatible, no diff file: tried on a follower first (the gate names it), then in turn under
#    writes - a write leaving the new column at its default commits everywhere, one setting it is
#    refused (YT-E1951) until the roll ends; then it is set, on every node; the gate closed, the
#    schema the same everywhere, no node left paused
# R2 not compatible, its diff file among the scripts: refused (YT-E1953) before any node runs it
# R3 the same version forced (yt:roll force): all at once, a write to its table refused meanwhile
#    (YT-E1950), and taken again after; the gate closed, the schema the same everywhere
# R4 no diff file and no follower can pause - min_cluster_size every voter, as the fixture sets it:
#    refused (YT-E1954), no node runs it; forced, all at once with the whole database's writes
#    paused, it finishes
#
# A trial pauses a follower, which the leader grants only above min_cluster_size: R1 to R3 run at a
# majority, R4 at the fixture's own size.
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== rollout: a schema roll judged before it runs, the cluster whole while it rolls =="

DIR=/tmp/sge_ro
HIST=public.sge_history
T=ro_t

VOTERS=()
for _n in "${NODES[@]}"; do is_spare_node "$_n" || VOTERS+=("$_n"); done

leader() {
	local n
	for n in "${NODES[@]}"; do case "$(info "$n" O cluster)" in *Leader) echo "$n"; return;; esac; done
}
qx() { # qx <node> <sql> -> psql's output WITH its errors
	printf '%s\n' "$2" | rh "docker exec -i -u postgres -e PGOPTIONS='-c lock_timeout=30s -c statement_timeout=60s' $1 \
psql -X -tAq -v ON_ERROR_STOP=1 -d $YX_DB 2>&1" 2>&1 || true
}
err_of() { printf '%s\n' "$1" | { grep -m1 -E 'ERROR:|FATAL:|PANIC:|psql: error|server closed the connection' || true; }; }
cw() { err_of "$(qx "$1" "begin; $2; select yt_complete(true); commit;")"; }
cfg_put() { # cfg_put <name> <value>: module C, through the sync path -> "" or the error
	cw "$L" "delete from $YX_CFG where module='C' and name='$1'; insert into $YX_CFG (name,module,value) values ('$1','C','$2')"
}
sge_put() { # sge_put "name=value; ...": module M, through the sync path -> "" or the error
	local values="" kv k v old="$IFS"
	IFS=';'
	for kv in $1; do
		k="${kv%%=*}"; k="${k// /}"; v="${kv#*=}"
		values="${values:+$values,}('$k','M','$v')"
	done
	IFS="$old"
	cw "$L" "delete from $YX_CFG where module='M'; insert into $YX_CFG (name,module,value) values $values"
}
script() { # script <file> <text>: on every node
	local n
	for n in "${NODES[@]}"; do
		printf '%s\n' "$2" | rh "docker exec -i $n sh -c 'mkdir -p $DIR && cat > $DIR/$1 && chmod -R a+rX $DIR'" 2>/dev/null
	done
}
roll() { q "$1" "insert into $HIST (source, source_type, version, msg) values ('roll', 'Y', '$2', '${3:-yt:roll}')" >/dev/null; }
msg_of() { q "$1" "select msg from $HIST where target = '$(node_uuid "$1")' and version = '$2' order by id desc limit 1"; }
op_msg() { q "$1" "select msg from $HIST where coalesce(target,'') = '' and version = '$2' and msg like 'yt:%' order by id desc limit 1"; }
op_wait() { # op_wait <node> <version> <prefix> <seconds>: until the operator's row says so
	local i
	for ((i = 0; i < ${4:-120}; i += 2)); do case "$(op_msg "$1" "$2")" in "$3"*) return 0;; esac; sleep 2; done
	return 1
}
gate() { q "$L" "select coalesce((select value from $YX_CFG where module = 'C' and name = 'sge_rollout'), '')"; }
gate_field() { gate | python3 -c "import json,sys
t = sys.stdin.read().strip()
print(json.loads(t).get('$1', '') if t else '')" 2>/dev/null; }
schema_of() { q "$1" "select string_agg(column_name || ':' || coalesce(column_default, ''), ',' order by ordinal_position) from information_schema.columns where table_name = '$T'"; }
same_schema() {
	local n first="" d=""
	for n in "${NODES[@]}"; do
		a="$(schema_of "$n")"; [ -n "$first" ] || first="$a"
		[ "$a" = "$first" ] || d="$d $n=$a"
	done
	[ -z "$d" ] && ok "$1: the same schema on every node ($first)" || bad "$1: the schema differs:$d"
}
paused_left() { local n out=""; for n in "${NODES[@]}"; do case "$(info "$n" O cluster)" in *Paus*) out="$out $n";; esac; done; echo "$out"; }
clean() {
	local n
	for n in "${NODES[@]}"; do
		q "$n" "drop view if exists ${HIST}_check_groups; drop function if exists public.yt_sge_request(text, text, text, text); drop function if exists public.yt_sge_rows()" >/dev/null 2>&1
		q "$n" "drop table if exists $HIST, ${HIST}_check, $T; drop function if exists public.yt_sge_roll() cascade" >/dev/null 2>&1
		rh "docker exec $n rm -rf $DIR" 2>/dev/null
	done
	cw "$L" "delete from $YX_CFG where module = 'C' and name = 'sge_rollout'" >/dev/null
}

await_cluster
L="$(leader)"
[ -n "$L" ] || { bad "no leader"; summary; }
clean
FOLLOWERS=()
for n in "${VOTERS[@]}"; do [ "$n" = "$L" ] || FOLLOWERS+=("$n"); done
O="${FOLLOWERS[0]}"
echo "  leader $L, origin $O"
for n in "${NODES[@]}"; do q "$n" "create table if not exists $T (id int primary key, v text)" >/dev/null; done
register_table "public.$T"
script "placeholder.txt" "not a script"
e="$(sge_put "source_dir=$DIR")"
[ -z "$e" ] && ok "R0 module M set" || bad "R0 module M: $e"
MIN0="$(q "$L" "select value from $YX_CFG where module='C' and name='min_cluster_size'")"
MAJ=$(( ${#VOTERS[@]} / 2 + 1 ))
e="$(cfg_put min_cluster_size "$MAJ")"
[ -z "$e" ] && ok "R0 min_cluster_size $MAJ (was ${MIN0:-unset}): a follower may pause for a trial" || bad "R0 min_cluster_size: $e"
sleep 6

echo "-- R1 compatible, no diff file: a trial first, then in turn under writes"
# a roll long enough to write during: the sleep before the column, not holding its table's lock -
# a write applied on a node migrating waits for that lock, past the commit's timeout (YT-E1829)
script "V1_1__note.sql" "select pg_sleep(4); alter table $T add column note text default 'new';"
roll "$O" "1.1"
trial=""
for ((i = 0; i < 120; i += 2)); do
	[ "$(gate_field state)" = open ] && { trial="$(gate_field trial)"; break; }
	sleep 2
done
[ -n "$trial" ] && ok "R1a judged by a trial on a follower ($trial), the gate open" || bad "R1a no open gate naming a trial: [$(gate)]"
case "$trial" in "$(node_uuid "$L")") bad "R1a the leader was tried on";; esac
# a node with the column already, one without: writes while it rolls
with=""; without=""
for n in "${NODES[@]}"; do
	case "$(msg_of "$n" 1.1)" in yt:done*) with="${with:-$n}";; *) without="${without:-$n}";; esac
done
# the node tried on may still be catching up from its pause: a write refused there for that is
# tried again, never counted; a node not migrated yet takes every one
id=100; left_alone=0; refused=""; last=""
for ((i = 0; i < 30; i += 1)); do
	for n in $without $with; do
		id=$((id + 1))
		e="$(cw "$n" "insert into $T (id, v) values ($id, 'w')")"
		if [ -z "$e" ]; then left_alone=$((left_alone + 1))
		elif [ "$n" = "$without" ]; then bad "R1b a write leaving note alone on $n: $e"; fi
	done
	if [ -n "$with" ] && [ -z "$refused" ]; then
		last="$(cw "$with" "insert into $T (id, v, note) values (9$i, 'w', 'hello')")"
		case "$last" in *YT-E1951*) refused="$last";; esac
	fi
	case "$(op_msg "$O" 1.1)" in yt:done*) break;; esac
	sleep 1
done
[ "$left_alone" -gt 0 ] && ok "R1b $left_alone write(s) leaving the new column alone committed while it rolled" || bad "R1b no write while it rolled"
[ -n "$refused" ] && ok "R1c a write setting the new column refused while it rolled" || bad "R1c a write setting it: [$last]"
op_wait "$O" 1.1 yt:done 240 && ok "R1d the roll finished" || bad "R1d the operator's row: $(op_msg "$O" 1.1)"
check "R1e the gate closed" "" "$(gate)"
e="$(cw "$L" "insert into $T (id, v, note) values (999, 'w', 'hello')")"
[ -z "$e" ] && ok "R1f once it ended, the new column is set" || bad "R1f setting it after: $e"
sleep 3
d=""; for n in "${NODES[@]}"; do [ "$(q "$n" "select count(*) from $T where note = 'hello'")" = 1 ] || d="$d $n"; done
[ -z "$d" ] && ok "R1f the row on every node" || bad "R1f missing on:$d"
d=""; for n in "${NODES[@]}"; do [ "$(q "$n" "select count(*) from $T where id between 101 and 899")" = "$left_alone" ] || d="$d $n"; done
[ -z "$d" ] && ok "R1g every write made while it rolled on every node" || bad "R1g differ on:$d"
same_schema "R1h"
check "R1i no node left paused" "" "$(paused_left)"

echo "-- R2 not compatible, its diff file among the scripts: refused"
script "V1_2__drop.sql" "alter table $T drop column v; select pg_sleep(6);"
script "rollout-1.2.yaml" "from:
  version: '1.1'
to:
  version: '1.2'
compatible: false
incompatible:
- 'public.$T: the column v is dropped'
patch:
- p:
  - n: public
  - n: tables
  - n: $T
  - n: columns
  - n: v
  v: {}"
roll "$O" "1.2"
op_wait "$O" 1.2 "yt:failed" 120
case "$(op_msg "$O" 1.2)" in *YT-E1953*) ok "R2a refused as not backward compatible";; *) bad "R2a the operator's row: $(op_msg "$O" 1.2)";; esac
d=""; for n in "${NODES[@]}"; do [ -z "$(msg_of "$n" 1.2)" ] || d="$d $n"; done
[ -z "$d" ] && ok "R2b no node ran it" || bad "R2b ran on:$d"
check "R2c the verdict kept for a forced roll" "refused" "$(gate_field state)"

echo "-- R3 forced: all at once, the table's writes paused meanwhile"
roll "$O" "1.2" "yt:roll force"
paused=""; id=2000
for ((i = 0; i < 60; i += 1)); do
	id=$((id + 1))
	e="$(cw "$O" "insert into $T (id) values ($id)")"
	case "$e" in *YT-E1950*) paused="$e"; break;; esac
	case "$(op_msg "$O" 1.2)" in yt:done*) break;; esac
	sleep 1
done
[ -n "$paused" ] && ok "R3a a write to $T refused while the forced roll ran" || bad "R3a no write refused as paused"
op_wait "$O" 1.2 yt:done 240 && ok "R3b the forced roll finished" || bad "R3b the operator's row: $(op_msg "$O" 1.2)"
check "R3c the gate closed" "" "$(gate)"
e="$(cw "$O" "insert into $T (id) values (3001)")"
[ -z "$e" ] && ok "R3d writes to $T taken again" || bad "R3d after: $e"
same_schema "R3e"

echo "-- R4 no diff file, no follower can pause: refused; forced, the database paused"
script "V1_3__idx.sql" "create index if not exists ${T}_note on $T (note);"
e="$(cfg_put min_cluster_size "${MIN0:-${#VOTERS[@]}}")"
[ -z "$e" ] || bad "R4 min_cluster_size back: $e"
sleep 6
roll "$O" "1.3"
op_wait "$O" 1.3 "yt:failed" 180
case "$(op_msg "$O" 1.3)" in *YT-E1954*) ok "R4a refused: no diff and no follower may pause to try it";; *) bad "R4a the operator's row: $(op_msg "$O" 1.3)";; esac
d=""; for n in "${NODES[@]}"; do [ -z "$(msg_of "$n" 1.3)" ] || d="$d $n"; done
[ -z "$d" ] && ok "R4b no node ran it" || bad "R4b ran on:$d"
check "R4b no node left paused" "" "$(paused_left)"
roll "$O" "1.3" "yt:roll force"
op_wait "$O" 1.3 yt:done 300 && ok "R4c forced, it finished" || bad "R4c the operator's row: $(op_msg "$O" 1.3)"
d=""; for n in "${NODES[@]}"; do [ "$(q "$n" "select count(*) from pg_indexes where indexname = '${T}_note'")" = 1 ] || d="$d $n"; done
[ -z "$d" ] && ok "R4d the index on every node" || bad "R4d missing on:$d"
check "R4e the gate closed" "" "$(gate)"
check "R4f no node left paused" "" "$(paused_left)"

clean
summary
