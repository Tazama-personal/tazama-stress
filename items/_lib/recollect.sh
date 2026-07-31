#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Re-collect evidence for a sweep whose LOAD RUN SUCCEEDED but whose evidence
# collection failed (e.g. the VPN dropped between the run and the collection).
#
#   bash _lib/recollect.sh <item-dir> "<rates>"
#   bash _lib/recollect.sh item-07-pg-connections "24 30 36 42 48 54"
#
# Nothing is lost in that situation: the per-rate msgId lists are still in
# $LG/runs/rate_<r>.json on the load-gen host, and the verdicts are still in
# Postgres with their written_at stamps. This just redoes steps 4 and 5.
set -uo pipefail

ITEM_DIR=${1:?usage: recollect.sh <item-dir> "<rates>"}
RATES=${2:?rates, space-separated}
LABEL=${LABEL:-$(basename "$ITEM_DIR")}
PG=${PG:-pg}; CORE=${CORE:-core}
LGHOST=${LGHOST:-jump}   # host that generated the load; see sweep.sh
LG=${LG:-/opt/tazama-loadgen}
PGCTR=${PGCTR:-tazama-stack-postgres-1}
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
S="ssh -F $SSHCFG"
EV="$ITEM_DIR/evidence"; mkdir -p "$EV"

$S "$PG" true 2>/dev/null || { echo "FATAL: cannot reach $PG. Is the VPN up?"; exit 1; }
$S "$LGHOST" true 2>/dev/null || { echo "FATAL: cannot reach $LGHOST. Is the VPN up?"; exit 1; }

echo "re-collecting evidence for $ITEM_DIR (rates: $RATES)"
: > "$EV/rate_summary.psv"
for r in $RATES; do
  $S "$LGHOST" "cd $LG && jq -r '.summary|\"$r|\(.actual_rate)|\(.settled)|\(.http_errors)|\(.ingest_p2_ms.p50)|\(.ingest_p2_ms.p95)\"' runs/rate_${r}.json" \
    >> "$EV/rate_summary.psv" 2>/dev/null
  $S "$LGHOST" "cd $LG && jq -r '.results[].msgId' runs/rate_${r}.json" > "$EV/msgids_R${r}.txt" 2>/dev/null
  printf '  rate %-3s msgIds=%s\n' "$r" "$(wc -l < "$EV/msgids_R${r}.txt")"
done
cat "$EV"/msgids_R*.txt | sort -u > "$EV/all_msgids.txt"
echo "  total msgIds=$(wc -l < "$EV/all_msgids.txt")"

{ echo "CREATE TEMP TABLE ids(id text);"; echo "COPY ids FROM STDIN;"; cat "$EV/all_msgids.txt"; echo "\\."
  echo "\\copy (select p.messageid, extract(epoch from p.ingest_at) from pacs002 p join ids on ids.id=p.messageid) to stdout with csv"
} | $S "$PG" "docker exec -i $PGCTR psql -U postgres -d raw_history -q" 2>/dev/null > "$EV/ingest_at.csv"
{ echo "CREATE TEMP TABLE ids(id text);"; echo "COPY ids FROM STDIN;"; cat "$EV/all_msgids.txt"; echo "\\."
  echo "\\copy (select e.messageid, extract(epoch from e.written_at), \
    (e.evaluation->'report'->'metaData'->>'prcgTmDP')::numeric/1e6, \
    (e.evaluation->'report'->'metaData'->>'prcgTmED')::numeric/1e6, \
    (e.evaluation->'report'->'tadpResult'->'typologyResult'->0->>'prcgTm')::numeric/1e6, \
    (e.evaluation->'report'->'tadpResult'->>'prcgTm')::numeric/1e6 \
    from evaluation e join ids on ids.id=e.messageid) to stdout with csv"
} | $S "$PG" "docker exec -i $PGCTR psql -U postgres -d evaluation -q" 2>/dev/null > "$EV/written_at.csv"
echo "  ingest=$(wc -l < "$EV/ingest_at.csv") written=$(wc -l < "$EV/written_at.csv")"

LEAKQ="docker exec tazama-valkey-1 valkey-cli EVAL \"local c=0 for _,k in ipairs(redis.call('keys','*')) do if redis.call('type',k)['ok']=='set' and redis.call('ttl',k)==-1 then c=c+1 end end return c\" 0"
VK=$($S "$CORE" "$LEAKQ" 2>/dev/null | tr -dc 0-9)
{ echo "valkey_before=0"; echo "valkey_after=${VK:-0}"; echo "valkey_leaked=${VK:-0}"
  echo "pacs002_rows_before=$($S "$PG" "docker exec $PGCTR psql -U postgres -d raw_history -t -A -c 'select count(*) from pacs002;'" 2>/dev/null | tr -dc 0-9)"
} > "$EV/state.txt"
echo "  NOTE: valkey_leaked is an absolute count, not a delta (pre-run baseline unavailable)"

for c in tazama-tms-1 tazama-ed-1 tazama-tp-1 tazama-tadp-1; do
  n=$($S "$CORE" "docker logs --since 60m $c 2>&1 | grep -ic 'too many clients'" 2>/dev/null | tr -dc 0-9)
  echo "$c too_many_clients=${n:-0}"
done > "$EV/errors.txt"

python3 "$(dirname "$0")/analyze-sweep.py" "$ITEM_DIR" "$LABEL"
