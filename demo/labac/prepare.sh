#!/usr/bin/env bash
# demo/labac/prepare.sh: demo 3's setup - on the hier fixture, up with
# its store (hier/10_up.sh, 15_store.sh), and the labac fixture's services with this demo's groups and
# people (fixture.sh):
#
#   labac:  PostgreSQL (signon's database), etcd (the schema map), FerrisKey with the long list of
#           groups and the people (labac/10_up.sh, 20_ferriskey.sh); the host program: signon's sign-in,
#           its rules, resources and entries (signon.json); the group `staff` encrypts docs.file
#   u1:     the table docs on the node, deployed under lsr (schema.yaml), its rows (data.sql); u1 joins
#           the labac network
#   store:  the upper cluster's store secrets on, a column key put as `doc-key`
#   ytproxy inside u1 (features colenc: labac, skv): lsr over the node, a member of the cluster's
#           store - enrolled, approved by the operator on the leader, `doc-key` opened
#   people: each signs in (FerrisKey, then signon) - its labac token into a psqlrc of its own in
#           labac-pg, the clients' container: psql through ytproxy, the token entered first
#
# Writes $DEMO_STATE for run.sh. Built first: ytproxy (cargo build --release --features colenc) and
# labac/host (cargo build --release).
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(cd "$H/../.." && pwd)"
export LABAC_FIXTURE="$H/fixture.sh"
STATE="${DEMO_STATE:-${TMPDIR:-/tmp}/ytdemo3.env}"
step() { echo "== $* =="; }
die() { echo "prepare: $*" >&2; exit 1; }

# u1 off the labac network a run before joined it to: labac/10_up.sh removes the network and makes it anew
( source "$T/labac/env.sh" >/dev/null 2>&1; set +euo pipefail; rh "docker network disconnect -f $LX_NET u1 >/dev/null 2>&1; true" )

step "labac: PostgreSQL, etcd, FerrisKey"
( cd "$T/labac" && ./10_up.sh ) || die "labac/10_up.sh"
step "FerrisKey: the groups and the people"
( cd "$T/labac" && ./20_ferriskey.sh ) || die "labac/20_ferriskey.sh"

source "$T/labac/env.sh"; set +euo pipefail
labac_urls
PGURL="postgres://postgres:$LX_PG_PW@$LX_PG:5432"
for b in "$LX_YTPROXY_BIN" "$LX_HOST_BIN"; do [ -x "$b" ] || die "not built: $b"; done

step "the host program: signon's sign-in, its rules and ACL"
( umask 077; python3 -c 'import secrets; print(secrets.token_hex(32))' > "$LX_RUN/token.key" )
rh "docker rm -f $LX_HOSTC >/dev/null 2>&1; true"
rh "docker create --name $LX_HOSTC --network $LX_NET -p $LABAC_HOST_PORT:8080 \
	-e LABAC_DB_URL=$PGURL/signon -e LABAC_TOKEN_KEY_FILE=/labac/token.key \
	-e LABAC_ISSUER=$LX_ISSUER -e LABAC_AUDIENCE=$LX_CLIENT \
	-e LABAC_JWKS_URL=http://$LX_FK:3333/realms/$LX_REALM/protocol/openid-connect/jwks.json \
	$LABAC_BASE_IMAGE /labac/labac-host serve >/dev/null"
rm -rf "$LX_RUN/labac"; mkdir -p "$LX_RUN/labac"
cp "$LX_HOST_BIN" "$LX_RUN/token.key" "$H/signon.json" "$H/schema.yaml" "$LX_RUN/labac/"
put_file "$LX_HOSTC" "$LX_RUN/labac" /
rh "docker start $LX_HOSTC >/dev/null"
up=""
for _ in $(seq 1 60); do
	# its health page, at its published port - as labac/30_setup.sh asks it
	[ "$(curl -s -m 5 "$HOST_URL/health" || true)" = ok ] && { up=1; break; }
	sleep 1
done
[ -n "$up" ] || { rh "docker logs --tail 20 $LX_HOSTC"; die "the host program does not answer"; }
hx() { rh "docker exec -e RUST_LOG=warn $LX_HOSTC /labac/labac-host $*"; }
echo "  $(hx seed /labac/signon.json | tail -1)"
# the group's column: sealed under the store secret doc-key (signon's labac_groups)
pg signon <<'SQL' || die "labac_groups"
INSERT INTO labac_groups (name, encryption, config)
VALUES ('staff', true, '{"columns": {"yxhier.public.docs.file": {"secret": "doc-key", "type": "bytea"}}}')
ON CONFLICT (name) DO UPDATE SET encryption = EXCLUDED.encryption, config = EXCLUDED.config;
SQL

