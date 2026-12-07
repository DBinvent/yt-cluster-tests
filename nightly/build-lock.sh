#!/usr/bin/env bash
# [build-lock] The nightly's lock for the LAN, /tmp/nightly.lock (nightly.sh's while it runs, served
# at http://<this host>/build), taken away once nothing of the nightly runs - after a run that could
# not take it away itself (killed). Every 10 minutes, by cron:
#
#   */10 * * * * <this dir>/build-lock.sh >> <this dir>/state/build-lock.log 2>&1
#
# Busy, the lock stays, with a line `checked <time>: busy - <what>` (the newest only), so a reader
# sees it is looked after:
#   - a nightly*.sh here (a script run by sh or bash), or cargo here
#   - a docker build here (its client: a build on a docker host runs from here)
#   - on each docker host the lock names (its `hosts:` line): a container of the nightly's images
#     running, a docker build, or a docker client of another host at it (docker system dial-stdio:
#     ssh://<host> - a build or a run from here)
# A docker host not reached is said, and is not busy. Nothing busy: the lock goes (to
# /tmp/nightly.lock.lifted, the last one kept), unless a run took it anew meanwhile.
set -uo pipefail
LOCK="${BUILD_LOCK:-/tmp/nightly.lock}"
# the nightly's images: dbinvent/yt and sge, yt-*, yx*, rmc-*, sec-*
IMAGES='^(dbinvent/(yt|sge)|yt|yx|rmc-|sec-)'
[ -e "$LOCK" ] || exit 0
now() { date -u +%FT%TZ; }
first="$(head -1 "$LOCK" 2>/dev/null)"

# what of these runs: <ps -eo pid=,args=> on stdin -> a line each
SCRIPTS='$2 ~ /^(\/usr)?(\/bin\/)?(ba)?sh$/ && $3 ~ /(^|\/)nightly[^\/]*\.sh$/ { print "pid " $1 ": " $3 }'
CARGO='$2 ~ /(^|\/)cargo$/ { print "cargo pid " $1 }'
BUILDS='$2 ~ /(^|\/)docker(-buildx|-compose)?$/ && (" " $0 " ") ~ / (build|--build) / { print "docker build pid " $1 }
	$2 ~ /(^|\/)docker$/ && $3 == "system" && $4 == "dial-stdio" { print "docker client of another host, pid " $1 }'

busy=()
while IFS= read -r l; do [ -n "$l" ] && busy+=("$l"); done < <(ps -eo pid=,args= | awk "$SCRIPTS $CARGO $BUILDS")
notes=()
for h in $(sed -n 's/^hosts: *//p' "$LOCK" 2>/dev/null); do
	out="$(ssh -o BatchMode=yes -o ConnectTimeout=8 "$h" \
		"unset DOCKER_HOST; docker ps --format '{{.Image}} {{.Names}}' | sed 's/^/C /'; ps -eo pid=,args= | sed 's/^/P /'" 2>/dev/null)" \
		|| { notes+=("$h: not reached"); continue; }
	while IFS= read -r l; do [ -n "$l" ] && busy+=("$h: $l"); done < <(
		sed -n 's/^C //p' <<< "$out" | awk -v re="$IMAGES" '$1 ~ re { print "container " $2 " (" $1 ")" }'
		sed -n 's/^P //p' <<< "$out" | awk "$BUILDS")
done

if [ "${#busy[@]}" -gt 0 ]; then
	tmp="$(mktemp /tmp/nightly.lock.XXXXXX)"
	{ grep -v '^checked ' "$LOCK"; echo "checked $(now): busy - $(IFS=';'; echo "${busy[*]}")${notes[*]:+ (${notes[*]})}"; } > "$tmp"
	chmod 644 "$tmp"
	# the run's own lock, as read: not one taken anew meanwhile
	if [ "$(head -1 "$LOCK" 2>/dev/null)" = "$first" ]; then mv -f "$tmp" "$LOCK"; else mv -f "$tmp" "$tmp.dropped"; fi
	exit 0
fi
if [ "$(head -1 "$LOCK" 2>/dev/null)" = "$first" ]; then
	mv -f "$LOCK" "$LOCK.lifted"
	echo "$(now) lifted: nothing of the nightly runs - ${first}${notes[*]:+ (${notes[*]})}"
fi
