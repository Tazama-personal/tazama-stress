# Understanding the Elastic Stack (APM/"ELK") in This Environment

A plain-language guide to what's running on `10.10.80.41`, how it talks to the app on `10.10.80.32`, and how to actually use it — both to watch the system and to make sense of stress-test results.

## Terminology, quickly

You called it "the ELK stack." Classic ELK is **E**lasticsearch + **L**ogstash + **K**ibana, where Logstash ingests and transforms logs. **There is no Logstash here.** Instead there are two separate pipelines feeding the same Elasticsearch, each with its own ingest component:

- **Traces/metrics** (what you asked about first): app agent → **apm-server** → Elasticsearch
- **Application logs**: app → NATS → **event-sidecar** → **lumberjack** → Elasticsearch

Lumberjack is effectively standing in for Logstash's job here, but purpose-built for Tazama's own log format rather than being general-purpose. It's a common enough pattern that people still call the whole thing "the ELK stack" loosely — fine to keep calling it that; just know Logstash specifically isn't in the picture.

## What's actually running, where

| Component | Host | Port | Job |
|---|---|---|---|
| Elasticsearch 8.15.0 | `10.10.80.41` (Tazama APM) | 9200 | Stores every trace/transaction/span/error/log as a document |
| Kibana 8.15.0 | `10.10.80.41` | 5601 | Web UI that queries Elasticsearch and renders dashboards |
| apm-server 8.15.0 | `10.10.80.41` | 8200 | Receives trace data pushed by app agents, writes it to Elasticsearch |
| event-sidecar | `10.10.80.41` | 15000 | Subscribes to the `Lumberjack` subject on `.32`'s NATS (`10.10.80.32:14222`), hands messages off via gRPC |
| lumberjack | `10.10.80.41` | — | Receives from event-sidecar, writes log documents into the `logs-tazama` index |
| Elastic APM agent (`elastic-apm-node` 4.15.0) | Inside every app container | — | Baked into each Node.js service on `10.10.80.32`; captures activity and pushes it to apm-server |

Elasticsearch and Kibana never talk to `.32` directly. `apm-server` is reachable from the app side over HTTP (port 8200); the logs path instead reaches back into `.32` over NATS (port 14222) to pull messages, rather than the app pushing them.

Note: `docker-compose.apm-only.yaml` and `docker-compose.lumberjack-only.yaml` on `.41` are **local, untracked files** (not part of the `tazama-stack` git repo) — someone hand-wrote them specifically to run this APM/logs subset standalone on a dedicated machine. Worth keeping that in mind if `.41` ever gets re-provisioned from a fresh clone — these two files won't come back automatically.

## The data flow, end to end

```mermaid
sequenceDiagram
    participant App as App container (.32)<br/>e.g. rule-001
    participant Agent as elastic-apm-node<br/>(in-process agent)
    participant APM as apm-server (.41:8200)
    participant ES as Elasticsearch (.41:9200)
    participant Kibana as Kibana (.41:5601)

    App->>Agent: handles a transaction<br/>(NATS message, DB query, etc.)
    Agent->>Agent: records spans in memory<br/>(timing, DB query, errors)
    Agent->>APM: POST /intake/v2/events<br/>(batched, async, non-blocking)
    APM->>APM: validate + transform to ECS format
    APM->>ES: index documents<br/>(traces-apm-*, metrics-apm-*)
    Kibana->>ES: query on demand
    Kibana->>Kibana: render service map,<br/>latency, throughput, errors
```

The push from the app to `apm-server` is **fire-and-forget from the app's perspective** — the agent batches spans and ships them on an interval, off the request's critical path. This matters for stress testing: APM overhead on the app side is small and shouldn't itself become the bottleneck you're trying to measure (see caveats below though).

The logs path works differently — `.41` reaches back into `.32`'s NATS to *pull* messages, rather than the app pushing them somewhere:

```mermaid
sequenceDiagram
    participant App as App container (.32)
    participant NATS as NATS (.32:14222)<br/>subject: Lumberjack
    participant Sidecar as event-sidecar (.41)
    participant LJ as lumberjack (.41)
    participant ES as Elasticsearch (.41:9200)

    App->>NATS: publish log message<br/>on "Lumberjack" subject
    Sidecar->>NATS: subscribed, receives message
    Sidecar->>LJ: forward via gRPC (port 15000)
    LJ->>ES: index into logs-tazama
```

