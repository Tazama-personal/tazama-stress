#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
//
// Per-iteration markdown report.  Usage:
//   node report-md.js <item-dir> [baseline-dir] > <item-dir>/REPORT.md
//   node report-md.js <item-dir> --write            (writes REPORT.md in place)
//
// Charts are PNGs rendered by _lib/charts.py and linked from the markdown, so an
// iteration leaves images you can open or paste rather than a page you must serve.
// Unicode bars are kept alongside them for the per-service and per-rule tables:
// they survive in a terminal, in a diff, and anywhere the images are not loaded.

const fs = require('fs');
const path = require('path');

const args = process.argv.slice(2).filter((a) => a !== '--write');
const WRITE = process.argv.includes('--write');
const itemDir = args[0];
if (!itemDir) {
  console.error('usage: report-md.js <item-dir> [baseline-dir] [--write]');
  process.exit(1);
}
const baseDir = args[1] || itemDir;

const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } };
const readJSON = (p) => { const s = read(p); return s ? JSON.parse(s) : null; };

const M = readJSON(path.join(itemDir, 'metrics.json'));
if (!M) { console.error(`no metrics.json in ${itemDir}`); process.exit(1); }
let B = null;
if (path.resolve(baseDir) !== path.resolve(itemDir)) B = readJSON(path.join(baseDir, 'metrics.json'));

const rates = (M.rates || []).slice().sort((a, b) => a.target_rate - b.target_rate);
const n = (v, d = 1) => (v == null ? '—' : Number(v).toFixed(d));
const out = [];
const P = (s = '') => out.push(s);

// ── bar helpers ────────────────────────────────────────────────────────────
// Fixed-width unicode bars. Eighth-blocks give sub-character resolution so two
// services that differ by 3% still render differently.
function bar(value, max, width = 40) {
  if (!max || value == null || value <= 0) return '';
  const units = Math.max(0, Math.min(1, value / max)) * width * 8;
  const full = Math.floor(units / 8);
  const rem = Math.round(units % 8);
  const partial = rem > 0 ? '▏▎▍▌▋▊▉█'[rem - 1] : '';
  return '█'.repeat(full) + partial;
}

function barChart(rows, { label, value, unit = 'ms', width = 40, limit = 0 }) {
  const data = rows.filter((r) => value(r) != null && value(r) > 0);
  if (!data.length) return null;
  const shown = limit ? data.slice(0, limit) : data;
  const max = Math.max(...shown.map(value));
  const labw = Math.min(28, Math.max(...shown.map((r) => String(label(r)).length)));
  const lines = shown.map((r) => {
    const l = String(label(r)).slice(0, labw).padEnd(labw);
    const v = value(r);
    return `${l} │${bar(v, max, width).padEnd(width)}│ ${v.toFixed(2)} ${unit}`;
  });
  if (limit && data.length > limit) {
    const rest = data.slice(limit).reduce((a, r) => a + value(r), 0);
    lines.push(`${'…'.padEnd(labw)} │${''.padEnd(width)}│ ${rest.toFixed(2)} ${unit} in ${data.length - limit} more`);
  }
  return lines.join('\n');
}

// ── header ─────────────────────────────────────────────────────────────────
const h = M.headline || {};
P(`# ${M.item} — ${M.label}`);
P();

// Charts are PNGs on disk next to this file, written by _lib/charts.py before
// this runs. Referenced rather than inlined so the markdown stays readable as
// text and the images can be opened or pasted on their own.
const charts = (() => {
  try { return fs.readdirSync(path.join(itemDir, 'charts')).filter((f) => f.endsWith('.png')); }
  catch { return []; }
})();
const chartOrder = ['latency.png', 'services.png', 'memory.png', 'io.png', 'rules.png', 'stages.png'];
const chartTitle = {
  'latency.png': 'Latency vs arrival rate',
  'services.png': 'CPU per service, per transaction',
  'memory.png': 'Memory per service (current vs peak)',
  'io.png': 'Block IO per transaction',
  'rules.png': 'Per-rule processing time',
  'stages.png': 'Pipeline stages (p95)',
};
if (charts.length) {
  for (const c of chartOrder.filter((c) => charts.includes(c))) {
    P(`### ${chartTitle[c]}`);
    P();
    P(`![${chartTitle[c]}](charts/${c})`);
    P();
  }
}
// The per-service milliseconds table, generated alongside this file. Placed
// directly under the charts because it is the first thing to read each iteration.
const svc = read(path.join(itemDir, 'SERVICES.md'));
if (svc) { P(svc.trimEnd()); P(); }

