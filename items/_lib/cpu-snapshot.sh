#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Per-container CPU accounting snapshot. Runs ON the host under test.
#
# Prints one line per running container plus one host line:
#   ctr|<name>|<cpu_usec>|<mem_bytes>|<mem_peak>|<rbytes>|<wbytes>|<rios>|<wios>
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
  usec=""; dir=""
  case "$layout" in
    v2)
      for p in \
        "/sys/fs/cgroup/system.slice/docker-${full}.scope" \
        "/sys/fs/cgroup/docker/${full}" \
        "/sys/fs/cgroup/system.slice/system-docker.slice/docker-${full}.scope"; do
        if [ -r "$p/cpu.stat" ]; then
          usec=$(awk '$1=="usage_usec"{print $2}' "$p/cpu.stat")
          dir="$p"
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
  # Memory and block IO from the same cgroup, so one pass collects all three.
  # memory.current is the live footprint; memory.peak is the high-water mark since
  # the container started, which is what tells you whether a service is heading for
  # an OOM under load. io.stat is cumulative bytes and operations, differenced the
  # same way as CPU.
  mem=""; mempeak=""; rb=""; wb=""; rio=""; wio=""
  if [ -n "$dir" ] && [ -d "$dir" ]; then
    [ -r "$dir/memory.current" ] && mem=$(cat "$dir/memory.current" 2>/dev/null)
    [ -r "$dir/memory.peak" ] && mempeak=$(cat "$dir/memory.peak" 2>/dev/null)
    if [ -r "$dir/io.stat" ]; then
      # Sum across all block devices; per-device detail is not useful here.
      set -- $(awk '{for(i=2;i<=NF;i++){split($i,a,"=");s[a[1]]+=a[2]}}
                    END{printf "%d %d %d %d", s["rbytes"], s["wbytes"], s["rios"], s["wios"]}' "$dir/io.stat" 2>/dev/null)
      rb=${1:-}; wb=${2:-}; rio=${3:-}; wio=${4:-}
    fi
  fi
  [ -n "$usec" ] && echo "ctr|${name}|${usec}|${mem:-0}|${mempeak:-0}|${rb:-0}|${wb:-0}|${rio:-0}|${wio:-0}"
done

# host CPU: cumulative jiffies, so the same before/after subtraction applies
awk '/^cpu /{idle=$5+$6; tot=0; for(i=2;i<=NF;i++) tot+=$i; printf "host|%d|%d|", idle, tot}' /proc/stat
awk '/^procs_running/{print $2}' /proc/stat

# NATS message and byte counters, same cumulative-difference treatment. Bytes per
# transaction is the only direct measure of the payload every service pays to
# encode and decode -- CPU accounting shows the cost but not the cause.
curl -s -m 3 http://127.0.0.1:18222/varz 2>/dev/null | python3 -c "
import sys,json
try:
    d=json.load(sys.stdin)
    print('nats|%d|%d|%d|%d' % (d.get('in_msgs',0), d.get('out_msgs',0), d.get('in_bytes',0), d.get('out_bytes',0)))
except Exception: pass
" 2>/dev/null
