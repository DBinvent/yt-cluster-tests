#!/usr/bin/env bash
# demo/lite/story.sh <pg|turso|sqlite>: the batch run - hier/87_load.sh, the real test, shorter for a
# recording (DEMO_LOAD_SEC, DEMO_ROWS, DEMO_LITE_TX): its checks as they pass, each one saying what it
# saw. At its end the test's tally goes to $DEMO_DONE (the director waits for it); the pane stays.
kind="${1:-sqlite}"
cd "$(dirname "${BASH_SOURCE[0]}")/../../hier" || exit 1
B=$'\e[1m'; G=$'\e[32m'; R=$'\e[31m'; N=$'\e[0m'
printf '%sthe batch%s  hier/87_load.sh - pgbench on u1 u2 u3, three %s leaves joining one by one,\n' "$B" "$N" "$kind"
printf '           each approved and writing its own load, then every copy compared\n\n'
YX_LOAD_LEAF="$kind" YX_LOAD_SEC="${DEMO_LOAD_SEC:-180}" YX_LOAD_ROWS="${DEMO_ROWS:-100000}" \
	YX_LOAD_LITE_TX="${DEMO_LITE_TX:-100}" ./87_load.sh 2>&1 | tee "${DEMO_DONE:?}.log" \
	| grep --line-buffered -E '^ *(OK|FAIL) ' | sed -u -E "s/^ +//; s/^OK /${G}OK${N} /; s/^FAIL /${R}FAIL${N} /"
tally="$(grep -E -- '---- [0-9]+ passed' "$DEMO_DONE.log" | tail -1 | sed -E 's/^ *-+ //; s/ -+$//')"
echo
case "$tally" in *" 0 failed"*) printf '%s%s%s\n' "$B$G" "${tally:-no tally}" "$N" ;; *) printf '%s%s%s\n' "$B$R" "${tally:-no tally}" "$N" ;; esac
echo "${tally:-no tally}" > "$DEMO_DONE"
sleep infinity
