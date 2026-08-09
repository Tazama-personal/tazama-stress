# Host audit — six allotted machines, measured empty

Measured 2026-08-06 after every host was pruned to bare metal (0 containers,
0 images, 0 volumes, 0 build cache). Nothing was inferred from hostnames or
provisioning notes; both turned out to be misleading.

## 0. Scratch state as delivered

All six hosts are at a true scratch start, verified:

| | `.20` | `.16` | `.32` | `.38` | `.41` | `.30` |
|---|---:|---:|---:|---:|---:|---:|
| cores | 26 | 25 | 16 | 8 | 6 | 4 |
| RAM | 41.9 GB | 29.8 GB | 32.2 GB | 7.6 GB | 7.6 GB | 7.6 GB |
| disk free | 295 G | 214 G | 186 G | 88 G | 88 G | 188 G |
| containers/images/volumes | 0/0/0 | 0/0/0 | 0/0/0 | 0/0/0 | 0/0/0 | 0/0/0 |
| accounts UID>=1000 | 0 | 0 | 0 | 0 | 0 | 0 |
| timezone | Asia/Karachi | ← | ← | ← | ← | ← |

**Rig total: 85 cores, 124 GB RAM, 1059 GB free disk.**

What was removed to get here: all Docker state and build cache; **91 non-root
accounts** with their home directories; everything under `/opt` and `/home`;
everything under `/root` except `.ssh` and shell rc files; journals vacuumed to
100 MB; dnf caches; page cache dropped. Preserved deliberately:
`root`, `/root/.ssh/authorized_keys`, and `/opt/containerd` (containerd runtime
state — removing it breaks the Docker daemon).

Also removed: a crash-looping `k3s` on `.20` (1403 restarts, holding ~212 % of one
core with zero pods scheduled, `systemctl disable --now`), and an orphaned
Kubernetes `metrics-server` on `.32` that had been running 48 days as uid 1000
after its container was gone. Between them these were consuming real capacity on
the two hosts that matter most.

Freed by host: `.20` 73.3 GB, `.16` 31.8 GB, `.32` 12.1 GB, `.30` 6.4 GB,
`.41` 4.2 GB, `.38` 0.6 GB — plus ~8 GB of caches across the rig.

Allotted: **.32, .30, .38, .20, .16, .41**. `.34` is **not** ours and is out of
scope — it was pruned earlier in this session before that was known, which
destroyed the 568k/568k pacs history that lived there. `configuration` (31
typologies, 283 rule-instances) and all five schemas were captured first and are
in the scratchpad, so the platform config is restorable; the history is not.

Tooling: `_lib/host-audit.sh`, `_lib/host-audit-io.sh`, `_lib/bench-node.js`,
`_lib/bench-scale.js`.

---

## 1. The ranking, one line per dimension

Ordered best → worst. **Bold** = the dimension that decides that host's role.

| dimension | 1st | 2nd | 3rd | 4th | 5th | 6th |
|---|---|---|---|---|---|---|
| usable cores | **.20** 26 | .16 25 | .32 16 | .38 8 | .41 6 | .30 4 |
| RAM | **.20** 42 GB | .32 32 GB | .16 30 GB | .38 7.6 | .41 7.6 | .30 7.6 |
| memory bandwidth | **.20** 1665 | .32 1406 | .16 1252↓ | .41 1150 | .30 1036 | .38 890↓ |
| disk commit (fdatasync) | **.32** 4796/s | **.38** 4765/s | .20 3682 | .30 3299 | .41 2270 | .16 1842 |
| disk sequential | .32 657 MB/s | .38 436 | .30 431 | .20 374 | .16 355 | .41 337 |
| single-core speed | .32 41.2 | .38 40.7 | .20 40.2 | .41 40.1 | .30 39.7 | .16 38.2 |
| free disk | .20 224 G | .16 183 G | .30 182 G | .32 174 G | .38 87 G | .41 84 G |
| clock | all six identical — see §5 | | | | | |

## 2. Full table

