#!/usr/bin/env bash
# demo/lite/watch.sh: the overwatch - the whole cluster's transactions a second, each node's, and
# every writer's history rows as the three nodes hold them: one number each when they agree.
source "$(dirname "${BASH_SOURCE[0]}")/../../hier/env.sh" >/dev/null 2>&1
# a view keeps going: env.sh sets -euo pipefail for the tests, where the first failure ends one
set +euo pipefail
declare -A prev; t0=""; start=$(date +%s)
while true; do
	now=$(date +%s.%N); line=""; total=0; declare -A rows=()
	for n in "${CL_UPPER[@]}"; do
		out="$(q "$n" "select xact_commit from pg_stat_database where datname = current_database();
select string_agg(format('select %L, count(*) from %I.history', nspname, nspname), ' union all ' order by nspname)
  from pg_namespace where nspname like 's\_%' \gexec")"
		cur="$(printf '%s\n' "$out" | head -1)"; tps=0
		[ -n "${prev[$n]:-}" ] && [ -n "$cur" ] && tps="$(awk -v a="${prev[$n]}" -v b="$cur" -v s="$t0" -v e="$now" 'BEGIN { printf "%.1f", (b - a) / (e - s) }')"
		prev[$n]="$cur"; line+="$(printf '%s %6s   ' "$n" "$tps")"; total="$(awk -v a="$total" -v b="$tps" 'BEGIN { printf "%.1f", a + b }')"
		while IFS='|' read -r sc c; do [ -n "$c" ] && rows[$sc]+="$c "; done < <(printf '%s\n' "$out" | tail -n +2)
	done
	t0="$now"
	clear
	printf '\e[1mthe cluster\e[0m  %ds   transactions/s: \e[1m%s\e[0m   (%s)\n\n' $(( $(date +%s) - start )) "$total" "$line"
	[ "${#rows[@]}" -gt 0 ] && printf 'history rows of each writer on u1 u2 u3\n'
	for sc in $(printf '%s\n' "${!rows[@]}" | sort); do
		set -- ${rows[$sc]}
		same=""; [ "$#" = 3 ] && [ "$1" = "$2" ] && [ "$2" = "$3" ] && same="  same"
		printf '  %-8s %s%s\n' "$sc" "${rows[$sc]}" "$same"
	done
	# the smoke run's table: its rows on u1 u2 u3 and in the SQLite file sl0
	d=""; for n in "${CL_UPPER[@]}"; do d+="$(q "$n" "select count(*) from demo" 2>/dev/null) "; done
	if [ -n "${d// /}" ]; then
		l="$(rh "docker exec sl0 python3 -c 'import sqlite3; print(sqlite3.connect(\"/var/lib/ytt/leaf.db\").execute(\"select count(*) from demo\").fetchone()[0])'" 2>/dev/null)"
		set -- $d "${l:--}"; same=""; [ "$#" = 4 ] && [ "$1" = "$2" ] && [ "$2" = "$3" ] && [ "$3" = "$4" ] && same="  same"
		printf '\ndemo rows on u1 u2 u3, and in sl0\n  demo     %s sl0 %s%s\n' "$d" "${l:--}" "$same"
	fi
	sleep 3
done
