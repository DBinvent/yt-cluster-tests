#!/usr/bin/env bash
# [topology] Fixture A: bring the cluster up, then run everything that exists.
#
# Split from run_all.sh because the two fixtures have different lifecycles -
# A is long-lived and B is torn down between SKV phases (PLAN.md §5).
#
# Failure policy is PLAN.md §4a: **record and carry on**. A red script does not
# stop the run, because one complete coverage picture is worth more than an
# early exit, and nothing here changes ytserv or ytctl mid-run.
cd "$(dirname "$0")"
LOG="${YX_LOG:-/tmp/yxtopo-run-a.log}"

# The 7-node fixture: the original six plus n7, whose PostgreSQL is reached
# over TCP so it can never be Main (membership.md, Forever-Spare) while staying
# a full etcd, rppd and queue member. It is in the ROSTER but not the quorum -
# `min_cluster_size` is 6, and a 7-node roster still forming a 6-node cluster
# is itself the assertion 24_db_local.sh makes.
#
# Seven is also what makes 23_split.sh meaningful: it partitions 4/3, an odd
# split with a genuine minority. Six partitions 3/3, where "both sides elected"
# and "neither did" look identical from either side.
export YX_NODES="${YX_NODES:-n1 n2 n3 n4 n5 n6 n7}"
export YX_AZ="${YX_AZ:-n1=top,n2=top,n3=east,n4=east,n5=west,n6=west,n7=west}"
export YX_TIER="${YX_TIER:-top=0,east=1,west=1}"
export YX_SPARE_NODES="${YX_SPARE_NODES:-n7}"

# [ytserv-all] The server-function scripts call Python functions, which only
# ytserv-all - the build with rppd - has; everything else runs on the regular
# ytserv. YX_GROUP is what this run covers, and so the build its nodes run:
#   all      every script, on ytserv-all - the default, by hand
#   py       the server-function scripts, on ytserv-all (the nightly's topology-py)
#   regular  the rest, on the regular ytserv (the nightly's topology)
# Each half needs only what it sets up itself: they run as two fixtures, on two
# docker hosts at once if asked (nightly.sh LANE_SUITES).
PY_SCRIPTS="05_gitsrv.sh 92_rppd.sh 92c_rppd_cadence.sh 92b_rppd_breaker.sh 92d_rppd_shaper.sh 92e_rppd_test.sh 91_otel.sh 94_clickhouse.sh 98_mpp_df.sh 25_cross_db.sh"
export YX_GROUP="${YX_GROUP:-all}"
case "$YX_GROUP" in
	all|py) export YX_SERVER_BIN=ytserv-all ;;
	regular) export YX_SERVER_BIN=ytserv ;;
	*) echo "YX_GROUP=$YX_GROUP: all, py or regular" >&2; exit 2 ;;
