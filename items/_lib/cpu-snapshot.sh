#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Per-container CPU accounting snapshot. Runs ON the host under test.
#
# Prints one line per running container plus one host line:
#   ctr|<name>|<cpu_usec_cumulative>
#   host|<idle_jiffies>|<total_jiffies>|<procs_running>
#
# Why cgroup counters and not `docker stats`: `docker stats --no-stream` over 44
# containers costs 1-2 s of the SUT's own CPU and returns an instantaneous rate,
# so it both perturbs the measurement and misses everything between samples.
# Reading the cumulative cgroup counter once before and once after a rate stage
# costs ~44 file reads and yields exact CPU-seconds consumed during the window,
# which is what "cost per transaction per service" actually needs.
#
# Handles cgroup v2 (unified) and v1 (cpuacct), since RHEL 8 may run either.
set -uo pipefail

layout=""
[ -f /sys/fs/cgroup/cgroup.controllers ] && layout="v2"
[ -z "$layout" ] && [ -d /sys/fs/cgroup/cpu,cpuacct ] && layout="v1"
[ -z "$layout" ] && [ -d /sys/fs/cgroup/cpuacct ] && layout="v1alt"
echo "layout|$layout"

# name<TAB>id for every running container
docker ps --format '{{.Names}}\t{{.ID}}' 2>/dev/null | while IFS=$'\t' read -r name id; do
  [ -z "$id" ] && continue
  full=$(docker inspect -f '{{.Id}}' "$id" 2>/dev/null)
  [ -z "$full" ] && continue
  usec=""
  case "$layout" in
    v2)
      for p in \
        "/sys/fs/cgroup/system.slice/docker-${full}.scope/cpu.stat" \
        "/sys/fs/cgroup/docker/${full}/cpu.stat" \
        "/sys/fs/cgroup/system.slice/system-docker.slice/docker-${full}.scope/cpu.stat"; do
        if [ -r "$p" ]; then
          usec=$(awk '$1=="usage_usec"{print $2}' "$p")
          break
        fi
      done
      ;;
    v1|v1alt)
      base=/sys/fs/cgroup/cpu,cpuacct
      [ "$layout" = v1alt ] && base=/sys/fs/cgroup/cpuacct
      for p in "$base/docker/${full}/cpuacct.usage" \
               "$base/system.slice/docker-${full}.scope/cpuacct.usage"; do
        if [ -r "$p" ]; then
          # cpuacct.usage is nanoseconds; normalise to microseconds
          usec=$(( $(cat "$p") / 1000 ))
          break
        fi
      done
      ;;
  esac
  [ -n "$usec" ] && echo "ctr|${name}|${usec}"
done

# host CPU: cumulative jiffies, so the same before/after subtraction applies
awk '/^cpu /{idle=$5+$6; tot=0; for(i=2;i<=NF;i++) tot+=$i; printf "host|%d|%d|", idle, tot}' /proc/stat
awk '/^procs_running/{print $2}' /proc/stat
