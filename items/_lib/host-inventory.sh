#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# What is on each host, and is it usable as a pipeline replica?
#
#   bash _lib/host-inventory.sh
#
# item-set-003 stands up a full pipeline per host and load-balances transactions
# between them, because splitting ONE pipeline across hosts was measured twice and
# is worse: a transaction completes only when the slowest of 34 rules answers, so
# a cross-host hop on the fan-out compounds instead of averaging out (item-09).
#
# A host is usable as a replica if it has Docker, enough cores to run 33 rules
# plus the five core services, and can reach the shared PostgreSQL on .34.
set -uo pipefail
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
HOSTS=${HOSTS:-"core core2 core3 core4 core5 pg jump"}

printf "%-7s %-15s %-6s %-6s %-6s %-10s %s\n" ALIAS HOST CORES RAM DOCKER CONTAINERS "PG REACHABLE"
for h in $HOSTS; do
  ip=$(awk -v a="$h" '$1=="Host" && $2==a {f=1; next} f && $1=="HostName" {print $2; exit}' "$SSHCFG")
  out=$(timeout 20 ssh -F "$SSHCFG" -o ConnectTimeout=8 "$h" '
    cores=$(nproc 2>/dev/null || echo ?)
    ram=$(free -g 2>/dev/null | awk "/^Mem:/{print \$2}" || echo ?)
    dk=$(docker --version >/dev/null 2>&1 && echo yes || echo no)
    ctr=$(docker ps -q 2>/dev/null | wc -l)
    pg=$(timeout 4 bash -c "cat </dev/null >/dev/tcp/10.10.80.34/15432" 2>/dev/null && echo yes || echo no)
    echo "$cores|$ram|$dk|$ctr|$pg"' 2>/dev/null)
  if [ -z "$out" ]; then
    printf "%-7s %-15s %s\n" "$h" "${ip:-?}" "UNREACHABLE"
  else
    IFS='|' read -r c r d n p <<< "$out"
    printf "%-7s %-15s %-6s %-6s %-6s %-10s %s\n" "$h" "${ip:-?}" "$c" "${r}GB" "$d" "$n" "$p"
  fi
done
