#!/usr/bin/env bash
# demo/labac/director.sh: plays demo 3 in the screens run.sh made, after the demo's storyboard:
#
#   the four people, one by one - each framed green while it says who it is
#   the mapping, in the second window: the provider's long list of groups, signon's few rules to one
#     access group, labac's two entries, the encrypted column, what each person became
#   the operator writes a row: manager1 and the boss see it, manager2 does not; EXPLAIN shows what
#     ytproxy added to manager2's query; a level above: manager1's row, the operator does not see it
#   the PDF: the operator stores it, ytproxy seals it; the boss reads it back through pdftotext; the
#     node itself holds an envelope
#   the result: each person's rows, framed yellow
#
# The status line says each step and what to expect; the screen acting is framed green.
I="${DEMO_INTRO:?}"; S="${DEMO_SESSION:-ytdemo3}"; SOCK="${DEMO_SOCKET:-ytdemo3}"
T() { tmux -L "$SOCK" "$@"; }
OP=0; M1=1; M2=2; BOSS=3
say() { T set -t "$S" status-style "bg=colour236,fg=colour229,bold" >/dev/null; T set -t "$S" status-left " $* " >/dev/null; }
act() { T set -t "$S" pane-active-border-style "fg=${2:-green},bold" >/dev/null; T select-window -t "$S:0"; T select-pane -t "$S:0.$1"; }
typed() { # typed <window.pane> <text>
	local p="$1" t="$2" i ch
	for ((i = 0; i < ${#t}; i++)); do
		ch="${t:$i:1}"; [ "$ch" = ";" ] && ch='\;'
		T send-keys -t "$S:$p" -l "$ch"; sleep 0.012
	done
	sleep 0.3; T send-keys -t "$S:$p" Enter
}
Q="select id, dept, sal, title from docs order by id;"

T set -t "$S" status on >/dev/null; T set -t "$S" status-position bottom >/dev/null
# the status line is the narration alone: no window list (window options, for both windows)
T set -t "$S" status-right "" >/dev/null; T setw -g window-status-format "" >/dev/null
T setw -g window-status-current-format "" >/dev/null; T set -t "$S" status-left-length 220 >/dev/null
say "Four people, one table - each sees what its department and level allow"
sleep 1
for x in "$OP operator 3" "$M1 manager1 2.5" "$M2 manager2 2.5" "$BOSS boss 3"; do
	set -- $x; act "$1"; touch "$I/$2.show"; sleep "$3"
done
for r in operator manager1 manager2 boss behind; do touch "$I/$r.go"; done
# psql's greeting off the screens (it comes after the person's psqlrc, which turns quiet off)
sleep 1.5; for p in $OP $M1 $M2 $BOSS; do T send-keys -t "$S:0.$p" C-l; done; sleep 0.3

say "1. The mapping: many groups at the identity provider -> 4 rules -> one access group, a label, levels"
T select-window -t "$S:1"; typed 1.0 "show mapping"; sleep 9
T select-window -t "$S:0"

say "2. The operator writes a row in dept1, level 1 - expect: manager1 and the boss see it, manager2 does not"
act $OP; typed 0.$OP "insert into docs (id, dept, sal, title) values (10, 'dept1', 1, 'monthly report');"; sleep 1.5
act $M1; typed 0.$M1 "$Q"; sleep 1.6
act $BOSS; typed 0.$BOSS "$Q"; sleep 1.6
act $M2; typed 0.$M2 "$Q"; sleep 2

say "3. The same query from manager2 - what ytproxy sent: the department and the level added to it"
typed 0.$M2 "explain (costs off) select id, title from docs;"; sleep 3.5

say "4. manager1 writes a row at level 2 - expect: the operator (level 1) does not see it"
act $M1; typed 0.$M1 "insert into docs (id, dept, sal, title) values (11, 'dept1', 2, 'salary review');"; sleep 1.5
act $OP; typed 0.$OP "$Q"; sleep 2
act $BOSS; typed 0.$BOSS "$Q"; sleep 2

say "5. A PDF, stored as binary - ytproxy seals it on the way in (the store's key), opens it on the way out"
act $OP; typed 0.$OP "\\set pdf \`pdfhex /demo/header.pdf\`"; sleep 0.8
typed 0.$OP "insert into docs (id, dept, sal, title, file) values (12, 'dept1', 1, 'header', :'pdf');"; sleep 1.5
act $BOSS; typed 0.$BOSS "select file from docs where id = 12 \\g (format=unaligned tuples_only=on) | pdf2text"; sleep 3
act $M2; typed 0.$M2 "select id, title from docs where id = 12;"; sleep 2
say "5. ... and on the node itself, not through ytproxy: only the envelope - the database never holds the plain file"
T select-window -t "$S:1"; T send-keys -t "$S:1.0" C-l; typed 1.0 "show node"; sleep 5
T select-window -t "$S:0"

say "6. The result: one table, one access group - each person's rows by its department and level"
for p in $OP $M1 $M2 $BOSS; do act "$p" yellow; typed 0.$p "select count(*) as my_rows from docs;"; sleep 1.2; done
sleep 4
T kill-session -t "$S"
