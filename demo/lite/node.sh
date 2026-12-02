#!/usr/bin/env bash
# demo/lite/node.sh <node>: one cluster node, live - its transactions a second (pg_stat_database)
# and the history rows it holds of every writer's schema: its own pgbench's, the other nodes',
# the leaves'. Reads the node as the hier fixture's tests do (../../hier/env.sh).
source "$(dirname "${BASH_SOURCE[0]}")/../../hier/env.sh" >/dev/null 2>&1
# a view keeps going: env.sh sets -euo pipefail for the tests, where the first failure ends one
set +euo pipefail
N="$1"; prev=""; t0=""
while true; do
	out="$(q "$N" "select xact_commit from pg_stat_database where datname = current_database();
select string_agg(format('select %L, count(*) from %I.history', nspname, nspname), ' union all ' order by nspname)
  from pg_namespace where nspname like 's\_%' \gexec")"
	now=$(date +%s.%N); cur="$(printf '%s\n' "$out" | head -1)"
	tps="-"
	[ -n "$prev" ] && [ -n "$cur" ] && tps="$(awk -v a="$prev" -v b="$cur" -v s="$t0" -v e="$now" 'BEGIN { printf "%.1f", (b - a) / (e - s) }')"
	prev="$cur"; t0="$now"
	clear
	printf '\e[1m%s\e[0m  PostgreSQL + ytserv\n\n' "$N"
	printf 'transactions/s  \e[1m%s\e[0m\n\n' "$tps"
	printf 'history rows, by writer\n'
	printf '%s\n' "$out" | tail -n +2 | awk -F'|' 'NF == 2 { printf "  %-8s %8d\n", $1, $2 }'
	sleep 2
done
