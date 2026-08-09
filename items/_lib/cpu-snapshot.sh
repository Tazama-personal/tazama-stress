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
  usec=""; dir=""; memdir=""; iodir=""
  case "$layout" in
    v2)
      for p in \
        "/sys/fs/cgroup/system.slice/docker-${full}.scope" \
        "/sys/fs/cgroup/docker/${full}" \
        "/sys/fs/cgroup/system.slice/system-docker.slice/docker-${full}.scope"; do
        if [ -r "$p/cpu.stat" ]; then
          usec=$(awk '$1=="usage_usec"{print $2}' "$p/cpu.stat")
          dir="$p"; memdir="$p"; iodir="$p"   # unified hierarchy: one directory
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
      # cgroup v1 uses a SEPARATE hierarchy per controller, so memory and blkio are
      # not under the cpuacct directory. This branch previously left dir empty, which
      # skipped the memory/IO block entirely: every v1 host reported CPU correctly and
      # memory/IO as a silent 0. It went unnoticed because the rig's only measured
      # host was .32 (v2) -- item-set-003 puts the stacks on .20 and .16, both v1, and
      # the IO chart is what found the Valkey snapshot stall worth 0 -> 12 txn/s.
      for m in "/sys/fs/cgroup/memory/docker/${full}" \
               "/sys/fs/cgroup/memory/system.slice/docker-${full}.scope"; do
        [ -r "$m/memory.usage_in_bytes" ] && { memdir="$m"; break; }
      done
      for b in "/sys/fs/cgroup/blkio/docker/${full}" \
               "/sys/fs/cgroup/blkio/system.slice/docker-${full}.scope"; do
        [ -r "$b/blkio.throttle.io_service_bytes" ] && { iodir="$b"; break; }
      done
      ;;
  esac
  # Memory is reported as a LEVEL (current and peak, since peak is what predicts an
  # OOM); CPU and IO are cumulative counters differenced across the load window.
  mem=""; mempeak=""; rb=""; wb=""; rio=""; wio=""
  if [ -n "$memdir" ] && [ -d "$memdir" ]; then
    if [ -r "$memdir/memory.current" ]; then           # v2
      mem=$(cat "$memdir/memory.current" 2>/dev/null)
      [ -r "$memdir/memory.peak" ] && mempeak=$(cat "$memdir/memory.peak" 2>/dev/null)
    elif [ -r "$memdir/memory.usage_in_bytes" ]; then  # v1
      mem=$(cat "$memdir/memory.usage_in_bytes" 2>/dev/null)
      [ -r "$memdir/memory.max_usage_in_bytes" ] && \
        mempeak=$(cat "$memdir/memory.max_usage_in_bytes" 2>/dev/null)
    fi
  fi
  if [ -n "$iodir" ] && [ -d "$iodir" ]; then
    if [ -r "$iodir/io.stat" ]; then                   # v2: key=value pairs
      # Sum across all block devices; per-device detail is not useful here.
      set -- $(awk '{for(i=2;i<=NF;i++){split($i,a,"=");s[a[1]]+=a[2]}}
                    END{printf "%d %d %d %d", s["rbytes"], s["wbytes"], s["rios"], s["wios"]}' "$iodir/io.stat" 2>/dev/null)
      rb=${1:-}; wb=${2:-}; rio=${3:-}; wio=${4:-}
    elif [ -r "$iodir/blkio.throttle.io_service_bytes" ]; then   # v1: "maj:min Op N"
      set -- $(awk '$2=="Read"{r+=$3} $2=="Write"{w+=$3} END{printf "%d %d", r, w}' \
                 "$iodir/blkio.throttle.io_service_bytes" 2>/dev/null)
      rb=${1:-}; wb=${2:-}
      set -- $(awk '$2=="Read"{r+=$3} $2=="Write"{w+=$3} END{printf "%d %d", r, w}' \
                 "$iodir/blkio.throttle.io_serviced" 2>/dev/null)
      rio=${1:-}; wio=${2:-}
    fi
  fi
  [ -n "$usec" ] && echo "ctr|${name}|${usec}|${mem:-0}|${mempeak:-0}|${rb:-0}|${wb:-0}|${rio:-0}|${wio:-0}"
done

# host CPU: cumulative jiffies, so the same before/after subtraction applies
awk '/^cpu /{idle=$5+$6; tot=0; for(i=2;i<=NF;i++) tot+=$i; printf "host|%d|%d|", idle, tot}' /proc/stat
awk '/^procs_running/{print $2}' /proc/stat

# Host-level block IO from /proc/diskstats, in 512-byte sectors -> bytes.
#
# Needed because per-CONTAINER block IO is unavailable on cgroup v1 at all: buffered
# writeback is not attributed to the container's blkio cgroup, only to the root, so
# every container reads "Total 0" on .20 and .16 while the root cgroup shows real
# traffic. cgroup v2 (.32) fixed this with cgroup writeback support, which is why the
# same collector attributes Postgres IO there correctly.
#
# Without this line a v1 stack host would report zero disk activity and look clean
# even while thrashing. The one finding that mattered most in this programme -- Valkey
# BGSAVE writing 61 MB per fork and stalling the tail -- is visible at host level even
# when it cannot be attributed to a container.
awk '$3 ~ /^(sd[a-z]+|nvme[0-9]+n[0-9]+|dm-[0-9]+)$/ {r+=$6; w+=$10}
     END{printf "hostio|%d|%d\n", r*512, w*512}' /proc/diskstats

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