P(`> Open-loop rate sweep. Round trip = \`evaluation.written_at − raw_history.pacs002.ingest_at\`,`);
P(`> both stamped by the same PostgreSQL clock. Gate: **mean round trip < ${M.gates?.roundtrip_mean_ms_max ?? 200} ms**`);
P(`> **and completion ≥ ${M.gates?.completion_pct_min ?? 99.9} %**.`);
P();

const bq = B?.headline?.qualified_tps;
const delta = bq != null && bq > 0 && h.qualified_tps != null
  ? ` (${h.qualified_tps >= bq ? '+' : ''}${h.qualified_tps - bq} vs ${path.basename(baseDir)})` : '';
P('| | |');
P('|---|---|');
P(`| **Qualified throughput** | **${h.qualified_tps ?? '—'} txn/s**${delta} |`);
P(`| Lossless throughput | ${h.lossless_tps ?? '—'} txn/s |`);
P(`| Overall completion | ${n(h.overall_completion_pct)} % (${h.total_evaluated}/${h.total_submitted}) |`);
P(`| pacs002 rows before run | ${(M.pacs002_rows_before ?? 0).toLocaleString('en-US')} |`);
P(`| Valkey fan-in leaks | ${M.valkey_leaked_keys ?? '—'} |`);
const tmc = Object.values(M.too_many_clients_errors || {}).filter((v) => v != null);
if (tmc.length) P(`| Postgres "too many clients" | ${tmc.reduce((a, b) => a + b, 0)} |`);
P();

// Data volume moves the answer on its own (rule cost is history-sensitive), so a
// comparison across very different volumes is not a like-for-like comparison.
if (B && M.pacs002_rows_before && B.pacs002_rows_before) {
  const drift = (M.pacs002_rows_before - B.pacs002_rows_before) / B.pacs002_rows_before;
  if (Math.abs(drift) > 0.15) {
    P(`> ⚠ **Dataset differs by ${(drift * 100).toFixed(0)} %** from the comparison item`);
    P(`> (${B.pacs002_rows_before.toLocaleString('en-US')} → ${M.pacs002_rows_before.toLocaleString('en-US')} pacs002 rows).`);
    P('> Rule cost is history-sensitive; treat the delta as indicative, not attributed.');
    P();
  }
}

// ── rate table ─────────────────────────────────────────────────────────────
P('## Throughput vs latency');
P();
P('| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |');
P('|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|');
for (const r of rates) {
  const rt = r.roundtrip_ms || {};
  const pass = (rt.max ?? 9e9) < (M.gates?.roundtrip_mean_ms_max ?? 200)
    && (r.completion_pct ?? 0) >= (M.gates?.completion_pct_min ?? 99.9);
  P(`| ${r.target_rate}/s | ${n(r.actual_rate, 2)} | ${r.submitted} | ${r.evaluated} | `
    + `${n(r.completion_pct)} % | **${n(rt.mean)}** | ${n(rt.p50)} | ${n(rt.p95)} | ${n(rt.p99)} | `
    + `${pass ? '✅ pass' : '❌ fail'} |`);
}
P();

// ── per-service breakdown ──────────────────────────────────────────────────
// Chosen at the highest rate that still passed the gate; if none passed, the
// lowest rate measured. Attributing cost from an already-collapsed stage
// measures queueing, not the work itself.
const passing = rates.filter((r) => (r.roundtrip_ms?.mean ?? 9e9) < (M.gates?.roundtrip_mean_ms_max ?? 200)
  && (r.completion_pct ?? 0) >= (M.gates?.completion_pct_min ?? 99.9));
const focus = passing.length ? passing[passing.length - 1] : rates[0];