| | `.20` core4 | `.16` core5 | `.32` core | `.38` core3 | `.41` jump | `.30` core2 |
|---|---:|---:|---:|---:|---:|---:|
| vCPU | **26** | 25 | 16 | 8 | 6 | 4 |
| CPU | E5-2680 v2 2.80 | E5-2680 v2 2.80 | E5-2683 v4 2.10 | E5-2683 v4 2.10 | E5-2683 v4 2.10 | E5-2683 v4 2.10 |
| RAM total | **41.9 GB** | 29.8 GB | 32.2 GB | 7.6 GB | 7.6 GB | 7.6 GB |
| swap | **0** | 8.0 GB | 5.0 GB | 5.0 GB | 5.0 GB | 5.0 GB |
| disk free | **224 G** | 183 G | 174 G | 87 G | 84 G | 182 G |
| single-core score | 40.2 | 38.2 | **41.2** | 40.7 | 40.1 | 39.7 |
| ALU per-worker @ full | 661 ms | 688 ms | 687 ms | 666 ms | 685 ms | 652 ms |
| ALU degradation | **none** | 1.6 % | 4.5 % | 1.0 % | 1.3 % | 1.0 % |
| MEM peak aggregate | **1665** | 1252 | 1406 | 890 | 1150 | 1036 |
| MEM behaviour at load | holds | **collapses to 1024** | holds | **collapses to 844** | holds | holds |
| fdatasync ops/s | 3682 | **1842** | **4796** | 4765 | 2270 | 3299 |
| fdatasync µs/op | 272 | **543** | **208** | 210 | 441 | 303 |
| seq write MB/s | 374 | 355 | **657** | 436 | 337 | 431 |
| docker | 26.1.3 | 27.1.1 | 28.1.1 | 26.1.3 | 28.3.2 | 26.1.3 |
| cgroup | v1 | v1 | **v2** | v1 | v1 | v1 |
| firewalld | **active** | inactive | **active** | inactive | inactive | **active** |
| SELinux | Enforcing | **Disabled** | Enforcing | Enforcing | Enforcing | Enforcing |
| steal time | 0.000 | 0.000 | 0.000 | 0.000 | 0.000 | 0.000 |

Totals: **85 usable cores, 126 GB RAM, 934 GB free disk.**

## 3. Three findings that overturn the plan in CONTINUE.md

### Every vCPU is real — but memory bandwidth is the ceiling

Two workloads, identical harness, same worker counts. ALU keeps a 4 KB working set
and allocates nothing; MEM uses 64 MB per worker at a prime stride plus allocation
churn.

**ALU per-worker time is flat all the way to full core count** — `.20` at 26
concurrent workers is as fast per worker as at 1 (661 ms vs 755 ms). Combined with
steal time of 0.000 measured independently, the vCPUs are genuinely present. Core
counts can be trusted for CPU-bound work.

**MEM saturates at roughly 8 workers on every host regardless of core count:**

| host | n=1 | n=4 | n=8 | n=16 | n=max |
|---|---:|---:|---:|---:|---:|
| `.20` | 115 ms | 141 | 186 | 247 | 454 @26 |
| `.32` | 97 ms | 138 | 201 | 355 | — |
| `.16` | 133 ms | 159 | 186 | **644** | 678 @25 |
| `.38` | 112 ms | 272 | 381 | — | — |

This is the finding that sets stack density. typology-processor is the
bandwidth-heavy service — 595 protobuf decodes per transaction, 814 MB resident,
34.9 % of stack CPU — so **TP instances contend for the one resource that does not
scale with cores.** The 33 rules are Postgres/Valkey IO-wait and pack fine.

Consequence: density is limited by how many **TPs** a host can feed, not by how
many cores it has. Roughly 2 stacks per host before the bandwidth knee, not the 3–4
that core count alone would suggest.

### The hostnames are backwards

`.16` is named `tazama-db` and is **the worst host in the rig for a database**:
1842 fdatasync ops/s at 543 µs/op, 2.6× slower to commit than `.32`, and the worst
memory behaviour under pressure (per-worker time degrades 4.8× at n=16 and
aggregate throughput *falls*). It is also the slowest single core.

`.20` is named `tazama-core` and is the best host for stacks — most cores, most
RAM, best memory bandwidth, no swap. That name is right.

`.38` is named `tazama-registry` and has essentially the **best commit latency in
the rig** (4765 ops/s @ 210 µs, within 0.7 % of `.32`) while having the *worst*
memory bandwidth (890, collapsing to 844) and only 7.6 GB RAM. That makes it a
poor stack host and an excellent database host: Postgres is IO-bound here, not
memory-bandwidth-bound.

### Single-core speed does not differentiate the hosts

The 2.80 GHz Ivy Bridge and 2.10 GHz Broadwell parts score within 7 % of each
other on TP-shaped work — better IPC on the v4 almost exactly cancels the v2's
higher clock. So "put TP on the fastest core" is not a real lever.

**This was nearly recorded as the opposite conclusion.** A first pass used a Python
microbenchmark and showed `.32` 54 % faster than everything else. `.32` ships
Python 3.11.13; every other host ships 3.6.8. The interpreter difference was larger
than the hardware difference. Re-run inside an identical `node:20-alpine` container
(same image digest on all six), the spread collapses to 7 %. Any cross-host CPU
comparison on this rig must pin the runtime.

## 4. Corrected measurements

Two audit numbers were wrong before they were right, both worth recording:

- **`dd` disk benchmarks silently never ran** in the first pass — an unterminated
  heredoc swallowed the rest of the remote script. The visible output looked
  complete because the earlier sections printed normally.
- **`pg_test_fsync` output was parsed with an anchored grep** (`^fdatasync`) but the
  tool indents its result lines, so the only match was a section header. Fixed by
  restricting to the one-8kB-write block and matching `ops/sec` unanchored.

## 5. Time — now uniform, and verified

