#!/usr/bin/env bash
# demo/lite/pane.sh <u1|u2|u3|leaf|narrator|watch>: one screen of the demo. It starts blank; when the
# director introduces it ($DEMO_INTRO/<role>.show) it says what it is and who its client is; when the
# director starts the run ($DEMO_INTRO/<role>.go) the text goes - the pane's title stays - and its
# program starts: a node's psql, the smoke leaf's SQLite prompt, the narrator, the watch.
source "$(dirname "${BASH_SOURCE[0]}")/../../hier/env.sh" >/dev/null 2>&1
set +euo pipefail
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; role="$1"; I="${DEMO_INTRO:?}"
B=$'\e[1m'; C=$'\e[36m'; N=$'\e[0m'
case "$role" in
	u1) desc="${B}u1${N} - a YT Cluster node: PostgreSQL 18 with ytserv beside it.

Its client: ${C}psql${N} - your app's connection would be the same." ;;
	u2) desc="${B}u2${N} - another node of the same cluster. The same as u1: it takes writes too - there is no primary." ;;
	u3) desc="${B}u3${N} - a third node, the same again. Every row is on all three." ;;
	leaf) desc="${B}sl0${N} - a SQLite file on a device: an app's own database, with the ${C}yt${N} extension loaded.

Its client: a ${C}SQLite${N} prompt - your app's code would be the same SQL. Its writes go up to the cluster; the cluster's rows come down." ;;
	narrator) desc="${B}the narrator${N} - what each step does, and what to expect on the other screens." ;;
	watch) desc="${B}the watch${N} - each table's rows on u1, u2, u3 and in the file: ${B}same${N} when they agree." ;;
esac
clear
until [ -e "$I/$role.show" ] || [ -e "$I/$role.go" ]; do sleep 0.2; done
# wrapped to the screen's width, at the spaces - read now, the window's layout long done
[ -e "$I/$role.go" ] || printf '\n%s\n' "$desc" | fold -s -w "$(( $(tput cols 2>/dev/null || echo 80) - 1 ))"
until [ -e "$I/$role.go" ]; do sleep 0.2; done
clear
case "$role" in
	u1|u2|u3) exec "${YX_SSH[@]}" -t "$YX_HOST" "docker exec -it -u postgres $role psql -X -q -d $YX_DB -v 'PROMPT1=$role=# ' -v 'PROMPT2=$role-# ' -P pager=off" ;;
	leaf) exec "${YX_SSH[@]}" -t "$YX_HOST" "docker exec -it sl0 python3 /usr/local/bin/sqlite-prompt /var/lib/ytt/leaf.db sl0" ;;
	narrator) exec tail -n +1 -f "${DEMO_NARRATION:?}" ;;
	watch) exec bash "$H/watch.sh" ;;
esac
