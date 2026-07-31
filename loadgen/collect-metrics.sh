#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Samples the two things that actually break, plus host load, every INTERVAL
# seconds until killed. Run this in a second terminal for the whole ramp.
#
#   FAILURE MODE 1: Postgres connection exhaustion  -> pg_conns approaching 100
#   FAILURE MODE 2: NATS slow-consumer disconnects  -> valkey_keys climbing
#                   (leaked fan-in sets == incomplete rule fan-in)
set -uo pipefail
: "${SSHPASS:?set SSHPASS to the server password}"; export SSHPASS
CORE=${CORE:-10.10.80.32}; PG=${PG:-10.10.80.34}
INTERVAL=${INTERVAL:-5}
OUT=${1:-metrics-$(date -u +%Y%m%dT%H%M%SZ).csv}
S="sshpass -e ssh -o StrictHostKeyChecking=no -o ConnectTimeout=5"

echo "ts,pg_conns,pg_max,valkey_keys,core_load1,core_cpu_idle,tms_cpu,tp_cpu,tadp_cpu,ed_cpu,evals,pacs002" > "$OUT"
echo "sampling every ${INTERVAL}s -> $OUT   (Ctrl-C to stop)"
while true; do
  TS=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  read -r PGC PGM EV P2 <<<"$($S root@$PG "
    docker exec tazama-stack-postgres-1 psql -U postgres -t -A -c \
      \"select count(*) from pg_stat_activity;\" | tr -d '\n'; echo -n ' '
    docker exec tazama-stack-postgres-1 psql -U postgres -t -A -c \
      \"select setting from pg_settings where name='max_connections';\" | tr -d '\n'; echo -n ' '
    docker exec tazama-stack-postgres-1 psql -U postgres -d evaluation -t -A -c \
      \"select count(*) from evaluation;\" | tr -d '\n'; echo -n ' '
    docker exec tazama-stack-postgres-1 psql -U postgres -d raw_history -t -A -c \
      \"select count(*) from pacs002;\" | tr -d '\n'" 2>/dev/null)"
  read -r VK L1 IDLE TMS TP TADP ED <<<"$($S root@$CORE "
    docker exec tazama-valkey-1 valkey-cli DBSIZE 2>/dev/null | tr -d '\r\n'; echo -n ' '
    cut -d' ' -f1 /proc/loadavg | tr -d '\n'; echo -n ' '
    vmstat 1 2 | tail -1 | awk '{print \$15}' | tr -d '\n'; echo -n ' '
    docker stats --no-stream --format '{{.Name}} {{.CPUPerc}}' \
      tazama-tms-1 tazama-tp-1 tazama-tadp-1 tazama-ed-1 2>/dev/null \
      | awk '{gsub(/%/,\"\",\$2); printf \"%s \", \$2}'" 2>/dev/null)"
  echo "$TS,${PGC:-},${PGM:-},${VK:-},${L1:-},${IDLE:-},${TMS:-},${TP:-},${TADP:-},${ED:-},${EV:-},${P2:-}" >> "$OUT"
  printf '\r%s  pg=%s/%s valkey_keys=%s load=%s idle=%s%%  evals=%s ' \
    "$TS" "${PGC:-?}" "${PGM:-?}" "${VK:-?}" "${L1:-?}" "${IDLE:-?}" "${EV:-?}"
  sleep "$INTERVAL"
done