# the hier fixture: u1, its leader, the store
source "$T/hier/env.sh" >/dev/null 2>&1; source "$T/topology/skv_lib.sh" >/dev/null 2>&1; set +euo pipefail
in_cluster upper
L="$(leader_of upper)"
[ -n "$L" ] || die "no leader in the upper cluster"
echo "  the upper cluster's leader: $L"
N=u1

# ytproxy reads the store's mirror from the etcd of its node, over the loopback (the mirror is answered
# to loopback callers only): the upper cluster serves etcd (serve_etcd, read at a node's start), and a
# node serving etcd listens on 127.0.0.1 at its port too (ytserv, 2026-11-30 on). DEMO_YTSERV_BIN: a ytserv
# put into the upper nodes first, where the fixture's package is older than that
step "the upper cluster serves etcd, on the loopback too"
cfg_push serve_etcd C true
for n in "${NODES[@]}"; do rh "docker stop -t 20 $n >/dev/null"; done
if [ -n "${DEMO_YTSERV_BIN:-}" ]; then
	for n in "${NODES[@]}"; do put_file "$n" "$DEMO_YTSERV_BIN" /usr/local/bin/yt-cluster; done
	echo "  ytserv from $DEMO_YTSERV_BIN in ${NODES[*]}"
fi
for n in "${NODES[@]}"; do rh "docker start $n >/dev/null"; done
await_clusters >/dev/null 2>&1
L="$(leader_of upper)"
lo=""
for _ in $(seq 1 30); do
	rh "docker exec $N ss -ltn 2>/dev/null | grep -q '127.0.0.1:$YX_PORT '" && { lo=1; break; }
	sleep 2
done
[ -n "$lo" ] || die "$N does not listen on 127.0.0.1:$YX_PORT - its ytserv from before 2026-11-30? (DEMO_YTSERV_BIN)"
echo "  $N listens on 127.0.0.1:$YX_PORT; the leader: $L"

step "u1: on the labac network; the roles; docs deployed under lsr; its rows"
rh "docker network connect $LX_NET $N 2>/dev/null; true"
rh "docker exec -i -u postgres $N psql -X -q -v ON_ERROR_STOP=1 -d $YX_DB" <<SQL || die "the roles"
DO \$\$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$LX_APP_USER') THEN CREATE ROLE $LX_APP_USER LOGIN PASSWORD '$LX_APP_PW'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$LX_STAFF_ROLE') THEN CREATE ROLE $LX_STAFF_ROLE LOGIN PASSWORD '$LX_STAFF_PW'; END IF;
END \$\$;
SQL
rh "docker exec $N mkdir -p /demo3"
put_file "$N" "$LX_HOST_BIN" /demo3
put_file "$N" "$H/schema.yaml" /demo3
# the node's socket, as postgres: it trusts that (peer), and asks a TCP login its password
NODE_URL="postgres://postgres@localhost/$YX_DB?host=/var/run/postgresql"
o="$(rh "docker exec -u postgres -e RUST_LOG=warn $N /demo3/labac-host deploy '$NODE_URL' /demo3/schema.yaml lsr" 2>&1)" || die "deploy: $o"
echo "  $(echo "$o" | tail -1)"
rh "docker exec -i -u postgres $N psql -X -q -v ON_ERROR_STOP=1 -d $YX_DB" < "$H/data.sql" || die "data.sql"

step "the schema map, in etcd"
rh "docker exec -u postgres -e RUST_LOG=warn $N /demo3/labac-host schema-map '$NODE_URL' $LX_CLUSTER" > "$LX_RUN/map" || die "schema-map"
n=0
while IFS=$'\t' read -r key value; do
	printf '%s' "$value" | rhi "docker exec -i $LX_ETCD etcdctl put '$key' >/dev/null"; n=$((n+1))
done < "$LX_RUN/map"
echo "  $n tables in the map"
[ "$n" -ge 1 ] || die "no table in the schema map"

step "the store: secrets on, the column key doc-key"
cfg_push skv_secrets C true
for _ in $(seq 1 20); do
	o="$(python3 -c 'import secrets; print(secrets.token_hex(32), end="")' | yx "$L" --skv put doc-key)"
	case "$o" in *"sealed under"*) break ;; esac
	sleep 3
done
case "$o" in *"sealed under"*) echo "  doc-key: $(echo "$o" | tail -1)" ;; *) die "the store put: $(echo "$o" | tail -2)" ;; esac

step "ytproxy inside u1: lsr, a member of the store"
PX_UUID="$(python3 -c 'import uuid; print(uuid.uuid4())')"
CLUSTER_ID="${CLUSTER_UUID[upper]}"
[ -n "$CLUSTER_ID" ] || die "the upper cluster's id"
verifier="$("$LX_YTPROXY_BIN" --hash "$LX_APP_PW")"
d="$LX_RUN/ytproxy"; rm -rf "$d"; mkdir -p "$d"
cp "$LX_YTPROXY_BIN" "$LX_RUN/token.key" "$d/"
cat > "$d/ytproxy.toml" <<TOML
listen = "0.0.0.0:6432"
nodes = ["127.0.0.1:5432"]

