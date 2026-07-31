#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
//
// Generates an evidence report for one optimization item, comparing it to the
// baseline. Usage:  node report.js <item-dir> [baseline-dir]
//
// Charts are CSS bars -- no external libraries, no network fetches (the
// artifact CSP blocks both). Grouped bars keep a 2px surface gap between marks.

const fs = require('fs');
const path = require('path');

const itemDir = process.argv[2];
if (!itemDir) { console.error('usage: report.js <item-dir> [baseline-dir]'); process.exit(1); }
const baseDir = process.argv[3] || path.join(path.dirname(itemDir), 'item-00-baseline');

const M = JSON.parse(fs.readFileSync(path.join(itemDir, 'metrics.json'), 'utf8'));

// The two instruments produce different row keys (open-loop `rates` vs
// closed-loop `stages`). Normalize to one shape so the renderer is agnostic.
function normalize(m) {
  if (!m) return m;
  if (Array.isArray(m.stages)) {
    m._rows = m.stages.map((s) => ({ ...s, x: s.workers, xlabel: `W=${s.workers}`,
      xsub: `${s.achieved_tps} tps` }));
    m._xname = 'workers (closed-loop)';
  } else if (Array.isArray(m.rates)) {
    m._rows = m.rates.map((r) => ({ ...r, x: r.target_rate, xlabel: `${r.target_rate}/s`,
      xsub: r.actual_rate != null ? `act ${r.actual_rate}` : '' }));
    m._xname = 'arrival rate (open-loop)';
  } else { m._rows = []; m._xname = ''; }
  return m;
}
normalize(M);
let B = null;
try {
  if (path.resolve(baseDir) !== path.resolve(itemDir)) {
    B = normalize(JSON.parse(fs.readFileSync(path.join(baseDir, 'metrics.json'), 'utf8')));
  }
} catch { /* no baseline yet */ }

const readme = (() => {
  try { return fs.readFileSync(path.join(itemDir, 'README.md'), 'utf8'); } catch { return ''; }
})();
const config = (() => {
  try { return fs.readFileSync(path.join(itemDir, 'evidence', 'config.txt'), 'utf8'); } catch { return ''; }
})();

const esc = (s) => String(s == null ? '' : s)
  .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const n = (v, suffix = '') => (v == null ? '—' : `${v}${suffix}`);

// Pull the change/why lines out of the README for the summary block.
function readmeSection(name) {
  const re = new RegExp(`\\*\\*${name}:?\\*\\*\\s*([^\\n]*(?:\\n(?!\\*\\*|#)[^\\n]*)*)`, 'i');
  const m = readme.match(re);
  return m ? m[1].trim().replace(/\n+/g, ' ') : '';
}

const GATE_RT = M.gates?.roundtrip_p95_ms_max ?? 200;
const GATE_C = M.gates?.completion_pct_min ?? 99.9;

const baseStage = (x) => B?._rows?.find((s) => s.x === x) || null;

// ---- delta helpers ---------------------------------------------------------
function delta(cur, base, betterIsLower) {
  if (cur == null || base == null) return null;
  if (base === 0 && cur === 0) return { pct: 0, better: null };
  const better = betterIsLower ? cur < base : cur > base;
  let pct;
  if (base === 0) pct = null;
  else pct = ((cur - base) / base) * 100;
  return { pct, better, abs: cur - base };
}
function deltaChip(d, betterIsLower, unit = '%') {
  if (!d) return '<span class="chip c-mut">no baseline</span>';
  if (d.pct == null) return `<span class="chip ${d.better ? 'c-good' : 'c-crit'}">${d.better ? '▲' : '▼'} new</span>`;
  const cls = d.better ? 'c-good' : (Math.abs(d.pct) < 2 ? 'c-mut' : 'c-crit');
  const arrow = d.better ? (betterIsLower ? '▼' : '▲') : (betterIsLower ? '▲' : '▼');
  const sign = d.pct > 0 ? '+' : '';
  return `<span class="chip ${cls}">${arrow} ${sign}${d.pct.toFixed(0)}${unit}</span>`;
}

