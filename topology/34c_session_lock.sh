#!/usr/bin/env bash
# [session-lock] The YT extension's session lock - ytproxy's rls mode without a key (yt-cluster
# secrets.md V1, P3a): yt_session_enter(role, claims) sets the role and the labac claims, both locked
# until yt_session_leave(code) with the one-time code it returned.
#
#   L1  entered: the role is the person's, the claims are set, the code is 64 hex digits
#   L2  entered: SET ROLE, RESET ROLE, DISCARD ALL, RESET ALL and a write of the claims refused,
#       the role still the person's
#   L3  left with the code: ytproxy's login again, no claims, DISCARD ALL taken
#   L4  a role changed by set_config('role', ...) ends the session at its next statement
#   L5  a wrong code ends the session
#   L6  unentered, nobody writes the claims
#   L7  a role not granted yt_session_enter cannot call it
#   L8  a role changed inside a loop, its query a cached plan, ends the session before it runs
#       (the review of 2026-11-26: the post-parse check alone missed a cached plan)
#   L9  yt_session_enter refused inside a transaction block
#   L10 claims set for a role (ALTER ROLE ... IN DATABASE ... SET) are refused: its new session has none
#
# A login is played by SET SESSION AUTHORIZATION from a superuser: the session user is then the
# probe's, as ytproxy's own login would be.
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== session lock: a connection entered for one person =="
N="${NODES[0]}"
P=yt_lock_proxy; S=yt_lock_sales
cleanup() { q "$N" "drop role if exists $P; drop role if exists $S;" >/dev/null 2>&1 || true; }
trap cleanup EXIT
q "$N" "drop role if exists $P; drop role if exists $S; create role $S; create role $P;
        grant $S to $P; grant execute on function yt_session_enter(text, text) to $P;" >/dev/null
# psql <sql>: one session, every statement run whatever the one before did; its output and errors
session() { printf '%s\n' "\\set VERBOSITY terse" "$1" | rh "docker exec -i -u postgres $N psql -X -tA -d $YX_DB 2>&1" 2>&1 || true; }
CLAIMS='{"ids":{"dept:select":["7"]},"any":[],"levels":{"sal":3}}'

out="$(session "SET SESSION AUTHORIZATION $P;
SELECT yt_session_enter('$S', '$CLAIMS') AS code \\gset
SELECT 'L1:' || length(:'code') || ':' || current_user || ':' || (current_setting('yt_cluster.labac_subject')::jsonb -> 'levels' ->> 'sal');
SET ROLE $P;
RESET ROLE;
DISCARD ALL;
RESET ALL;
SELECT set_config('yt_cluster.labac_subject', '{}', false);
SELECT 'L2:' || current_user;
SELECT yt_session_leave(:'code');
SELECT 'L3:' || current_user || ':' || current_setting('yt_cluster.labac_subject') || ':';
DISCARD ALL;
SELECT 'L3b:discarded';")"
check "L1 entered: the person's role, its claims, a code of 64" "L1:64:$S:3" "$(printf '%s\n' "$out" | grep '^L1:' | head -1)"
# the extension names what it refuses: the setting (role, for SET ROLE and RESET ROLE alike), DISCARD, RESET ALL
check "L2 SET ROLE and RESET ROLE refused while entered" "2" "$(printf '%s\n' "$out" | grep -c 'role is refused while the session is entered' || true)"
for what in "DISCARD" "RESET ALL"; do
	case "$out" in *"$what is refused while the session is entered"*) ok "L2 $what refused while entered" ;;
		*) bad "L2 $what not refused: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)" ;; esac
done
case "$out" in *"set by yt_session_enter only"*) ok "L2 the claims not written while entered" ;; *) bad "L2 the claims written while entered" ;; esac
check "L2 the role still the person's" "L2:$S" "$(printf '%s\n' "$out" | grep '^L2:' | head -1)"
check "L3 left: ytproxy's login, no claims" "L3:$P::" "$(printf '%s\n' "$out" | grep '^L3:' | head -1)"
check "L3 DISCARD ALL taken once left" "L3b:discarded" "$(printf '%s\n' "$out" | grep '^L3b:' | head -1)"

