#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Rank every query the platform issues, by total time spent.
#
#   bash _lib/pgss.sh reset      # zero the counters, immediately before a load run
#   bash _lib/pgss.sh report     # ranked output after it
#
# pg_stat_statements attributes cost to a NORMALISED query text, so two rules
# running structurally identical SQL collapse into one row -- which is what you
# want when ranking, and worth remembering when mapping a row back to a service.
#
# Why this matters more than per-service CPU: a rule's `prcgTm` is wall time and
# its container CPU is Node's own work, so neither shows what the DATABASE spent.
# A rule that scans 141 M rows looks cheap in both while costing the platform its
# latency budget.
#
# Requires shared_preload_libraries = 'pg_stat_statements' and a Postgres restart.
set -uo pipefail
ACTION=${1:-report}
PG=${PG:-pg}; PGCTR=${PGCTR:-tazama-stack-postgres-1}
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
S="ssh -F $SSHCFG"
DBS=${DBS:-"evaluation raw_history event_history configuration"}
LIMIT=${LIMIT:-14}

case "$ACTION" in
reset)
  for d in $DBS; do
    $S root@$PG "docker exec $PGCTR psql -U postgres -d $d -t -A -c 'select pg_stat_statements_reset() is not null'" >/dev/null 2>&1
  done
  echo "pg_stat_statements reset across: $DBS"
  ;;
report)
  for d in $DBS; do
    echo "=============== $d ==============="
    $S root@$PG "docker exec $PGCTR psql -U postgres -d $d -P pager=off -c \"
      select
        calls,
        round(total_exec_time)::bigint            as total_ms,
        round(mean_exec_time::numeric, 2)         as mean_ms,
        round(max_exec_time::numeric)::bigint     as max_ms,
        rows,
        round(rows::numeric / greatest(calls,1))  as rows_per_call,
        round(100 * total_exec_time / nullif(sum(total_exec_time) over (), 0), 1) as pct,
        left(regexp_replace(query, '\\s+', ' ', 'g'), 96) as query
      from pg_stat_statements
      where query not like '%pg_stat_statements%'
        and query not like '%COPY %'
      order by total_exec_time desc
      limit $LIMIT\"" 2>/dev/null
  done
  ;;
*) echo "usage: pgss.sh reset|report"; exit 2;;
esac