esac
# [split] YX_PART: the regular group in parts, each a fixture of its own (10_up first) and a
# nightly suite of its own (topology-1 .. topology-4) - to rerun only a failed part, or run the
# parts on docker hosts of their own at once (yt-cluster TODO 1). Empty: the whole group. Every
# script starts from the fixture's config and a restarted cluster (pre_case), so a part needs
# nothing of another. Balanced by the checks of the run of 2026-11-27 and the scripts' own times
# (each step's line says its seconds): move a script between parts when one runs long
TOPOLOGY_PARTS=4
PART_1="12_ext_update.sh 15_setup.sh 20_flat.sh 30_az.sh 40_tier.sh 50_shard.sh 60_write_az.sh 70_reshape.sh 80_recon.sh 85_alert.sh 88_quiescent.sh 95_partition.sh 96_jsonb_merge.sh 96b_merge_more.sh 31_commit.sh"
PART_2="38_sge_worker.sh 38b_rollout.sh 39_s3_blob.sh"
PART_3="85b_module_rows.sh 86_schema_block.sh 87_node_block.sh 89_recover.sh 89b_recovery.sh 23_split.sh 93_etcd.sh 93b_etcd_upsert.sh 97_mpp.sh 98_skv_join.sh 29h_foreign_key_boundary.sh 29i_keyless_rows.sh 34b_doors.sh 34c_session_lock.sh 34d_colenc.sh 37_delta_retry.sh"
PART_4="29_concurrent.sh 29b_flags_ab.sh 29c_parallel_apply.sh 29d_shard_lease.sh 29e_unique_boundary.sh 29f_table_collision.sh 29g_composite_unique.sh 29j_bson.sh 29k_composite_pk.sh 29l_cluster_lock.sh 99_peer_stream.sh 26_stage.sh 33_identity.sh 24_db_local.sh"
export YX_PART="${YX_PART:-}"
case "$YX_PART" in
	'') ;;
	[1-9]) [ "$YX_GROUP" = regular ] && [ "$YX_PART" -le "$TOPOLOGY_PARTS" ] || { echo "YX_PART=$YX_PART: 1 to $TOPOLOGY_PARTS, with YX_GROUP=regular" >&2; exit 2; } ;;
	*) echo "YX_PART=$YX_PART: 1 to $TOPOLOGY_PARTS" >&2; exit 2 ;;
esac
in_part() { # <script>: in this part, or no part asked
	[ -n "$YX_PART" ] || return 0
	local v="PART_$YX_PART"
	case " ${!v} " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}
in_group() { # <script>: this run covers it
	in_part "$1" || return 1
	case "$YX_GROUP" in all) return 0 ;; esac
	case " $PY_SCRIPTS " in
		*" $1 "*) [ "$YX_GROUP" = py ] ;;
		*) [ "$YX_GROUP" = regular ] ;;
	esac
}

exec > >(tee -a "$LOG") 2>&1
echo "================================================================"
echo "fixture A  started $(date -Is)  group: $YX_GROUP${YX_PART:+, part $YX_PART of $TOPOLOGY_PARTS}, nodes on $YX_SERVER_BIN"
echo "================================================================"

rc=0
# Every test case starts clean and wiped (env.sh pre_case): its nodes running and
# ready, the fixture's config back, the WAL wiped and the cluster restarted - so a
# case that failed halfway cannot fail the next one too. Not before 10_up (which
# builds the fixture) or 05_gitsrv; YX_NO_PRECASE=1 skips it.
step() {
	echo
	echo "───────── $1 ─────────"
	case "$1" in
		# 12_ext_update.sh: a container of its own, no cluster - nothing to reset for it
		10_up.sh|05_gitsrv.sh|12_ext_update.sh) ;;
		*) [ "${YX_NO_PRECASE:-0}" = 1 ] || bash -c 'source ./env.sh; pre_case' ;;
	esac
	# [nightly] when it began on the docker host's clock, for its nodes' logs below
	local t0; t0="$(YX_NO_SWEEP=1 bash -c 'source ./env.sh; rh "date +%s"' 2>/dev/null | tail -1)"
	case "$t0" in ''|*[!0-9]*) t0="$(date +%s)" ;; esac
	local s0=$SECONDS
	if ./"$1"; then
		echo "── $1: PASS ($((SECONDS - s0)) s)"
	else
		echo "── $1: FAIL ($((SECONDS - s0)) s; recorded; continuing per PLAN.md §4a)"
		[ -z "${YX_FAIL_LOGS:-}" ] || YX_NO_SWEEP=1 bash -c 'source ./env.sh; save_node_logs "$0" "$1"' "$t0" "$1" || true
		rc=1
	fi
}