[[users]]
name = "$LX_APP_USER"
secret = "$verifier"

[[backend]]
user = "$LX_APP_USER"
password = "$LX_APP_PW"

[[backend]]
user = "$LX_STAFF_ROLE"
password = "$LX_STAFF_PW"

[security]
mode = "lsr"
enforce = true
db_url = "$PGURL/signon"
refresh_sec = 2
token_key_file = "/ytproxy/token.key"
etcd = "http://$LX_ETCD:2379"
cluster = "$LX_CLUSTER"

[skv]
uuid = "$PX_UUID"
cluster = "$CLUSTER_ID"
key_file = "/ytproxy/skv.key"
etcd = "http://127.0.0.1:$YX_PORT"
secrets = ["doc-key"]
refresh_sec = 2

[colenc]
key_ttl_sec = 300
TOML
rh "docker exec $N sh -c 'pkill -x ytproxy; rm -rf /ytproxy; true'"
put_file "$N" "$d" /
rh "docker exec -d -e SECRET=$(secret_of "$L") -e RUST_LOG=info $N sh -c 'cd /ytproxy && exec ./ytproxy --config ytproxy.toml >> /ytproxy/log 2>&1'"
fp=""
for _ in $(seq 1 60); do
	fp="$(rh "docker exec $N grep -o 'SHA256:[A-Za-z0-9+/=]*' /ytproxy/log 2>/dev/null | tail -1")"
	[ -n "$fp" ] && break; sleep 2
done
[ -n "$fp" ] || { rh "docker exec $N tail -20 /ytproxy/log"; die "ytproxy's enroll: no fingerprint in its log"; }
echo "  enrolled, pending: $PX_UUID $fp"
# the operator's approval on the leader, once the leader has taken the request (its J row): a moment
# after ytproxy's start, so asked again until it is taken
for _ in $(seq 1 30); do
	L="$(leader_of upper)"
	o="$(yx "$L" --skv-approve "$PX_UUID" --fingerprint "$fp" --yes)"
	case "$o" in *"Approved"*|*"approved"*) break ;; esac
	sleep 3
done
echo "  the operator's approval on $L: $(echo "$o" | tail -1)"
case "$o" in *"Approved"*|*"approved"*) ;; *) die "ytproxy not approved" ;; esac
opened=""
for _ in $(seq 1 60); do
	rh "docker exec $N grep -q 'doc-key' /ytproxy/log" 2>/dev/null && { opened=1; break; }; sleep 2
done
[ -n "$opened" ] || echo "  (no line naming doc-key in ytproxy's log yet)"
rh "docker exec $N tail -5 /ytproxy/log" | cut -c1-200

step "the clients: psql in $LX_PG, pdftotext beside it"
rh "docker exec $LX_PG sh -c 'command -v pdftotext >/dev/null || (apt-get -qq update && apt-get -qq install -y poppler-utils >/dev/null)'" \
	|| die "poppler-utils in $LX_PG"
rh "docker exec $LX_PG mkdir -p /demo"
put_file "$LX_PG" "$H/header.pdf" /demo
put_file "$LX_PG" "$H/pdfhex" /usr/local/bin
put_file "$LX_PG" "$H/pdf2text" /usr/local/bin
rh "docker exec $LX_PG chmod 755 /usr/local/bin/pdfhex /usr/local/bin/pdf2text"

step "the people sign in: FerrisKey, then signon - a labac token each"
for who in operator manager1 manager2 boss; do
	a="$(login "$who")"
	tok="$(printf '%s' "$a" | python3 -c 'import json, sys
s, _, b = sys.stdin.read().partition(" ")
print(json.loads(b).get("token", "") if s == "200" else "")' 2>/dev/null)"
	[ -n "$tok" ] || die "$who's sign-in: $a"
	printf '%s\n' "$a" | cut -d' ' -f2- > "$LX_RUN/$who.login"
	printf '\\set QUIET on\nSET labac.token = %s;\n\\set QUIET off\n' "'$tok'" > "$LX_RUN/$who.psqlrc"
	put_file "$LX_PG" "$LX_RUN/$who.psqlrc" /demo
	echo "  $who: $(python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); print(d.get("groups"), d.get("levels"), d.get("labels", ""))' "$LX_RUN/$who.login" 2>/dev/null)"
done

cat > "$STATE" <<ENV
LX_RUN='$LX_RUN'
LEADER='$L'
PX_UUID='$PX_UUID'
ENV
echo "prepared: $STATE"
