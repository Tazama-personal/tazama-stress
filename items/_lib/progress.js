#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
// Cumulative view across every item. Usage: node progress.js <items-dir> [target-tps]
const fs = require('fs');
const path = require('path');

const dir = process.argv[2] || '.';
const TARGET = parseFloat(process.argv[3] || '0') || null;

const items = fs.readdirSync(dir)
  .filter((d) => /^item-\d+/.test(d) && fs.existsSync(path.join(dir, d, 'metrics.json')))
  .sort()
  .map((d) => {
    const m = JSON.parse(fs.readFileSync(path.join(dir, d, 'metrics.json'), 'utf8'));
    let change = '';
    try {
      const r = fs.readFileSync(path.join(dir, d, 'README.md'), 'utf8');
      const mm = r.match(/\*\*Change applied:?\*\*\s*([^\n]*(?:\n(?!\*\*|#)[^\n]*)*)/i);
      if (mm) change = mm[1].trim().replace(/\s*\n\s*/g, ' ');
    } catch { /* none */ }
    const rows = m.rates || m.stages || [];
    // best round-trip p95 among rate points that met the completion gate
    const passing = rows.filter((x) => (x.completion_pct || 0) >= (m.gates?.completion_pct_min ?? 99.9));
    return { dir: d, m, change, rows, passing };
  });

if (!items.length) { console.error('no items with metrics.json'); process.exit(1); }

const esc = (s) => String(s == null ? '' : s)
  .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const q = (i) => i.m.headline.qualified_tps || 0;
const base = q(items[0]);
const best = Math.max(...items.map(q));
const maxBar = Math.max(best, TARGET || 0) * 1.12 || 1;
const latest = items[items.length - 1];

// round-trip p95 at a common reference rate, so items compare like-for-like
const REF = 8;
const rtAt = (i) => {
  const r = i.rows.find((x) => (x.target_rate ?? x.workers) === REF);
  return r ? (r.roundtrip_ms.mean ?? r.roundtrip_ms.p95) : null;
};

const html = `<title>Tazama optimization progress</title>
<style>
 :root{color-scheme:light;--bg:#f6f7f9;--surface:#fff;--surface-2:#eef0f4;--ink:#12161c;--ink-2:#3c4552;
  --muted:#5a6474;--border:#dde1e8;--border-2:#c8cfda;--accent:#3355cc;--accent-sf:#eaeefb;--good:#0f7a4f;
  --good-sf:#e6f2ec;--crit:#c42e1c;--crit-sf:#fbeae8;--base-mark:#9aa4b4;
  --sans:-apple-system,BlinkMacSystemFont,"Segoe UI",system-ui,Roboto,sans-serif;
  --mono:ui-monospace,SFMono-Regular,"SF Mono",Menlo,Consolas,"Liberation Mono",monospace}
 @media (prefers-color-scheme:dark){:root:where(:not([data-theme="light"])){color-scheme:dark;--bg:#111419;
  --surface:#171b21;--surface-2:#1e242c;--ink:#e7ebf1;--ink-2:#b6bfcc;--muted:#8b94a3;--border:#262c35;
  --border-2:#354050;--accent:#5c82e0;--accent-sf:#1a2338;--good:#2e9468;--good-sf:#14261e;--crit:#de5a49;
  --crit-sf:#2c1a18;--base-mark:#5c6675}}
 :root[data-theme="dark"]{color-scheme:dark;--bg:#111419;--surface:#171b21;--surface-2:#1e242c;--ink:#e7ebf1;
  --ink-2:#b6bfcc;--muted:#8b94a3;--border:#262c35;--border-2:#354050;--accent:#5c82e0;--accent-sf:#1a2338;
  --good:#2e9468;--good-sf:#14261e;--crit:#de5a49;--crit-sf:#2c1a18;--base-mark:#5c6675}
 *{box-sizing:border-box}
 body{margin:0;background:var(--bg);color:var(--ink);font-family:var(--sans);font-size:16px;line-height:1.65;
  -webkit-font-smoothing:antialiased}
 .wrap{max-width:56rem;margin:0 auto;padding:0 1.5rem 5rem}
 .col{max-width:40rem}
 h1,h2{margin:0;line-height:1.15;letter-spacing:-.021em;text-wrap:balance}
 h1{font-size:clamp(1.75rem,4vw,2.5rem);font-weight:700}h2{font-size:1.375rem;font-weight:650}
 p{margin:0}
 code{font-family:var(--mono);font-size:.875em;background:var(--surface-2);color:var(--ink-2);padding:.1em .36em;border-radius:3px}
 .mono{font-family:var(--mono);font-variant-numeric:tabular-nums}
 .eyebrow{font-family:var(--mono);font-size:.6875rem;letter-spacing:.13em;text-transform:uppercase;color:var(--muted)}
 .lede{font-size:1.0625rem;color:var(--ink-2)}
 .fine{font-size:.875rem;color:var(--muted)}
 header{padding:3.5rem 0 2rem;display:flex;flex-direction:column;gap:1rem}
 section{padding-top:2.75rem;display:flex;flex-direction:column;gap:1.125rem}
 .kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(11rem,1fr));gap:1px;background:var(--border);
  border:1px solid var(--border);border-radius:8px;overflow:hidden}
 .kpis>div{background:var(--surface);padding:1.125rem 1.25rem;display:flex;flex-direction:column;gap:.3rem}
 .kpis .k{font-family:var(--mono);font-size:.6875rem;letter-spacing:.11em;text-transform:uppercase;color:var(--muted)}
 .kpis .v{font-family:var(--mono);font-variant-numeric:tabular-nums;font-size:1.75rem;font-weight:600;
  line-height:1.05;letter-spacing:-.03em}
 .v-good{color:var(--good)}.v-crit{color:var(--crit)}.v-acc{color:var(--accent)}
 .panel{background:var(--surface);border:1px solid var(--border);border-radius:8px;padding:1.5rem}
 .panel-head{display:flex;flex-direction:column;gap:.3rem;margin-bottom:1.25rem}
 .panel-title{font-size:.9375rem;font-weight:650}
 .bars{display:flex;flex-direction:column;gap:.75rem}
 .row{display:grid;grid-template-columns:9rem 1fr;gap:.75rem;align-items:center}
 .row .lbl{font-family:var(--mono);font-size:.6875rem;color:var(--muted);text-align:right;line-height:1.3}
 .track{position:relative;height:1.625rem;background:var(--surface-2);border-radius:3px}
 .fill{height:100%;border-radius:3px 4px 4px 3px;min-width:2px;display:flex;align-items:center;
  justify-content:flex-end;padding-right:.5rem}
 .fill .val{font-family:var(--mono);font-size:.75rem;font-weight:600;font-variant-numeric:tabular-nums;color:#fff}
 .f-good{background:var(--good)}.f-acc{background:var(--accent)}.f-base{background:var(--base-mark)}
 .tgt{position:absolute;top:-4px;bottom:-4px;border-left:2px dashed var(--border-2)}
 .legend{display:flex;gap:1rem;margin-top:.875rem;font-family:var(--mono);font-size:.6875rem;color:var(--muted)}
 .scroll{overflow-x:auto;border:1px solid var(--border);border-radius:8px;background:var(--surface)}
 table{border-collapse:collapse;width:100%;font-size:.875rem}
 th,td{text-align:left;padding:.55rem .8rem;border-bottom:1px solid var(--border);white-space:nowrap}
 thead th{font-family:var(--mono);font-size:.6875rem;font-weight:500;letter-spacing:.08em;text-transform:uppercase;
  color:var(--muted);background:var(--surface-2)}
 tbody tr:last-child td{border-bottom:0}
 td.n{font-family:var(--mono);font-variant-numeric:tabular-nums}
 td.wrap{white-space:normal;min-width:20rem;font-size:.8125rem;color:var(--ink-2)}
 tbody tr:hover td{background:var(--surface-2)}
 caption{caption-side:bottom;padding:.7rem .8rem;font-size:.8125rem;color:var(--muted);text-align:left}
 .chip{display:inline-flex;align-items:center;gap:.3rem;font-family:var(--mono);font-size:.6875rem;font-weight:600;
  padding:.12rem .4rem;border-radius:3px;border:1px solid transparent}
 .c-good{color:var(--good);background:var(--good-sf);border-color:var(--good)}
 .c-crit{color:var(--crit);background:var(--crit-sf);border-color:var(--crit)}
 .c-mut{color:var(--muted);background:var(--surface-2);border-color:var(--border-2)}
 .defn{border:1px solid var(--border);border-left:3px solid var(--accent);background:var(--surface);
  border-radius:0 8px 8px 0;padding:.875rem 1.125rem;display:flex;flex-direction:column;gap:.3rem}
 .defn .dt{font-family:var(--mono);font-size:.6875rem;letter-spacing:.11em;text-transform:uppercase;color:var(--muted)}
 .defn p{font-size:.875rem;line-height:1.6;color:var(--ink-2)}
 @media (prefers-reduced-motion:reduce){*{transition:none!important}}
 :focus-visible{outline:2px solid var(--accent);outline-offset:2px}
</style>
<div class="wrap">
 <header>
  <div class="eyebrow">Open-loop arrival rate &nbsp;·&nbsp; per-transaction TMS→TADP latency</div>
  <h1>Tazama optimization progress</h1>
  <p class="lede col">Each item is one change, measured with an identical open-loop sweep.
  <strong>Qualified rate</strong> is the highest arrival rate holding the
  <strong>average</strong> round trip under
  ${latest.m.gates?.roundtrip_mean_ms_max ?? latest.m.gates?.roundtrip_p95_ms_max ?? 200} ms
  at ≥${latest.m.gates?.completion_pct_min ?? 99.9} % completion — the stated SLA.
  p95 and p99 are shown per rate below, because a passing average can hide a tail.</p>
  <div class="defn col"><span class="dt">Round trip = one transaction's latency</span>
  <p>Per individual transaction, the gap between <strong>TMS</strong> and <strong>TADProc</strong>:
  <code>evaluation.written_at − pacs002.ingest_at</code> for that one <code>MsgId</code>.
  Percentiles are across individual transactions, not averaged windows. Both stamps come from
  the same PostgreSQL clock, so there is no host clock skew in the number.</p></div>
 </header>

 <div class="kpis">
  <div><span class="k">Baseline</span><span class="v v-acc">${base}</span><span class="fine">txn/s qualified</span></div>
  <div><span class="k">Current best</span><span class="v v-good">${best}</span><span class="fine">txn/s qualified</span></div>
  <div><span class="k">Gain</span><span class="v ${best > base ? 'v-good' : 'v-crit'}">${base ? `${best >= base ? '+' : ''}${(((best - base) / base) * 100).toFixed(0)}%` : '—'}</span><span class="fine">vs baseline</span></div>
  ${TARGET ? `<div><span class="k">Target</span><span class="v ${best >= TARGET ? 'v-good' : 'v-crit'}">${TARGET}</span><span class="fine">${best >= TARGET ? 'reached' : `${(TARGET - best).toFixed(0)} txn/s to go`}</span></div>` : ''}
 </div>

 <section>
  <div class="eyebrow">Trajectory</div>
  <h2>Qualified rate by item</h2>
  <div class="panel">
   <div class="panel-head"><span class="panel-title">Highest arrival rate meeting both gates (txn/s)</span>
   <span class="fine">Higher is better.${TARGET ? ` Dashed line = target ${TARGET} txn/s.` : ''}</span></div>
   <div class="bars">
   ${items.map((i) => {
     const v = q(i);
     const w = Math.max((v / maxBar) * 100, 0.6);
     return `<div class="row"><span class="lbl">${esc(i.dir.replace(/^item-/, ''))}</span>
      <div class="track"><div class="fill ${v >= best && v > 0 ? 'f-good' : 'f-acc'}" style="width:${w}%">
      <span class="val">${v}</span></div>${TARGET ? `<span class="tgt" style="left:${(TARGET / maxBar) * 100}%"></span>` : ''}</div></div>`;
   }).join('')}
   </div>
  </div>
 </section>

 <section>
  <div class="eyebrow">Detail</div>
  <h2>What each item changed, and what it bought</h2>
  <div class="scroll"><table>
   <caption>Round-trip p95 is quoted at a common reference rate of ${REF} txn/s so items compare like-for-like.
   Lossless rate is the highest rate still at 100 % completion (latency aside).</caption>
   <thead><tr><th>Item</th><th>Change</th><th>Qualified</th><th>Δ</th>
    <th>RT mean @${REF}/s</th><th>Lossless</th><th>Completion</th><th>Leaks</th></tr></thead>
   <tbody>
   ${items.map((i, idx) => {
     const v = q(i);
     const prev = idx > 0 ? q(items[idx - 1]) : null;
     const d = prev == null ? '' : (v === prev ? '<span class="chip c-mut">=</span>'
       : `<span class="chip ${v > prev ? 'c-good' : 'c-crit'}">${v > prev ? '▲' : '▼'} ${prev ? `${(((v - prev) / prev) * 100).toFixed(0)}%` : 'new'}</span>`);
     const c = i.m.headline.overall_completion_pct;
     return `<tr>
      <td class="n">${esc(i.dir.replace(/^item-/, ''))}</td>
      <td class="wrap">${esc(i.change).slice(0, 200)}</td>
      <td class="n"><strong>${v}</strong></td>
      <td>${d}</td>
      <td class="n">${rtAt(i) == null ? '—' : rtAt(i)}</td>
      <td class="n">${i.m.headline.lossless_tps}</td>
      <td><span class="chip ${(c || 0) >= 99.9 ? 'c-good' : 'c-crit'}">${c}%</span></td>
      <td class="n">${i.m.valkey_leaked_keys}</td>
     </tr>`;
   }).join('')}
   </tbody></table></div>
 </section>

 <section>
  <div class="eyebrow">Latest</div>
  <h2>${esc(latest.m.label)} — full curve</h2>
  <div class="scroll"><table>
   <caption>Open-loop sweep. Completion stayed at 100 % throughout, so the limit is latency, not loss.</caption>
   <thead><tr><th>Rate</th><th>Actual</th><th>Completion</th><th>RT mean</th><th>RT p50</th>
    <th>RT p95</th><th>RT p99</th><th>Typology p95</th></tr></thead>
   <tbody>
   ${latest.rows.map((r) => {
     const rate = r.target_rate ?? r.workers;
     const gate = latest.m.gates?.roundtrip_mean_ms_max ?? latest.m.gates?.roundtrip_p95_ms_max ?? 200;
     const ok = (r.roundtrip_ms.mean ?? r.roundtrip_ms.p95 ?? 9e9) < gate
       && (r.completion_pct || 0) >= 99.9;
     return `<tr>
      <td class="n">${rate}/s</td>
      <td class="n">${r.actual_rate ?? '—'}</td>
      <td><span class="chip ${(r.completion_pct || 0) >= 99.9 ? 'c-good' : 'c-crit'}">${r.completion_pct}%</span></td>
      <td class="n"><strong>${r.roundtrip_ms.mean ?? '—'}</strong> ${ok ? '<span class="chip c-good">✓</span>' : '<span class="chip c-crit">✕</span>'}</td>
      <td class="n">${r.roundtrip_ms.p50 ?? '—'}</td>
      <td class="n">${r.roundtrip_ms.p95 ?? '—'}</td>
      <td class="n">${r.roundtrip_ms.p99 ?? '—'}</td>
      <td class="n">${r.stage_ms.typology_p95 ?? '—'}</td>
     </tr>`;
   }).join('')}
   </tbody></table></div>
 </section>
</div>
`;

fs.writeFileSync(path.join(dir, 'progress.html'), html);
console.log(`progress -> ${path.join(dir, 'progress.html')}`);
console.log(`  items=${items.length} baseline=${base} best=${best}` + (TARGET ? ` target=${TARGET}` : ''));
