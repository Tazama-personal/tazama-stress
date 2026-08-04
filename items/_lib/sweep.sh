#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# OPEN-LOOP rate sweep -- the primary instrument.
# Holds a fixed arrival rate, drains, then measures the TMS->TADP round trip
# from the DB. Answers: "what arrival rate keeps round-trip p95 under 200ms?"
set -uo pipefail
ITEM_DIR=${1:?usage: sweep.sh <item-dir> [label]}
LABEL=${2:-$(basename "$ITEM_DIR")}
# auth is via ~/.ssh/id_tazama (see config.tazama); no password needed
CORE=${CORE:-core}; PG=${PG:-pg}
# LGHOST is the host that GENERATES load; PG is the host that holds the database we
# read evidence from. They used to be the same box (.34), which meant the generator
# competed with Postgres for CPU on the machine whose timings define the metric.
# Default is now `jump` (.41): idle, 6 vCPU, and 0.468ms RTT to core vs 0.579ms from pg.
LGHOST=${LGHOST:-jump}
LG=${LG:-/opt/tazama-loadgen}; PGCTR=${PGCTR:-tazama-stack-postgres-1}
RATES=${RATES:-"2 4 6 8 10 12 14"}
# 90s default: p99 over a 45s stage at 12 txn/s rests on 5 transactions, which is
# not a percentile so much as a rumour. 90s doubles the sample at every rate.
DUR=${DUR:-90}; DRAIN=${DRAIN:-60}
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
S="ssh -F $SSHCFG"
NP='export PATH=/root/.nvm/versions/node/v22.15.1/bin:$PATH'
EV="$ITEM_DIR/evidence"; mkdir -p "$EV"
LIBDIR="$(cd "$(dirname "$0")" && pwd)"

# Per-service CPU accounting. Pushed once, then invoked before/after each rate stage.
# See cpu-snapshot.sh for why this reads cgroup counters instead of `docker stats`.
for h in $CORE $PG; do
  $S root@$h "cat > /tmp/cpu-snapshot.sh && chmod +x /tmp/cpu-snapshot.sh" \
    < "$LIBDIR/cpu-snapshot.sh" 2>/dev/null
done

# Warm-up size. The old warm-up was `--rate 1 --duration 2` (~2 transactions), which is not
# enough to warm 44 containers' JIT, pools and caches after a recreate. Consequence, seen in
# item-19, item-20 AND cert run 1: the FIRST rate stage is always the worst and breaks
# monotonicity (item-20: 48 -> 128.7ms but 60 -> 58.2ms). Payloads must NOT be reused between
# warm-up and measurement -- duplicate EndToEndIds would collide in the database.
WARM_RATE=${WARM_RATE:-10}; WARM_DUR=${WARM_DUR:-12}
WARM_N=$((WARM_RATE * WARM_DUR))
NEED=0; for r in $RATES; do NEED=$((NEED + r*DUR)); done; NEED=$((NEED + WARM_N + 50))
echo "=== SWEEP: $LABEL ==="
echo "    rates=$RATES  duration=${DUR}s each  payloads needed=$NEED"

LEAKQ="docker exec tazama-valkey-1 valkey-cli EVAL \"local c=0 for _,k in ipairs(redis.call('keys','*')) do if redis.call('type',k)['ok']=='set' and redis.call('ttl',k)==-1 then c=c+1 end end return c\" 0"
VK_BEFORE=$($S root@$CORE "$LEAKQ" 2>/dev/null | tr -d '\r' | tail -1)
ROWS_BEFORE=$($S root@$PG "docker exec $PGCTR psql -U postgres -d raw_history -t -A -c 'select count(*) from pacs002;'" 2>/dev/null | tr -d '\r')

# HOT_ACCOUNTS=N reuses a pool of N debtor/creditor pairs so history-scanning rules
# actually find history to scan. Without it every transaction gets a fresh random
# account, per-account history stays at ~1 row, and per-account index work is
# unmeasurable -- 192,365 of our accounts had exactly one transaction.
HOT_ARG=""
[ -n "${HOT_ACCOUNTS:-}" ] && HOT_ARG="--hot-accounts $HOT_ACCOUNTS"
$S root@$LGHOST "$NP; cd $LG && TAZAMA_UTILS_LIB=$LG/tazama-utils.js \
  node generate-payloads.js $NEED payloads.json $HOT_ARG 2>&1 | tail -2"