# Named scripts resume a run; no arguments means the whole sequence.
#
# Resumable because this is a long run on a shared box and it has twice been
# killed by unrelated memory pressure. The fixture is long-lived, so re-running
# `10_up.sh` after an interruption would throw away a healthy elected cluster to
# rebuild an identical one - and the destructive step is exactly the one not to
# repeat by reflex.
if [ $# -gt 0 ]; then
	echo "resuming: $*"
	for t in "$@"; do step "$t"; done
else
	# P7c - the destructive half. Recreates n1..n7 from the new image; a rebuilt
	# image does NOT reach a running container, which is why this and
	# 00_build.sh always go together.
	step 10_up.sh
	in_group 05_gitsrv.sh && step 05_gitsrv.sh
	# [ext-update] the extension's update script from an earlier version, in a container
	# of its own from the image just built: before anything that needs the cluster
	in_group 12_ext_update.sh && step 12_ext_update.sh

	# Group 1 - the regression baseline. First, because a red here is a
	# regression from this session's work and finding that out before anything
	# else is the only way to attribute the rest.
	for t in 15_setup.sh 20_flat.sh 30_az.sh 40_tier.sh 50_shard.sh 60_write_az.sh \
	         70_reshape.sh 80_recon.sh 85_alert.sh 88_quiescent.sh 95_partition.sh \
	         96_jsonb_merge.sh 96b_merge_more.sh 31_commit.sh; do
		in_group "$t" && step "$t"
	done

	# Group 2 - the capability coverage added this session, measured against
	# dbinvent.com's Platform Capabilities list rather than against whatever
	# tests happened to exist. Second, so a red here is read against a known-good
	# Group 1 rather than confused with a regression.
	#
	# Order is by cost and by dependency: blocking first (cheap, restarts only),
	# then the server-function stack (rppd -> etcd -> clickhouse, each needing
	# the one before it to work), then MPP last - the layout, then the engine.
	# 98 installs a 58MB wheel on every node, so it is genuinely the slowest.
	# [sge-worker] rolled by its worker, nodes dropping during it: takes ~12 minutes
	in_group 38_sge_worker.sh && step 38_sge_worker.sh
	# [rollout] a roll's gate: a trial, refused, forced - about 6 minutes
	in_group 38b_rollout.sh && step 38b_rollout.sh
	in_group 39_s3_blob.sh && step 39_s3_blob.sh # [s3]
	# 32_schema_change.sh is held out (2026-10-12, the owner's call) until the TCP
	# spare stops missing rows committed during a roll (its S7/S8 on n7); run it by
	# hand meanwhile, on a running fixture: ../nightly/locked.sh ./run_a.sh 32_schema_change.sh
	for t in 85b_module_rows.sh 86_schema_block.sh 87_node_block.sh 89_recover.sh 89b_recovery.sh 23_split.sh \
	         92_rppd.sh 93_etcd.sh 93b_etcd_upsert.sh 92c_rppd_cadence.sh 92b_rppd_breaker.sh 92d_rppd_shaper.sh 92e_rppd_test.sh 91_otel.sh 94_clickhouse.sh \
	         97_mpp.sh 98_mpp_df.sh 98_skv_join.sh 29_concurrent.sh 29b_flags_ab.sh 29c_parallel_apply.sh \
	         29d_shard_lease.sh 29e_unique_boundary.sh 29f_table_collision.sh 29g_composite_unique.sh \
	         29h_foreign_key_boundary.sh 29i_keyless_rows.sh 29j_bson.sh 29k_composite_pk.sh 29l_cluster_lock.sh 99_peer_stream.sh 25_cross_db.sh 26_stage.sh 33_identity.sh 34b_doors.sh 34c_session_lock.sh 34d_colenc.sh 37_delta_retry.sh; do
		in_group "$t" && step "$t"
	done

	# [db-local] The regression guard for the defect run 1 found: a TCP-attached
	# node that does not start. Last, because it restarts the cluster.
	in_group 24_db_local.sh && step 24_db_local.sh
fi

echo
echo "================================================================"
echo "fixture A  finished $(date -Is)  rc=$rc"
echo "================================================================"
exit $rc
