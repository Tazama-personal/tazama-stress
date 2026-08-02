#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Bring the rig back to a known, measurable state after a history fill, and PROVE
# it is in that state before a sweep is spent on it. Run from `items/`.
#
#   bash _lib/restore-and-verify.sh
#
# Order matters. Each step here exists because of a specific trap:
#   * rules are restarted with the pg shim stripped, because it is invisible to
#     `docker inspect` and would otherwise silently contaminate the baseline
#   * 60 s of settle time, because a check 12 s after a NATS-affecting restart
#     showed spurious 500s that were gone a minute later (trap 5)
#   * a warm pass before measuring, because Valkey and the Postgres buffer cache
#     are cold after an idle period and the first stage would read as a regression
#     (trap 11)
set -uo pipefail
CORE=${CORE:-core}; PG=${PG:-pg}; LGHOST=${LGHOST:-jump}
LG=${LG:-/opt/tazama-loadgen}; PGCTR=${PGCTR:-tazama-stack-postgres-1}
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
S="ssh -F $SSHCFG"
NP='export PATH=/root/.nvm/versions/node/v22.15.1/bin:$PATH'
LIBDIR="$(cd "$(dirname "$0")" && pwd)"

echo "== 1. strip the pg autoname shim and start the rule tier =="
bash "$LIBDIR/rule-pg-autoname.sh" off

echo "== 2. settle 60s for all 33 rules to re-subscribe to NATS =="
sleep 60

echo "== 3. verify state =="
bash "$LIBDIR/rule-pg-autoname.sh" status
$S root@$CORE 'echo "  containers up: $(docker ps -q | wc -l) (expect 44)"
  echo "  nats: $(curl -s http://127.0.0.1:18222/varz | python3 -c "import sys,json;d=json.load(sys.stdin);print({k:d.get(k) for k in [\"slow_consumers\",\"connections\"]})")"'
$S root@$PG "docker exec $PGCTR psql -U postgres -t -A -c 'show max_connections' | sed 's/^/  max_connections=/'
  docker exec $PGCTR psql -U postgres -t -A -c 'show jit' | sed 's/^/  jit=/'
  docker exec $PGCTR psql -U postgres -d raw_history -t -A -c 'select count(*) from pacs002' | sed 's/^/  pacs002_rows=/'"

echo "== 4. warm pass (120 txn, discarded) =="
$S root@$LGHOST "$NP; cd $LG && TAZAMA_UTILS_LIB=$LG/tazama-utils.js \
  node generate-payloads.js 700 warm.json --hot-accounts 50 2>&1 | tail -1 && \
  node rate-driver.js --rate 20 --duration 30 --payloads warm.json --out /tmp/warm-verify.json --offset 0 2>&1 | tail -1"
sleep 30

echo "== 5. confirm the warm pass actually completed end to end =="
$S root@$PG "docker exec $PGCTR psql -U postgres -d evaluation -t -A -c \
  \"select count(*) from evaluation where written_at > now() - interval '3 minutes'\"" \
  | sed 's/^/  evaluations in last 3 min: /'
echo "  (expect ~600 -- 20 txn/s x 30 s; a much smaller number means the pipeline is not healthy)"
