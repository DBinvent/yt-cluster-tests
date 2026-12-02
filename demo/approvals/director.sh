#!/usr/bin/env bash
# demo/approvals/director.sh: plays demo 2 in the screens run.sh made (DEMO_SOCKET, DEMO_SESSION), after
# the demo's storyboard:
#
#   the screens, one by one - each framed green while it says what it is and who its client is
#   1 the rules: the provider's groups -> labac groups -> levels on the queue `pay`
#   2 the sign-ins: every person's path - the provider's token, signon's check, the account, the rule
#     matched, the level, the etcd login
#   3 pat's request waits; 4 votes that do not count, one that does; 5 the second approval lets it
#     through - rppd's function prints; 6 a veto, its override, the release; 7 no way around the
#     count; 8 the mapping in full, the config screen zoomed
#
# The status line says each step and what to expect, before the screen that shows it; the screen
# acting is framed green, the one with the outcome yellow. A wait with nothing to watch runs with the
# status line green, ">> fast-forward": rec/cut.py speeds it up.
D="${DEMO_DIR:?}"; I="${DEMO_INTRO:?}"
S="${DEMO_SESSION:-ytdemo2}"; SOCK="${DEMO_SOCKET:-ytdemo2}"
T() { tmux -L "$SOCK" "$@"; }
CONFIG=0; IDP=1; JOIN=2; REQ=3; VOTES=4; RPPD=5
# the status line: the narration; dark - as recorded, green - fast-forward (what rec/cut.py reads)
say() { T set -t "$S" status-style "bg=colour236,fg=colour229,bold" >/dev/null; T set -t "$S" status-left " $* " >/dev/null; }
fast() { T set -t "$S" status-style "bg=colour28,fg=colour231,bold" >/dev/null; T set -t "$S" status-left " >> fast-forward " >/dev/null; }
act() { T set -t "$S" pane-active-border-style "fg=${2:-green},bold" >/dev/null; T select-pane -t "$S:0.$1"; }
typed() {
	local p="$1" t="$2" i ch
	for ((i = 0; i < ${#t}; i++)); do
		ch="${t:$i:1}"; [ "$ch" = ";" ] && ch='\;'
		T send-keys -t "$S:0.$p" -l "$ch"; sleep 0.012
	done
	sleep 0.3; T send-keys -t "$S:0.$p" Enter
}
until_ok() { local n="$1"; shift; for _ in $(seq 1 $((n * 5))); do "$@" && return 0; sleep 0.2; done; return 1; }
released() { grep -q "payment .*$1 approved" "$D/rppd.out"; }

T set -t "$S" status on >/dev/null; T set -t "$S" status-position bottom >/dev/null
T set -t "$S" status-right "" >/dev/null; T set -t "$S" window-status-format "" >/dev/null
T set -t "$S" window-status-current-format "" >/dev/null; T set -t "$S" status-left-length 220 >/dev/null
say "Six screens - each says what it is"
sleep 1
for x in "$CONFIG config 3" "$IDP idp 3" "$JOIN join 3" "$REQ request 2.5" "$VOTES approvals 3" "$RPPD rppd 2.5"; do
	set -- $x; act "$1"; touch "$I/$2.show"; sleep "$3"
done
for r in config idp join request approvals rppd; do touch "$I/$r.go"; done
sleep 1

say "1. Who may approve is data: the provider's groups -> labac groups -> a level on the queue pay"
act $CONFIG; typed $CONFIG "apv show rules"; sleep 4.5

say "2. Each person signs in once - expect: a token with its groups, the rule it matches, its level, an etcd login"
for who in pat ann bob rae vic bea; do
	act $JOIN; typed $JOIN "apv signin $who"; sleep 0.4
	act $IDP; sleep 0.8
	act $JOIN; sleep 1.3
done

say "3. They log in to etcd - signon's accounts; each session kept, and every command of that person uses it"
act $REQ; typed $REQ "login pat"; sleep 1.2
act $VOTES; typed $VOTES "login rae ann bob vic bea root"; sleep 2.5

say "3. pat puts a payment, as pat - expect: it waits for 2 approvals; rppd gets nothing yet"
act $REQ; typed $REQ "pat put k1 pay 5000 to ACME"; sleep 1.8
act $VOTES; typed $VOTES "state k1"; sleep 1.6
act $RPPD; sleep 1.2

say "4. Votes - only a level that may approve counts, each account once; a requester cannot approve"
act $VOTES
for v in "rae vote k1 recommend" "rae vote k1 approve" "ann vote k1 approve" "ann vote k1 approve" "pat vote k1 approve" "state k1"; do
	typed $VOTES "$v"; sleep 1.1
done

say "5. bob approves: 2 of 2 - expect: the payment goes into the queue, rppd's function runs"
typed $VOTES "bob vote k1 approve"; sleep 0.6
act $RPPD yellow; until_ok 20 released k1; sleep 4.5

say "6. A veto stops a request - only a higher level lifts it"
act $REQ; typed $REQ "pat put k2 pay 900 to Initech"; sleep 1.3
act $VOTES
for v in "ann vote k2 approve" "vic vote k2 veto" "bob vote k2 approve" "state k2" "bea vote k2 override" "ann vote k2 approve"; do
	typed $VOTES "$v"; sleep 1.1
done
typed $VOTES "bob vote k2 approve"; sleep 0.6
act $RPPD yellow; until_ok 20 released k2; sleep 3

say "7. No way around the count - not in a transaction, not by root deleting the votes"
act $VOTES; typed $VOTES "pat txn k3"; sleep 1.5
typed $VOTES "root delrange /approval/"; sleep 2

say "8. The mapping in full: provider groups -> signon rules -> labac levels - three tables, no code"
act $CONFIG; T send-keys -t "$S:0.$CONFIG" C-l; T resize-pane -Z -t "$S:0.$CONFIG"
typed $CONFIG "apv show all"; sleep 7
T resize-pane -Z -t "$S:0.$CONFIG"; sleep 0.5
T kill-session -t "$S"
