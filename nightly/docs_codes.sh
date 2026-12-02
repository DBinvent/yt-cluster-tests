#!/usr/bin/env bash
# [docs] Every coded message of the build onto docs.dbinvent.com before the publish (owner,
# 2026-11-25): a code a published package says is on the web first. The site's generator
# (dbinvent's scripts/docs/messages.mjs) writes the next D1 migrations from the products'
# locale files beside this repository - only what changed since its snapshot - and the site's
# wrangler (its node_modules, its login) applies every migration not applied yet, so one an
# earlier run wrote and could not apply goes too. The migrations and snapshots it writes stay
# in the dbinvent checkout, uncommitted.
#
#   docs_codes.sh <YT Cluster's version>     a new code's since_ver, a gone one's retired_in;
#                                            the other products' from their own Cargo.toml
#
# More than 20 codes gone at once fails it (the generator's guard): a renumbering is applied
# by hand once, with --allow-retire - the old code's page then moves to the new one.
HERE="$(cd "$(dirname "$0")" && pwd)"
GIT="$(dirname "$(dirname "$HERE")")"
SITE="$GIT/dbinvent"
[ -n "${1:-}" ] || { echo "  FAIL  codes: no version given"; exit 1; }
[ -f "$SITE/scripts/docs/messages.mjs" ] || { echo "  FAIL  codes: no dbinvent checkout beside this repository"; exit 1; }
ver() { sed -n 's/^version[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$GIT/$1" 2>/dev/null | head -1; }
V="yt=$1"
for p in "sge=sge/Cargo.toml" "rppd=rppd/rppd/Cargo.toml" "etcd=etcd/Cargo.toml" \
		"diff-doc=diff-doc-rs/Cargo.toml" "diff-data=diff-data/Cargo.toml" "signon=signon/Cargo.toml"; do
	v="$(ver "${p#*=}")"
	[ -n "$v" ] && V="$V,${p%%=*}=$v"
done
cd "$SITE" || exit 1
out="$(node scripts/docs/messages.mjs --version "$V" 2>&1)"; rc=$?
echo "$out"
[ "$rc" = 0 ] || { echo "  FAIL  codes: the migrations were not written ($(echo "$out" | tail -1 | cut -c1-160))"; exit 1; }
echo "  OK    codes: $(echo "$out" | tail -1 | cut -c1-200)"
# the account the site's config names: wrangler sees two and, with no terminal, picks none
export CLOUDFLARE_ACCOUNT_ID="${CLOUDFLARE_ACCOUNT_ID:-$(sed -n 's/^account_id[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' wrangler.docs.toml | head -1)}"
# CI=true: no terminal to answer wrangler's "About to apply N migration(s) ... continue?" - its yes
CI=true node_modules/.bin/wrangler d1 migrations apply dbinvent-docs --remote --config wrangler.docs.toml 2>&1; rc=$?
[ "$rc" = 0 ] || { echo "  FAIL  codes: the site's D1 migrations were not applied (wrangler exited $rc)"; exit 1; }
echo "  OK    codes: the site's D1 migrations applied"
