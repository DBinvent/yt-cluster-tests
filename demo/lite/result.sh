#!/usr/bin/env bash
# demo/lite/result.sh: the result screen - hier/88_converge.sh (diff-data between u1, u2 and u3, every
# schema; and a row changed on purpose, found), its checks as they pass, then the verdict: no
# divergence, in green - or each divergence, in red. Writes $DEMO_DONE at its end.
cd "$(dirname "${BASH_SOURCE[0]}")/../../hier" || exit 1
B=$'\e[1m'; G=$'\e[32m'; R=$'\e[31m'; N=$'\e[0m'
printf '%sthe result%s  diff-data: what would it take to make u2 and u3 the same as u1?\n\n' "$B" "$N"
out="$(./88_converge.sh 2>&1)"
printf '%s\n' "$out" | grep -E '^ *(OK|FAIL) ' | sed -E "s/^ +//; s/^OK /${G}OK${N} /; s/^FAIL /${R}FAIL${N} /"
same="$(printf '%s\n' "$out" | grep -c 'OK   C3 ')"; diff="$(printf '%s\n' "$out" | grep -c 'FAIL C3 ')"
echo
if [ "$diff" = 0 ] && [ "$same" -gt 0 ]; then
	printf '%s%sno divergence%s - %d comparisons, not one INSERT, UPDATE or DELETE needed\n' "$B" "$G" "$N" "$same"
	printf '   and the SQLite files: each one'"'"'s rows the cluster'"'"'s (the batch compared their dumps)\n'
else
	printf '%s%sdivergence%s - %d of %d comparisons need changes:\n' "$B" "$R" "$N" "$diff" $((same + diff))
	printf '%s\n' "$out" | grep 'FAIL C3 ' | sed 's/^ */   /'
fi
echo "done" > "${DEMO_DONE:?}"
sleep infinity
