#!/usr/bin/env bash
# demo/approvals/pane.sh <config|idp|join|request|approvals|rppd>: one screen of demo 2. Blank until the
# director introduces it ($DEMO_INTRO/<role>.show): it says what it is and who its client is; at
# $DEMO_INTRO/<role>.go the text goes - the title stays - and its program starts: a shell for the
# director to type in, the identity provider, or rppd's console.
D="${DEMO_DIR:?}"; I="${DEMO_INTRO:?}"; role="$1"
set -a; source "$D/env"; set +a
B=$'\e[1m'; C=$'\e[36m'; N=$'\e[0m'
case "$role" in
	config) desc="${B}config${N} - who may approve, as data: the identity provider's groups mapped to labac groups (signon), and each group's level on the queue ${C}pay${N}.

Its client: a shell - ${C}apv${N} reads signon's tables." ;;
	idp) desc="${B}the identity provider${N} - a mock OIDC issuer: it signs each person's ID token, with the groups they are in.

In a company: Keycloak, Okta, Entra ID, Google Workspace." ;;
	join) desc="${B}join${N} - each person's first sign-in: signon checks the token, makes the account, maps its groups to labac - then the person logs in to etcd." ;;
	request) desc="${B}pat${N} - logs in to etcd once with its signon account (${C}login pat${N}), then puts payment requests into the queue ${C}pay${N}: the session is kept, each request uses it.

Its client: an etcd client - etcd's own API, as etcdctl's." ;;
	approvals) desc="${B}the approvers${N} - ann and bob approve, rae recommends, vic vetoes, bea overrides. Each logs in to etcd once with its signon account (${C}login${N}); the session is kept, and that person's votes use it - a vote is a put on the request's key.

Their client: an etcd client as well." ;;
	rppd) desc="${B}rppd${N} - the queue's consumer: a Python function that runs once a payment is let through. Its prints show here." ;;
esac
clear
until [ -e "$I/$role.show" ] || [ -e "$I/$role.go" ]; do sleep 0.2; done
[ -e "$I/$role.go" ] || printf '\n%s\n' "$desc" | fold -s -w "$(( $(tput cols 2>/dev/null || echo 80) - 1 ))"
until [ -e "$I/$role.go" ]; do sleep 0.2; done
clear
PATH="$(dirname "$APV_BIN"):$PATH"; export PATH
shell() { PS1="\[\e[1m\]$1\[\e[0m\] " exec bash --norc --noprofile -i; }
case "$role" in
	config) shell 'config$' ;;
	join) shell 'join$' ;;
	request) exec apv desk 'pat>' ;;
	approvals) exec apv desk 'votes>' ;;
	idp) exec apv idp ;;
	# the function's prints only: rppd's own log lines (a date, a level) stay in its file
	rppd) tail -n 0 -F "$D/rppd.out" 2>/dev/null | grep --line-buffered -v -E '^[A-Z][a-z]{2} [0-9]{1,2} [0-9:.]+ (TRCE|DEBG|INFO|WARN|ERRO|CRIT) |SchemaGuard|Check SGE' ;;
esac
