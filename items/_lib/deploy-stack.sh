#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Deploy one complete Tazama pipeline stack onto one host.
#
#   HOST=core4 bash _lib/deploy-stack.sh            # stack A on .20
#   HOST=core5 TP=2 bash _lib/deploy-stack.sh       # stack B on .16, 2 TP replicas
#
# One host gets ONE complete pipeline: tms, ed, tp x N, tadp, ef, 33 rules, and its
# OWN nats and valkey. Nothing is shared between stacks except the two database
# hosts. That is not a preference, it is the result of two measurements: splitting a
# single pipeline across hosts was tried twice (item-set-001 item-16,
# item-set-002 item-09) and p99 at 30 txn/s went 225.9 ms -> 1191.9 ms, because a
# transaction completes only when the slowest of 34 parallel rules answers, so
# per-message cross-host latency compounds through the fan-out instead of averaging.
#
# Databases are the deliberate exception and are split by host:
#   raw_history                            -> .32:6432  (read-hot, best disk in rig)
#   configuration, event_history, evaluation -> .38:6432
# Both via PgBouncer in transaction mode, which is mandatory rather than an
# optimisation: the 33 rules run the stock lib whose pools default to 10 each, three
# pools per rule, ~990 connections per stack against max_connections 600.
set -uo pipefail
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
HOST=${HOST:-core4}
PROJ=${PROJ:-tazama}
TP=${TP:-1}
TP_MAX_CPU=${TP_MAX_CPU:-8}
REG=${REG:-10.10.80.30:5000}
S="ssh -n -F $SSHCFG"
HERE="$(cd "$(dirname "$0")" && pwd)"
STACKSRC=${STACKSRC:-/tmp/claude-1000/-home-sohaib-Documents-frms-tazama-stress/1423217d-a88a-4f35-ab82-685317b0093f/scratchpad/stack/tazama-stack}
DEPLOY="$HERE/../item-set-003/deploy"

DB_CFG=10.10.80.38; DB_EVT=10.10.80.38; DB_EVAL=10.10.80.38; DB_RAW=10.10.80.32
DB_PORT=6432

COMPOSE="-f docker-compose.base.infrastructure.yaml -f docker-compose.base.override.yaml \
 -f docker-compose.full.cfg.yaml -f docker-compose.hub.core.yaml -f docker-compose.full.rules.yaml \
 -f stack-override.yml"

echo "== 1. ship the stack definition to $HOST =="
tar czf /tmp/stack-src.tgz -C "$(dirname "$STACKSRC")" "$(basename "$STACKSRC")"
$S "$HOST" 'rm -rf /opt/tazama-stack && mkdir -p /opt/tazama-stack'
scp -F "$SSHCFG" -q /tmp/stack-src.tgz "$HOST:/tmp/"
$S "$HOST" 'tar xzf /tmp/stack-src.tgz -C /tmp && cp -r /tmp/tazama-stack/. /opt/tazama-stack/ && rm -rf /tmp/tazama-stack'
scp -F "$SSHCFG" -q "$DEPLOY/stack-override.yml" "$HOST:/opt/tazama-stack/"

echo "== 2. repoint every env file at the split databases via PgBouncer =="
$S "$HOST" "cd /opt/tazama-stack/env && \
  sed -i \
    -e 's|^CONFIGURATION_DATABASE_HOST=.*|CONFIGURATION_DATABASE_HOST=$DB_CFG|' \
    -e 's|^CONFIGURATION_DATABASE_PORT=.*|CONFIGURATION_DATABASE_PORT=$DB_PORT|' \
    -e 's|^EVENT_HISTORY_DATABASE_HOST=.*|EVENT_HISTORY_DATABASE_HOST=$DB_EVT|' \
    -e 's|^EVENT_HISTORY_DATABASE_PORT=.*|EVENT_HISTORY_DATABASE_PORT=$DB_PORT|' \
    -e 's|^EVALUATION_DATABASE_HOST=.*|EVALUATION_DATABASE_HOST=$DB_EVAL|' \
    -e 's|^EVALUATION_DATABASE_PORT=.*|EVALUATION_DATABASE_PORT=$DB_PORT|' \
    -e 's|^RAW_HISTORY_DATABASE_HOST=.*|RAW_HISTORY_DATABASE_HOST=$DB_RAW|' \
    -e 's|^RAW_HISTORY_DATABASE_PORT=.*|RAW_HISTORY_DATABASE_PORT=$DB_PORT|' \
    -e 's|^LOG_LEVEL=.*|LOG_LEVEL=error|' \
    -e 's|^APM_ACTIVE=.*|APM_ACTIVE=false|' \
    *.env
  # SIDECAR_HOST must exist as a variable -- validateEnvVar requires it present --
  # but the logger never connects it (lumberjackService stays undefined), so no
  # sidecar container is deployed. Any value satisfies it.
  sed -i 's|^SIDECAR_HOST=.*|SIDECAR_HOST=127.0.0.1:15000|' *.env
  grep -h '_DATABASE_HOST\|_DATABASE_PORT' rule-executer.env tp.env tadp.env tms.env 2>/dev/null | sort -u"

echo "== 3. pull the two registry images =="
$S "$HOST" "docker pull -q $REG/typology-processor:perf-multihost >/dev/null 2>&1 && \
            docker pull -q $REG/event-adjudicator:perf-multihost   >/dev/null 2>&1 && \
            echo '  pulled ok' || echo '  PULL FAILED'"

echo "== 4. up, with tp scaled to $TP =="
timeout 1200 $S "$HOST" "cd /opt/tazama-stack && \
  TP_MAX_CPU=$TP_MAX_CPU docker compose -p $PROJ $COMPOSE up -d --scale tp=$TP 2>&1 | tail -4"

echo "== 5. settle 60 s for NATS subscription =="
sleep 60

echo "== 6. state =="
$S "$HOST" "cd /opt/tazama-stack
  echo \"  containers running: \$(docker ps -q | wc -l)  (expect 38 + tp replicas beyond the first)\"
  echo \"  tp replicas: \$(docker ps --format '{{.Names}}' | grep -c '\\-tp\\-')\"
  echo \"  images in use for tp/tadp:\"
  docker ps --filter name=-tp- --filter name=-tadp- --format '    {{.Names}} {{.Image}}' | head -6
  echo \"  restarting/unhealthy:\"
  docker ps --format '{{.Names}} {{.Status}}' | grep -iE 'restarting|unhealthy' | head -8 || echo '    none'
  echo \"  recent errors by service:\"
  for c in \$(docker ps --format '{{.Names}}' | grep -E '\\-(tms|ed|tp|tadp|ef)\\-' | head -8); do
    n=\$(docker logs --since 3m \$c 2>&1 | grep -ci 'error' || true)
    echo \"    \$c errors=\$n\"
  done"
