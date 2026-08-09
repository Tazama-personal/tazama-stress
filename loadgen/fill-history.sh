#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Rebuild transaction history volume by driving real load through the pipeline.
# Runs ON the load generator host. Intended to be started with nohup and polled.
#
#   nohup ./fill-history.sh 260000 90 > /tmp/fill.log 2>&1 &
#
# STOP THE RULE TIER FIRST. Measured on this rig: with all 33 rules running, the
# full pipeline absorbs ~40 txn/s of this write-heavy random-account profile while
# ingestion accepts 250+, so the backlog compounds every chunk and NATS starts
# reporting slow consumers. With the rule tier stopped, NATS (core, no JetStream --
# `varz.jetstream` is empty) simply drops messages that have no subscriber, and
# TMS still writes every history row. The resulting data is identical:
#   docker stop $(docker ps --format '{{.Names}}' | grep '^tazama-rule-')
# Restart them afterwards and allow ~60 s for all 33 to re-subscribe.
#
# Why real load and not a bulk SQL insert: every table the rules read
# (raw_history.pacs008/pacs002, event_history.transaction/account/account_holder/
# entity) has to end up mutually consistent, with generated columns, foreign keys
# and the same document shape the services actually write. Driving the real
# ingestion path guarantees that by construction. A hand-written INSERT..SELECT
# would have to reproduce eight jsonb identifier substitutions per row and any
# mistake would be silent -- it would just make the rules measure something else.
#
# Accounts are deliberately RANDOM here (no --hot-accounts). The bulk of the
# original 261k-row dataset was accounts with a single transaction each; the hot
# pool is minted fresh by generate-payloads.js on every invocation, so hot
# accounts only ever carry within-run history. What the volume actually buys is
# table size, index depth and planner statistics, and random accounts reproduce
# that shape. HOT_ACCOUNTS=50 belongs on the MEASUREMENT run, not the fill.
set -uo pipefail

TARGET=${1:?usage: fill-history.sh <target-pacs002-rows> [rate] [chunk]}
RATE=${2:-90}
CHUNK=${3:-30000}
LG=${LG:-/opt/tazama-loadgen}
export PATH=/root/.nvm/versions/node/v22.15.1/bin:$PATH

cd "$LG" || exit 1
DUR=$((CHUNK / RATE))
CHUNKS=$(( (TARGET + CHUNK - 1) / CHUNK ))

echo "fill: target=$TARGET rate=$RATE chunk=$CHUNK -> $CHUNKS chunks of ${DUR}s"
for i in $(seq 1 "$CHUNKS"); do
  echo "=== chunk $i/$CHUNKS  $(date -u +%H:%M:%S) ==="
  TAZAMA_UTILS_LIB=$LG/tazama-utils.js node generate-payloads.js "$CHUNK" fill.json 2>&1 | tail -2
  node rate-driver.js --rate "$RATE" --duration "$DUR" \
    --payloads fill.json --out /tmp/fill_chunk.json --offset 0 2>&1 | tail -1
  # Let the pipeline drain before the next chunk so a backlog does not compound
  # across chunks and leak into the measurement run that follows. With the rule
  # tier stopped there is nothing downstream to drain, so DRAIN=10 is enough.
  sleep "${DRAIN:-60}"
done
echo "=== fill complete $(date -u +%H:%M:%S) ==="
