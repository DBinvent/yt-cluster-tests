#!/usr/bin/env bash
# demo/approvals/run.sh: demo 2's screen - prepare.sh run first
# (its $DEMO_DIR/env). One tmux window, six screens; the status line at the bottom says each step and
# what to expect:
#
#   +--------------------+--------------------+--------------------+
#   | config             | identity provider  | join               |
#   +--------------------+--------------------+--------------------+
#   | pat - requests     | the approvers      | rppd - the queue's |
#   |                    |                    | consumer           |
#   +--------------------+--------------------+--------------------+
#
# Each screen first says what it is for, then director.sh plays the scenes in it (its header says
# how). The window closes at the end.
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="${DEMO_SESSION:-ytdemo2}"; SOCK="${DEMO_SOCKET:-ytdemo2}"; D="${DEMO_DIR:?}"
[ -s "$D/env" ] || { echo "no $D/env: prepare.sh first"; exit 1; }
T() { tmux -L "$SOCK" "$@"; }
INTRO="$D/intro.$$"; mkdir -p "$INTRO"
PASS="DEMO_SESSION=$S DEMO_SOCKET=$SOCK DEMO_DIR=$D DEMO_INTRO=$INTRO"
T kill-session -t "$S" 2>/dev/null
T new-session -d -s "$S" -x "${COLUMNS:-220}" -y "${LINES:-56}" "$PASS bash $H/pane.sh config"
T split-window -v -t "$S:0.0" "$PASS bash $H/pane.sh request"
T split-window -h -l 67% -t "$S:0.0" "$PASS bash $H/pane.sh idp"
T split-window -h -l 50% -t "$S:0.1" "$PASS bash $H/pane.sh join"
T split-window -h -l 67% -t "$S:0.3" "$PASS bash $H/pane.sh approvals"
T split-window -h -l 50% -t "$S:0.4" "$PASS bash $H/pane.sh rppd"
T set -t "$S" pane-border-status top >/dev/null
T set -t "$S" pane-border-format " #{pane_title} " >/dev/null
T set -t "$S" status off >/dev/null
T set -t "$S" pane-border-style "fg=colour240" >/dev/null
T set -t "$S" pane-active-border-style "fg=colour240" >/dev/null
i=0; for t in "config - the rules, as data" "the identity provider (mock OIDC)" "join - first sign-ins" \
	"pat - puts requests" "the approvers - ann bob rae vic bea" "rppd - the queue's consumer"; do
	T select-pane -t "$S:0.$i" -T "$t"; i=$((i + 1)); done
( env $PASS bash "$H/director.sh" > "$D/director.log" 2>&1 & )
TMUX= T attach -t "$S"
