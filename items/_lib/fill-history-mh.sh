#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Rebuild transaction-history volume on the multi-host topology by driving real load
# through the pipeline with the rule tier stopped. Runs from the workstation.
#
#   TARGET=568000 bash _lib/fill-history-mh.sh
#
# Why this is required before any throughput number: the rules read account history,
# and on an empty database "all history for this debtor" finds nothing. The certified
# 26 txn/s was measured against 568 k pacs002 + 568 k pacs008 and 1.14 M
# event_history transactions. A sweep against an empty database measures a different
# system and would report a flatteringly high, non-comparable rate.
#
# Why real load rather than bulk INSERT: every table the rules read
# (raw_history.pacs008/pacs002, event_history.transaction/account/account_holder/
# entity) has to end up mutually consistent, with generated columns, foreign keys and
# the same document shape the services actually write. Driving the real ingestion path
# guarantees that by construction; a hand-written INSERT..SELECT would have to
# reproduce eight jsonb identifier substitutions per row and any mistake would be
# silent -- it would just make the rules measure something else.
#
# Why the rule tier is stopped: with all 33 rules running the pipeline absorbs about
# 40 txn/s of this write-heavy random-account profile while ingestion accepts 250+,
# so the backlog compounds every chunk and NATS reports slow consumers. With the
# rules stopped, NATS drops messages that have no subscriber and TMS still writes
# every history row -- the resulting data is identical.
#
# Accounts are deliberately RANDOM here. Most of the original dataset was accounts
# with a single transaction each, and the hot pool is minted fresh by
# generate-payloads.js on every invocation, so hot accounts only ever carry
# within-run history. What the volume buys is table size, index depth and planner
# statistics, and random accounts reproduce that shape. HOT_ACCOUNTS belongs on the
# MEASUREMENT run, not the fill.
set -uo pipefail
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
STACK=${STACK:-core4}
STACK_IP=${STACK_IP:-10.10.80.20}
LGHOST=${LGHOST:-jump}
LG=${LG:-/opt/tazama-loadgen}
PGRAW=${PGRAW:-core}
PGCTR=${PGCTR:-tazamadb-postgres-1}
TARGET=${TARGET:-568000}
RATE=${RATE:-120}
CHUNK=${CHUNK:-40000}
DRAIN=${DRAIN:-15}
S="ssh -n -F $SSHCFG"

DUR=$((CHUNK / RATE))
CHUNKS=$(( (TARGET + CHUNK - 1) / CHUNK ))
echo "=== fill: target=$TARGET rate=$RATE chunk=$CHUNK -> $CHUNKS chunks of ${DUR}s ==="

echo "--- stopping the rule tier on $STACK ---"
$S "$STACK" 'docker ps --format "{{.Names}}" | grep "^tazama-rule-" | xargs -r docker stop -t 5 >/dev/null 2>&1
  echo "  rules stopped: $(docker ps -a --format "{{.Names}} {{.Status}}" | grep -c "^tazama-rule-.*Exited")"'

start=$(date +%s)
for i in $(seq 1 "$CHUNKS"); do
  rows=$($S "$PGRAW" "docker exec $PGCTR psql -U postgres -d raw_history -Atc 'select count(*) from pacs002'" 2>/dev/null)
  el=$(( $(date +%s) - start ))
  echo "=== chunk $i/$CHUNKS  pacs002=$rows  elapsed=${el}s ==="
  [ "${rows:-0}" -ge "$TARGET" ] && { echo "  target reached early"; break; }
  $S "$LGHOST" "cd $LG && TAZAMA_UTILS_LIB=$LG/tazama-utils.js \
    node generate-payloads.js $CHUNK fill.json 2>&1 | tail -1"
  $S "$LGHOST" "cd $LG && node rate-driver.js --rate $RATE --duration $DUR \
    --payloads fill.json --tms http://$STACK_IP:5000 --out /tmp/fill_chunk.json --offset 0 2>&1 | tail -1"
  sleep "$DRAIN"
done

echo "--- restarting the rule tier ---"
$S "$STACK" 'docker ps -a --format "{{.Names}}" | grep "^tazama-rule-" | xargs -r docker start >/dev/null 2>&1
  echo "  rules running: $(docker ps --format "{{.Names}}" | grep -c "^tazama-rule-")"'
echo "--- allowing 90 s for all 33 rules to re-subscribe to NATS ---"
sleep 90

echo "=== final dataset ==="
$S "$PGRAW" "docker exec $PGCTR psql -U postgres -d raw_history -Atc \
  \"select 'pacs002='||(select count(*) from pacs002)||' pacs008='||(select count(*) from pacs008)\"" 2>/dev/null
$S "${PGEVAL:-core3}" "docker exec $PGCTR psql -U postgres -d event_history -Atc \
  \"select 'transaction='||(select count(*) from transaction)||' account='||(select count(*) from account)\"" 2>/dev/null
