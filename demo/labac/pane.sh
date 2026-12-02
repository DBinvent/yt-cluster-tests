#!/usr/bin/env bash
# demo/labac/pane.sh <operator|manager1|manager2|boss|behind>: one screen of demo 3. Blank until the
# director introduces it ($DEMO_INTRO/<role>.show) - it says who it is and what its client is - then,
# at $DEMO_INTRO/<role>.go, psql through ytproxy as that person; `behind` is a shell for show.sh.
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; role="$1"; I="${DEMO_INTRO:?}"
export LABAC_FIXTURE="$H/fixture.sh"
source "$H/../../labac/env.sh" >/dev/null 2>&1; set +euo pipefail
B=$'\e[1m'; C=$'\e[36m'; N=$'\e[0m'
client="Its client: ${C}psql${N} through ${C}ytproxy${N}, signed in with its labac token - your app's connection would be the same."
case "$role" in
	operator) desc="${B}operator${N} - department dept1, level 1: enters documents.

$client" ;;
	manager1) desc="${B}manager1${N} - department dept1, level 2: the same department as the operator, a level higher.

$client" ;;
	manager2) desc="${B}manager2${N} - department dept2, level 2: the other department.

$client" ;;
	boss) desc="${B}boss${N} - department dept2, and reads every department (the label scope = all), level 3.

$client" ;;
	behind) desc="" ;;
esac
clear
until [ -e "$I/$role.show" ] || [ -e "$I/$role.go" ]; do sleep 0.2; done
[ -e "$I/$role.go" ] || printf '\n%s\n' "$desc" | fold -s -w "$(( $(tput cols 2>/dev/null || echo 80) - 1 ))"
until [ -e "$I/$role.go" ]; do sleep 0.2; done
clear
case "$role" in
	behind)
		rc="$LX_RUN/behind.rc"
		printf 'show() { bash %q "$@"; }\nPS1=%q\n' "$H/show.sh" '\[\e[1m\]behind$\[\e[0m\] ' > "$rc"
		exec bash --rcfile "$rc" -i ;;
	*) exec "${YX_SSH[@]}" -t "$YX_HOST" "docker exec -it -e PGPASSWORD=$LX_APP_PW -e PSQLRC=/demo/$role.psqlrc $LX_PG \
		psql -q -h u1 -p 6432 -U $LX_APP_USER -d yxhier -v 'PROMPT1=$role=> ' -v 'PROMPT2=$role-> ' -P pager=off" ;;
esac