// ---- grouped bar chart -----------------------------------------------------
function groupedBars(rows, maxVal, fmt, colorFor) {
  const scale = (v) => (maxVal > 0 ? Math.max((v / maxVal) * 100, 0.6) : 0);
  return `<div class="bars">${rows.map((r) => `
    <div class="grow">
      <span class="lbl">${r.w}<br>${r.tps}</span>
      <div class="pair">
        ${r.base == null ? '' : `
        <div class="track"><div class="fill f-base" style="width:${scale(r.base)}%">
          <span class="val">${fmt(r.base)}</span></div></div>`}
        <div class="track"><div class="fill ${colorFor(r.cur)}" style="width:${scale(r.cur)}%">
          <span class="val">${fmt(r.cur)}</span></div></div>
      </div>
    </div>`).join('')}</div>`;
}

const rtRows = M._rows.map((s) => {
  const b = baseStage(s.x);
  return { w: s.xlabel, tps: s.xsub, cur: s.roundtrip_ms.p95, base: b ? b.roundtrip_ms.p95 : null };
});
const cmpRows = M._rows.map((s) => {
  const b = baseStage(s.x);
  return { w: s.xlabel, tps: s.xsub, cur: s.completion_pct ?? 0, base: b ? (b.completion_pct ?? 0) : null };
});

const rtMax = Math.max(GATE_RT, ...rtRows.flatMap((r) => [r.cur || 0, r.base || 0])) * 1.05;

const hQ = delta(M.headline.qualified_tps, B?.headline.qualified_tps, false);
const hL = delta(M.headline.lossless_tps, B?.headline.lossless_tps, false);
const hC = delta(M.headline.overall_completion_pct, B?.headline.overall_completion_pct, false);
const tmc = Object.values(M.too_many_clients_errors || {}).reduce((a, b) => a + b, 0);
const tmcBase = B ? Object.values(B.too_many_clients_errors || {}).reduce((a, b) => a + b, 0) : null;


// ---- change & impact -------------------------------------------------------
const matched = M._rows
  .map((r) => ({ r, b: baseStage(r.x) }))
  .filter((x) => x.b && x.r.roundtrip_ms.p95 != null && x.b.roundtrip_ms.p95 != null);
function pctChange(cur, base) {
  if (base == null || cur == null || base === 0) return null;
  return ((cur - base) / base) * 100;
}
const impactRows = matched.map(({ r, b }) => {
  const d = pctChange(r.roundtrip_ms.p95, b.roundtrip_ms.p95);
  return { label: r.xlabel, before: b.roundtrip_ms.p95, after: r.roundtrip_ms.p95, delta: d,
           tbefore: b.stage_ms.typology_p95, tafter: r.stage_ms.typology_p95 };
});
const impactSection = `
  <section>
    <div class="eyebrow">Change &amp; impact</div>
    <h2>What we changed, and what it bought</h2>
    <div class="two">
      <div class="panel">
        <div class="panel-head"><span class="panel-title">What we changed</span></div>
        <p class="body">${esc(readmeSection('Change applied')) || '<em>see README</em>'}</p>
        ${readmeSection('Why') ? `<p class="body" style="margin-top:.75rem;color:var(--muted)">
          <strong style="color:var(--ink-2)">Why:</strong> ${esc(readmeSection('Why')).slice(0, 400)}</p>` : ''}
      </div>
      <div class="panel">
        <div class="panel-head"><span class="panel-title">Headline impact</span></div>
        <div class="impact">
          <div><span class="il">Qualified rate</span>
            <span class="iv">${B ? `${B.headline.qualified_tps} → <strong>${M.headline.qualified_tps}</strong>` : M.headline.qualified_tps} <span class="iu">txn/s</span></span>
            ${deltaChip(hQ, false)}</div>
          <div><span class="il">Lossless rate</span>
            <span class="iv">${B ? `${B.headline.lossless_tps} → <strong>${M.headline.lossless_tps}</strong>` : M.headline.lossless_tps} <span class="iu">txn/s</span></span>
            ${deltaChip(hL, false)}</div>
          <div><span class="il">Completion</span>
            <span class="iv">${B ? `${B.headline.overall_completion_pct}% → <strong>${M.headline.overall_completion_pct}%</strong>` : `${M.headline.overall_completion_pct}%`}</span>
            ${deltaChip(hC, false)}</div>
        </div>
      </div>
    </div>
    ${impactRows.length ? `<div class="scroll"><table>
      <caption>Per-transaction round-trip p95 at each arrival rate measured in both runs — the
      like-for-like comparison. Typology p95 is shown alongside because it is where this
      pipeline queues.</caption>
      <thead><tr><th>Rate</th><th>Round trip p95 before</th><th>after</th><th>Change</th>
        <th>Typology p95 before</th><th>after</th></tr></thead>
      <tbody>${impactRows.map((i) => `<tr>
        <td class="n">${esc(i.label)}</td>
        <td class="n">${i.before} ms</td>
        <td class="n"><strong>${i.after} ms</strong></td>
        <td>${i.delta == null ? '—' : `<span class="chip ${i.delta < -2 ? 'c-good' : (i.delta > 2 ? 'c-crit' : 'c-mut')}">${i.delta > 0 ? '+' : ''}${i.delta.toFixed(0)}%</span>`}</td>
        <td class="n">${i.tbefore == null ? '—' : i.tbefore + ' ms'}</td>
        <td class="n">${i.tafter == null ? '—' : i.tafter + ' ms'}</td>
      </tr>`).join('')}</tbody></table></div>`
    : '<p class="fine">No baseline rates overlap this run, so no like-for-like table.</p>'}
  </section>
`;

