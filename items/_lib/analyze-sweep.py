#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Turn an open-loop rate sweep into metrics.json.

Round trip = evaluation.written_at - pacs002.ingest_at (same PostgreSQL clock,
so skew-immune). Reports, per arrival rate: completion ratio, round-trip
percentiles, and the internal prcgTm stage breakdown.
"""
import csv
import json
import os
import sys


def pct(v, q):
    if not v:
        return None
    if len(v) == 1:
        return round(v[0], 1)
    return round(v[min(int(len(v) * q), len(v) - 1)], 1)


def load(path, ncols):
    out = {}
    if not os.path.exists(path):
        return out
    with open(path, newline="") as fh:
        for row in csv.reader(fh):
            if len(row) < ncols or not row[0]:
                continue
            try:
                out[row[0]] = [float(x) if x != "" else None for x in row[1:ncols]]
            except ValueError:
                pass
    return out


def read_snapshot(path):
    """Parse one cpu-snapshot.sh dump into ({container: usec}, host tuple)."""
    ctr, host = {}, None
    if not os.path.exists(path):
        return ctr, host
    for line in open(path):
        f = line.strip().split("|")
        if f[0] == "ctr" and len(f) >= 3:
            # Older evidence has 3 fields (cpu only); newer adds memory and IO.
            try:
                rec = {"cpu_usec": int(f[2])}
                if len(f) >= 9:
                    rec.update(mem=int(f[3]), mem_peak=int(f[4]),
                               rbytes=int(f[5]), wbytes=int(f[6]),
                               rios=int(f[7]), wios=int(f[8]))
                ctr[f[1]] = rec
            except ValueError:
                pass
        elif len(f) == 4 and f[0] == "host":
            try:
                host = (int(f[1]), int(f[2]), int(f[3]))
            except ValueError:
                pass
        elif len(f) == 5 and f[0] == "nats":
            try:
                ctr["__nats__"] = tuple(int(x) for x in f[1:5])
            except ValueError:
                pass
        elif len(f) == 3 and f[0] == "hostio":
            # Host-level disk bytes. On cgroup v1 hosts (.20, .16) per-container IO is
            # unattributable -- buffered writeback lands on the root cgroup, so every
            # container reads zero -- and this is the only disk signal available there.
            try:
                ctr["__hostio__"] = tuple(int(x) for x in f[1:3])
            except ValueError:
                pass
    return ctr, host


def cpu_delta(ev, hostkey, rate, txns):
    """CPU actually consumed by each container during one rate stage.

    Cumulative counters differenced across the load window, so this is
    CPU-seconds spent, not an instantaneous sample. Divided by the number of
    transactions it becomes the per-service cost per transaction -- the figure
    that decides which service is worth optimising next.
    """
    b, hb = read_snapshot(os.path.join(ev, f"cpu_{hostkey}_{rate}_before.psv"))
    a, ha = read_snapshot(os.path.join(ev, f"cpu_{hostkey}_{rate}_after.psv"))
    if not b or not a:
        return None
    rows = []
    nats = None
    if isinstance(a.get("__nats__"), tuple) and isinstance(b.get("__nats__"), tuple):
        d = [x - y for x, y in zip(a["__nats__"], b["__nats__"])]
        if txns and d[0] >= 0:
            # Per transaction, this is the message and byte volume every service on
            # the path pays to encode and decode. CPU accounting shows the cost;
            # this shows what is being paid for.
            nats = {"msgs_in_per_txn": round(d[0] / txns, 1),
                    "msgs_out_per_txn": round(d[1] / txns, 1),
                    "kb_in_per_txn": round(d[2] / txns / 1024, 1),
                    "kb_out_per_txn": round(d[3] / txns / 1024, 1)}
    for name, after in a.items():
        if name == "__nats__":
            continue
        before = b.get(name)
        if not isinstance(before, dict) or not isinstance(after, dict):
            continue
        if after["cpu_usec"] < before["cpu_usec"]:
            continue
        sec = (after["cpu_usec"] - before["cpu_usec"]) / 1e6
        row = {
            "container": name,
            "cpu_sec": round(sec, 2),
            "cpu_ms_per_txn": round(sec * 1000.0 / txns, 2) if txns else None,
        }
        # Memory is a level, not a delta: report the footprint at the end of the
        # stage and the high-water mark, which is what predicts an OOM.
        if "mem" in after:
            row["mem_mb"] = round(after["mem"] / 1048576, 1)
            row["mem_peak_mb"] = round(after.get("mem_peak", 0) / 1048576, 1)
            row["mem_growth_mb"] = round((after["mem"] - before.get("mem", 0)) / 1048576, 1)
        # Block IO is cumulative, so difference it like CPU.
        if "rbytes" in after and "rbytes" in before:
            d_r = after["rbytes"] - before["rbytes"]
            d_w = after["wbytes"] - before["wbytes"]
            d_rio = after["rios"] - before["rios"]
            d_wio = after["wios"] - before["wios"]
            if txns and min(d_r, d_w, d_rio, d_wio) >= 0:
                row["io"] = {
                    "read_kb_per_txn": round(d_r / txns / 1024, 2),
                    "write_kb_per_txn": round(d_w / txns / 1024, 2),
                    "read_ops_per_txn": round(d_rio / txns, 2),
                    "write_ops_per_txn": round(d_wio / txns, 2),
                }
        rows.append(row)
    rows.sort(key=lambda x: -x["cpu_sec"])
    out = {"containers": rows}
    if nats:
        out["nats"] = nats
    if hb and ha and ha[1] > hb[1]:
        d_idle, d_tot = ha[0] - hb[0], ha[1] - hb[1]
        out["host"] = {
            "idle_pct": round(d_idle * 100.0 / d_tot, 1),
            "busy_pct": round((d_tot - d_idle) * 100.0 / d_tot, 1),
            "procs_running_end": ha[2],
            "window_cpu_sec": round(d_tot / 100.0, 1),
        }
    # Host-level disk IO, differenced like CPU. On cgroup v1 stack hosts this is the
    # ONLY disk signal that exists, because buffered writeback is never attributed to
    # a container's blkio cgroup there -- so per-container io is legitimately absent
    # rather than zero, and reading zero per container must not be mistaken for an
    # idle disk.
    hio_b, hio_a = b.get("__hostio__"), a.get("__hostio__")
    if isinstance(hio_b, tuple) and isinstance(hio_a, tuple) and txns:
        d_r, d_w = hio_a[0] - hio_b[0], hio_a[1] - hio_b[1]
        if d_r >= 0 and d_w >= 0:
            out["host_io"] = {
                "read_kb_per_txn": round(d_r / txns / 1024, 2),
                "write_kb_per_txn": round(d_w / txns / 1024, 2),
            }
    return out


def read_rules(ev, rate):
    p = os.path.join(ev, f"rules_R{rate}.csv")
    if not os.path.exists(p):
        return None
    rows = []
    for row in csv.reader(open(p, newline="")):
        if len(row) < 5 or not row[0]:
            continue
        try:
            rows.append({"rule": row[0], "n": int(row[1]),
                         "mean_ms": float(row[2]), "p95_ms": float(row[3]),
                         "max_ms": float(row[4])})
        except ValueError:
            pass
    rows.sort(key=lambda x: -x["mean_ms"])
    return rows or None


def main():
    item_dir, label = sys.argv[1], sys.argv[2]
    ev = os.path.join(item_dir, "evidence")
    ingest = load(os.path.join(ev, "ingest_at.csv"), 2)
    written = load(os.path.join(ev, "written_at.csv"), 6)

    summ = {}
    sp = os.path.join(ev, "rate_summary.psv")
    if os.path.exists(sp):
        for line in open(sp):
            f = line.strip().split("|")
            if len(f) >= 6 and f[0].isdigit():
                summ[int(f[0])] = {
                    "actual_rate": float(f[1]), "settled": int(f[2]),
                    "http_errors": int(f[3]),
                    "ingest_p50": None if f[4] == "null" else float(f[4]),
                    "ingest_p95": None if f[5] == "null" else float(f[5]),
                }

    state = {}
    p = os.path.join(ev, "state.txt")
    if os.path.exists(p):
        for line in open(p):
            if "=" in line:
                k, v = line.strip().split("=", 1)
                state[k] = v
    errors = {}
    p = os.path.join(ev, "errors.txt")
    if os.path.exists(p):
        for line in open(p):
            f = line.split()
            if len(f) == 2 and "=" in f[1]:
                # A blank value means the collecting SSH call returned nothing
                # (e.g. the connection dropped). Record it as unknown rather than
                # crashing and discarding an otherwise-complete run.
                raw = f[1].split("=", 1)[1].strip()
                errors[f[0]] = int(raw) if raw.isdigit() else None

    # Fail loudly if evidence collection produced nothing -- an empty run must not
    # be reported as a result.
    # msgids_R<rate>.txt is the aggregate; msgids_R<rate>_stack_<host>.txt is the same
    # transactions partitioned by which stack served them. Counting both would double
    # every total, and int("4_stack_core4") would raise in the rate loop below, so the
    # per-stack files are matched separately throughout.
    def is_rate_file(f):
        return (f.startswith("msgids_R") and f.endswith(".txt")
                and "_stack_" not in f)

    total_ids = sum(
        sum(1 for l in open(os.path.join(ev, f)) if l.strip())
        for f in os.listdir(ev) if is_rate_file(f)
    )
    if total_ids == 0:
        print("\n  EVIDENCE COLLECTION FAILED: 0 msgIds captured.")
        print("  The load run itself may have been fine -- check the sweep log.")
        print("  Recover with: bash _lib/recollect.sh <item-dir> '<rates>'")
        sys.exit(2)

    rates = []
    for f in sorted(os.listdir(ev)):
        if not is_rate_file(f):
            continue
        r = int(f[len("msgids_R"):-4])
        ids = [l.strip() for l in open(os.path.join(ev, f)) if l.strip()]
        rts, dps, eds, typs, tadps = [], [], [], [], []
        for m in ids:
            w = written.get(m)
            if not w:
                continue
            i = ingest.get(m)
            if i and i[0] is not None and w[0] is not None:
                rts.append((w[0] - i[0]) * 1000.0)
            for lst, idx in ((dps, 1), (eds, 2), (typs, 3), (tadps, 4)):
                if len(w) > idx and w[idx] is not None:
                    lst.append(w[idx])
        ev_n = sum(1 for m in ids if m in written)
        for l in (rts, dps, eds, typs, tadps):
            l.sort()
        s = summ.get(r, {})
        # Per-service attribution for this stage. Denominator is transactions
        # actually completed, so cpu_ms_per_txn stays honest when completion < 100%.
        # Host keys are discovered from the evidence rather than hardcoded. The rig
        # was one pipeline host plus one database host ("core", "pg"); item-set-003
        # runs N pipeline hosts plus TWO database hosts (raw_history on .32,
        # event_history/evaluation/configuration on .38), and hardcoding the old pair
        # silently dropped every new host's CPU attribution -- the report would look
        # complete while attributing nothing to the hosts actually doing the work.
        services = {}
        for hk in sorted({
            f[len("cpu_"):-len(f"_{r}_before.psv")]
            for f in os.listdir(ev)
            if f.startswith("cpu_") and f.endswith(f"_{r}_before.psv")
        }):
            d = cpu_delta(ev, hk, r, ev_n or len(ids))
            if d:
                services[hk] = d
        rule_rows = read_rules(ev, r)
        if rule_rows:
            services["rules"] = rule_rows
            services["rules_total_mean_ms"] = round(sum(x["mean_ms"] for x in rule_rows), 1)

        # Per-stack round trip. Every transaction is served end to end by exactly one
        # stack, so this partitions the SAME transactions rather than re-measuring.
        # Reported because the aggregate p99 can sit inside the gate while one stack
        # is well outside it -- the other stacks carry the average and the scale-out
        # looks healthier than it is.
        per_stack = {}
        for sf in sorted(os.listdir(ev)):
            pre = f"msgids_R{r}_stack_"
            if not (sf.startswith(pre) and sf.endswith(".txt")):
                continue
            hk = sf[len(pre):-4]
            sids = [l.strip() for l in open(os.path.join(ev, sf)) if l.strip()]
            srt = []
            for m in sids:
                w, i = written.get(m), ingest.get(m)
                if w and i and w[0] is not None and i[0] is not None:
                    srt.append((w[0] - i[0]) * 1000.0)
            srt.sort()
            if not sids:
                continue
            sev = sum(1 for m in sids if m in written)
            per_stack[hk] = {
                "submitted": len(sids), "evaluated": sev,
                "completion_pct": round(sev * 100.0 / len(sids), 1),
                "p50": pct(srt, .5), "p95": pct(srt, .95),
                "p99": pct(srt, .99), "max": pct(srt, 1.0),
                "mean": round(sum(srt) / len(srt), 1) if srt else None,
            }
        rates.append({
            "target_rate": r,
            "actual_rate": s.get("actual_rate"),
            "submitted": len(ids),
            "evaluated": ev_n,
            "completion_pct": round(ev_n * 100.0 / len(ids), 1) if ids else None,
            "http_errors": s.get("http_errors", 0),
            "ingest_p50_ms": s.get("ingest_p50"),
            "ingest_p95_ms": s.get("ingest_p95"),
            "roundtrip_ms": {"n": len(rts),
                             "mean": round(sum(rts) / len(rts), 1) if rts else None,
                             "p50": pct(rts, .5), "p95": pct(rts, .95),
                             "p99": pct(rts, .99), "max": pct(rts, 1.0)},
            "stage_ms": {"dataprep_p95": pct(dps, .95), "eventdirector_p95": pct(eds, .95),
                         "typology_p50": pct(typs, .5), "typology_p95": pct(typs, .95),
                         "tadp_p95": pct(tadps, .95)},
            "services": services or None,
            "per_stack": per_stack or None,
        })
    rates.sort(key=lambda x: x["target_rate"])

    GATE_RT, GATE_C = 200, 99.9
    # SLA is now the MAXIMUM round trip under 200 ms: every transaction must
    # complete inside the budget, not the average one. This is far stricter than
    # the mean gate used through item-47 -- a single 250 ms outlier in 45 seconds
    # of load fails the rate -- so figures before and after this change are not
    # comparable. The mean and percentiles stay in the report because the shape of
    # the distribution is what tells you whether a failure is systemic or a tail.
    # Gate on p99, not max.
    #
    # Max was tried as the gate and is not usable as one: it is a sample of one, so
    # it measures how long you watched rather than how the system behaves. Same rate,
    # same configuration, measured four times:
    #
    #   12 txn/s, 45 s stage, n=540   max 185.2 / 187.2 ms   -> PASS
    #   12 txn/s, 90 s stage, n=1080  max 315.5 ms           -> FAIL
    #
    # mean varied 3% across those runs, p95 5%, and max 70%. A passing result could
    # be manufactured by shortening the test, and a real 10% improvement would be
    # invisible under that noise.
    #
    # p99 over a stated window is the testable form of "no customer waits too long":
    # stable to ~5% run to run, and still a tail statistic. Max stays in every report
    # because a rare stall is a real reliability defect -- it is just tracked as its
    # own item rather than silently setting the throughput number.
    GATE_METRIC = "p99"
    ok = [r for r in rates
          if (r["completion_pct"] or 0) >= GATE_C
          and r["roundtrip_ms"]["p99"] is not None and r["roundtrip_ms"]["p99"] < GATE_RT]
    qualified = max((r["target_rate"] for r in ok), default=0)
    lossless = max(((r["target_rate"]) for r in rates if (r["completion_pct"] or 0) >= GATE_C), default=0)

    tot_s = sum(r["submitted"] for r in rates)
    tot_e = sum(r["evaluated"] for r in rates)
    metrics = {
        "label": label, "item": os.path.basename(item_dir.rstrip("/")),
        "mode": "open-loop rate sweep",
        "headline": {"qualified_tps": qualified, "lossless_tps": lossless,
                     "overall_completion_pct": round(tot_e * 100.0 / tot_s, 1) if tot_s else None,
                     "total_submitted": tot_s, "total_evaluated": tot_e},
        "gates": {"completion_pct_min": GATE_C, "roundtrip_mean_ms_max": GATE_RT,
                  "metric": GATE_METRIC},
        "rates": rates,
        "valkey_leaked_keys": int(state.get("valkey_leaked", 0) or 0),
        "pacs002_rows_before": int(state.get("pacs002_rows_before", 0) or 0),
        "too_many_clients_errors": errors,
    }
    with open(os.path.join(item_dir, "metrics.json"), "w") as fh:
        json.dump(metrics, fh, indent=2)

    print()
    print(f"  RESULT: {label}   (open-loop)")
    print(f"  {'rate':>5} {'actual':>7} {'sub':>5} {'eval':>5} {'compl':>7} "
          f"{'RT mean':>9} {'RT p95':>9} {'RT p99':>9} {'RT MAX':>9} {'typ p95':>8}")
    print("  " + "-" * 92)
    for r in rates:
        rt = r["roundtrip_ms"]
        flag = "  <-- SLA OK" if (rt["p99"] or 9e9) < GATE_RT and (r["completion_pct"] or 0) >= GATE_C else ""
        print(f"  {r['target_rate']:>5} {str(r['actual_rate']):>7} {r['submitted']:>5} "
              f"{r['evaluated']:>5} {str(r['completion_pct'])+'%':>7} "
              f"{str(rt['mean']):>9} {str(rt['p95']):>9} {str(rt['p99']):>9} {str(rt['max']):>9} "
              f"{str(r['stage_ms']['typology_p95']):>8}{flag}")
    print("  " + "-" * 92)

    # Per-stack breakdown. Only printed when more than one stack served load, since
    # with a single stack it is identical to the aggregate. A stack whose p99 is
    # outside the gate is flagged even when the aggregate passes -- that combination
    # is the specific way a scale-out looks healthy while one host is failing.
    multi = [r for r in rates if r.get("per_stack") and len(r["per_stack"]) > 1]
    if multi:
        print(f"  PER-STACK round trip (same transactions, partitioned by serving stack)")
        print(f"  {'rate':>5} {'stack':>8} {'sub':>6} {'compl':>7} "
              f"{'mean':>8} {'p95':>8} {'p99':>8} {'max':>9}")
        print("  " + "-" * 92)
        for r in multi:
            for hk, s in sorted(r["per_stack"].items()):
                bad = " <-- OUTSIDE GATE" if (s["p99"] or 0) >= GATE_RT else ""
                print(f"  {r['target_rate']:>5} {hk:>8} {s['submitted']:>6} "
                      f"{str(s['completion_pct'])+'%':>7} {str(s['mean']):>8} "
                      f"{str(s['p95']):>8} {str(s['p99']):>8} {str(s['max']):>9}{bad}")
        print("  " + "-" * 92)

    print(f"  MAX TPS meeting SLA (p99 round trip < {GATE_RT}ms, completion >= {GATE_C}%): {qualified} txn/s")
    print(f"  Lossless rate (completion>={GATE_C}%): {lossless} txn/s")
    print(f"  Overall completion {metrics['headline']['overall_completion_pct']}% ({tot_e}/{tot_s})")
    print(f"  True Valkey fan-in leaks: {metrics['valkey_leaked_keys']}  "
          f"| too-many-clients: {sum(v for v in errors.values() if v is not None)}")
    print()


if __name__ == "__main__":
    main()