## What each piece actually captures

**The agent** (inside each app container) auto-instruments the Node.js runtime — HTTP calls, Postgres queries, NATS pub/sub — without you writing tracing code. Each unit of work becomes:
- a **transaction** — one logical operation (e.g., "process rule-001 for this event")
- one or more **spans** inside it — the sub-steps (a DB query, a NATS publish), each with its own duration
- an **error** if something threw

A **trace** ties all of this together across every service a single request passes through — e.g., event-director → rule-018 → typology-processor → TADP — even though those are four separate containers.

**apm-server** is the intake API. It's stateless — it doesn't store anything itself, it just validates and forwards to Elasticsearch. This is why removing it doesn't lose data (as long as it's not mid-flight) and restarting it is safe.

**Elasticsearch** is the actual database. Everything lives in indices like `traces-apm-default`, `metrics-apm-default`. If Elasticsearch is down, apm-server queues briefly then starts dropping data — there's no durable buffer in this setup.

**Kibana** is read-only from your perspective — it never writes app data, it just visualizes what's in Elasticsearch.

## The env vars that wire this together

Every app service is controlled by three variables (in `env/<service>.env` on `.32`):

| Variable | Current value | Meaning |
|---|---|---|
| `APM_ACTIVE` | `true` | Kill switch — agent does nothing at all if `false` |
| `APM_URL` | `http://10.10.80.41:8200` | Where the agent sends data |
| `APM_SERVICE_NAME` | e.g. `rule-001`, `typology-processor` | The name that shows up in Kibana's service map — this is literally what lets you tell services apart in the UI |
| `APM_SECRET_TOKEN` | *(empty)* | Auth token — currently none, see caveats |

To onboard a new service to APM, that's the entire checklist: set those three (well, four) variables and recreate the container. No code changes needed — the instrumentation is automatic.

## Using this for observability

**Service map** (Kibana → APM → Service Map): a live graph of which services call which, drawn from real traffic. With 39 containers on `.32`, this is the fastest way to see the actual shape of the system instead of guessing from compose files.

**Per-service breakdown**: for any service, Kibana shows throughput (requests/min), average + p95/p99 latency, and error rate over time, side by side. p95/p99 matter more than the average — a low average can hide a bad tail.

**Distributed traces**: click into any transaction and see the full waterfall across services — e.g., exactly how much of a rule's total latency was NATS wait time vs. the actual Postgres query vs. compute. This is the difference between "rule-001 is slow" and "rule-001 is slow because its Postgres query takes 800ms."

**Errors**: every uncaught exception shows up centrally with a stack trace, grouped by type, instead of you grepping 39 containers' `docker logs` one at a time.

## Using this for stress testing specifically

This is where it earns its keep, given the project is literally `tazama-stress`:

- **Find the actual bottleneck, not the suspected one.** Under load, throughput plateaus somewhere. The service map + per-service latency breakdown tells you *which* service plateaus first — is it a specific rule, is it Postgres query time creeping up on `.34`, is it NATS backpressure. Without this, "the stack is slow under load" is a guess; with it, it's a specific span in a specific service.
- **Compare runs, not just single snapshots.** Kibana's time-range picker lets you overlay before/during/after a load-test window. Latency and error-rate deltas across that window are your actual load-test result.
- **Correlate cross-machine, safely.** The stack spans three machines (`.32` app, `.34` DB, `.41` APM) — you fixed clock sync on all three earlier specifically so timestamps from different hosts can be compared without drift. If you re-run a stress test after any future changes, re-check `timedatectl` on all three before trusting a cross-machine timeline.
- **Watch for the observer effect.** APM adds real overhead — CPU for instrumentation, network for shipping data, and the destination stack itself (Elasticsearch, 1GB heap — see below) has to absorb a spike in write volume exactly when your load test is generating one. If numbers look worse than expected under heavy load, check whether Elasticsearch itself is the thing struggling (see health check below) before concluding the app is.
- **Baseline first.** Run a light load with APM on to get a clean baseline before pushing to the actual stress-test volume — that way you know what "normal" tracing overhead looks like separately from "the system is actually saturated."

## What a setup check found and fixed (2026-07-28)

Checked `.41` against how it's supposed to work, not just whether containers were "up." Two real problems turned up:

