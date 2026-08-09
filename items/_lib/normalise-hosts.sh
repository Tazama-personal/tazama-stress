#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Make the six hosts comparable before anything is measured on them.
#
#   bash _lib/normalise-hosts.sh
#
# The audit found the rig shipped with wildly different network queueing limits:
# .32 had tcp_max_syn_backlog=256 and somaxconn=2048 while .16 had 65535 for both,
# a 256x difference. Every finding in this programme says the platform fails on
# QUEUEING rather than on CPU -- latency collapses at ~52 % utilisation because a
# transaction waits for the slowest of 34 parallel rules. Comparing a host with a
# 256-deep accept queue against one with 65535 is therefore not a like-for-like
# comparison, and any per-host throughput difference would be partly an artifact of
# the kernel defaults rather than the hardware or the placement.
#
# Values are the maximum already present somewhere in the rig, so this levels up
# rather than inventing numbers.
#
# Also sets vm.swappiness low: .16 carries 8 GB of swap and a swap-in on a Node
# service is exactly the kind of multi-millisecond stall that lands outside the
# 200 ms budget when it hits the slowest of 34 rules.
set -uo pipefail
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
HOSTS=${HOSTS:-"core core2 core3 core4 core5 jump"}
S="ssh -n -F $SSHCFG -o ConnectTimeout=10"

for h in $HOSTS; do
  echo "########## $h ##########"
  timeout 200 $S "$h" '
    cat > /etc/sysctl.d/99-tazama-perf.conf <<EOF
# Tazama performance rig -- levelled across all six hosts (item-set-003).
# Rationale in _lib/normalise-hosts.sh: the platform fails on queueing, so the
# accept and SYN queues must not differ between hosts under comparison.
net.core.somaxconn = 65535
net.ipv4.tcp_max_syn_backlog = 65535
net.core.netdev_max_backlog = 16384
net.ipv4.ip_local_port_range = 1024 65000
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_slow_start_after_idle = 0
fs.file-max = 2097152
fs.nr_open = 2097152
vm.swappiness = 10
vm.max_map_count = 262144
EOF
    sysctl -p /etc/sysctl.d/99-tazama-perf.conf >/dev/null 2>&1

    echo "  somaxconn=$(cat /proc/sys/net/core/somaxconn) syn_backlog=$(cat /proc/sys/net/ipv4/tcp_max_syn_backlog) ports=$(cat /proc/sys/net/ipv4/ip_local_port_range | tr -s "\t" "-") swappiness=$(cat /proc/sys/vm/swappiness)"
  ' 2>&1

  # daemon.json via a copied file, never an inline heredoc -- see fix-daemon-json.py
  scp -F "$SSHCFG" -q "$(dirname "$0")/fix-daemon-json.py" "$h:/tmp/fix-daemon-json.py"
  timeout 200 $S "$h" '
    py=$(command -v python3 || echo /usr/libexec/platform-python)
    out=$($py /tmp/fix-daemon-json.py 10.10.80.30:5000 2>&1)
    echo "  daemon.json: $out"
    case "$out" in CHANGED*) systemctl restart docker && sleep 4 && echo "  docker restarted: $(docker --version | cut -d, -f1)";; esac
    echo "  container nofile: $(docker run --rm --entrypoint sh alpine:3 -c "ulimit -n" 2>/dev/null || echo "n/a - no image yet")"
  ' 2>&1
done
