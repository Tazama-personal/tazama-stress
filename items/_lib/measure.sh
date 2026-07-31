#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Standard performance probe for one optimization item.
#
# Runs an identical concurrency ramp for every item so results are directly
# comparable, then collects all evidence into the item folder:
#
#   evidence/stages.json      per-stage achieved TPS + ingest percentiles (Newman)
#   evidence/msgids_W*.txt    exact msgId manifest per stage
#   evidence/ingest_at.csv    when TMS persisted each pacs.002   (Postgres clock)
#   evidence/written_at.csv   when TADP persisted each verdict   (Postgres clock)
#   evidence/config.txt       the configuration this run measured
#   metrics.json              canonical numbers, produced by analyze.py
#
# ROUND TRIP is measured as  evaluation.written_at - pacs002.ingest_at, both
# stamped by the SAME PostgreSQL clock on .34, so the figure is immune to any
# clock skew between hosts. It covers "TMS persisted the pacs.002" through
# "TADProc persisted the verdict" -- i.e. the full async pipeline. It excludes
# only TMS's pre-insert validation (a few ms) and the client network hop.
set -uo pipefail

ITEM_DIR=${1:?usage: measure.sh <item-dir> [label]}
LABEL=${2:-$(basename "$ITEM_DIR")}
# auth is via ~/.ssh/id_tazama (see config.tazama); no password needed

CORE=${CORE:-core}
PG=${PG:-pg}
LG=${LG:-/opt/tazama-loadgen}
PGCTR=${PGCTR:-tazama-stack-postgres-1}

# Identical for every item -- do not change between items or comparisons break.
STAGES=${STAGES:-"2 4 8 16"}
ITER_PER_WORKER=${ITER_PER_WORKER:-40}
COOLDOWN=${COOLDOWN:-45}
DRAIN=${DRAIN:-60}

SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
S="ssh -F $SSHCFG"
EV="$ITEM_DIR/evidence"
mkdir -p "$EV"
NODE_PATH_EXPORT='export PATH=/root/.nvm/versions/node/v22.15.1/bin:$PATH'

echo "==================================================================="
echo " PROBE: $LABEL"
echo " stages=$STAGES  iter/worker=$ITER_PER_WORKER  (=$(for w in $STAGES; do echo -n "$((w*ITER_PER_WORKER))+"; done | sed 's/+$//') txns)"
echo "==================================================================="

# ---- 1. capture the configuration this run is measuring --------------------
echo "[1/5] capturing configuration under test"
{
  echo "label: $LABEL"
  echo "captured_at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "--- postgres settings ---"
  $S root@$PG "docker exec $PGCTR psql -U postgres -t -A -F= -c \
    \"select name,setting from pg_settings where name in \
    ('max_connections','shared_buffers','work_mem','effective_cache_size','synchronous_commit');\"" 2>/dev/null
  echo
  echo "--- pgbouncer present? ---"
  $S root@$PG "docker ps --format '{{.Names}}' | grep -i bouncer || echo none" 2>/dev/null
  echo
  echo "--- nats cmd ---"
  $S root@$CORE "docker inspect tazama-nats-1 --format '{{json .Args}}'" 2>/dev/null
  echo
  echo "--- key env on the singletons ---"
  for c in tazama-tms-1 tazama-ed-1 tazama-tp-1 tazama-tadp-1; do
    echo "[$c]"
    $S root@$CORE "docker inspect $c --format '{{json .Config.Env}}' | tr ',' '\n' \
      | grep -oE '\"(MAX_CPU|NODE_ENV|APM_ACTIVE|LOCAL_CACHE_ENABLED|LOG_LEVEL)=[^\"]*' | tr -d '\"'" 2>/dev/null
  done
  echo
  echo "--- container count ---"
  $S root@$CORE "docker ps -q | wc -l" 2>/dev/null
} > "$EV/config.txt" 2>&1

# ---- 2. pre-state ----------------------------------------------------------
echo "[2/5] recording pre-state"
# Count ONLY true leaks: fan-in SETs with no expiry. Plain DBSIZE also counts
# TMS DataCache strings (TTL 300) which are expected and self-expiring.
LEAKQ="docker exec tazama-valkey-1 valkey-cli EVAL \"local c=0 for _,k in ipairs(redis.call('keys','*')) do if redis.call('type',k)['ok']=='set' and redis.call('ttl',k)==-1 then c=c+1 end end return c\" 0"
VK_BEFORE=$($S root@$CORE "$LEAKQ" 2>/dev/null | tr -d '\r' | tail -1)
ROWS_BEFORE=$($S root@$PG "docker exec $PGCTR psql -U postgres -d raw_history -t -A -c \
  'select count(*) from pacs002;'" 2>/dev/null | tr -d '\r')
