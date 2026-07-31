#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Joins ramp results against the evaluation DB to produce the two numbers that
# actually matter, per stage:
#   * END-TO-END evaluation latency  (Tazama's own ns-precision prcgTm stamps)
#   * COMPLETION RATIO              (evaluations produced / transactions submitted)
# Attribution is by exact pacs.002 MsgId, not by time window.
set -uo pipefail
OUTDIR=${1:?usage: ./analyze.sh runs/<stamp>}
PGHOST=${PGHOST:-10.10.80.34}
PGSSH=${PGSSH:-root@10.10.80.34}
PGCTR=${PGCTR:-tazama-stack-postgres-1}
export SSHPASS=${SSHPASS:?set SSHPASS to the server password}

printf '%-8s %-9s %-9s %-9s %-8s %-8s %-9s %-9s %-9s %-9s\n' \
  WORKERS TPS SUBMITTED EVALUATED LOSS% ING_p95 DP_p95 TYP_p50 TYP_p95 TADP_p95
printf '%.0s-' {1..104}; echo

for f in "$OUTDIR"/stage_W*.json; do
  W=$(jq -r '.workers' "$f")
  TPS=$(jq -r '.achieved_tps|.*10|round/10' "$f")
  SUB=$(jq -r '.txns' "$f")
  ING=$(jq -r '.ingest_ms.p95' "$f")
  IDS="$OUTDIR/msgids_W${W}.txt"
  [[ -f $IDS ]] || { echo "  (no msgid manifest for W=$W)"; continue; }

  # Build a VALUES list of this stage's msgIds and aggregate only those rows.
  { echo "CREATE TEMP TABLE ids(id text);"
    echo "COPY ids FROM STDIN;"
    cat "$IDS"
    echo "\\."
    cat <<'SQL'
SELECT count(*) AS evaluated,
  round((percentile_cont(0.95) WITHIN GROUP (ORDER BY dp))::numeric,1)   AS dp_p95,
  round((percentile_cont(0.50) WITHIN GROUP (ORDER BY typ))::numeric,1)  AS typ_p50,
  round((percentile_cont(0.95) WITHIN GROUP (ORDER BY typ))::numeric,1)  AS typ_p95,
  round((percentile_cont(0.95) WITHIN GROUP (ORDER BY tadp))::numeric,1) AS tadp_p95
FROM (
  SELECT ((e.evaluation->'report'->'metaData'->>'prcgTmDP')::numeric)/1e6 dp,
         ((e.evaluation->'report'->'tadpResult'->'typologyResult'->0->>'prcgTm')::numeric)/1e6 typ,
         ((e.evaluation->'report'->'tadpResult'->>'prcgTm')::numeric)/1e6 tadp
  FROM evaluation e JOIN ids ON ids.id = e.messageid
) s;
SQL
  } > /tmp/_an_$W.sql

  R=$(sshpass -e ssh -o StrictHostKeyChecking=no "$PGSSH" \
        "docker exec -i $PGCTR psql -U postgres -d evaluation -t -A -F'|' -q" \
        < /tmp/_an_$W.sql 2>/dev/null | grep -E '^[0-9]' | tail -1)
  EV=$(cut -d'|' -f1 <<<"$R"); DP=$(cut -d'|' -f2 <<<"$R")
  T50=$(cut -d'|' -f3 <<<"$R"); T95=$(cut -d'|' -f4 <<<"$R"); TA=$(cut -d'|' -f5 <<<"$R")
  LOSS=$(awk -v s="$SUB" -v e="${EV:-0}" 'BEGIN{if(s>0)printf "%.1f",(s-e)*100/s; else print "-"}')
  printf '%-8s %-9s %-9s %-9s %-8s %-8s %-9s %-9s %-9s %-9s\n' \
    "$W" "$TPS" "$SUB" "${EV:-?}" "$LOSS" "$ING" "${DP:-?}" "${T50:-?}" "${T95:-?}" "${TA:-?}"
  rm -f /tmp/_an_$W.sql
done
echo
echo "READ THIS: ING_p95 is the SYNCHRONOUS HTTP response (what Newman sees)."
echo "           TYP_p95 is the ASYNC fan-in wait -- the real business latency."
echo "           They diverge hard past the knee. LOSS% > 0 means dropped transactions."
