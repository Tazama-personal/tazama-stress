#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Render an item's metrics.json to PNG charts referenced by its REPORT.md.

    python3 _lib/charts.py <item-dir> [baseline-dir]

Writes into <item-dir>/charts/:
    latency.png    round trip vs arrival rate, with the gate drawn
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
ACCENT = '#2a78d6'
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
    rates = sorted(m.get('rates') or [], key=lambda r: r['target_rate'])
    pts = [(r['target_rate'], r['roundtrip_ms']['mean']) for r in rates
           if r.get('roundtrip_ms', {}).get('mean') is not None]
    if len(pts) < 2:
        return None
    gate = (m.get('gates') or {}).get('roundtrip_mean_ms_max', 200)
    fig, ax = plt.subplots(figsize=(7, 3.6))
    xs, ys = zip(*pts)
    ax.plot(xs, ys, color=ACCENT, lw=2, marker='o', ms=7, zorder=3, label=m.get('item', 'this run'))

    if base:
        brates = sorted(base.get('rates') or [], key=lambda r: r['target_rate'])
        bpts = [(r['target_rate'], r['roundtrip_ms']['mean']) for r in brates
                if r.get('roundtrip_ms', {}).get('mean') is not None]
        if len(bpts) >= 2:
            bx, by = zip(*bpts)
            ax.plot(bx, by, color=MUTED, lw=1.8, ls='--', marker='o', ms=5,
                    zorder=2, label=base.get('item', 'baseline'))

    ax.axhline(gate, color=CRIT, lw=1.4, ls=(0, (5, 4)), zorder=1)
    ax.text(max(xs), gate, f' gate {gate} ms', color=CRIT, va='bottom', ha='right', fontsize=9)
    # Mark pass/fail on each measured point, so the verdict is visible not inferred.
    for r in rates:
        mean = r.get('roundtrip_ms', {}).get('mean')
        if mean is None:
            continue
        ok = (r.get('roundtrip_ms',{}).get('p99') or 9e9) < gate and (r.get('completion_pct') or 0) >= 99.9
        ax.plot(r['target_rate'], mean, marker='o', ms=7,
                color=GOOD if ok else CRIT, zorder=4)
    ax.set_xlabel('arrival rate (txn/s)')
    ax.set_ylabel('mean round trip (ms)')
    ax.set_title('Latency vs arrival rate', loc='left', fontsize=11, color=INK)
    ax.set_ylim(bottom=0)
    if base:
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
