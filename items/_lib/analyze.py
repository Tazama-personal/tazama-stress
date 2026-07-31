#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""
Turn one item's raw evidence into metrics.json.

Round trip = evaluation.written_at - pacs002.ingest_at, both stamped by the same
PostgreSQL clock, joined here client-side because the two tables live in
different databases.
"""
import json
import os
import sys
import csv


def pct(sorted_vals, q):
    if not sorted_vals:
        return None
    if len(sorted_vals) == 1:
        return round(sorted_vals[0], 1)
    i = min(int(len(sorted_vals) * q), len(sorted_vals) - 1)
    return round(sorted_vals[i], 1)


def load_csv(path, ncols):
    out = {}
    if not os.path.exists(path):
        return out
    with open(path, newline="") as fh:
        for row in csv.reader(fh):
            if len(row) < ncols or not row[0]:
                continue
            try:
                out[row[0]] = [float(x) if x not in ("", None) else None
                               for x in row[1:ncols]]
            except ValueError:
                continue
    return out


def main():
    item_dir, label = sys.argv[1], sys.argv[2]
    ev = os.path.join(item_dir, "evidence")

    ingest = load_csv(os.path.join(ev, "ingest_at.csv"), 2)      # id -> [ingest_epoch]
    written = load_csv(os.path.join(ev, "written_at.csv"), 6)    # id -> [written, dp, ed, typ, tadp]

    with open(os.path.join(ev, "stages.json")) as fh:
        stages_raw = json.load(fh)

    state = {}
    sp = os.path.join(ev, "state.txt")
    if os.path.exists(sp):
        for line in open(sp):
            if "=" in line:
                k, v = line.strip().split("=", 1)
                state[k] = v

    errors = {}
    epath = os.path.join(ev, "errors.txt")
    if os.path.exists(epath):
        for line in open(epath):
            parts = line.split()
            if len(parts) == 2 and "=" in parts[1]:
                errors[parts[0]] = int(parts[1].split("=")[1])

    stages = []
    for s in stages_raw:
        w = int(s["workers"])
        idf = os.path.join(ev, f"msgids_W{w}.txt")
        ids = [l.strip() for l in open(idf)] if os.path.exists(idf) else []
        submitted = len(ids)

        rts, dps, eds, typs, tadps = [], [], [], [], []
        for mid in ids:
            wrow = written.get(mid)
            if not wrow:
                continue
            irow = ingest.get(mid)
            if irow and irow[0] is not None and wrow[0] is not None:
                rts.append((wrow[0] - irow[0]) * 1000.0)
            for lst, idx in ((dps, 1), (eds, 2), (typs, 3), (tadps, 4)):
                if len(wrow) > idx and wrow[idx] is not None:
                    lst.append(wrow[idx])

        evaluated = sum(1 for mid in ids if mid in written)
        rts.sort(); dps.sort(); typs.sort(); tadps.sort(); eds.sort()

        stages.append({
            "workers": w,
            "achieved_tps": round(s.get("achieved_tps") or 0, 1),
            "submitted": submitted,
            "evaluated": evaluated,
            "completion_pct": round(evaluated * 100.0 / submitted, 1) if submitted else None,
            "loss_pct": round((submitted - evaluated) * 100.0 / submitted, 1) if submitted else None,
            "ingest_p95_ms": s.get("ingest_ms", {}).get("p95"),
            "http_non200": s.get("http_non200", 0),
            # THE headline metric: TMS -> TADP verdict, single-clock
            "roundtrip_ms": {"n": len(rts), "p50": pct(rts, .50), "p95": pct(rts, .95),
                             "p99": pct(rts, .99), "max": pct(rts, 1.0)},
            "stage_ms": {"dataprep_p95": pct(dps, .95), "eventdirector_p95": pct(eds, .95),
                         "typology_p50": pct(typs, .50), "typology_p95": pct(typs, .95),
                         "tadp_p95": pct(tadps, .95)},
        })

    stages.sort(key=lambda x: x["workers"])
    tot_sub = sum(s["submitted"] for s in stages)
    tot_ev = sum(s["evaluated"] for s in stages)

    # Best sustained rate that met BOTH gates: completion >= 99.9% and round-trip p95 < 200ms
    good = [s for s in stages
            if (s["completion_pct"] or 0) >= 99.9
            and s["roundtrip_ms"]["p95"] is not None
            and s["roundtrip_ms"]["p95"] < 200]
    qualified = max((s["achieved_tps"] for s in good), default=0.0)
    # Best rate meeting completion alone (SLA-agnostic capacity)
    lossless = [s for s in stages if (s["completion_pct"] or 0) >= 99.9]
    lossless_tps = max((s["achieved_tps"] for s in lossless), default=0.0)

    metrics = {
        "label": label,
        "item": os.path.basename(item_dir.rstrip("/")),
        "headline": {
            "qualified_tps": qualified,
            "lossless_tps": lossless_tps,
            "overall_completion_pct": round(tot_ev * 100.0 / tot_sub, 1) if tot_sub else None,
            "total_submitted": tot_sub,
            "total_evaluated": tot_ev,
        },
        "gates": {"completion_pct_min": 99.9, "roundtrip_p95_ms_max": 200},
        "stages": stages,
        "valkey_leaked_keys": int(state.get("valkey_leaked", 0) or 0),
        "pacs002_rows_before": int(state.get("pacs002_rows_before", 0) or 0),
        "too_many_clients_errors": errors,
    }

    with open(os.path.join(item_dir, "metrics.json"), "w") as fh:
        json.dump(metrics, fh, indent=2)

    # ---- console summary ----
    print()
    print(f"  RESULT: {label}")
    print(f"  {'W':>3} {'tps':>6} {'sub':>5} {'eval':>5} {'compl':>7} "
          f"{'RT p50':>8} {'RT p95':>8} {'RT p99':>8} {'ingest95':>9}")
    print("  " + "-" * 70)
    for s in stages:
        rt = s["roundtrip_ms"]
        print(f"  {s['workers']:>3} {s['achieved_tps']:>6} {s['submitted']:>5} "
              f"{s['evaluated']:>5} {str(s['completion_pct'])+'%':>7} "
              f"{str(rt['p50']):>8} {str(rt['p95']):>8} {str(rt['p99']):>8} "
              f"{str(s['ingest_p95_ms']):>9}")
    print("  " + "-" * 70)
    print(f"  Qualified TPS (completion>=99.9% AND round-trip p95<200ms): {qualified}")
    print(f"  Lossless TPS  (completion>=99.9%, any latency)            : {lossless_tps}")
    print(f"  Overall completion: {metrics['headline']['overall_completion_pct']}% "
          f"({tot_ev}/{tot_sub})")
    print(f"  Valkey keys leaked this run: {metrics['valkey_leaked_keys']}")
    tmc = sum(errors.values())
    print(f"  'too many clients' errors  : {tmc}  {errors if tmc else ''}")
    print()


if __name__ == "__main__":
    main()