const evidenceFiles = (() => {
  try { return fs.readdirSync(path.join(itemDir, 'evidence')).sort(); } catch { return []; }
})();

const html = `<title>${esc(M.label)} — Tazama optimization evidence</title>
<style>
  :root{color-scheme:light;--bg:#f6f7f9;--surface:#fff;--surface-2:#eef0f4;--ink:#12161c;--ink-2:#3c4552;
    --muted:#5a6474;--border:#dde1e8;--border-2:#c8cfda;--accent:#3355cc;--accent-sf:#eaeefb;
    --good:#0f7a4f;--good-sf:#e6f2ec;--crit:#c42e1c;--crit-sf:#fbeae8;--base-mark:#9aa4b4;
    --sans:-apple-system,BlinkMacSystemFont,"Segoe UI",system-ui,Roboto,sans-serif;
    --mono:ui-monospace,SFMono-Regular,"SF Mono",Menlo,Consolas,"Liberation Mono",monospace}
  @media (prefers-color-scheme:dark){:root:where(:not([data-theme="light"])){color-scheme:dark;
    --bg:#111419;--surface:#171b21;--surface-2:#1e242c;--ink:#e7ebf1;--ink-2:#b6bfcc;--muted:#8b94a3;
    --border:#262c35;--border-2:#354050;--accent:#5c82e0;--accent-sf:#1a2338;--good:#2e9468;
    --good-sf:#14261e;--crit:#de5a49;--crit-sf:#2c1a18;--base-mark:#5c6675}}
  :root[data-theme="dark"]{color-scheme:dark;--bg:#111419;--surface:#171b21;--surface-2:#1e242c;
    --ink:#e7ebf1;--ink-2:#b6bfcc;--muted:#8b94a3;--border:#262c35;--border-2:#354050;--accent:#5c82e0;
    --accent-sf:#1a2338;--good:#2e9468;--good-sf:#14261e;--crit:#de5a49;--crit-sf:#2c1a18;--base-mark:#5c6675}
  *{box-sizing:border-box}
  body{margin:0;background:var(--bg);color:var(--ink);font-family:var(--sans);font-size:16px;
    line-height:1.65;-webkit-font-smoothing:antialiased}
  .wrap{max-width:58rem;margin:0 auto;padding:0 1.5rem 5rem}
  .col{max-width:40rem}
  h1,h2,h3{text-wrap:balance;line-height:1.15;margin:0;letter-spacing:-0.021em}
  h1{font-size:clamp(1.75rem,4vw,2.5rem);font-weight:700}
  h2{font-size:1.5rem;font-weight:650}
  h3{font-size:1rem;font-weight:650}
  p{margin:0}
  code{font-family:var(--mono);font-size:.875em;background:var(--surface-2);color:var(--ink-2);
    padding:.1em .36em;border-radius:3px}
  .mono,.num{font-family:var(--mono);font-variant-numeric:tabular-nums}
  .eyebrow{font-family:var(--mono);font-size:.6875rem;letter-spacing:.13em;text-transform:uppercase;color:var(--muted)}
  .lede{font-size:1.0625rem;color:var(--ink-2)}
  .fine{font-size:.875rem;color:var(--muted);line-height:1.6}
  header{padding:3.5rem 0 2rem;display:flex;flex-direction:column;gap:1rem}
  section{padding-top:3rem;display:flex;flex-direction:column;gap:1.125rem}
  hr{border:0;border-top:1px solid var(--border);margin:0}
  .kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(12rem,1fr));gap:1px;
    background:var(--border);border:1px solid var(--border);border-radius:8px;overflow:hidden}
  .kpis>div{background:var(--surface);padding:1.125rem 1.25rem;display:flex;flex-direction:column;gap:.35rem}
  .kpis .k{font-family:var(--mono);font-size:.6875rem;letter-spacing:.11em;text-transform:uppercase;color:var(--muted)}
  .kpis .v{font-family:var(--mono);font-variant-numeric:tabular-nums;font-size:1.75rem;font-weight:600;
    line-height:1.05;letter-spacing:-.03em}
  .kpis .r{font-size:.8125rem;color:var(--muted);display:flex;align-items:center;gap:.4rem;flex-wrap:wrap}
  .v-good{color:var(--good)}.v-crit{color:var(--crit)}.v-acc{color:var(--accent)}
  .panel{background:var(--surface);border:1px solid var(--border);border-radius:8px;padding:1.5rem}
  .panel-head{display:flex;flex-direction:column;gap:.3rem;margin-bottom:1.125rem}
  .panel-title{font-size:.9375rem;font-weight:650}
  .charts{display:grid;grid-template-columns:1fr 1fr;gap:1rem}
  @media (max-width:46rem){.charts{grid-template-columns:1fr}}
  .bars{display:flex;flex-direction:column;gap:.875rem}
  .grow{display:grid;grid-template-columns:5.5rem 1fr;gap:.75rem;align-items:center}
  .grow .lbl{font-family:var(--mono);font-size:.6875rem;color:var(--muted);text-align:right;
    line-height:1.3;font-variant-numeric:tabular-nums}
  .pair{display:flex;flex-direction:column;gap:2px}
  .track{position:relative;height:1.125rem;background:var(--surface-2);border-radius:3px}
  .fill{height:100%;border-radius:3px 4px 4px 3px;min-width:2px;display:flex;align-items:center;
    justify-content:flex-end;padding-right:.4rem}
  .fill .val{font-family:var(--mono);font-size:.6875rem;font-weight:600;font-variant-numeric:tabular-nums;color:#fff}
  .f-base{background:var(--base-mark)}
  .f-good{background:var(--good)}
  .f-crit{background:var(--crit)}
  .f-acc{background:var(--accent)}
  .legend{display:flex;gap:1rem;margin-top:1rem;flex-wrap:wrap;
    font-family:var(--mono);font-size:.6875rem;color:var(--muted)}
  .legend span{display:flex;align-items:center;gap:.4rem}
  .sw{width:.75rem;height:.75rem;border-radius:2px;flex:none}
  .scroll{overflow-x:auto;border:1px solid var(--border);border-radius:8px;background:var(--surface)}
  table{border-collapse:collapse;width:100%;font-size:.875rem}
  th,td{text-align:left;padding:.55rem .8rem;border-bottom:1px solid var(--border);white-space:nowrap}
  thead th{font-family:var(--mono);font-size:.6875rem;font-weight:500;letter-spacing:.08em;
    text-transform:uppercase;color:var(--muted);background:var(--surface-2)}
  tbody tr:last-child td{border-bottom:0}
  td.n{font-family:var(--mono);font-variant-numeric:tabular-nums}
  tbody tr:hover td{background:var(--surface-2)}
  caption{caption-side:bottom;padding:.7rem .8rem;font-size:.8125rem;color:var(--muted);text-align:left}
  .chip{display:inline-flex;align-items:center;gap:.3rem;font-family:var(--mono);font-size:.6875rem;
    font-weight:600;padding:.12rem .4rem;border-radius:3px;border:1px solid transparent;white-space:nowrap}
  .c-good{color:var(--good);background:var(--good-sf);border-color:var(--good)}
  .c-crit{color:var(--crit);background:var(--crit-sf);border-color:var(--crit)}
  .c-acc{color:var(--accent);background:var(--accent-sf);border-color:var(--accent)}
  .c-mut{color:var(--muted);background:var(--surface-2);border-color:var(--border-2)}
  pre{margin:0;overflow-x:auto;background:var(--surface-2);color:var(--ink-2);border:1px solid var(--border);
    border-radius:6px;padding:1rem;font-family:var(--mono);font-size:.8125rem;line-height:1.55}
  ul.plain{margin:0;padding-left:1.1rem;display:flex;flex-direction:column;gap:.4rem}
  .verdict{border:1px solid var(--border);border-left:3px solid var(--accent);background:var(--surface);
    border-radius:0 8px 8px 0;padding:1.125rem 1.25rem;display:flex;flex-direction:column;gap:.5rem}
  .verdict.win{border-left-color:var(--good)}
  .verdict.fail{border-left-color:var(--crit)}
  .verdict .t{font-family:var(--mono);font-size:.6875rem;letter-spacing:.11em;text-transform:uppercase;color:var(--muted)}
  .defn{border:1px solid var(--border);border-left:3px solid var(--accent);background:var(--surface);
    border-radius:0 8px 8px 0;padding:.875rem 1.125rem;display:flex;flex-direction:column;gap:.35rem}
  .defn .t{font-family:var(--mono);font-size:.6875rem;letter-spacing:.11em;text-transform:uppercase;color:var(--muted)}
  .defn p{font-size:.875rem;line-height:1.6;color:var(--ink-2)}
  .two{display:grid;grid-template-columns:1fr 1fr;gap:1rem}
  @media (max-width:46rem){.two{grid-template-columns:1fr}}
  .body{font-size:.9375rem;line-height:1.6;color:var(--ink-2)}
  .impact{display:flex;flex-direction:column;gap:.875rem}
  .impact>div{display:grid;grid-template-columns:1fr auto;gap:.5rem .75rem;align-items:baseline;
    padding-bottom:.75rem;border-bottom:1px solid var(--border)}
  .impact>div:last-child{border-bottom:0;padding-bottom:0}
  .impact .il{font-family:var(--mono);font-size:.6875rem;letter-spacing:.09em;text-transform:uppercase;
    color:var(--muted);grid-column:1/-1}
  .impact .iv{font-family:var(--mono);font-variant-numeric:tabular-nums;font-size:1.125rem;color:var(--ink)}
  .impact .iv strong{color:var(--good)}
  .impact .iu{font-size:.75rem;color:var(--muted)}
  @media (prefers-reduced-motion:reduce){*{transition:none!important}}
  :focus-visible{outline:2px solid var(--accent);outline-offset:2px}
</style>
<div class="wrap">
  <header>
    <div class="eyebrow">${esc(M.item)} &nbsp;·&nbsp; ${esc(M.mode || 'closed-loop ramp')}</div>
    <h1>${esc(M.label)}</h1>
    ${readmeSection('Change applied') ? `<p class="lede col">${esc(readmeSection('Change applied'))}</p>` : ''}
    <div class="defn col">
      <span class="t">Round trip = one transaction's latency</span>
      <p>For each individual transaction, the gap between <strong>TMS</strong> and
      <strong>TADProc</strong>: <code>evaluation.written_at − pacs002.ingest_at</code> for that
      one <code>MsgId</code>. Percentiles below are taken across individual transactions —
      never averaged over a window. Both timestamps come from the same PostgreSQL clock, so
      the figure carries no host clock skew.</p>
    </div>
  </header>

  <div class="kpis">
    <div>
      <span class="k">Qualified rate</span>
      <span class="v ${M.headline.qualified_tps > 0 ? 'v-good' : 'v-crit'}">${n(M.headline.qualified_tps)}</span>
      <span class="r">completion ≥${GATE_C}% &amp; RT p95 &lt;${GATE_RT}ms ${deltaChip(hQ, false)}</span>
    </div>
    <div>
      <span class="k">Lossless rate</span>
      <span class="v v-acc">${n(M.headline.lossless_tps)}</span>
      <span class="r">completion ≥${GATE_C}%, any latency ${deltaChip(hL, false)}</span>
    </div>
    <div>
      <span class="k">Overall completion</span>
      <span class="v ${(M.headline.overall_completion_pct || 0) >= 99.9 ? 'v-good' : 'v-crit'}">${n(M.headline.overall_completion_pct, '%')}</span>
      <span class="r">${M.headline.total_evaluated}/${M.headline.total_submitted} evaluated ${deltaChip(hC, false)}</span>
    </div>
    <div>
      <span class="k">“too many clients”</span>
      <span class="v ${tmc === 0 ? 'v-good' : 'v-crit'}">${tmc}</span>
      <span class="r">${tmcBase == null ? 'no baseline' : `baseline ${tmcBase}`}</span>
    </div>
  </div>

  ${impactSection}

  <section>
    <div class="eyebrow">Evidence</div>
    <h2>Round trip and completion, versus baseline</h2>
    <div class="charts">
      <div class="panel">
        <div class="panel-head">
          <span class="panel-title">Round-trip p95 (ms) — lower is better</span>
          <span class="fine">TMS persisted pacs.002 → TADProc persisted verdict. Gate: ${GATE_RT}ms.</span>
        </div>
        ${groupedBars(rtRows, rtMax, (v) => (v == null ? 'no data' : `${v}`),
                      (v) => (v != null && v < GATE_RT ? 'f-good' : 'f-crit'))}
        <div class="legend">
          ${B ? '<span><i class="sw" style="background:var(--base-mark)"></i>baseline</span>' : ''}
          <span><i class="sw" style="background:var(--good)"></i>meets ${GATE_RT}ms gate</span>
          <span><i class="sw" style="background:var(--crit)"></i>misses gate</span>
        </div>
      </div>
      <div class="panel">
        <div class="panel-head">
          <span class="panel-title">Completion ratio (%) — higher is better</span>
          <span class="fine">Evaluations ÷ submitted. Gate: ${GATE_C}%.</span>
        </div>
        ${groupedBars(cmpRows, 100, (v) => `${v}%`,
                      (v) => (v >= GATE_C ? 'f-good' : 'f-crit'))}
        <div class="legend">
          ${B ? '<span><i class="sw" style="background:var(--base-mark)"></i>baseline</span>' : ''}
          <span><i class="sw" style="background:var(--good)"></i>lossless</span>
          <span><i class="sw" style="background:var(--crit)"></i>losing transactions</span>
        </div>
      </div>
    </div>

    <div class="scroll">
      <table>
        <caption>
          Full per-stage results. Ingest p95 is the synchronous HTTP response;
          round trip is the real end-to-end. Where they disagree, trust round trip and completion.
          ${M.pacs002_rows_before ? `Run started with ${M.pacs002_rows_before} pacs.002 rows of history.` : ''}
        </caption>
        <thead><tr>
          <th>Rate</th><th>Actual</th><th>Sub</th><th>Eval</th><th>Completion</th>
          <th>RT p50</th><th>RT p95</th><th>RT p99</th><th>RT max</th>
          <th>Ingest p95</th><th>Typology p95</th><th>non-200</th>
        </tr></thead>
        <tbody>
        ${M._rows.map((s) => {
          const ok = (s.completion_pct ?? 0) >= GATE_C;
          return `<tr>
            <td class="n">${s.xlabel}</td>
            <td class="n">${esc(s.xsub)}</td>
            <td class="n">${s.submitted}</td>
            <td class="n">${s.evaluated}</td>
            <td><span class="chip ${ok ? 'c-good' : 'c-crit'}">${ok ? '✓' : '✕'} ${n(s.completion_pct, '%')}</span></td>
            <td class="n">${n(s.roundtrip_ms.p50)}</td>
            <td class="n"><strong>${n(s.roundtrip_ms.p95)}</strong></td>
            <td class="n">${n(s.roundtrip_ms.p99)}</td>
            <td class="n">${n(s.roundtrip_ms.max)}</td>
            <td class="n">${n(s.ingest_p95_ms)}</td>
            <td class="n">${n(s.stage_ms.typology_p95)}</td>
            <td class="n">${s.http_non200}</td>
          </tr>`;
        }).join('')}
        </tbody>
      </table>
    </div>
  </section>

  <section>
    <div class="eyebrow">Diagnosis</div>
    <h2>Internal stage breakdown at each rate</h2>
    <div class="scroll">
      <table>
        <caption>
          From Tazama's own nanosecond <code>prcgTm</code> stamps. Values above 4 294.967 ms are
          truncated by a proto <code>uint32</code> wrap and are lower bounds.
          Valkey keys leaked this run: <strong>${M.valkey_leaked_keys}</strong>
          (each leaked key = one transaction whose fan-in completed but never produced a verdict).
        </caption>
        <thead><tr><th>Rate</th><th>Data prep p95</th><th>Event Director p95</th>
          <th>Typology p50</th><th>Typology p95</th><th>TADProc p95</th></tr></thead>
        <tbody>
        ${M._rows.map((s) => `<tr>
          <td class="n">${s.xlabel}</td>
          <td class="n">${n(s.stage_ms.dataprep_p95)}</td>
          <td class="n">${n(s.stage_ms.eventdirector_p95)}</td>
          <td class="n">${n(s.stage_ms.typology_p50)}</td>
          <td class="n">${n(s.stage_ms.typology_p95)}</td>
          <td class="n">${n(s.stage_ms.tadp_p95)}</td>
        </tr>`).join('')}
        </tbody>
      </table>
    </div>
    ${tmc > 0 ? `<div class="verdict fail">
      <span class="t">Connection exhaustion still present</span>
      <p><code>sorry, too many clients already</code> appeared <strong>${tmc}</strong> times during this run:
      ${esc(JSON.stringify(M.too_many_clients_errors))}. Transactions are being lost after their
      full rule CPU was already spent.</p>
    </div>` : `<div class="verdict win">
      <span class="t">No connection exhaustion</span>
      <p>Zero <code>too many clients</code> errors during this run.</p>
    </div>`}
  </section>

  ${config ? `<section>
    <div class="eyebrow">Reproducibility</div>
    <h2>Configuration under test</h2>
    <pre>${esc(config.trim())}</pre>
  </section>` : ''}

  <section>
    <div class="eyebrow">Artifacts</div>
    <h2>Raw evidence</h2>
    <div class="col"><p class="fine">Everything needed to re-derive these numbers is in
    <code>${esc(M.item)}/evidence/</code>.</p></div>
    <div class="scroll"><table>
      <thead><tr><th>File</th><th>Contents</th></tr></thead>
      <tbody>${evidenceFiles.map((f) => {
        const d = {
          'stages.json': 'Newman per-stage achieved TPS and ingest percentiles',
          'ingest_at.csv': 'msgId → when TMS persisted the pacs.002 (Postgres clock)',
          'written_at.csv': 'msgId → when TADProc persisted the verdict, plus prcgTm stages',
          'all_msgids.txt': 'every msgId submitted in this run',
          'config.txt': 'the configuration this run measured',
          'state.txt': 'Valkey key delta and starting row counts',
          'errors.txt': '"too many clients" counts per singleton service',
        }[f] || (f.startsWith('msgids_W') ? 'exact msgId manifest for that stage' : '');
        return `<tr><td class="n">${esc(f)}</td><td>${esc(d)}</td></tr>`;
      }).join('')}</tbody>
    </table></div>
  </section>
</div>
`;

fs.writeFileSync(path.join(itemDir, 'report.html'), html);
console.log(`report -> ${path.join(itemDir, 'report.html')}`);
console.log(`  qualified_tps=${M.headline.qualified_tps} lossless_tps=${M.headline.lossless_tps} ` +
            `completion=${M.headline.overall_completion_pct}% too_many_clients=${tmc}`);
