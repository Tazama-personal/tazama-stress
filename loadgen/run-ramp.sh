#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Tazama concurrency-ramp load driver (Newman).
#
# Runs a series of stages at increasing worker concurrency. For each stage it
# records the exact UTC wall-clock window so analyze.sh can attribute DB-side
# evaluations to that stage and compute END-TO-END latency + completion ratio.
#
# Newman is CLOSED-LOOP (each worker waits for a response before sending the
# next). So we ramp CONCURRENCY, not arrival rate, and report the ACHIEVED tps
# each stage reached. That is sufficient to locate a knee; see docs for the
# open-loop caveat.
set -uo pipefail

ENVFILE=${ENVFILE:-env-stress.json}
PAYLOADS=${PAYLOADS:-payloads.json}
STAGES=${STAGES:-"1 2 4 6 8 12 16 24 32"}
ITER_PER_WORKER=${ITER_PER_WORKER:-40}
COOLDOWN=${COOLDOWN:-25}
OUTDIR=${OUTDIR:-runs/$(date -u +%Y%m%dT%H%M%SZ)}
NEWMAN=${NEWMAN:-./node_modules/.bin/newman}

mkdir -p "$OUTDIR"
command -v jq >/dev/null || { echo "FATAL: jq required"; exit 1; }
[[ -f $PAYLOADS ]] || { echo "FATAL: payload file $PAYLOADS not found (run generate-payloads.js)"; exit 1; }

TOTAL_AVAIL=$(jq 'length' "$PAYLOADS")
echo "== Tazama ramp =="
echo "   payloads available : $TOTAL_AVAIL"
echo "   stages             : $STAGES"
echo "   iterations/worker  : $ITER_PER_WORKER"
echo "   output             : $OUTDIR"
echo

OFFSET=0
echo '[]' > "$OUTDIR/stages.json"

# --- MANDATORY WARM-UP ------------------------------------------------------
# Event Director has a variable-shadowing bug on its cache-miss path: the first
# transaction per (tenant, txTp) after a cold start or network-map eviction
# dispatches ZERO rules and never produces an evaluation. Burn one transaction
# here so it is not miscounted as loss in stage 1.
echo "-- warm-up (1 discarded txn: works around ED cache-miss bug) --"
jq -c '.[0:1]' "$PAYLOADS" > "$OUTDIR/warmup.json"
$NEWMAN run tazama-load.postman_collection.json -e "$ENVFILE" \
  -d "$OUTDIR/warmup.json" --reporters cli --reporter-cli-no-console \
  --reporter-cli-no-assertions 2>&1 | grep -E 'POST|iterations' | tail -3
OFFSET=1
sleep 5
echo

for W in $STAGES; do
  NEED=$((W * ITER_PER_WORKER))
  if (( OFFSET + NEED > TOTAL_AVAIL )); then
    echo "!! stopping: need $NEED more payloads, only $((TOTAL_AVAIL-OFFSET)) left."
    echo "   regenerate with: node generate-payloads.js <bigger N> $PAYLOADS"
    break
  fi

  # Disjoint payload slice per worker -> no duplicate MsgIds (they hit a UNIQUE
  # constraint on (messageid,tenantid) and would be silently dropped).
  for ((w=0; w<W; w++)); do
    FROM=$((OFFSET + w * ITER_PER_WORKER))
    jq -c ".[$FROM:$((FROM+ITER_PER_WORKER))]" "$PAYLOADS" > "$OUTDIR/w${W}_${w}.json"
  done
  OFFSET=$((OFFSET + NEED))

  # Exact msgId manifest for this stage -> lets analyze.sh attribute DB rows
  # by IDENTITY instead of by time window (immune to drain overlap).
  cat "$OUTDIR"/w${W}_*.json | jq -r '.[].msgIdPacs002' > "$OUTDIR/msgids_W${W}.txt"

  echo "-- stage W=$W  ($NEED transactions) --"
  T0=$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ); S0=$(date +%s.%N)
  for ((w=0; w<W; w++)); do
    $NEWMAN run tazama-load.postman_collection.json \
      -e "$ENVFILE" -d "$OUTDIR/w${W}_${w}.json" \
      --reporters json --reporter-json-export "$OUTDIR/res_W${W}_${w}.json" \
      --silent >/dev/null 2>&1 &
  done
  wait
  S1=$(date +%s.%N); T1=$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ)
  ELAPSED=$(echo "$S1 - $S0" | bc)

  # Aggregate HTTP-layer (ingest) results for this stage.
  jq -s --arg w "$W" --arg t0 "$T0" --arg t1 "$T1" --arg el "$ELAPSED" '
    [.[].run.executions[]] as $ex
    | ($ex | map(select(.item.name=="pacs002"))) as $p2
    | ($ex | map(select(.item.name=="pacs008"))) as $p8
    | ($ex | map(.response.responseTime // empty) | sort) as $all
    | {workers: ($w|tonumber), t0:$t0, t1:$t1, elapsed_s: ($el|tonumber),
       txns: ($p2|length),
       achieved_tps: (if ($el|tonumber)>0 then (($p2|length)/($el|tonumber)) else 0 end),
       http_non200: ($ex | map(select((.response.code // 0) != 200)) | length),
       http_errors: ($ex | map(select(.response == null)) | length),
       ingest_ms: {
         p50: ($all | if length>0 then .[(length*0.50|floor)] else null end),
         p95: ($all | if length>0 then .[(length*0.95|floor)] else null end),
         p99: ($all | if length>0 then .[(length*0.99|floor)] else null end),
         max: ($all | if length>0 then .[length-1] else null end)},
       pacs008_p95: ($p8 | map(.response.responseTime // empty) | sort
                     | if length>0 then .[(length*0.95|floor)] else null end),
       pacs002_p95: ($p2 | map(.response.responseTime // empty) | sort
                     | if length>0 then .[(length*0.95|floor)] else null end)}
  ' "$OUTDIR"/res_W${W}_*.json > "$OUTDIR/stage_W${W}.json"

  jq -r '"   achieved \(.achieved_tps|.*10|round/10) tps | ingest p50=\(.ingest_ms.p50)ms p95=\(.ingest_ms.p95)ms p99=\(.ingest_ms.p99)ms | non200=\(.http_non200) errs=\(.http_errors)"' \
    "$OUTDIR/stage_W${W}.json"

  jq -s '.[0] + [.[1]]' "$OUTDIR/stages.json" "$OUTDIR/stage_W${W}.json" > "$OUTDIR/stages.tmp" \
    && mv "$OUTDIR/stages.tmp" "$OUTDIR/stages.json"

  echo "   cooling down ${COOLDOWN}s (letting the async pipeline drain)..."
  sleep "$COOLDOWN"
done

rm -f "$OUTDIR"/w*_*.json
echo
echo "Done. Stage summary: $OUTDIR/stages.json"
echo "Next: ./analyze.sh $OUTDIR    # joins against DB for end-to-end + completion ratio"
