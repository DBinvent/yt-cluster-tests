#!/usr/bin/env bash
# demo/lite/leaves.sh <pg|turso|sqlite>: the three leaves of 87_load.sh, live - each one not started
# yet, linking, approved and on TLS, caught up, its load, the rows of its own schema.
source "$(dirname "${BASH_SOURCE[0]}")/../../hier/env.sh" >/dev/null 2>&1
# a view keeps going: env.sh sets -euo pipefail for the tests, where the first failure ends one
set +euo pipefail
kind="${1:-pg}"
case "$kind" in pg) L=(lt1 lt2 lt3); what="yt-lite beside PostgreSQL" ;; turso) L=(tt1 tt2 tt3); what="an app on Turso" ;;
	*) L=(sl1 sl2 sl3); what="a SQLite file (yt extension)" ;; esac
TW=/var/lib/ytt
while true; do
	s=""
	for n in "${L[@]}"; do
		run="$(rh "docker inspect -f '{{.State.Running}}' $n 2>/dev/null")"
		if [ "$run" != true ]; then
			# no container: not started yet; one stopped: the test's run of it is over
			if [ -z "$run" ]; then s+=$(printf '\e[1m%s\e[0m  not started yet\n' "$n"); else s+=$(printf '\e[1m%s\e[0m  stopped - its run is over\n' "$n"); fi
			s+=$'\n\n'; continue
		fi
		if [ "$kind" = pg ]; then
			tls="$(info "$n" I link_tls 2>/dev/null)"; rows="$(q "$n" "select count(*) from s_$n.history" 2>/dev/null)"
			case "$tls" in *"calls are TLS"*) st="approved, TLS" ;; *) st="linking - waiting for approval" ;; esac
			s+=$(printf '\e[1m%s\e[0m  %s\n  own rows (s_%s.history) %s\n' "$n" "$st" "$n" "${rows:-0}"); s+=$'\n\n'
		else
			f="$(rh "docker exec $n cat $TW/w/status 2>/dev/null")"
			g() { printf '%s\n' "$f" | sed -n "s/^$1=//p" | head -1; }
			st="linking - waiting for approval"; [ "$(g granted)" = true ] && st="approved"
			[ "$(g tls)" = true ] && st="$st, TLS"; [ "$(g caught_up)" = true ] && st="$st, caught up"
			s+=$(printf '\e[1m%s\e[0m  %s\n  load %s - own rows (s_%s.history) %s\n' "$n" "$st" "$(g load)" "$n" "$(g "rows s_$n.history")"); s+=$'\n\n'
		fi
	done
	clear; printf '\e[1mleaves\e[0m  %s\n\n%s' "$what" "$s"
	sleep 3
done
