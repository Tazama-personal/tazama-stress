## Per-service milliseconds @ 24 txn/s

Round trip mean **70.7 ms**, completion **100.0 %**, compared against `item-08-confirm24` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 29 % | ███░░░░░░░ of 8 cores | 2.1 | +24% | 101.28 +4% |
| 33 rules (busiest: rule-007) | 4 % | ░░░░░░░░░░ of 33 cores | — | | 50.27 |
| PostgreSQL | — |   | — | | 35.76 +53% |
| TADProc | 19 % | ██░░░░░░░░ of 4 cores | 24.0 | +16% | 33.58 +9% |
| event-director | 15 % | ██░░░░░░░░ of 4 cores | 2.8 | +22% | 27.22 +4% |
| NATS | 36 % | ████░░░░░░ of 1 core | — | | 15.95 +13% |
| Valkey | 22 % | ██░░░░░░░░ of 1 core | — | | 9.81 +4% |
| TMS | 9 % | █░░░░░░░░░ of 2 cores | 7.2 | +26% | 7.80 -9% |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.82 +11% |
| shard-rule-007 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.71 |
| shard-rule-048 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.67 |
| shard-rule-011 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.67 |
| shard-rule-020 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.67 |
| shard-rule-076 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.66 |
| shard-rule-054 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.65 |
| shard-rule-010 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.64 |
| shard-rule-003 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.63 |
| shard-rule-004 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.63 |
| shard-rule-025 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.62 |
| shard-rule-090 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.62 |
| shard-rule-021 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.62 |
| shard-rule-063 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.61 |
| shard-rule-074 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.60 |
| shard-rule-026 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.59 |
| shard-rule-027 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.59 |
| shard-rule-024 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.59 |
| shard-rule-006 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.58 |
| shard-rule-083 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.57 |
| shard-rule-001 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.57 |
| shard-rule-008 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.56 |
| shard-rule-075 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.56 |
| shard-rule-078 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.56 |
| shard-rule-002 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.55 |
| shard-rule-017 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.54 |
| shard-rule-044 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.54 |
| shard-rule-030 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.53 |
| shard-rule-018 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.53 |
| shard-rule-016 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.53 |
| shard-rule-084 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.52 |
| shard-rule-028 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.51 |
| shard-rule-045 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.50 |
| shard-rule-091 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.25 |
| postgres | — |   | — | | 0.67 -6% |
| hasura | — |   | — | | 0.65 +5% |

Core host **44.6 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **84.6 messages in / 84.6 out per transaction**, **531 KB in / 531 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 24/s | 30/s | 36/s |
|---|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 36 % | 40 % | 44 % |
| typology-proc | 8 cores | 29 % | 32 % | 38 % |
| Valkey **(single-threaded)** | 1 core | 22 % | 23 % | 25 % |
| TADProc | 4 cores | 19 % | 20 % | 25 % |
| event-director | 4 cores | 15 % | 17 % | 22 % |
| TMS | 2 cores | 9 % | 14 % | 14 % |
| event-flow | 1 core | 6 % | 7 % | 9 % |
| busiest rule | 1 core | 4 % | 5 % | 6 % |
| *core host overall* | 16 cores | 44.6 % | 49.8 % | 57.9 % |

| | 24/s | 30/s | 36/s |
|---|---:|---:|---:|
| round trip mean | 71 ms | 92 ms | 136 ms |
| completion | 100.0 % | 100.0 % | 100.0 % |
| SLA | ❌ | ❌ | ❌ |

**No rate met the SLA.**