out="$(session "SET SESSION AUTHORIZATION $P;
SELECT length(yt_session_enter('$S', '$CLAIMS'));
SELECT set_config('role', '$P', false);
SELECT 'L4:still here';")"
case "$out" in *"the role changed while the session was entered"*) ok "L4 a role changed by set_config ends the session" ;;
	*) bad "L4 not ended: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)" ;; esac
[ -z "$(printf '%s\n' "$out" | grep '^L4:')" ] && ok "L4 nothing ran after it" || bad "L4 a statement ran after the role changed"

out="$(session "SET SESSION AUTHORIZATION $P;
SELECT length(yt_session_enter('$S', '$CLAIMS'));
SELECT yt_session_leave('00');
SELECT 'L5:still here';")"
case "$out" in *"not the code this session was entered with"*) ok "L5 a wrong code ends the session" ;; *) bad "L5 a wrong code taken: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)" ;; esac
[ -z "$(printf '%s\n' "$out" | grep '^L5:')" ] && ok "L5 nothing ran after it" || bad "L5 a statement ran after a wrong code"

out="$(session "SET SESSION AUTHORIZATION $P;
SET yt_cluster.labac_subject = '$CLAIMS';
SELECT 'L6:' || current_setting('yt_cluster.labac_subject') || ':';")"
case "$out" in *"set by yt_session_enter only"*) ok "L6 unentered, the claims refused" ;; *) bad "L6 the claims written unentered" ;; esac
check "L6 no claims" "L6::" "$(printf '%s\n' "$out" | grep '^L6:' | head -1)"

out="$(session "SET SESSION AUTHORIZATION $S;
SELECT yt_session_enter('$S', '$CLAIMS');")"
case "$out" in *"permission denied"*) ok "L7 a role not granted yt_session_enter cannot enter" ;; *) bad "L7 entered without the grant: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)" ;; esac
# the probe table readable by the person's role too: the loop reads it as that role first, then as
# the login's once the role is changed under the lock (the nightly of 2026-11-27: granted to the
# login alone, the loop's first read failed before the change)
out="$(session "CREATE TABLE IF NOT EXISTS public.yt_lock_probe (n int); GRANT SELECT ON public.yt_lock_probe TO $P, $S;
SET SESSION AUTHORIZATION $P;
SELECT length(yt_session_enter('$S', '$CLAIMS'));
DO \$\$ BEGIN FOR i IN 1..2 LOOP IF i = 2 THEN PERFORM set_config('role', '$P', false); END IF;
  PERFORM count(*) FROM public.yt_lock_probe; END LOOP; RAISE NOTICE 'L8:ran'; END \$\$;
SELECT 'L8:still here';")"
q "$N" "DROP TABLE IF EXISTS public.yt_lock_probe;" >/dev/null 2>&1 || true
case "$out" in *"the role changed while the session was entered"*) ok "L8 a role changed in a loop ends the session at its cached plan" ;;
	*) bad "L8 not ended: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)" ;; esac
case "$out" in *"L8:ran"*|*"L8:still here"*) bad "L8 the loop or a statement after it ran" ;; *) ok "L8 nothing ran as the other role" ;; esac

out="$(session "SET SESSION AUTHORIZATION $P;
BEGIN;
SELECT yt_session_enter('$S', '$CLAIMS');
ROLLBACK;
SELECT 'L9:' || current_user;")"
case "$out" in *"outside a transaction block only"*) ok "L9 yt_session_enter refused inside a transaction block" ;; *) bad "L9 entered inside a transaction block" ;; esac
check "L9 the session still ytproxy's login" "L9:$P" "$(printf '%s\n' "$out" | grep '^L9:' | head -1)"

# a role's own setting applies at its login: the superuser's in this database, for one new session
# (SET SESSION AUTHORIZATION applies none), and reset at once
q "$N" "ALTER ROLE postgres IN DATABASE $YX_DB SET yt_cluster.labac_subject = '$CLAIMS';" >/dev/null 2>&1 || true
out="$(session "SELECT 'L10:' || current_setting('yt_cluster.labac_subject') || ':';")"
q "$N" "ALTER ROLE postgres IN DATABASE $YX_DB RESET yt_cluster.labac_subject;" >/dev/null 2>&1 || true
check "L10 claims set for a role are none in its session" "L10::" "$(printf '%s\n' "$out" | grep '^L10:' | head -1)"
summary
