#!/usr/bin/env bash
# demo/labac/run.sh: demo 3's screen - prepare.sh run first. Four
# people, each psql through ytproxy, in one tmux window; a second window looks behind them (show.sh).
# The status line says each step and what to expect.
#
#   +---------------------------+---------------------------+
#   | operator  - dept1, sal 1  | manager1  - dept1, sal 2  |
#   +---------------------------+---------------------------+
#   | manager2  - dept2, sal 2  | boss  - dept2 + all, sal 3|
#   +---------------------------+---------------------------+
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="${DEMO_SESSION:-ytdemo3}"; SOCK="${DEMO_SOCKET:-ytdemo3}"
STATE="${DEMO_STATE:-${TMPDIR:-/tmp}/ytdemo3.env}"
[ -s "$STATE" ] || { echo "no $STATE: prepare.sh first"; exit 1; }
source "$STATE"
T() { tmux -L "$SOCK" "$@"; }
INTRO="$LX_RUN/intro.$$"; mkdir -p "$INTRO"
PASS="DEMO_SESSION=$S DEMO_SOCKET=$SOCK DEMO_STATE=$STATE DEMO_INTRO=$INTRO"
T kill-session -t "$S" 2>/dev/null
T new-session -d -s "$S" -x "${COLUMNS:-220}" -y "${LINES:-56}" "$PASS bash $H/pane.sh operator"
T split-window -v -t "$S:0.0" "$PASS bash $H/pane.sh manager2"
T split-window -h -t "$S:0.0" "$PASS bash $H/pane.sh manager1"
T split-window -h -t "$S:0.2" "$PASS bash $H/pane.sh boss"
T new-window -d -t "$S:1" "$PASS bash $H/pane.sh behind"
for w in 0 1; do
	T set -t "$S:$w" pane-border-status top >/dev/null 2>&1
done
T set -t "$S" pane-border-status top >/dev/null
T set -t "$S" pane-border-format " #{pane_title} " >/dev/null
T set -t "$S" status off >/dev/null
T set -t "$S" pane-border-style "fg=colour240" >/dev/null
T set -t "$S" pane-active-border-style "fg=colour240" >/dev/null
i=0; for t in "operator - dept1, level 1" "manager1 - dept1, level 2" "manager2 - dept2, level 2" "boss - dept2 and every department, level 3"; do
	T select-pane -t "$S:0.$i" -T "$t"; i=$((i + 1)); done
T select-pane -t "$S:1.0" -T "behind the screens"
( env $PASS bash "$H/director.sh" > "$LX_RUN/director.log" 2>&1 & )
TMUX= T attach -t "$S"
