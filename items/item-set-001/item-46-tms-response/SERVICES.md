## Per-service milliseconds @ 24 txn/s

Round trip mean **84.3 ms**, completion **100.0 %**, compared against `item-45-tp-indexed` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 33 % | ███░░░░░░░ of 8 cores | 4.3 | -70% | 110.14 -11% |
| 33 rules (busiest: rule-007) | 7 % | █░░░░░░░░░ of 33 cores | — | | 85.97 · |
| TADProc | 31 % | ███░░░░░░░ of 4 cores | 15.3 | -52% | 51.17 -2% |
| event-director | 16 % | ██░░░░░░░░ of 4 cores | 2.3 | · | 26.23 -9% |
| PostgreSQL | — |   | — | | 22.56 · |
| NATS | 37 % | ████░░░░░░ of 1 core | — | | 15.29 · |
| Valkey | 27 % | ███░░░░░░░ of 1 core | — | | 11.09 +9% |
| TMS | 12 % | █░░░░░░░░░ of 2 cores | 7.3 | +16% | 10.29 +48% |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.47 · |
| postgres | — |   | — | | 0.65 +14% |
| hasura | — |   | — | | 0.52 -24% |

Core host **53.1 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **730 KB in / 730 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