echo "      valkey_keys=$VK_BEFORE  pacs002_rows=$ROWS_BEFORE"

# ---- 3. run the ramp on the load-gen host ---------------------------------
echo "[3/5] running ramp on $PG (RTT 0.43ms to the SUT)"
TOTAL=0; for w in $STAGES; do TOTAL=$((TOTAL + w*ITER_PER_WORKER)); done
NEED=$((TOTAL + 10))
$S root@$PG "$NODE_PATH_EXPORT; cd $LG && \
  TAZAMA_UTILS_LIB=$LG/tazama-utils.js node generate-payloads.js $NEED payloads.json >/dev/null 2>&1 && \
  rm -rf runs/probe && \
  ENVFILE=env-stress.json PAYLOADS=payloads.json \
  STAGES='$STAGES' ITER_PER_WORKER=$ITER_PER_WORKER COOLDOWN=$COOLDOWN \
  OUTDIR=runs/probe ./run-ramp.sh" 2>&1 | sed 's/^/      /'

echo "[3b] draining ${DRAIN}s so in-flight work completes before measuring"
sleep "$DRAIN"

# ---- 4. pull evidence ------------------------------------------------------
echo "[4/5] collecting evidence"
scp -F $SSHCFG -q \
  root@$PG:$LG/runs/probe/stages.json "$EV/stages.json" 2>/dev/null
for w in $STAGES; do
  scp -F $SSHCFG -q \
    root@$PG:$LG/runs/probe/msgids_W${w}.txt "$EV/msgids_W${w}.txt" 2>/dev/null
done
cat "$EV"/msgids_W*.txt | sort -u > "$EV/all_msgids.txt"
echo "      $(wc -l < "$EV/all_msgids.txt") msgIds submitted"

# Export both timestamp sides. They live in DIFFERENT databases, so the join
# happens client-side in analyze.py.
{ echo "CREATE TEMP TABLE ids(id text);"; echo "COPY ids FROM STDIN;"
  cat "$EV/all_msgids.txt"; echo "\\."
  echo "\\copy (select p.messageid, extract(epoch from p.ingest_at) from pacs002 p join ids on ids.id=p.messageid) to stdout with csv"
} | $S root@$PG "docker exec -i $PGCTR psql -U postgres -d raw_history -q" 2>/dev/null > "$EV/ingest_at.csv"

{ echo "CREATE TEMP TABLE ids(id text);"; echo "COPY ids FROM STDIN;"
  cat "$EV/all_msgids.txt"; echo "\\."
  echo "\\copy (select e.messageid, extract(epoch from e.written_at), \
    (e.evaluation->'report'->'metaData'->>'prcgTmDP')::numeric/1e6, \
    (e.evaluation->'report'->'metaData'->>'prcgTmED')::numeric/1e6, \
    (e.evaluation->'report'->'tadpResult'->'typologyResult'->0->>'prcgTm')::numeric/1e6, \
    (e.evaluation->'report'->'tadpResult'->>'prcgTm')::numeric/1e6 \
    from evaluation e join ids on ids.id=e.messageid) to stdout with csv"
} | $S root@$PG "docker exec -i $PGCTR psql -U postgres -d evaluation -q" 2>/dev/null > "$EV/written_at.csv"

echo "      ingest_at rows=$(wc -l < "$EV/ingest_at.csv")  written_at rows=$(wc -l < "$EV/written_at.csv")"

VK_AFTER=$($S root@$CORE "$LEAKQ" 2>/dev/null | tr -d '\r' | tail -1)
{ echo "valkey_before=$VK_BEFORE"; echo "valkey_after=$VK_AFTER"
  echo "valkey_leaked=$((VK_AFTER - VK_BEFORE))"; echo "pacs002_rows_before=$ROWS_BEFORE"; } > "$EV/state.txt"

# Error counts on the singletons, scoped to this run
for c in tazama-tms-1 tazama-ed-1 tazama-tp-1 tazama-tadp-1; do
  n=$($S root@$CORE "docker logs --since 20m $c 2>&1 | grep -ic 'too many clients'" 2>/dev/null | tr -d '\r')
  echo "$c too_many_clients=$n"
done > "$EV/errors.txt"
cat "$EV/errors.txt" | sed 's/^/      /'

# ---- 5. analyze ------------------------------------------------------------
echo "[5/5] computing metrics"
python3 "$(dirname "$0")/analyze.py" "$ITEM_DIR" "$LABEL"
