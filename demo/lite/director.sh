#!/usr/bin/env bash
# demo/lite/director.sh: plays demo 1 in the panes run.sh made (DEMO_SOCKET, DEMO_SESSION):
#
#   the screens, one by one - each framed green while it says what it is and who its client is
#   the smoke run - single commands, one screen at a time, the screen acting framed green: u1 writes
#     a row, u2 and u3 read it; the SQLite file sl0 asks to join, is approved, pulls the row; it
#     writes one, u1 reads it; u3 writes one, the file reads it. The narrator says each step and
#     what to expect, before the screen that shows it.
#   the batch run - the same as a batch: hier/87_load.sh (pgbench on the nodes, three more SQLite
#     files joining during it, each with its own load, every copy compared), the panes turned
#     into live views.
#   the result - diff-data between the nodes, its screen framed yellow: no divergence, or which.
#
# A wait with nothing to watch - the approval taking effect, the batch, diff-data at work - runs with
# the status line green, ">> fast-forward": rec/cut.py speeds each such stretch up to a few seconds,
# and the viewer sees that it did. The screen that changes meanwhile is framed.
#
# Needs prepare.sh run first (the demo table, sl0 waiting: $DEMO_STATE).
source "$(dirname "${BASH_SOURCE[0]}")/../../hier/env.sh" >/dev/null 2>&1
source "$(dirname "${BASH_SOURCE[0]}")/../../topology/skv_lib.sh" >/dev/null 2>&1
set +euo pipefail
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="${DEMO_SESSION:-ytdemo}"; SOCK="${DEMO_SOCKET:-ytdemo}"; NARR="${DEMO_NARRATION:?}"
STATE="${DEMO_STATE:-${TMPDIR:-/tmp}/ytdemo.env}"; DONE="${DEMO_DONE:-$NARR.done}"
source "$STATE"   # LU FP UL
T() { tmux -L "$SOCK" "$@"; }
U1=0; U2=1; U3=2; LEAF=3; NARRATOR=4; WATCH=5

