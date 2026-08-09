#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Full capability audit of every rig host, run against EMPTY machines.
#
#   bash _lib/host-audit.sh            # all hosts
#   HOSTS="core4 core5" bash _lib/host-audit.sh
#
# host-inventory.sh answers "what is reachable and what is on it". This answers
# "what can it actually do", which is the question that decides placement.
#
# Why each measurement is here, in placement terms:
#
#   single-core speed   typology-processor is Node and its per-transaction cost is
#                       single-threaded protobuf/JSON work. It is 34.9 % of stack
#                       CPU at 241 % of ONE core, so TP scales with clock, not with
#                       socket count. A 26-core host with a slow clock is a worse
#                       TP home than a 16-core host with a fast one.
#   CPU steal           every host is a VMware guest. Steal time is the hypervisor
#                       taking the CPU away, and it lands as a stall the guest
#                       cannot see in its own utilisation figures. The whole
#                       programme's finding is that this system dies on stalls, not
#                       on CPU, so steal is a first-class placement input and has
#                       never been measured here.
#   clock skew          latency is computed by differencing timestamps written on
#                       different hosts. .20 was found running EDT while the others
#                       ran +05. A skewed clock silently corrupts every number.
#   fsync latency       PostgreSQL commits at fsync speed, and every transaction
#                       writes history. Sequential MB/s is nearly irrelevant next
#                       to this.
#   TCP throughput+RTT  a cross-host NATS hop on the rule fan-out was measured
#                       twice as a net loss (item-09). Knowing the actual RTT
#                       between each pair says how much a hop costs before anything
#                       is deployed.
#   firewalld           .20 has it running. A replica that cannot reach the shared
#                       PostgreSQL, or a load generator that cannot reach TMS, fails
#                       in a way that reads as a broken build.
set -uo pipefail
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
HOSTS=${HOSTS:-"core core4 core5 core3 pg jump"}
S="ssh -F $SSHCFG -o ConnectTimeout=10"
OUT=${OUT:-/tmp/host-audit}
mkdir -p "$OUT"