# Remove any previous rate_*.json BEFORE running. If a rate stage fails, the
# evidence collector would otherwise silently harvest a stale file from an earlier
# run and report it as this run's result -- attribution corrupted, no error shown.
$S root@$LGHOST "cd $LG && rm -f runs/rate_*.json"

# one discarded warm-up (ED cache-miss bug eats the first txn per tenant/txTp)
$S root@$LGHOST "$NP; cd $LG && node rate-driver.js --rate $WARM_RATE --duration $WARM_DUR \
  --payloads payloads.json --out /tmp/warm.json --offset 0 2>&1 | tail -1"
sleep 25
# Start measured stages past the warm-up's payload range so no payload is ever sent twice.
OFF=$((WARM_N + 5))

for r in $RATES; do
  echo "-- rate ${r} txn/s for ${DUR}s (offset $OFF) --"
  # Snapshot CPU counters immediately either side of the load, NOT around the drain:
  # the drain is idle by design and would dilute every per-service figure.
  $S root@$CORE "/tmp/cpu-snapshot.sh" 2>/dev/null > "$EV/cpu_core_${r}_before.psv"
  $S root@$PG   "/tmp/cpu-snapshot.sh" 2>/dev/null > "$EV/cpu_pg_${r}_before.psv"
  $S root@$LGHOST "$NP; cd $LG && node rate-driver.js --rate $r --duration $DUR \
    --payloads payloads.json --out runs/rate_${r}.json --offset $OFF 2>&1 | tail -2" | sed 's/^/     /'
  $S root@$CORE "/tmp/cpu-snapshot.sh" 2>/dev/null > "$EV/cpu_core_${r}_after.psv"
  $S root@$PG   "/tmp/cpu-snapshot.sh" 2>/dev/null > "$EV/cpu_pg_${r}_after.psv"
  OFF=$((OFF + r*DUR + 5))
  echo "     draining ${DRAIN}s"; sleep "$DRAIN"
done

echo "=== collecting evidence ==="
for r in $RATES; do
  $S root@$LGHOST "cd $LG && jq -r '.summary|\"$r|\(.actual_rate)|\(.settled)|\(.http_errors)|\(.ingest_p2_ms.p50)|\(.ingest_p2_ms.p95)\"' runs/rate_${r}.json" 2>/dev/null
  $S root@$LGHOST "cd $LG && jq -r '.results[].msgId' runs/rate_${r}.json" 2>/dev/null > "$EV/msgids_R${r}.txt"
done > "$EV/rate_summary.psv"
cat "$EV"/msgids_R*.txt | sort -u > "$EV/all_msgids.txt"
echo "    $(wc -l < "$EV/all_msgids.txt") msgIds"

{ echo "CREATE TEMP TABLE ids(id text);"; echo "COPY ids FROM STDIN;"; cat "$EV/all_msgids.txt"; echo "\\."
  echo "\\copy (select p.messageid, extract(epoch from p.ingest_at) from pacs002 p join ids on ids.id=p.messageid) to stdout with csv"
} | $S root@$PG "docker exec -i $PGCTR psql -U postgres -d raw_history -q" 2>/dev/null > "$EV/ingest_at.csv"
{ echo "CREATE TEMP TABLE ids(id text);"; echo "COPY ids FROM STDIN;"; cat "$EV/all_msgids.txt"; echo "\\."
  echo "\\copy (select e.messageid, extract(epoch from e.written_at), \
    (e.evaluation->'report'->'metaData'->>'prcgTmDP')::numeric/1e6, \
    (e.evaluation->'report'->'metaData'->>'prcgTmED')::numeric/1e6, \
    (e.evaluation->'report'->'tadpResult'->'typologyResult'->0->>'prcgTm')::numeric/1e6, \
    (e.evaluation->'report'->'tadpResult'->>'prcgTm')::numeric/1e6 \
    from evaluation e join ids on ids.id=e.messageid) to stdout with csv"
} | $S root@$PG "docker exec -i $PGCTR psql -U postgres -d evaluation -q" 2>/dev/null > "$EV/written_at.csv"
echo "    ingest=$(wc -l < "$EV/ingest_at.csv") written=$(wc -l < "$EV/written_at.csv")"