Was: `.20` on `America/New_York`, the other five on `Asia/Karachi`. Timestamps are
stored as UTC so the instant was never wrong, but cross-host log reading was.

Now: **all six on `Asia/Karachi` (PKT)**, chronyd active with 4 sources each,
stratum 3–4, `Leap status: Normal`, and every offset **under 1 ms**:

| host | offset vs NTP source |
|---|---:|
| `.20` | +0.000035 s |
| `.32` | −0.000161 s |
| `.30` | −0.000174 s |
| `.38` | +0.000284 s |
| `.16` | −0.000406 s |
| `.41` | +0.000878 s |

Round-trip latency is computed by differencing an ingest timestamp written on the
load generator against `written_at` written by TMS on another host, so skew is
added to every latency figure silently. Sub-millisecond offsets are safe against a
200 ms p99 gate; the 0.6 s spread implied by an earlier naive `date`-over-ssh
measurement was an artifact of that method's own ~1 s sample window.

## 6. Network

RTT, 50 pings, avg / mdev ms. Same L2 throughout; no pair is far.

| pair | avg | jitter |
|---|---:|---:|
| `.38` ↔ `.16` | 0.33–0.35 | 0.05 |
| `.32` ← `.16`/`.41`/`.38` | 0.42–0.45 | 0.05–0.09 |
| `.32` → `.20` | 1.15 | 0.66 |
| `.20` → `.32` | 2.04 | 0.44 |
| `.38` → `.20` | 2.08 | 0.32 |
| `.41` → `.20` | 1.70 | 0.96 |

**`.20` is consistently the worst-connected host** — 1.1–2.1 ms to the others with
the highest jitter, against 0.33–0.45 ms among `.32`/`.38`/`.16`/`.41`. It is also
the best compute host, so anything crossing the network on `.20`'s behalf pays for
it. Another reason to keep each pipeline local to its host (item-09 measured that
twice already) and to keep `.20`'s only off-host traffic on the database path.

Throughput is not a constraint anywhere — 831–1189 MB/s on every pair tested,
against roughly 730 KB per transaction.

## 7. Environment differences to normalise before comparing hosts

These change queueing behaviour, and queueing is what breaks this system:

| | `.20` | `.16` | `.32` | `.38`/`.41`/`.30` |
|---|---|---|---|---|
| `somaxconn` | 4096 | **65535** | 2048 | 2048 |
| `tcp_max_syn_backlog` | 2048 | **65535** | **256** | 256–1024 |
| `nofile` hard | 262144 | **1048576** | 262144 | 262144–655350 |
| local port range | 32768–60999 | **1024–65000** | 32768–60999 | 32768–60999 |

`.32` has the smallest backlogs in the rig and `.16` the largest — a 256-deep SYN
backlog against 65535 is not a like-for-like comparison. `docker`/`compose` also
span 26.1.3–28.3.2 and 2.22–2.38.

`firewalld` is active on `.20`, `.32` and `.30` and inactive on the rest;
SELinux is Enforcing everywhere except `.16`, where it is Disabled.

## 8. What the audit implies for placement

| host | role | why this host |
|---|---|---|
| **`.20`** 26c/42 GB | 2 pipeline stacks | most cores, most RAM, best memory bandwidth, no swap. Worst network, so keep its traffic local. |
| **`.16`** 25c/30 GB | 2 pipeline stacks | 25 real cores. Not the DB despite its name: worst commit latency and worst memory behaviour under load. |
| **`.32`** 16c/32 GB | 1 pipeline stack | 52 % of 16 cores is ~8, which is one stack at its 6.92-core ceiling. Best disk in the rig, but spending 16 cores on a DB measured at 13.8 % busy wastes them. |
| **`.38`** 8c/7.6 GB | PostgreSQL + PgBouncer + registry | top-2 commit latency, and its weaknesses (memory bandwidth, RAM) are the ones Postgres does not care about. Already trusts `10.10.80.38:5000`. |
| **`.41`** 6c/7.6 GB | load generator | never generate load on a host under test (item-18). Existing loadgen host. |
| **`.30`** 4c/7.6 GB | second load generator / monitoring | 4 cores cannot hold a 6.92-core stack. Useful for driving aggregate rate past what 6 cores can emit. |

5 stacks × the certified 26 txn/s ≈ **130 txn/s** ceiling, with each host at or
under the ~52 % utilisation where latency historically collapses:

| host | stacks | cores used | % of host |
|---|---:|---:|---:|
| `.20` | 2 | 13.8 | 53 % |
| `.16` | 2 | 13.8 | 55 % |
| `.32` | 1 | 6.9 | 43 % |

PgBouncer in transaction mode is a **prerequisite, not an option**: 5 stacks × ~420
connections is ~2100 against `max_connections` 600, and raising `max_connections`
was measured as harmful (item-36) as was raising the per-pool bound (item-14).
Transaction pooling requires the prepared-statement shim off
(`_lib/rule-pg-autoname.sh off`), which costs nothing measurable here — prepared
statements cut Postgres CPU 43 % but moved latency not at all.