# ---------------------------------------------------------------- static + bench
for h in $HOSTS; do
  echo "===================== $h ====================="
  timeout 300 $S "$h" 'set -u
    echo "## identity"
    echo "hostname:      $(hostname)"
    echo "os:            $(. /etc/os-release; echo "$PRETTY_NAME")"
    echo "kernel:        $(uname -r)"
    echo "uptime:        $(uptime -p 2>/dev/null || uptime)"
    echo "timezone:      $(timedatectl 2>/dev/null | awk -F": " "/Time zone/{print \$2}")"
    echo "utc_epoch:     $(date -u +%s.%N)"
    echo "ntp_sync:      $(timedatectl 2>/dev/null | awk -F": " "/synchronized/{print \$2}")"
    echo "virt:          $(systemd-detect-virt 2>/dev/null || echo unknown)"

    echo "## cpu"
    echo "model:         $(awk -F": " "/^model name/{print \$2; exit}" /proc/cpuinfo)"
    echo "cores_total:   $(nproc)"
    echo "sockets:       $(lscpu 2>/dev/null | awk -F": " "/^Socket\(s\)/{gsub(/ /,\"\",\$2); print \$2}")"
    echo "cores_per_sck: $(lscpu 2>/dev/null | awk -F": " "/^Core\(s\) per socket/{gsub(/ /,\"\",\$2); print \$2}")"
    echo "threads_per_c: $(lscpu 2>/dev/null | awk -F": " "/^Thread\(s\) per core/{gsub(/ /,\"\",\$2); print \$2}")"
    echo "mhz_current:   $(awk -F": " "/^cpu MHz/{print \$2; exit}" /proc/cpuinfo)"
    echo "numa_nodes:    $(lscpu 2>/dev/null | awk -F": " "/^NUMA node\(s\)/{gsub(/ /,\"\",\$2); print \$2}")"
    echo "flags_avx2:    $(grep -qw avx2 /proc/cpuinfo && echo yes || echo no)"
    echo "cpu_governor:  $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo n/a)"
    echo "tuned_profile: $(tuned-adm active 2>/dev/null | sed "s/Current active profile: //" || echo n/a)"

    echo "## memory"
    free -m | awk "/^Mem:/{printf \"ram_total_mb:   %s\nram_avail_mb:   %s\n\", \$2, \$7}"
    echo "swap_total_mb: $(free -m | awk "/^Swap:/{print \$2}")"
    echo "swappiness:    $(cat /proc/sys/vm/swappiness)"
    echo "thp:           $(cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null | tr -d "\n")"

    echo "## disk"
    df -h --output=source,size,used,avail,pcent,target / | tail -1 | \
      awk "{printf \"root_dev:      %s  size=%s used=%s avail=%s (%s)\n\", \$1,\$2,\$3,\$4,\$5}"
    for d in $(lsblk -dno NAME,TYPE 2>/dev/null | awk "\$2==\"disk\"{print \$1}"); do
      echo "blockdev:      /dev/$d rotational=$(cat /sys/block/$d/queue/rotational 2>/dev/null) sched=$(cat /sys/block/$d/queue/scheduler 2>/dev/null | tr -d "\n")"
    done

    echo "## limits and net tunables"
    echo "nofile_hard:   $(ulimit -Hn)"
    echo "somaxconn:     $(cat /proc/sys/net/core/somaxconn)"
    echo "tcp_max_syn:   $(cat /proc/sys/net/ipv4/tcp_max_syn_backlog)"
    echo "port_range:    $(cat /proc/sys/net/ipv4/ip_local_port_range)"
    echo "tw_reuse:      $(cat /proc/sys/net/ipv4/tcp_tw_reuse)"
    echo "conntrack_max: $(cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null || echo n/a)"

    echo "## docker"
    echo "docker:        $(docker --version 2>&1 | sed "s/Docker version //")"
    echo "compose:       $(docker compose version --short 2>&1)"
    echo "cgroup_ver:    $(docker info --format "{{.CgroupVersion}}" 2>/dev/null)"
    echo "storage_drv:   $(docker info --format "{{.Driver}}" 2>/dev/null)"
    echo "docker_root:   $(docker info --format "{{.DockerRootDir}}" 2>/dev/null)"
    echo "live_restore:  $(docker info --format "{{.LiveRestoreEnabled}}" 2>/dev/null)"
    echo "insecure_reg:  $(docker info --format "{{.RegistryConfig.IndexConfigs}}" 2>/dev/null | tr -d "\n" | cut -c1-160)"
    echo "containers:    $(docker ps -aq | wc -l)  images: $(docker images -q | wc -l)  volumes: $(docker volume ls -q | wc -l)"

    echo "## firewall"
    echo "firewalld:     $(systemctl is-active firewalld 2>&1)"
    if systemctl is-active --quiet firewalld; then
      echo "fw_zone:       $(firewall-cmd --get-default-zone 2>/dev/null)"
      echo "fw_ports:      $(firewall-cmd --list-ports 2>/dev/null)"
      echo "fw_services:   $(firewall-cmd --list-services 2>/dev/null)"
    fi
    echo "iptables_rules: $(iptables -S 2>/dev/null | wc -l)"
    echo "selinux:       $(getenforce 2>/dev/null || echo n/a)"

    echo "## steal time and idle load, 10 s window"
    read _ u1 n1 s1 i1 w1 irq1 sirq1 st1 _ < /proc/stat
    sleep 10
    read _ u2 n2 s2 i2 w2 irq2 sirq2 st2 _ < /proc/stat
    tot=$(( (u2+n2+s2+i2+w2+irq2+sirq2+st2) - (u1+n1+s1+i1+w1+irq1+sirq1+st1) ))
    stl=$(( st2 - st1 )); iow=$(( w2 - w1 )); bsy=$(( (u2+n2+s2)-(u1+n1+s1) ))
    awk -v t=$tot -v s=$stl -v w=$iow -v b=$bsy \
      "BEGIN{printf \"steal_pct:     %.3f\niowait_pct:    %.3f\nbusy_pct:      %.3f\n\", 100*s/t, 100*w/t, 100*b/t}"
    echo "loadavg:       $(cat /proc/loadavg)"

    echo "## single-core cpu, openssl sha256 and aes (higher = faster clock)"
    if command -v openssl >/dev/null; then
      openssl speed -seconds 2 sha256 2>/dev/null | tail -2 | head -1 | \
        awk "{printf \"sha256_1core:  %s (8k blocks, k/s)\n\", \$NF}"
      openssl speed -seconds 2 -evp aes-128-gcm 2>/dev/null | tail -1 | \
        awk "{printf \"aesgcm_1core:  %s (8k blocks, k/s)\n\", \$NF}"
    fi
    echo "## single-core integer+string, python (proxy for Node per-txn work)"
    python3 - <<PY 2>/dev/null || /usr/libexec/platform-python - <<PY 2>/dev/null
import time
t=time.time(); x=0
for i in range(3_000_000): x=(x*31+i)&0xffffffff
a=time.time()-t
t=time.time(); s=0
for i in range(300_000): s+=len(str(i)+"abc")
b=time.time()-t
print(f"py_intloop_s:  {a:.3f}")
print(f"py_strloop_s:  {b:.3f}")
PY

    echo "## disk: sequential write and fsync latency (postgres commit proxy)"
    dd if=/dev/zero of=/tmp/.audit.seq bs=1M count=512 oflag=direct 2>&1 | tail -1 | \
      sed "s/^/seq_write_1M:  /"
    dd if=/dev/zero of=/tmp/.audit.sync bs=8k count=2000 oflag=dsync 2>&1 | tail -1 | \
      sed "s/^/fsync_8k_x2000: /"
    rm -f /tmp/.audit.seq /tmp/.audit.sync
  ' 2>&1
  echo
done
