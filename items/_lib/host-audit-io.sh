#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# The three measurements host-audit.sh could not give, on the six allotted hosts:
# disk commit latency, clock skew, and the network matrix.
#
#   bash _lib/host-audit-io.sh
#
# Placement rationale for each:
#
#   pg_test_fsync   PostgreSQL commits at fdatasync speed and every transaction
#                   writes history rows. This is THE number that decides which
#                   host gets the database. Measured with postgres's own tool
#                   rather than dd, because dd's oflag=dsync is a different
#                   syscall pattern than the WAL writer's. Every allotted host
#                   reports rotational=1, so this is not a formality -- .34, the
#                   only host that reported an SSD, is no longer available.
#
#   clock skew      round-trip latency is computed by differencing an ingest
#                   timestamp written on the load generator against a written_at
#                   timestamp written by TMS on a different host. Skew between
#                   those clocks is added to every latency figure, silently. .20
#                   runs America/New_York while the rest run Asia/Karachi, so this
#                   must be confirmed as display-only and not a real offset.
#                   Sampled concurrently -- sampling sequentially measures the ssh
#                   handshake instead of the offset.
#
#   network matrix  a cross-host NATS hop on the rule fan-out was measured twice
#                   as a net loss (item-09), and the load generator must reach TMS
#                   on every replica. RTT says what a hop costs; throughput says
#                   whether the 730 KB/txn the pipeline moves fits.
set -uo pipefail
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
HOSTS=${HOSTS:-"core core2 core3 core4 core5 jump"}
S="ssh -F $SSHCFG -o ConnectTimeout=10"
declare -A IP=( [core]=10.10.80.32 [core2]=10.10.80.30 [core3]=10.10.80.38 \
                [core4]=10.10.80.20 [core5]=10.10.80.16 [jump]=10.10.80.41 )

# ------------------------------------------------------------------ clock skew
# Differencing `date` over ssh cannot resolve skew below its own sample window
# (~1 s), which is 5x larger than the p99 being measured -- useless. chronyd runs
# on every host, so ask chrony directly: its own estimate of this clock's offset
# from the NTP source, in seconds, plus the timezone for the log-reading trap.
echo "===== clock offset per host, from chronyd (authoritative) ====="
printf "%-7s %-14s %-13s %-11s %s\n" HOST TZ LAST_OFFSET RMS_OFFSET STATUS
for h in $HOSTS; do
  timeout 40 $S "$h" '
    tz=$(timedatectl 2>/dev/null | awk -F"[:(]" "/Time zone/{gsub(/ /,\"\",\$2); print \$2}")
    if command -v chronyc >/dev/null 2>&1; then
      lo=$(chronyc tracking 2>/dev/null | awk -F": " "/^Last offset/{print \$2}")
      rm=$(chronyc tracking 2>/dev/null | awk -F": " "/^RMS offset/{print \$2}")
      st=$(chronyc tracking 2>/dev/null | awk -F": " "/^Leap status/{print \$2}")
    else
      lo=no-chronyc; rm=-; st=-
    fi
    printf "%-14s %-13s %-11s %s\n" "$tz" "$lo" "$rm" "$st"' 2>/dev/null |
    sed "s/^/$(printf '%-7s' "$h")/"
done
echo "  offsets are seconds vs the NTP source. Anything above ~0.010 s distorts a"
echo "  200 ms p99 gate measured across two hosts."
echo

# --------------------------------------------------------- disk commit latency
echo "===== disk: postgres commit latency (pg_test_fsync, 3 s per method) ====="
for h in $HOSTS; do
  echo "---------- $h (${IP[$h]}) ----------"
  timeout 500 $S "$h" '
    docker pull -q postgres:18 >/dev/null 2>&1
    rm -rf /var/tmp/pgf && mkdir -p /var/tmp/pgf
    # pg_test_fsync indents its result lines, so the pattern must not be anchored
    # to start-of-line; and only the one-8kB-write section is the commit proxy.
    docker run --rm -v /var/tmp/pgf:/d postgres:18 pg_test_fsync -f /d/t -s 3 2>&1 |
      awk "/one 8kB write/{s=1} /two 8kB writes/{s=0} s" |
      grep -E "ops/sec" | sed "s/^[[:space:]]*/  /"
    echo "  sequential 512MB O_DIRECT:"
    dd if=/dev/zero of=/var/tmp/pgf/seq bs=1M count=512 oflag=direct 2>&1 | tail -1 | sed "s/^/    /"
    rm -rf /var/tmp/pgf
  ' 2>&1
done
echo

# ------------------------------------------------------------------- RTT matrix
echo "===== network RTT matrix (10 pings, avg/max ms) ====="
printf "%-9s" "from\\to"; for d in $HOSTS; do printf "%-15s" "$d"; done; echo
for s in $HOSTS; do
  printf "%-9s" "$s"
  for d in $HOSTS; do
    if [ "$s" = "$d" ]; then printf "%-15s" "-"; continue; fi
    r=$(timeout 40 $S "$s" "ping -c 10 -i 0.2 -q ${IP[$d]} 2>/dev/null | awk -F/ '/rtt|round-trip/{printf \"%.2f/%.2f\", \$5, \$7}'" 2>/dev/null)
    printf "%-15s" "${r:-x}"
  done
  echo
done
echo

# ------------------------------------------------------------ TCP throughput
# nc exists only on .32, so both ends run busybox nc from node:20-alpine over host
# networking. Same binary on every host, which removes a tool-version variable as
# well as the missing-package problem. Timed on the source, with the ssh handshake
# outside the measurement.
echo "===== TCP throughput, 300 MB per pair (MB/s) ====="
NCIMG=node:20-alpine
for d in $HOSTS; do
  for s in $HOSTS; do
    [ "$s" = "$d" ] && continue
    $S "$d" "docker rm -f ncsrv >/dev/null 2>&1
      docker run -d --rm --name ncsrv --network host $NCIMG \
        sh -c 'nc -l -p 5201 >/dev/null' >/dev/null 2>&1; sleep 1" >/dev/null 2>&1
    r=$(timeout 180 $S "$s" "t0=\$(date +%s.%N)
      docker run --rm --network host $NCIMG sh -c \
        'dd if=/dev/zero bs=1M count=300 2>/dev/null | nc -w 10 ${IP[$d]} 5201' >/dev/null 2>&1
      t1=\$(date +%s.%N)
      awk -v a=\$t0 -v b=\$t1 'BEGIN{d=b-a; if(d>0) printf \"%.1f\", 300/d; else print \"n/a\"}'" 2>/dev/null)
    printf "  %-6s -> %-6s %8s MB/s\n" "$s" "$d" "${r:-n/a}"
    $S "$d" 'docker rm -f ncsrv >/dev/null 2>&1' >/dev/null 2>&1
  done
done
