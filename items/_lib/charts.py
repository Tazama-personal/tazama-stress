#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Render an item's metrics.json to PNG charts referenced by its REPORT.md.

    python3 _lib/charts.py <item-dir> [baseline-dir]

Writes into <item-dir>/charts/:
    latency.png    round trip vs arrival rate, with the gate drawn
    scatter.png    every individual transaction, so spikes and baseline separate
    services.png   CPU-ms per transaction per container
    memory.png     footprint and high-water mark per container
    io.png         block IO per transaction per container
    rules.png      per-rule prcgTm
    stages.png     pipeline stage p95

PNG rather than HTML because these are meant to be looked at, in the terminal
preview, in the markdown, or pasted into a message -- not opened in a browser.
Only charts whose data exists are written, so a run without per-service evidence
simply produces fewer files.
"""
import json
import os
import sys

import matplotlib
matplotlib.use('Agg')  # no display on the workstation or the rig
import matplotlib.pyplot as plt

# One accent, one warning, quiet everything else. Same palette the HTML used, so
# charts stay recognisable across the two formats.
ACCENT = '#2a78d6'      # categorical slot 1
SERIES2 = '#eb6834'     # slot 2 -- p99
SERIES3 = '#1baf7a'     # slot 3 -- max
CRIT = '#d03b3b'
GOOD = '#0ca30c'
INK = '#0b0b0b'
MUTED = '#898781'
GRID = '#e1e0d9'

plt.rcParams.update({
    'figure.facecolor': 'white', 'axes.facecolor': 'white',
    'axes.edgecolor': GRID, 'axes.labelcolor': INK, 'text.color': INK,
    'xtick.color': MUTED, 'ytick.color': MUTED,
    'axes.grid': True, 'grid.color': GRID, 'grid.linewidth': 0.8,
    'axes.spines.top': False, 'axes.spines.right': False,
    'font.size': 10, 'figure.dpi': 130,
})


def save(fig, path):
    fig.tight_layout()
    fig.savefig(path, bbox_inches='tight')
    plt.close(fig)
    return os.path.basename(path)


def latency_chart(m, out, base=None):
    """Mean, p99 and max on one axis.

    All three are the same measure in the same unit, so they belong together: the
    gap between them IS the finding. Plotting the mean alone hid that the tail was
    3-5x the mean at every rate, and that max moves 70% run to run while the mean
    moves 3%.

    p99 is the gate. Max is drawn because a rare stall is a real reliability defect
    even when it does not decide the verdict -- it just must not silently set the
    throughput number.
    """
    rates = sorted(m.get('rates') or [], key=lambda r: r['target_rate'])
    pts = [r for r in rates if r.get('roundtrip_ms', {}).get('mean') is not None]
    if len(pts) < 2:
        return None
    gate = (m.get('gates') or {}).get('roundtrip_mean_ms_max', 200)
    xs = [r['target_rate'] for r in pts]

    fig, ax = plt.subplots(figsize=(7.4, 4.0))
    series = [
        ('max', [r['roundtrip_ms'].get('max') for r in pts], SERIES3, 1.8, (0, (5, 3))),
        ('p99 (gate)', [r['roundtrip_ms'].get('p99') for r in pts], SERIES2, 2.4, '-'),
        ('mean', [r['roundtrip_ms'].get('mean') for r in pts], ACCENT, 2.0, '-'),
    ]
    for label, ys, colour, lw, ls in series:
        if any(y is None for y in ys):
            continue
        ax.plot(xs, ys, color=colour, lw=lw, ls=ls, marker='o', ms=6, zorder=3, label=label)

    if base:
        bpts = [r for r in sorted(base.get('rates') or [], key=lambda x: x['target_rate'])
                if r.get('roundtrip_ms', {}).get('p99') is not None]
        if len(bpts) >= 2:
            ax.plot([r['target_rate'] for r in bpts], [r['roundtrip_ms']['p99'] for r in bpts],
                    color=MUTED, lw=1.6, ls=':', marker='o', ms=4, zorder=2,
                    label=f"p99, {base.get('item', 'baseline')}")

    ax.axhline(gate, color=CRIT, lw=1.4, ls=(0, (5, 4)), zorder=1)
    ax.text(max(xs), gate, f' gate {gate} ms ', color=CRIT, va='bottom', ha='right', fontsize=9)

    # Verdict marker on the gating series, so pass/fail is read not inferred.
    for r in pts:
        p99 = r['roundtrip_ms'].get('p99')
        if p99 is None:
            continue
        ok = p99 < gate and (r.get('completion_pct') or 0) >= 99.9
        ax.plot(r['target_rate'], p99, marker='o', ms=8,
                color=GOOD if ok else CRIT, zorder=5,
                markeredgecolor='white', markeredgewidth=1.5)

    ax.set_xlabel('arrival rate (txn/s)')
    ax.set_ylabel('round trip (ms)')
    ax.set_title('Latency vs arrival rate — mean, p99, max', loc='left', fontsize=11, color=INK)
    ax.set_ylim(bottom=0)
    ax.legend(frameon=False, fontsize=9)
    return save(fig, os.path.join(out, 'latency.png'))


def grouped_hbar(rows, title, xlabel, path, top=12):
    """Two bars per service. Used where a level and a peak both matter."""
    rows = [r for r in rows if r[1] is not None][:top]
    if not rows:
        return None
    rows = rows[::-1]
    labels = [r[0] for r in rows]
    a = [r[1] for r in rows]
    b = [r[2] if r[2] is not None else 0 for r in rows]
    y = range(len(rows))
    fig, ax = plt.subplots(figsize=(7, max(2.4, 0.42 * len(rows) + 1)))
    h = 0.36
    # 2px surface gap between the paired bars, per the mark spec.
    ax.barh([i + h / 2 + 0.02 for i in y], b, height=h, color=MUTED, zorder=2, label='peak')
    ax.barh([i - h / 2 - 0.02 for i in y], a, height=h, color=ACCENT, zorder=3, label='current')
    ax.set_yticks(list(y))
    ax.set_yticklabels(labels)
    ax.grid(axis='y', visible=False)
    ax.set_xlabel(xlabel)
    ax.set_title(title, loc='left', fontsize=11, color=INK)
    ax.set_xlim(0, max(max(a), max(b)) * 1.2)
    ax.legend(frameon=False, fontsize=9, loc='lower right')
    return save(fig, path)


def scatter_chart(item, out, gate=200):
    """Every transaction as one point, against wall-clock time.

    Percentiles compress a run into a number and hide its shape. This shows the
    shape: a dense band that IS the system's behaviour, and isolated points above
    it that are stalls. Those are different problems -- the band moves with load
    and with real optimisation, a stall does not -- and a percentile cannot tell
    you which one you are looking at.

    Points above the gate are drawn in the warning colour and counted, so "a few
    outliers" and "the baseline has drifted up" can never be confused.
    """
    ev = os.path.join(item, 'evidence')
    ing, wr = {}, {}
    try:
        for line in open(os.path.join(ev, 'ingest_at.csv')):
            f = line.strip().split(',')
            if len(f) >= 2:
                ing[f[0]] = float(f[1])
        for line in open(os.path.join(ev, 'written_at.csv')):
            f = line.strip().split(',')
            if len(f) >= 2:
                wr[f[0]] = float(f[1])
    except OSError:
        return None
    pts = [(ing[m], (wr[m] - ing[m]) * 1000.0) for m in ing if m in wr]
    if len(pts) < 20:
        return None
    t0 = min(p[0] for p in pts)
    xs = [(t - t0) for t, _ in pts]
    ys = [ms for _, ms in pts]

    over = [(x, y) for x, y in zip(xs, ys) if y >= gate]
    under = [(x, y) for x, y in zip(xs, ys) if y < gate]

    fig, ax = plt.subplots(figsize=(8.2, 4.2))
    if under:
        ax.scatter([p[0] for p in under], [p[1] for p in under], s=7, alpha=0.30,
                   color=ACCENT, linewidths=0, zorder=3, label=f'under gate ({len(under)})')
    if over:
        ax.scatter([p[0] for p in over], [p[1] for p in over], s=26, alpha=0.85,
                   color=CRIT, linewidths=0, zorder=4, label=f'over gate ({len(over)})')
    ax.axhline(gate, color=CRIT, lw=1.4, ls=(0, (5, 4)), zorder=2)
    ax.text(max(xs), gate, f' SLA {gate} ms ', color=CRIT, va='bottom', ha='right', fontsize=9)

    ordered = sorted(ys)
    p99 = ordered[min(int(len(ordered) * 0.99), len(ordered) - 1)]
    ax.axhline(p99, color=SERIES2, lw=1.2, zorder=2)
    ax.text(0, p99, f' p99 {p99:.0f} ms ', color=SERIES2, va='bottom', ha='left', fontsize=9)

    # Log scale: with a dense band near 60 ms and rare points near 1000, a linear
    # axis flattens the band into a line and the shape is exactly what this chart
    # is for.
    ax.set_yscale('log')
    ax.set_ylabel('round trip (ms, log scale)')
    ax.set_xlabel('seconds into the run')
    pct = 100.0 * len(over) / len(ys)
    ax.set_title(f'Every transaction — {len(ys)} points, {len(over)} over the gate ({pct:.2f} %)',
                 loc='left', fontsize=11, color=INK)
    ax.legend(frameon=False, fontsize=9, loc='upper left')
    ax.grid(axis='x', visible=False)
    return save(fig, os.path.join(out, 'scatter.png'))


def hbar(rows, title, xlabel, path, top=14):
    rows = [r for r in rows if r[1] is not None and r[1] > 0][:top]
    if not rows:
        return None
    rows = rows[::-1]  # largest at the top once drawn
    labels = [r[0] for r in rows]
    vals = [r[1] for r in rows]
    fig, ax = plt.subplots(figsize=(7, max(2.2, 0.32 * len(rows) + 1)))
    ax.barh(labels, vals, color=ACCENT, height=0.62, zorder=3)
    ax.grid(axis='y', visible=False)
    for y, v in enumerate(vals):
        ax.text(v, y, f'  {v:.2f}', va='center', fontsize=9, color=INK)
    ax.set_xlabel(xlabel)
    ax.set_title(title, loc='left', fontsize=11, color=INK)
    ax.set_xlim(0, max(vals) * 1.18)
    return save(fig, path)


def focus_rate(m):
    """Highest passing rate, else the lowest measured -- attributing cost from an
    already-collapsed stage measures queueing, not the work itself."""
    rates = sorted(m.get('rates') or [], key=lambda r: r['target_rate'])
    gate = (m.get('gates') or {}).get('roundtrip_mean_ms_max', 200)
    ok = [r for r in rates
          if (r.get('roundtrip_ms', {}).get('p99') or 9e9) < gate
          and (r.get('completion_pct') or 0) >= 99.9]
    return (ok[-1] if ok else (rates[0] if rates else None))


def main():
    item = sys.argv[1]
    base = None
    if len(sys.argv) > 2 and os.path.abspath(sys.argv[2]) != os.path.abspath(item):
        try:
            base = json.load(open(os.path.join(sys.argv[2], 'metrics.json')))
        except Exception:
            base = None
    m = json.load(open(os.path.join(item, 'metrics.json')))
    out = os.path.join(item, 'charts')
    os.makedirs(out, exist_ok=True)

    written = [latency_chart(m, out, base)]
    written.append(scatter_chart(item, out, (m.get('gates') or {}).get('roundtrip_mean_ms_max', 200)))
    f = focus_rate(m)
    if f:
        rate = f['target_rate']
        svc = (f.get('services') or {}).get('core') or {}
        rows = [(c['container'].replace('tazama-', '').replace('-1', ''), c.get('cpu_ms_per_txn'))
                for c in svc.get('containers', [])]
        written.append(hbar(rows, f'CPU per service, per transaction @ {rate} txn/s',
                            'CPU-ms per transaction', os.path.join(out, 'services.png')))

        rules = (f.get('services') or {}).get('rules') or []
        written.append(hbar([(r['rule'], r['mean_ms']) for r in rules],
                            f'Per-rule processing time @ {rate} txn/s',
                            'mean prcgTm (ms)', os.path.join(out, 'rules.png'), top=16))

        mem = [(c['container'].replace('tazama-', '').replace('-1', ''),
                c.get('mem_mb'), c.get('mem_peak_mb'))
               for c in svc.get('containers', []) if c.get('mem_mb') is not None]
        mem.sort(key=lambda r: -(r[1] or 0))
        written.append(grouped_hbar(mem, f'Memory per service @ {rate} txn/s',
                                    'MB', os.path.join(out, 'memory.png')))

        # Read and write are separate bars: a service that reads heavily has a
        # different problem from one that writes heavily.
        io = [(c['container'].replace('tazama-', '').replace('-1', ''),
               (c.get('io') or {}).get('read_kb_per_txn'),
               (c.get('io') or {}).get('write_kb_per_txn'))
              for c in (svc.get('containers', []) + (f.get('services', {}).get('pg', {}).get('containers') or []))
              if c.get('io')]
        io = [r for r in io if (r[1] or 0) + (r[2] or 0) > 0.01]
        io.sort(key=lambda r: -((r[1] or 0) + (r[2] or 0)))
        if io:
            fig, ax = plt.subplots(figsize=(7, max(2.4, 0.42 * len(io[:12]) + 1)))
            rows_io = io[:12][::-1]
            y = range(len(rows_io))
            hgt = 0.36
            ax.barh([i + hgt / 2 + 0.02 for i in y], [r[2] for r in rows_io], height=hgt,
                    color=MUTED, zorder=2, label='write')
            ax.barh([i - hgt / 2 - 0.02 for i in y], [r[1] for r in rows_io], height=hgt,
                    color=ACCENT, zorder=3, label='read')
            ax.set_yticks(list(y)); ax.set_yticklabels([r[0] for r in rows_io])
            ax.grid(axis='y', visible=False)
            ax.set_xlabel('KB per transaction')
            ax.set_title(f'Block IO per transaction @ {rate} txn/s', loc='left', fontsize=11, color=INK)
            ax.legend(frameon=False, fontsize=9, loc='lower right')
            written.append(save(fig, os.path.join(out, 'io.png')))

        s = f.get('stage_ms') or {}
        stages = [('TMS dataprep', s.get('dataprep_p95')), ('event-director', s.get('eventdirector_p95')),
                  ('typology-proc', s.get('typology_p95')), ('TADProc', s.get('tadp_p95'))]
        written.append(hbar(stages, f'Pipeline stages (p95) @ {rate} txn/s',
                            'milliseconds', os.path.join(out, 'stages.png')))

    print(' '.join(w for w in written if w) or 'no charts written')


if __name__ == '__main__':
    main()
