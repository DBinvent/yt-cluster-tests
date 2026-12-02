#!/usr/bin/env bash
# demo/lite/run.sh [sqlite]: demo 1's screen over the hier fixture -
# up (hier: 00_build.sh, 10_up.sh, 15_store.sh) and prepared (prepare.sh) first. One tmux window:
#
#   +--------+--------+--------+---------------+
#   | u1     | u2     | u3     | sl0, a SQLite |
#   | psql   | psql   | psql   | file's prompt |
#   +--------+--------+--------+---------------+
#   | the narrator             | the watch     |
#   +--------------------------+---------------+
#
# Each screen first says what it is for, then director.sh plays the smoke run, the batch run and the
# result in it (its header says how). The window closes at the end.
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; kind="${1:-sqlite}"
S="${DEMO_SESSION:-ytdemo}"; SOCK="${DEMO_SOCKET:-ytdemo}"
source "$H/../../hier/env.sh" >/dev/null 2>&1
set +euo pipefail
# a tmux server of its own (-L): another one already running would hand its panes its own environment
T() { tmux -L "$SOCK" "$@"; }
[ "$(rh "docker inspect -f '{{.State.Running}}' sl0 2>/dev/null")" = true ] || { echo "sl0 is not up: prepare.sh first"; exit 1; }
NARR="${DEMO_NARRATION:-${TMPDIR:-/tmp}/ytdemo.narration}"
for f in "$NARR" "$NARR.done" "$NARR.done.result" "$NARR.done.log"; do : > "$f"; done
# the screens' introductions: the director's marks, one file each (pane.sh)
INTRO="$NARR.intro.$$"; mkdir -p "$INTRO"
# what the panes and the director read, passed on in their commands: a pane's environment is the server's
PASS="DEMO_SESSION=$S DEMO_SOCKET=$SOCK DEMO_NARRATION=$NARR DEMO_INTRO=$INTRO DEMO_STATE=${DEMO_STATE:-${TMPDIR:-/tmp}/ytdemo.env}"
PASS="$PASS DEMO_DESC=${DEMO_DESC:-8} DEMO_LOAD_SEC=${DEMO_LOAD_SEC:-180} DEMO_ROWS=${DEMO_ROWS:-100000}"
PASS="$PASS DEMO_LITE_TX=${DEMO_LITE_TX:-100} DEMO_HOLD=${DEMO_HOLD:-6}"
T kill-session -t "$S" 2>/dev/null
T new-session -d -s "$S" -x "${COLUMNS:-220}" -y "${LINES:-56}" "$PASS bash $H/pane.sh u1"
T split-window -h -t "$S" "$PASS bash $H/pane.sh u2"
T split-window -h -t "$S" "$PASS bash $H/pane.sh u3"
T split-window -h -t "$S" "$PASS bash $H/pane.sh leaf"
T select-layout -t "$S" even-horizontal
T split-window -v -f -l 42% -t "$S" "$PASS bash $H/pane.sh narrator"
T split-window -h -l 40% -t "$S" "$PASS bash $H/pane.sh watch"
T set -t "$S" pane-border-status top >/dev/null
T set -t "$S" pane-border-format " #{pane_title} " >/dev/null
T set -t "$S" status off >/dev/null
# no frame stands out until the director frames the screen acting
T set -t "$S" pane-border-style "fg=colour240" >/dev/null
T set -t "$S" pane-active-border-style "fg=colour240" >/dev/null
i=0; for t in "u1 - PostgreSQL + ytserv" "u2 - PostgreSQL + ytserv" "u3 - PostgreSQL + ytserv" \
	"sl0 - a SQLite file, yt extension" "the narrator" "the watch"; do
	T select-pane -t "$S:0.$i" -T "$t"; i=$((i + 1)); done
( env $PASS bash "$H/director.sh" > "$NARR.director.log" 2>&1 & )
# attached from any terminal, a recorder's too - not nested in a tmux this one runs in
TMUX= T attach -t "$S"