if (focus?.services) {
  P('## Per-service breakdown');
  P();
  P(`Measured at **${focus.target_rate} txn/s**${passing.length ? ' (highest passing rate)' : ' (no rate passed; lowest rate shown)'}.`);
  P();

  for (const [hostKey, title] of [['core', 'core (10.10.80.32)'], ['pg', 'postgres (10.10.80.34)']]) {
    const s = focus.services[hostKey];
    if (!s) continue;
    P(`### CPU on ${title}`);
    P();
    if (s.host) {
      P(`Host was **${n(s.host.busy_pct)} % busy** (${n(s.host.idle_pct)} % idle) during the load window, `
        + `run queue ${s.host.procs_running_end} at end of stage.`);
      P();
    }
    const rows = s.containers.filter((c) => (c.cpu_ms_per_txn ?? 0) > 0.05);
    const chart = barChart(rows, { label: (c) => c.container.replace(/^tazama[-_]?/, ''), value: (c) => c.cpu_ms_per_txn, limit: 14 });
    if (chart) {
      P('CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:');
      P();
      P('```');
      P(chart);
      P('```');
      P();
    }
    const total = s.containers.reduce((a, c) => a + (c.cpu_ms_per_txn || 0), 0);
    P(`Total across all containers: **${total.toFixed(1)} CPU-ms per transaction**.`);
    P();
  }

  if (focus.services.rules) {
    P('### Per-rule processing time');
    P();
    P(`\`prcgTm\` reported by each rule, averaged over ${focus.evaluated} transactions. `
      + `Sum of means: **${focus.services.rules_total_mean_ms} ms** of rule work per transaction, `
      + 'executed with a 33-way fan-out so it does not all land on the critical path.');
    P();
    P('```');
    P(barChart(focus.services.rules, { label: (r) => r.rule, value: (r) => r.mean_ms, limit: 15 }));
    P('```');
    P();
    P('| rule | n | mean ms | p95 ms | max ms |');
    P('|---|---:|---:|---:|---:|');
    for (const r of focus.services.rules) {
      P(`| ${r.rule} | ${r.n} | ${n(r.mean_ms, 2)} | ${n(r.p95_ms, 2)} | ${n(r.max_ms, 2)} |`);
    }
    P();
  }
}

// ── pipeline stages ────────────────────────────────────────────────────────
P('## Pipeline stage timings');
P();
P('Self-reported `prcgTm` per stage, p95 unless noted.');
P();
P('| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |');
P('|---:|---:|---:|---:|---:|---:|');
for (const r of rates) {
  const s = r.stage_ms || {};
  P(`| ${r.target_rate}/s | ${n(s.dataprep_p95)} | ${n(s.eventdirector_p95)} | ${n(s.typology_p50)} | ${n(s.typology_p95)} | ${n(s.tadp_p95)} |`);
}
P();

if (focus?.stage_ms) {
  const st = [
    ['TMS dataprep', focus.stage_ms.dataprep_p95],
    ['event-director', focus.stage_ms.eventdirector_p95],
    ['typology-proc', focus.stage_ms.typology_p95],
    ['TADProc', focus.stage_ms.tadp_p95],
  ].filter(([, v]) => v != null);
  if (st.length) {
    const measured = st.reduce((a, [, v]) => a + v, 0);
    const rt = focus.roundtrip_ms?.mean;
    P('```');
    P(barChart(st.map(([k, v]) => ({ k, v })), { label: (r) => r.k, value: (r) => r.v }));
    P('```');
    P();
    if (rt != null) {
      const gapPct = ((rt - measured) / rt) * 100;
      P(`Stages sum to **${measured.toFixed(1)} ms** against a **${rt.toFixed(1)} ms** mean round trip — `
        + `**${gapPct.toFixed(0)} % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).`);
      if (gapPct > 70) {
        P();
        P('> ⚠ Above ~70 % unattributed with nothing saturated, the cost is usually in-process work no stage timer covers. '
          + 'That signature is how the APM agent was found.');
      }
      P();
    }
  }
}

// ── comparison ─────────────────────────────────────────────────────────────
if (B) {
  P(`## Against \`${path.basename(baseDir)}\``);
  P();
  const bm = new Map((B.rates || []).map((r) => [r.target_rate, r]));
  const common = rates.filter((r) => bm.has(r.target_rate));
  if (common.length) {
    P('| rate | before mean | after mean | change |');
    P('|---:|---:|---:|---:|');
    for (const r of common) {
      const b = bm.get(r.target_rate).roundtrip_ms?.mean;
      const a = r.roundtrip_ms?.mean;
      let ch = '—';
      if (b != null && a != null && b > 0) {
        const pcts = ((a - b) / b) * 100;
        ch = `${pcts > 0 ? '+' : ''}${pcts.toFixed(0)} % ${pcts < -5 ? '✅' : pcts > 5 ? '❌' : '·'}`;
      }
      P(`| ${r.target_rate}/s | ${n(b)} ms | ${n(a)} ms | ${ch} |`);
    }
    P();
  } else {
    P('No overlapping rate stages, so no like-for-like latency comparison is possible.');
    P();
  }
}

// ── verdict placeholder ────────────────────────────────────────────────────
P('## Verdict');
P();
P('<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->');
P();
P('---');
P();
P(`*Generated by \`_lib/report-md.js\` from \`${path.join(itemDir, 'metrics.json')}\`. `
  + 'Raw evidence in `evidence/`.*');

const md = out.join('\n') + '\n';
if (WRITE) {
  fs.writeFileSync(path.join(itemDir, 'REPORT.md'), md);
  console.error(`wrote ${path.join(itemDir, 'REPORT.md')}`);
} else {
  process.stdout.write(md);
}
