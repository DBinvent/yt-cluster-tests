#!/usr/bin/env bash
# [doors] Who may change the cluster from a node (yt-cluster secrets.md A1):
#
#   D1  a role without UPDATE on yt_config: yt_info's commands that change the cluster - J!: (sign
#       a join's approval), J=: (arm it), e: (move the leadership), Y+: (repair a copy) - refused
#   D2  the same role still reads yt_info('O')
#   D3  granted UPDATE on yt_config: J!: passes the gate (ytserv's own answer, not the refusal)
#
# A2 - ytserv's socket serving its own OS user and root only - is ytserv's unit test
# (usd_proxy_test.rs): the image has no login for another OS user to probe it with.
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
echo "== doors: who may change the cluster through yt_info =="
N="${NODES[0]}"
R=yt_doors_probe
NIL=00000000-0000-5000-8000-000000000000
cleanup() { q "$N" "revoke all on yt_config from $R; drop role if exists $R;" >/dev/null 2>&1 || true; }
trap cleanup EXIT
q "$N" "drop role if exists $R; create role $R; grant usage on schema public to $R;" >/dev/null

# D1, D2 - SET ROLE: the session's role is the probe, superuser no more
as_probe() { qe "$N" "set role $R; select yt_info('$1');" 2>&1 || true; }
for cmd in "J!:$NIL" "J=:$NIL x" "e:no-such-node" "Y+:no_db.no_schema.no_table"; do
	out="$(as_probe "$cmd")"
	case "$out" in
		*"needs UPDATE on yt_config"*) ok "D1 ${cmd%%:*}: refused to a role without UPDATE on yt_config" ;;
		*) bad "D1 ${cmd%%:*}: not refused - ${out:0:160}" ;;
	esac
done
out="$(qe "$N" "set role $R; select count(*) > 0 from json_array_elements(yt_info('O'));" 2>&1 || true)"
check "D2 the same role still reads yt_info('O')" "t" "$(printf '%s' "$out" | tail -1)"

# D3
q "$N" "grant update on yt_config to $R;" >/dev/null
out="$(as_probe "J!:$NIL")"
case "$out" in
	*"needs UPDATE on yt_config"*) bad "D3 J!: still refused with UPDATE granted - ${out:0:160}" ;;
	*) ok "D3 J!: passes the gate with UPDATE on yt_config (ytserv answered: ${out:0:80})" ;;
esac
summary
