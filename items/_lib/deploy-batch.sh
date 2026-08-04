#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Deploy the TP + TADProc batching change and prove it before measuring.
#
#   bash _lib/deploy-batch.sh
#
# TP sends one message carrying every typology that completed on an invocation,
# instead of up to 31. Both services accept the single form as well, so order does
# not strictly matter -- but TADProc goes first anyway, so it can already read the
# batch before TP starts sending one.
#
# Each step here exists because skipping it has cost a cycle:
#   * a compose recreate WIPES the pg pool shim, which is the largest win on the
#     rig and is invisible to `docker inspect`
#   * a NATS-affecting restart needs ~60 s before load, or the run reads as a
#     broken pipeline
#   * a completion check must precede any performance number: an earlier TP change
#     looked like a 28 % win for hours while silently dropping half the verdicts
set -uo pipefail
CORE=${CORE:-core}; PG=${PG:-pg}; LGHOST=${LGHOST:-jump}
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
S="ssh -F $SSHCFG"
SRC=${SRC:-/home/sohaib/Documents/frms/tazama-personal}
LIBDIR="$(cd "$(dirname "$0")" && pwd)"
COMPOSE="-f docker-compose.base.infrastructure.yaml -f docker-compose.base.override.yaml \
 -f docker-compose.full.cfg.yaml -f docker-compose.hub.core.yaml -f docker-compose.full.rules.yaml \
 -f docker-compose.utils.pgadmin.yaml -f docker-compose.utils.hasura.yaml \
 -f docker-compose.tms-optimized.yaml -f docker-compose.tp-perf.yaml -f docker-compose.tadp-perf.yaml"

echo "== 1. ship sources and build both images on core =="
for svc in typology-processor event-adjudicator; do
  ( cd "$SRC/$svc" && tar czf "/tmp/$svc.tgz" \
      --exclude=node_modules --exclude=.git --exclude=build --exclude=coverage . )
  scp -F "$SSHCFG" -q "/tmp/$svc.tgz" root@$CORE:/tmp/
done
$S root@$CORE "set -e
  rm -rf /opt/build-tp /opt/build-tadp && mkdir -p /opt/build-tp /opt/build-tadp
  tar xzf /tmp/typology-processor.tgz -C /opt/build-tp
  tar xzf /tmp/event-adjudicator.tgz  -C /opt/build-tadp
  cd /opt/build-tp   && docker build --build-arg GH_TOKEN='${GH_TOKEN:-}' -t tazamaorg/typology-processor:3.0.0-batch . 2>&1 | tail -1
  cd /opt/build-tadp && docker build --build-arg GH_TOKEN='${GH_TOKEN:-}' -t tazamaorg/event-adjudicator:3.0.0-batch  . 2>&1 | tail -1"

echo "== 2. deploy TADProc first, then TP =="
$S root@$CORE "cd /opt/tazama-stack
  cat > docker-compose.tadp-perf.yaml <<'EOF'
services:
  tadp:
    image: tazamaorg/event-adjudicator:3.0.0-batch
EOF
  cat > docker-compose.tp-perf.yaml <<'EOF'
services:
  tp:
    image: tazamaorg/typology-processor:3.0.0-batch
EOF
  docker compose -p tazama $COMPOSE up -d --no-deps tadp 2>&1 | tail -2
  sleep 20
  docker compose -p tazama $COMPOSE up -d --no-deps tp 2>&1 | tail -2"

echo "== 3. re-apply the pg pool shim (the recreates just wiped it) =="
bash "$LIBDIR/pg-poolmax.sh" on 4 | tail -2

echo "== 4. settle 60s for NATS re-subscription =="
sleep 60

echo "== 5. verify state =="
bash "$LIBDIR/pg-poolmax.sh" status | tail -1
$S root@$CORE 'echo "  containers up: $(docker ps -q | wc -l) (expect 44)"
  docker inspect tazama-tp-1 tazama-tadp-1 --format "  {{.Name}} {{.Config.Image}}"
  for c in tazama-tp-1 tazama-tadp-1; do echo "  $c errors=$(docker logs --since 3m $c 2>&1 | grep -ci error)"; done'

echo "== 6. CORRECTNESS FIRST: 40 transactions must all produce a verdict =="
$S root@$LGHOST 'export PATH=/root/.nvm/versions/node/v22.15.1/bin:$PATH; cd /opt/tazama-loadgen && \
  TAZAMA_UTILS_LIB=$PWD/tazama-utils.js node generate-payloads.js 200 batchcheck.json --hot-accounts 50 2>&1 | tail -1 && \
  node rate-driver.js --rate 4 --duration 10 --payloads batchcheck.json --out /tmp/batchcheck.json --offset 0 2>&1 | tail -1'
sleep 60
$S root@$PG "docker exec tazama-stack-postgres-1 psql -U postgres -d evaluation -t -A -c \
  \"select count(*) || ' evaluated, ' || max(jsonb_array_length(evaluation->'report'->'tadpResult'->'typologyResult')) || ' typologies each' \
    from evaluation where written_at > now() - interval '3 minutes'\"" | sed 's/^/  /'
echo "  EXPECT: 40 evaluated, 31 typologies each. Anything less -- STOP and revert;"
echo "  do not measure a build that is losing verdicts."