# Per-rule cost, per rate stage. Unnests EVERY typologyResult (not just [0]) and
# de-duplicates, because a rule that appears in two typologies is written twice with
# identical content and would otherwise be double-counted.
# 4294967295 ns is the proto uint32 "never measured" sentinel -- excluded.
for r in $RATES; do
  [ -s "$EV/msgids_R${r}.txt" ] || continue
  { echo "CREATE TEMP TABLE ids(id text);"; echo "COPY ids FROM STDIN;"
    cat "$EV/msgids_R${r}.txt"; echo "\\."
    echo "\\copy (with rr as (select distinct e.messageid, r from evaluation e \
      join ids on ids.id=e.messageid, \
      jsonb_array_elements(e.evaluation->'report'->'tadpResult'->'typologyResult') t, \
      jsonb_array_elements(t->'ruleResults') r \
      where (r->>'prcgTm')::numeric <> 4294967295) \
      select r->>'id', count(*), \
        round(avg((r->>'prcgTm')::numeric)/1e6,3), \
        round((percentile_cont(0.95) within group (order by (r->>'prcgTm')::numeric))::numeric/1e6,3), \
        round(max((r->>'prcgTm')::numeric)/1e6,3) \
      from rr group by 1 order by 3 desc) to stdout with csv"
  } | $S root@$PG "docker exec -i $PGCTR psql -U postgres -d evaluation -q" 2>/dev/null \
    > "$EV/rules_R${r}.csv"
  echo "    rules_R${r}=$(wc -l < "$EV/rules_R${r}.csv") rules"
done

VK_AFTER=$($S root@$CORE "$LEAKQ" 2>/dev/null | tr -d '\r' | tail -1)
{ echo "valkey_before=$VK_BEFORE"; echo "valkey_after=$VK_AFTER"
  echo "valkey_leaked=$((VK_AFTER - VK_BEFORE))"; echo "pacs002_rows_before=$ROWS_BEFORE"
  echo "loadgen_host=$LGHOST"; } > "$EV/state.txt"
# snapshot the config under test -- guards against out-of-band changes corrupting attribution
{ echo "loadgen_host=$LGHOST"; echo "captured_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  for c in tazama-tms-1 tazama-ed-1 tazama-tp-1 tazama-tadp-1; do
    echo "[$c]"
    $S root@$CORE "docker inspect $c --format '{{json .Config.Env}}' | tr ',' '\n' \
      | grep -oE '\"(MAX_CPU|NODE_ENV|APM_ACTIVE|LOCAL_CACHE_ENABLED|LOG_LEVEL)=[^\"]*' | tr -d '\"'" 2>/dev/null
  done; } > "$EV/config.txt" 2>&1
for c in tazama-tms-1 tazama-ed-1 tazama-tp-1 tazama-tadp-1; do
  n=$($S root@$CORE "docker logs --since 45m $c 2>&1 | grep -ic 'too many clients'" 2>/dev/null | tr -d '\r')
  echo "$c too_many_clients=$n"
done > "$EV/errors.txt"

python3 "$LIBDIR/analyze-sweep.py" "$ITEM_DIR" "$LABEL" || exit $?
# Every run leaves a readable report behind, not just a metrics.json.
BASELINE=${BASELINE:-$ITEM_DIR}
# Charts first: REPORT.md links them, so they must exist when it is written.
python3 "$LIBDIR/charts.py" "$ITEM_DIR" "$BASELINE" 2>/dev/null | sed 's/^/    charts: /'
# Per-service milliseconds -- CPU cost beside stage latency, the first thing to
# read each iteration. Written before REPORT.md, which embeds it.
node "$LIBDIR/service-table.js" "$ITEM_DIR" "$BASELINE" > "$ITEM_DIR/SERVICES.md" 2>/dev/null \
  && echo "    per-service table written"
# Saturation across every measured rate: which service runs out of its assigned
# CPU first, and therefore where the ceiling actually is.
node "$LIBDIR/saturation.js" "$ITEM_DIR" >> "$ITEM_DIR/SERVICES.md" 2>/dev/null \
  && echo "    saturation table written"
node "$LIBDIR/report-md.js" "$ITEM_DIR" "$BASELINE" --write
