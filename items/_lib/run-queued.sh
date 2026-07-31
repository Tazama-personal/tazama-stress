#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Runs the queued work from NEXT.md that needs no upstream code change.
# Safe to re-run; every step is idempotent and prints what it did.
#
#   bash _lib/run-queued.sh            # everything
#   bash _lib/run-queued.sh reports    # just steps 1-2 (no load, no DB change)
#   bash _lib/run-queued.sh index      # just step 3 (adds the account_holder index)
#   bash _lib/run-queued.sh measure    # just step 4 (item-12 sweep)
#
# Steps:
#   1. Restate items 00-07 on the mean gate      (re-analysis only, no measurement)
#   2. Regenerate every item report + progress   (no load)
#   3. Confirm + apply the account_holder index  (EXPLAIN before and after)
#   4. Measure as item-12                        (~7 min of load)
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

WHAT=${1:-all}
PG=${PG:-pg}
PGCTR=${PGCTR:-tazama-stack-postgres-1}
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
S="ssh -F $SSHCFG"

step() { printf '\n\033[1m== %s ==\033[0m\n' "$1"; }

# ---------------------------------------------------------------- 1. restate
if [[ $WHAT == all || $WHAT == reports ]]; then
step "1. Restating items 00-07 on the mean gate (no re-measurement)"
echo "   The gate changed from p95<200ms to mean<200ms at item-08, so the earlier"
echo "   qualified rates are not comparable until restated. All evidence is retained."
for d in item-0[0-7]*/; do
  [ -d "$d" ] || continue
  if [ -f "$d/evidence/ingest_at.csv" ] && [ -s "$d/evidence/ingest_at.csv" ]; then
    lbl=$(sed -n 's/^# *//p' "$d/README.md" 2>/dev/null | head -1)
    python3 _lib/analyze-sweep.py "$d" "${lbl:-$(basename "$d")}" 2>&1 | grep -E "MAX TPS|RESULT" | sed 's/^/   /'
  elif [ -f "$d/evidence-ramp-closedloop/stages.json" ]; then
    echo "   $(basename "$d"): closed-loop ramp only, skipping (different instrument)"
  else
    echo "   $(basename "$d"): no reusable evidence, skipping"
  fi
done

step "2. Regenerating reports and the progress view"
for d in item-*/; do
  [ -f "$d/metrics.json" ] && node _lib/report.js "$d" item-00-baseline 2>&1 | sed 's/^/   /'
done
node _lib/progress.js . 2>&1 | sed 's/^/   /'
fi

# ---------------------------------------------------------- 3. the index fix
if [[ $WHAT == all || $WHAT == index ]]; then
step "3. account_holder index — confirm the scan first, then fix"
$S "$PG" true 2>/dev/null || { echo "   cannot reach $PG (VPN up?) — skipping"; exit 1; }

cat > /tmp/ah_before.sql <<'SQL'
\echo '--- current scan counters ---'
SELECT relname, seq_scan, seq_tup_read, idx_scan, n_live_tup
FROM pg_stat_user_tables WHERE relname='account_holder';
\echo '--- indexes present ---'
SELECT indexname, indexdef FROM pg_indexes WHERE tablename='account_holder';
\echo '--- EXPLAIN the destination->source traversal rules 083/084 need ---'
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING ON)
SELECT source FROM account_holder
WHERE destination = 'probe-nonexistent-value' AND tenantid = 'DEFAULT';
SQL
scp -F "$SSHCFG" -q /tmp/ah_before.sql "$PG":/tmp/ah_before.sql
echo "   BEFORE:"
$S "$PG" "docker exec -i $PGCTR psql -U postgres -d event_history -q < /tmp/ah_before.sql" 2>&1 | sed 's/^/     /'

cat > /tmp/ah_fix.sql <<'SQL'
CREATE INDEX IF NOT EXISTS idx_ah_destination_tenant
  ON account_holder (destination, tenantid) INCLUDE (source);
ANALYZE account_holder;
SQL
scp -F "$SSHCFG" -q /tmp/ah_fix.sql "$PG":/tmp/ah_fix.sql
$S "$PG" "docker exec -i $PGCTR psql -U postgres -d event_history -q < /tmp/ah_fix.sql && echo '   index created'" 2>&1

echo "   AFTER:"
$S "$PG" "docker exec -i $PGCTR psql -U postgres -d event_history -q < /tmp/ah_before.sql" 2>&1 \
  | grep -A6 "EXPLAIN the destination" | sed 's/^/     /'
echo
echo "   >> If the plan still says 'Seq Scan', the index is not the fix and rules"
echo "      083/084 query account_holder some other way. Do NOT claim a win on"
echo "      this until the plan flips to 'Index Scan' AND seq_scan stops rising."
fi

# ------------------------------------------------------------- 4. measure it
if [[ $WHAT == all || $WHAT == measure ]]; then
step "4. Measuring as item-12"
mkdir -p item-12-query-audit
# Confirm the system is idle first -- measuring into a draining backlog produced a
# bogus result once already (see item-10 evidence-CONTAMINATED).
for i in 1 2 3; do
  idle=$($S core 'vmstat 1 2 | tail -1 | awk "{print \$15}"' 2>/dev/null)
  echo "   host .32 idle=${idle}%"
  [ "${idle:-0}" -ge 90 ] 2>/dev/null && break
  sleep 20
done
RATES="${RATES:-48 60 72 84}" DUR="${DUR:-30}" DRAIN="${DRAIN:-60}" \
  bash _lib/sweep.sh item-12-query-audit "item-12 · account_holder index"
node _lib/report.js item-12-query-audit item-00-baseline 2>&1 | sed 's/^/   /'
node _lib/progress.js . 2>&1 | sed 's/^/   /'
echo
echo "   Remember to add a row to CHANGELOG.md with the verdict."
fi

step "done"