1. **Lumberjack was crash-looping — 169 restarts, shipping zero logs.** `env/lumberjack.env` defaults `NATS_SERVER=nats:4222`, a hostname that only resolves inside a compose project that also runs NATS. `.41` doesn't run NATS — `.32` does — and `docker-compose.lumberjack-only.yaml` overrides this correctly for `event-sidecar` (`10.10.80.32:14222`) but never did for `lumberjack` itself. Every ~2 minutes it would try `nats:4222`, fail DNS resolution, and die. **Fixed** by adding the same override to lumberjack's environment block and recreating the container — restart count reset to 0, logs now show `"subscribed to Lumberjack"`, and the `logs-tazama` index started receiving real documents. Until this fix, the APM traces you saw working were the *only* signal reaching Elasticsearch — the logs half of "the ELK stack" had never actually worked.
2. **Elasticsearch cluster health was stuck `yellow`** — 14 shards permanently unassigned. Root cause: several built-in Kibana/APM index templates default to `number_of_replicas: 1`, which can never be satisfied on a single-node cluster (there's no second node to hold the replica). This is functionally harmless — all primary shards were active, so no data was at risk — but it's a legitimate misconfiguration for a single-node setup. Partially fixed by setting `index.number_of_replicas: 0` on all existing indices (14 → 8 unassigned); a fully durable fix (an index template override) hit priority conflicts with several built-in Elastic system templates and wasn't worth forcing through for a cosmetic status on a stress-test box — new data streams will keep popping back to yellow briefly until re-patched, which is expected and fine to ignore.

Also worth knowing: `docker-compose.apm-only.yaml` and `docker-compose.lumberjack-only.yaml` are **hand-written, untracked files** on `.41` — not part of the `tazama-stack` repo. They work, but they won't survive a fresh clone, and nobody else's checkout has them.

## Current limitations worth knowing about

- **Single-node Elasticsearch, 1GB heap** (`ES_MEM_LIMIT=1073741824` in `.env`). This is fine for moderate trace volume but can itself become the bottleneck during a genuinely heavy stress test — a saturated Elasticsearch will slow down or drop incoming APM writes, which would look like "missing data" in Kibana rather than an obvious error.
- **No authentication** — `APM_SECRET_TOKEN` is empty, and Elasticsearch/Kibana have no login configured. Fine for an isolated stress-test network; do not expose these ports beyond it.
- **No persistence/backup strategy** and no index lifecycle management configured — data just accumulates. For long-running stress campaigns, old trace *and log* data will keep growing disk usage on `.41` with nothing cleaning it up.
- **No redundancy** — one apm-server, one Elasticsearch node, one Kibana, one lumberjack. If `.41` goes down, you lose observability into `.32` entirely (the app itself keeps running fine — agents and the log publisher just fail silently to ship data).
- **Cluster health will always sit at `yellow`, by design of being single-node** — don't treat that alone as an incident; check unassigned shard count trending up over time instead, or whether primary shards specifically are unassigned (that would be a real problem).

## Quick reference

```bash
# Is Elasticsearch actually healthy?
curl -s http://10.10.80.41:9200/_cluster/health?pretty

# Is apm-server receiving data? (watch for "request accepted" / 202)
docker logs -f apm-server

# Open the APM UI
http://10.10.80.41:5601   →  Observability → APM

# Check what an agent thinks its config is (from a .32 app container)
docker logs tazama-rule-001-1 | grep elastic-apm-node

# Is lumberjack actually connected (not crash-looping)?
docker inspect tazama-stack-lumberjack-1 --format 'restarts: {{.RestartCount}}'
docker logs --tail 20 tazama-stack-lumberjack-1

# How many log documents has it actually indexed?
curl -s http://10.10.80.41:9200/logs-tazama/_count
```

## Glossary

| Term | Meaning |
|---|---|
| Transaction | One top-level unit of work in a service (a request, a message handled) |
| Span | A timed sub-step inside a transaction (a DB query, an outbound call) |
| Trace | All transactions across all services that belong to one end-to-end request |
| Throughput | Requests/transactions per minute |
| p95 / p99 latency | The latency value that 95% / 99% of requests are faster than — the "tail," where real user pain usually lives |
| Service map | Kibana's auto-generated graph of which services actually call which, from observed traffic |