I="${DEMO_INTRO:?}"
say() { printf '%b\n' "$*" >> "$NARR"; }
# the status line: its colour is what rec/cut.py reads - dark: as recorded; green: fast-forward
normal() { T set -t "$S" status-style "bg=colour235,fg=colour245" >/dev/null; T set -t "$S" status-left "" >/dev/null; }
fast() { T set -t "$S" status-style "bg=colour28,fg=colour231,bold" >/dev/null; T set -t "$S" status-left " >> fast-forward " >/dev/null; }
step() { say ""; say "\e[1m$*\e[0m"; }
expect() { say "   \e[36mexpect:\e[0m $*"; }
# act <pane> [colour]: that screen framed - the one acting, or the one to look at
act() { T set -t "$S" pane-active-border-style "fg=${2:-green},bold" >/dev/null; T select-pane -t "$S:0.$1"; }
# typed <pane> <text>: typed in, as a person would, then Enter
typed() {
	local p="$1" t="$2" i
	local ch
	for ((i = 0; i < ${#t}; i++)); do
		ch="${t:$i:1}"
		# a lone ";" is tmux's own command separator: escaped, it is typed
		[ "$ch" = ";" ] && ch='\;'
		T send-keys -t "$S:0.$p" -l "$ch"; sleep 0.015
	done
	sleep 0.4; T send-keys -t "$S:0.$p" Enter
}
leaf_rows() { rh "docker exec sl0 python3 -c 'import sqlite3; print(sqlite3.connect(\"/var/lib/ytt/leaf.db\").execute(\"select count(*) from demo\").fetchone()[0])'" 2>/dev/null; }
leaf_st() { rh "docker exec sl0 cat /var/lib/ytt/w/status 2>/dev/null" | sed -n "s/^$1=//p"; }
# until_ok <seconds> <command...>: until it succeeds - the command run again each second, so what it
# reads is read again (a "$(...)" in its arguments would be read once, before the first try)
until_ok() { local n="$1"; shift; for _ in $(seq 1 "$n"); do "$@" && return 0; sleep 1; done; return 1; }
leaf_has() { [ "$(leaf_rows)" -ge "$1" ] 2>/dev/null; }
node_has() { [ "$(q "$1" "select count(*) from demo")" -ge "$2" ] 2>/dev/null; }

# the screens, one by one
T set -t "$S" status on >/dev/null; T set -t "$S" status-position bottom >/dev/null
T set -t "$S" status-right "" >/dev/null; T set -t "$S" window-status-format "" >/dev/null
T set -t "$S" window-status-current-format "" >/dev/null; T set -t "$S" status-left-length 40 >/dev/null; normal
sleep 1
for x in "$U1 u1 3" "$U2 u2 2.5" "$U3 u3 2" "$LEAF leaf 4" "$NARRATOR narrator 2.5" "$WATCH watch 2.5"; do
	set -- $x; act "$1"; touch "$I/$2.show"; sleep "$3"
done
for r in u1 u2 u3 leaf narrator watch; do touch "$I/$r.go"; done
sleep 1.5
step "Smoke run - single commands, one screen at a time"

step "1. u1 writes one row"
say "   one transaction, committed on u1, u2 and u3 at once (two-phase commit: yt_complete)"
act $U1; typed $U1 "begin; insert into demo values (1, 'u1', 'hello from u1'); select yt_complete(true); commit;"
sleep 2
expect "u2 and u3 hold it already - no copy job, no lag"
sleep 2; act $U2; typed $U2 "select * from demo;"; sleep 2.5
act $U3; typed $U3 "select * from demo;"; sleep 2.5

step "2. a SQLite file asks to join"
say "   its app linked it to the cluster; the cluster holds it until an operator approves its key"
act $LEAF; typed $LEAF "select count(*) from demo;"; sleep 2
expect "0 - it is not let in yet"
sleep 2
say "   the operator, on a node:  \e[32mytctl --skv-approve ${LU:0:8}... --fingerprint ${FP:0:18}...\e[0m"
act $NARRATOR
fast
o="$(yx "$UL" --skv-approve "$LU" --fingerprint "$FP" --yes)"
case "$o" in *"Approved - "*) say "   approved" ;; *) say "   \e[31mthe approval failed:\e[0m $(echo "$o" | tail -1)" ;; esac
expect "the file pulls what the cluster holds - row 1 comes down"
act $WATCH; until_ok 120 leaf_has 1
normal
act $LEAF; typed $LEAF "select * from demo;"; sleep 2.5

step "3. the app writes into its SQLite file"
act $LEAF; typed $LEAF "insert into demo values (2, 'sl0', 'hello from the SQLite file');"; sleep 2
expect "it goes up - every cluster node holds it"
until_ok 60 node_has u1 2
act $U1; typed $U1 "select * from demo;"; sleep 2.5

step "4. a node writes - u3"
act $U3; typed $U3 "begin; insert into demo values (3, 'u3', 'hello from u3'); select yt_complete(true); commit;"; sleep 2
expect "it comes down to the SQLite file"
until_ok 60 leaf_has 3
act $LEAF; typed $LEAF "select * from demo;"; sleep 4

step "Batch run - now a batch of the same"
say "   pgbench on u1, u2 and u3 for ${DEMO_LOAD_SEC:-180} s; three more SQLite files (sl1, sl2, sl3) join during it,"
say "   each approved, each writing ${DEMO_LITE_TX:-100} transactions of its own; then every copy is compared."
say "   The screens turn into live views: each node's transactions a second and rows by writer."
sleep 6
for i in $U1 $U2 $U3; do T respawn-pane -k -t "$S:0.$i" "bash $H/node.sh u$((i + 1))"; done
T respawn-pane -k -t "$S:0.$LEAF" "bash $H/leaves.sh sqlite"
T select-pane -t "$S:0.$LEAF" -T "the leaves: sl1 sl2 sl3, SQLite files"
T select-pane -t "$S:0.$NARRATOR" -T "the batch"
T respawn-pane -k -t "$S:0.$NARRATOR" "DEMO_DONE=$DONE DEMO_LOAD_SEC=${DEMO_LOAD_SEC:-180} DEMO_ROWS=${DEMO_ROWS:-100000} DEMO_LITE_TX=${DEMO_LITE_TX:-100} bash $H/story.sh sqlite"
sleep 1; fast; act $WATCH
until_ok 3600 test -s "$DONE"
normal; act $NARRATOR; sleep 2.5

# the result: diff-data between the nodes, its screen framed yellow
T respawn-pane -k -t "$S:0.$WATCH" "DEMO_DONE=$DONE.result bash $H/result.sh"
T select-pane -t "$S:0.$WATCH" -T "the result"
act $WATCH yellow; fast
until_ok 600 test -s "$DONE.result"
normal
sleep "${DEMO_HOLD:-6}"
T kill-session -t "$S"
