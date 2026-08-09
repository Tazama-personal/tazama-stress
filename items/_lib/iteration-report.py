#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""One iteration's complete report: verdict, charts, per-service CPU/memory, queries.

    python3 _lib/iteration-report.py <item-dir> <baseline-item-dir> "<what changed>"

Every iteration in this programme is a controlled experiment: change ONE thing,
measure the same rates against the same dataset, then keep or roll back on the
numbers. This renders that decision, so the verdict is not a matter of memory.

What it emits into <item-dir>:

    REPORT.md      verdict first, then the comparison table, then everything else
    charts/*.png   latency, scatter, services, memory, io, rules, stages
    (charts come from charts.py; this adds the A/B comparison and the write-up)

Why the scatter matters more than any percentile: a fixed-duration stall and a
raised baseline produce the SAME p99 but look completely different as points. On
this rig the scatter is what showed the distribution is bimodal -- a tight band at
~37 ms and a second tight band at ~260 ms with an empty gap between -- which is
what identified the ~200 ms delayed-ACK penalty. A percentile alone would have
been read as "the tail is slow" and tuned in the wrong direction.
"""
import json
import os
import statistics as st
import subprocess
import sys
import csv


def load(item):
    p = os.path.join(item, "metrics.json")
    return json.load(open(p)) if os.path.exists(p) else None


def rt_series(item, rate):
    """Round trip per transaction for one rate stage, from the raw evidence."""
    ev = os.path.join(item, "evidence")
    try:
        ing = {r[0]: float(r[1]) for r in csv.reader(open(os.path.join(ev, "ingest_at.csv")))
               if len(r) >= 2 and r[1]}
        wr = {r[0]: float(r[1]) for r in csv.reader(open(os.path.join(ev, "written_at.csv")))
              if len(r) >= 2 and r[1]}
        ids = [l.strip() for l in open(os.path.join(ev, f"msgids_R{rate}.txt")) if l.strip()]
    except OSError:
        return []
    return sorted((wr[i] - ing[i]) * 1000 for i in ids if i in ing and i in wr)


def penalty_profile(rts):
    """Is the tail a fixed-duration stall or a raised baseline?

    A stall shows a bimodal distribution: a tight fast band, an empty gap, then a
    tight slow band offset by a constant. Queueing shows a continuum. They give the
    same p99 and demand opposite fixes, so this distinction is the whole point.
    """
    if len(rts) < 50:
        return None
    med = st.median(rts)
    slow = [x for x in rts if x > med + 100]
    dead = [x for x in rts if med + 40 < x <= med + 100]
    out = {"median_ms": round(med, 1), "slow_n": len(slow),
           "slow_pct": round(100 * len(slow) / len(rts), 2),
           "deadzone_n": len(dead),
           "deadzone_pct": round(100 * len(dead) / len(rts), 2)}
    if slow:
        pen = [x - med for x in slow]
        out.update(penalty_min=round(min(pen)), penalty_p50=round(st.median(pen)),
                   penalty_max=round(max(pen)))
        # bimodal if the gap between fast and slow is nearly empty
        out["shape"] = "BIMODAL (fixed stall)" if out["deadzone_pct"] < 1.0 else "CONTINUUM (queueing)"
    return out


def fmt(v, nd=1):
    return "-" if v is None else f"{v:.{nd}f}" if isinstance(v, float) else str(v)


def main():
    item = sys.argv[1]
    base = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] != "-" else None
    change = sys.argv[3] if len(sys.argv) > 3 else "(unspecified)"
    label = os.path.basename(item.rstrip("/"))

    m = load(item)
    if not m:
        print(f"no metrics.json in {item}"); sys.exit(2)
    b = load(base) if base else None

    # charts
    lib = os.path.dirname(os.path.abspath(__file__))
    subprocess.run([sys.executable, os.path.join(lib, "charts.py"), item, base or item],
                   capture_output=True)

    L = []
    A = L.append
    A(f"# {label} — {change}\n")

    # ---- verdict, computed not asserted
    rows = m["rates"]
    brows = {r["target_rate"]: r for r in b["rates"]} if b else {}
    verdict, deltas = "NO BASELINE", []
    if brows:
        for r in rows:
            br = brows.get(r["target_rate"])
            if not br:
                continue
            for k in ("mean", "p95", "p99"):
                nv, ov = r["roundtrip_ms"][k], br["roundtrip_ms"][k]
                if nv and ov:
                    deltas.append((r["target_rate"], k, ov, nv, 100 * (nv - ov) / ov))
        p95s = [d[4] for d in deltas if d[1] == "p95"]
        p99s = [d[4] for d in deltas if d[1] == "p99"]
        mean_p95 = st.mean(p95s) if p95s else 0
        mean_p99 = st.mean(p99s) if p99s else 0
        if mean_p95 < -5 or mean_p99 < -5:
            verdict = "**KEEP** — measurably better"
        elif mean_p95 > 5 or mean_p99 > 5:
            verdict = "**ROLL BACK** — measurably worse"
        else:
            verdict = "**NEUTRAL** — no effect beyond run-to-run noise; roll back to keep the config simple"

    A(f"## Verdict: {verdict}\n")
    A(f"Changed: {change}\n")
    if base:
        A(f"Compared against: `{os.path.basename(base.rstrip('/'))}`\n")

    # ---- dataset size, and a drift warning if it moved between the two runs.
    #
    # This exists because it caught a false verdict. The harness drives real load
    # through the pipeline, so every sweep WRITES its transactions into the same
    # history tables the rules READ -- the dataset grows a few percent per run and
    # each run silently shifts its own baseline. Two unrelated interventions were
    # both scored "measurably worse" on a p95 that had in fact drifted with row
    # count. Any comparison across a materially different dataset is not a
    # controlled experiment and is labelled as such here rather than trusted.
    def dataset_rows(it):
        p = os.path.join(it, "evidence", "state.txt")
        if not os.path.exists(p):
            return None
        for line in open(p):
            if line.startswith("pacs002_rows="):
                v = line.strip().split("=", 1)[1]
                return int(v) if v.isdigit() else None
        return None

    rn, rb = dataset_rows(item), (dataset_rows(base) if base else None)
    if rn:
        A(f"\nDataset at this run: **{rn:,} pacs002 rows**")
        if rb:
            drift = 100.0 * (rn - rb) / rb
            A(f" (baseline ran at {rb:,}, **{drift:+.1f}%**)")
            if abs(drift) > 3:
                A(f"\n\n> **Dataset drift {drift:+.1f}% — this is NOT a controlled comparison.** "
                  f"Every sweep writes its own transactions into the history the rules read, "
                  f"so row count moves between runs. Treat the deltas below as indicative and "
                  f"confirm against a control run at the current dataset before keeping or "
                  f"rolling back on them.")
        A("")

    # ---- headline table
    A("\n## Latency and completion\n")
    A("| rate | actual | n | completion | mean | p95 | p99 | max |")
    A("|---:|---:|---:|---:|---:|---:|---:|---:|")
    for r in rows:
        rt = r["roundtrip_ms"]
        A(f"| {r['target_rate']} | {fmt(r['actual_rate'])} | {r['evaluated']} | "
          f"{fmt(r['completion_pct'])}% | {fmt(rt['mean'])} | {fmt(rt['p95'])} | "
          f"{fmt(rt['p99'])} | {fmt(rt['max'])} |")

    if deltas:
        A("\n## Change vs baseline (negative = better)\n")
        A("| rate | metric | baseline | this run | change |")
        A("|---:|---|---:|---:|---:|")
        for rate, k, ov, nv, pct in deltas:
            A(f"| {rate} | {k} | {ov:.1f} | {nv:.1f} | {pct:+.1f}% |")

    # ---- distribution shape: stall vs queueing
    A("\n## Tail shape — fixed stall or queueing?\n")
    A("A fixed-duration stall and a raised baseline give the same p99 and need "
      "opposite fixes. Bimodal (empty gap between a fast band and a slow band) means "
      "a constant penalty; a continuum means queueing.\n")
    A("| rate | median | slow % | penalty min/p50/max | dead zone % | shape |")
    A("|---:|---:|---:|---|---:|---|")
    for r in rows:
        pp = penalty_profile(rt_series(item, r["target_rate"]))
        if not pp:
            continue
        pen = (f"{pp.get('penalty_min','-')}/{pp.get('penalty_p50','-')}/"
               f"{pp.get('penalty_max','-')} ms") if pp.get("slow_n") else "-"
        A(f"| {r['target_rate']} | {pp['median_ms']} | {pp['slow_pct']}% | {pen} | "
          f"{pp['deadzone_pct']}% | {pp.get('shape','-')} |")

    # ---- per-service CPU and memory
    A("\n## Per-service CPU and memory\n")
    for r in rows:
        s = r.get("services") or {}
        if not s:
            continue
        A(f"\n### rate {r['target_rate']} txn/s\n")
        for hk in sorted(s):
            d = s[hk]
            if not isinstance(d, dict) or "containers" not in d:
                continue
            h = d.get("host") or {}
            A(f"**{hk}** — host busy {fmt(h.get('busy_pct'))}%"
              f"{', host disk ' + str(d['host_io']['write_kb_per_txn']) + ' kB written/txn' if d.get('host_io') else ''}\n")
            A("| container | CPU-ms/txn | share | mem MB | peak MB |")
            A("|---|---:|---:|---:|---:|")
            cs = d["containers"]
            tot = sum(c.get("cpu_ms_per_txn") or 0 for c in cs) or 1
            rules = [c for c in cs if "-rule-" in c["container"]]
            other = [c for c in cs if "-rule-" not in c["container"]]
            for c in sorted(other, key=lambda x: -(x.get("cpu_ms_per_txn") or 0)):
                v = c.get("cpu_ms_per_txn") or 0
                A(f"| {c['container']} | {v:.2f} | {100*v/tot:.1f}% | "
                  f"{fmt(c.get('mem_mb'))} | {fmt(c.get('mem_peak_mb'))} |")
            if rules:
                rv = sum(c.get("cpu_ms_per_txn") or 0 for c in rules)
                rm = sum(c.get("mem_mb") or 0 for c in rules)
                rp = sum(c.get("mem_peak_mb") or 0 for c in rules)
                A(f"| **{len(rules)} rules combined** | {rv:.2f} | {100*rv/tot:.1f}% | "
                  f"{rm:.0f} | {rp:.0f} |")
            A(f"| **total** | **{tot:.2f}** | | | |")
            if d.get("nats"):
                n = d["nats"]
                A(f"\nNATS per transaction: {n['msgs_in_per_txn']} msgs in, "
                  f"{n['msgs_out_per_txn']} out, {n['kb_in_per_txn']} kB in, "
                  f"{n['kb_out_per_txn']} kB out\n")

    # ---- stages
    A("\n## Pipeline stages (p95, ms)\n")
    A("| rate | dataprep | event-director | typology | tadp | sum | mean RT | unattributed |")
    A("|---:|---:|---:|---:|---:|---:|---:|---:|")
    for r in rows:
        s = r["stage_ms"]
        vals = [s.get("dataprep_p95"), s.get("eventdirector_p95"),
                s.get("typology_p95"), s.get("tadp_p95")]
        tot = sum(v for v in vals if v)
        mean = r["roundtrip_ms"]["mean"] or 0
        A(f"| {r['target_rate']} | " + " | ".join(fmt(v) for v in vals) +
          f" | {tot:.1f} | {mean:.1f} | {mean-tot:.1f} ({100*(mean-tot)/mean:.0f}%) |" if mean else "")

    A("\nThe unattributed share is message transit plus fan-out queueing: it is not "
      "any service's processing, so per-service CPU tuning cannot reach it.\n")

    # ---- charts
    A("\n## Charts\n")
    for f, why in (("scatter.png", "every transaction as a point — separates a fixed stall from a raised baseline"),
                   ("latency.png", "round trip vs arrival rate with the gate drawn"),
                   ("services.png", "CPU-ms per transaction per container"),
                   ("memory.png", "footprint and high-water mark per container"),
                   ("io.png", "block IO per transaction per container"),
                   ("rules.png", "per-rule prcgTm"),
                   ("stages.png", "pipeline stage p95")):
        if os.path.exists(os.path.join(item, "charts", f)):
            A(f"### {f}\n{why}\n\n![{f}](charts/{f})\n")

    # ---- queries
    pq = os.path.join(item, "evidence", "pgss.txt")
    if os.path.exists(pq):
        A("\n## Query cost (pg_stat_statements)\n")
        A("```\n" + open(pq).read().rstrip() + "\n```\n")

    out = os.path.join(item, "REPORT.md")
    open(out, "w").write("\n".join(L) + "\n")
    print(f"wrote {out}")
    print(f"verdict: {verdict}")


if __name__ == "__main__":
    main()
