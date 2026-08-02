#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
//
// Builds a self-contained HTML dashboard for the whole optimisation programme
// plus a per-service deep dive on one iteration.
//
//   node _lib/dashboard.js <items-dir> [focus-item-dir] > dashboard.html
//
// Self-contained by requirement: no CDN, no external fonts, no fetch. Every
// chart is inline SVG built here.
//
// Chart choices, per the form heuristic:
//   * throughput per item        -> horizontal bars (magnitude across a named,
//                                   ordered set; labels are long, so horizontal)
//   * dataset volume per item    -> its own chart, NOT a second y-axis on the
//                                   above. Different measure, different scale.
//   * latency vs arrival rate    -> line (change over an ordered continuum)
//   * CPU per service, per rule  -> horizontal bars, single hue (magnitude of one
//                                   measure across categories, so sequential, not
//                                   categorical)

const fs = require('fs');
const path = require('path');

const itemsDir = process.argv[2] || '.';
const focusArg = process.argv[3] || null;

const readJSON = (p) => { try { return JSON.parse(fs.readFileSync(p, 'utf8')); } catch { return null; } };
const esc = (s) => String(s == null ? '' : s)
  .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

// ── data ───────────────────────────────────────────────────────────────────
function collect() {
  const out = [];
  for (const name of fs.readdirSync(itemsDir).sort()) {
    const dir = path.join(itemsDir, name);
    if (!name.startsWith('item-') || !fs.statSync(dir).isDirectory()) continue;
    const direct = readJSON(path.join(dir, 'metrics.json'));
    if (direct) { out.push({ dir, name, m: direct }); continue; }
    // certification items hold run1/run2/run3; the worst case is the result
    const runs = fs.readdirSync(dir)
      .map((r) => ({ r, m: readJSON(path.join(dir, r, 'metrics.json')) }))
      .filter((x) => x.m);
    if (runs.length) {
      const worst = runs.reduce((a, b) =>
        ((a.m.headline?.qualified_tps ?? 0) <= (b.m.headline?.qualified_tps ?? 0) ? a : b));
      out.push({ dir: path.join(dir, worst.r), name, m: worst.m, runs: runs.length, certified: true });
    }
  }
  return out;
}

const items = collect();
const focus = focusArg
  ? { dir: focusArg, name: path.basename(focusArg), m: readJSON(path.join(focusArg, 'metrics.json')) }
  : items[items.length - 1];

// ── svg helpers ────────────────────────────────────────────────────────────
// Marks are thin, data-ends rounded 4px and anchored to the baseline, grid
// recessive, and every mark carries a <title> so hover works without script.
function hbars(rows, opts = {}) {
  const { width = 720, rowH = 26, gap = 6, unit = '', fmt = (v) => v.toFixed(1), labelW = 150, colorOf, zeroNote } = opts;
  if (!rows.length) return '<p class="empty">no data</p>';
  const max = Math.max(...rows.map((r) => r.value), 0) || 1;
  const plotW = width - labelW - 74;
  const h = rows.length * (rowH + gap) + 26;
  const ticks = [0, 0.25, 0.5, 0.75, 1].map((f) => f * max);
  const parts = [`<svg viewBox="0 0 ${width} ${h}" role="img" class="chart">`];
  // gridlines behind the marks
  for (const t of ticks) {
    const x = labelW + (t / max) * plotW;
    parts.push(`<line x1="${x.toFixed(1)}" y1="0" x2="${x.toFixed(1)}" y2="${h - 22}" class="grid"/>`);
    parts.push(`<text x="${x.toFixed(1)}" y="${h - 8}" class="tick" text-anchor="middle">${fmt(t)}</text>`);
  }
  rows.forEach((r, i) => {
    const y = i * (rowH + gap);
    const w = Math.max((r.value / max) * plotW, r.value > 0 ? 2 : 0);
    const fill = colorOf ? colorOf(r) : 'var(--series-1)';
    parts.push(
      `<text x="${labelW - 10}" y="${y + rowH * 0.72}" class="rowlabel" text-anchor="end">${esc(r.label)}</text>`
      + `<rect x="${labelW}" y="${y}" width="${w.toFixed(1)}" height="${rowH}" rx="4" fill="${fill}" class="mark">`
      + `<title>${esc(r.label)}: ${fmt(r.value)}${unit}${r.note ? ' — ' + esc(r.note) : ''}</title></rect>`
      + (r.value > 0 || !zeroNote
        ? `<text x="${(labelW + w + 8).toFixed(1)}" y="${y + rowH * 0.72}" class="valuelabel">${fmt(r.value)}${unit}</text>`
        : `<text x="${labelW + 4}" y="${y + rowH * 0.72}" class="failmarksvg">${esc(zeroNote)}</text>`),
    );
  });
  parts.push('</svg>');
  return parts.join('');
}

function lineChart(points, opts = {}) {
  const { width = 720, height = 260, xlabel = '', ylabel = '', gate = null, fmt = (v) => v.toFixed(0) } = opts;
  if (points.length < 2) return '<p class="empty">needs at least two rate stages</p>';
  const padL = 62; const padR = 20; const padT = 16; const padB = 40;
  const xs = points.map((p) => p.x);
  const maxY = Math.max(...points.map((p) => p.y), gate || 0) * 1.15;
  const minX = Math.min(...xs); const maxX = Math.max(...xs);
  const X = (v) => padL + ((v - minX) / (maxX - minX || 1)) * (width - padL - padR);
  const Y = (v) => height - padB - (v / maxY) * (height - padT - padB);
  const parts = [`<svg viewBox="0 0 ${width} ${height}" role="img" class="chart">`];
  for (let i = 0; i <= 4; i++) {
    const v = (maxY / 4) * i;
    parts.push(`<line x1="${padL}" y1="${Y(v).toFixed(1)}" x2="${width - padR}" y2="${Y(v).toFixed(1)}" class="grid"/>`
      + `<text x="${padL - 10}" y="${(Y(v) + 4).toFixed(1)}" class="tick" text-anchor="end">${fmt(v)}</text>`);
  }
  if (gate != null && gate < maxY) {
    parts.push(`<line x1="${padL}" y1="${Y(gate).toFixed(1)}" x2="${width - padR}" y2="${Y(gate).toFixed(1)}" class="gate"/>`
      + `<text x="${width - padR}" y="${(Y(gate) - 7).toFixed(1)}" class="gatelabel" text-anchor="end">gate ${gate} ms</text>`);
  }
  const d = points.map((p, i) => `${i ? 'L' : 'M'}${X(p.x).toFixed(1)},${Y(p.y).toFixed(1)}`).join(' ');
  parts.push(`<path d="${d}" fill="none" stroke="var(--series-1)" stroke-width="2" stroke-linejoin="round"/>`);
  for (const p of points) {
    const pass = gate == null || p.y < gate;
    parts.push(`<circle cx="${X(p.x).toFixed(1)}" cy="${Y(p.y).toFixed(1)}" r="5.5" `
      + `fill="${pass ? 'var(--status-good)' : 'var(--status-critical)'}" stroke="var(--surface-1)" stroke-width="2">`
      + `<title>${p.x} txn/s → ${p.y.toFixed(1)} ms (${pass ? 'passes' : 'fails'} the gate)</title></circle>`
      + `<text x="${X(p.x).toFixed(1)}" y="${height - padB + 18}" class="tick" text-anchor="middle">${p.x}</text>`);
  }
  parts.push(`<text x="${width / 2}" y="${height - 4}" class="axistitle" text-anchor="middle">${esc(xlabel)}</text>`);
  parts.push(`<text x="14" y="${height / 2}" class="axistitle" text-anchor="middle" transform="rotate(-90 14 ${height / 2})">${esc(ylabel)}</text>`);
  parts.push('</svg>');
  return parts.join('');
}

function table(headers, rows) {
  return `<details class="tablewrap"><summary>Table view</summary><div class="scroll"><table><thead><tr>`
    + headers.map((h) => `<th>${esc(h)}</th>`).join('')
    + `</tr></thead><tbody>`
    + rows.map((r) => `<tr>${r.map((c) => `<td>${esc(c)}</td>`).join('')}</tr>`).join('')
    + `</tbody></table></div></details>`;
}

// ── sections ───────────────────────────────────────────────────────────────
const H = [];
// The headline figure must come from a CERTIFICATION item -- a multi-run folder
// whose worst case is the result -- never from the best single probe. Probes at
// 90 and 96 txn/s both looked like wins once and then failed certification; the
// repo's standing instruction is not to quote either. Taking a max over all
// items would resurrect exactly those numbers.
const certRuns = items.filter((i) => i.certified);
const best = certRuns.reduce((a, b) =>
  ((a?.m.headline?.qualified_tps ?? 0) >= (b.m.headline?.qualified_tps ?? 0) ? a : b), null);
const bestProbe = items.reduce((a, b) =>
  ((a?.m.headline?.qualified_tps ?? 0) >= (b.m.headline?.qualified_tps ?? 0) ? a : b), null);
const baseline = items.find((i) => i.name.startsWith('item-00'));

H.push(`<header class="hero">
  <p class="eyebrow">Tazama throughput engineering · unchanged hardware</p>
  <div class="herofigs">
    <div class="fig"><span class="figval">${baseline?.m.headline?.qualified_tps ?? '—'}</span><span class="figlab">baseline txn/s</span></div>
    <div class="arrow" aria-hidden="true">→</div>
    <div class="fig"><span class="figval accent">${best?.m.headline?.qualified_tps ?? '—'}</span><span class="figlab">certified txn/s</span></div>
    <div class="fig"><span class="figval">${baseline && best ? (best.m.headline.qualified_tps / baseline.m.headline.qualified_tps).toFixed(1) + '×' : '—'}</span><span class="figlab">improvement</span></div>
  </div>
  <p class="sub">Gate: mean TMS→TADProc round trip under 200 ms with at least 99.9 % completion.
  Both timestamps come from the same PostgreSQL clock, so the figure is immune to host clock skew.</p>
  <p class="sub"><strong>Certified</strong> means three repeat runs with the worst case quoted${best?.runs ? ` (${best.name}, ${best.runs} runs)` : ''}.
  Single probes reached ${bestProbe?.m.headline?.qualified_tps ?? '—'} txn/s, but 90 and 96 each failed certification
  when repeated — near the knee this system is bimodal, and a short sample catches it in the good mode. Those
  numbers are deliberately not the headline.</p>
</header>`);

// programme progression
{
  const rows = items.map((i) => ({
    label: i.name.replace(/^item-/, '').replace(/-/g, ' ').slice(0, 30),
    value: i.m.headline?.qualified_tps ?? 0,
    note: i.m.label,
    pass: (i.m.headline?.qualified_tps ?? 0) > 0,
  }));
  // One measure, one hue. A failed item is a zero-length bar, so it needs no
  // second colour -- it is labelled instead, since a status must never be
  // carried by colour alone.
  const failed = rows.filter((r) => !r.pass).length;
  H.push(`<section><h2>Qualified throughput, every measured item</h2>
  <p class="lede">Each bar is one change, measured on its own. ${failed} of ${rows.length} items have no bar:
  they failed the gate at every rate tried and are marked <span class="failmark">✕ no qualifying rate</span>.
  Those are kept deliberately — a recorded negative result stops the same idea being re-attempted.</p>
  ${hbars(rows, { fmt: (v) => v.toFixed(0), unit: ' txn/s', labelW: 190, rowH: 18, gap: 4,
    zeroNote: '✕ no qualifying rate' })}
  ${table(['item', 'label', 'qualified txn/s', 'lossless txn/s', 'pacs002 rows', 'completion %'],
    items.map((i) => [i.name, i.m.label, i.m.headline?.qualified_tps, i.m.headline?.lossless_tps,
      (i.m.pacs002_rows_before ?? 0).toLocaleString('en-US'), i.m.headline?.overall_completion_pct]))}
  </section>`);
}

// dataset volume — its own chart, because it is a different measure on a
// different scale. Never a second axis on the chart above.
{
  const rows = items.map((i) => ({
    label: i.name.replace(/^item-/, '').replace(/-/g, ' ').slice(0, 30),
    value: i.m.pacs002_rows_before ?? 0,
  }));
  H.push(`<section><h2>Dataset the item was measured on</h2>
  <p class="lede">Rule cost is history-sensitive, so results drift worse over a working session regardless of
  what changed. Two items are only comparable at a similar row count — this chart is what makes that visible.
  It is a separate chart rather than a second axis on the one above, because they share no scale.</p>
  ${hbars(rows, { fmt: (v) => (v >= 1000 ? (v / 1000).toFixed(0) + 'k' : v.toFixed(0)), unit: '', labelW: 190, rowH: 18, gap: 4 })}
  </section>`);
}

// ── what each change actually bought ───────────────────────────────────────
// Parsed from the CHANGELOG scoreboard rather than restated here, so the
// dashboard cannot drift from the record.
{
  const md = (() => { try { return fs.readFileSync(path.join(itemsDir, 'CHANGELOG.md'), 'utf8'); } catch { return ''; } })();
  const rows = [];
  for (const line of md.split('\n')) {
    const m = line.match(/^\|\s*(\d{2})\s*\|(.+?)\|(.+?)\|(.+?)\|(.+?)\|\s*$/);
    if (m) rows.push({ n: m[1], change: m[2].trim(), verdict: m[3].trim(), tps: m[4].trim(), bought: m[5].trim() });
  }
  if (rows.length) {
    // Strip markdown emphasis/code without rendering arbitrary HTML.
    const clean = (s) => esc(s.replace(/\*\*/g, '').replace(/\*/g, '').replace(/`/g, ''));
    const state = (v) => {
      if (/biggest|big/.test(v)) return { cls: 'good', label: 'major win' };
      if (/✅/.test(v)) return { cls: 'good', label: 'win' };
      if (/reverted|artifact/.test(v)) return { cls: 'critical', label: /reverted/.test(v) ? 'reverted' : 'artifact' };
      if (/none|➖/.test(v)) return { cls: 'muted', label: 'no effect' };
      return { cls: 'muted', label: '—' };
    };
    H.push(`<section><h2>What each change bought</h2>
      <p class="lede">One row per change, in the order applied, taken straight from the changelog. The
      throughput column is that item's qualified rate, so a win is visible as the number moving — and the
      reverted and no-effect rows are the ones that stop an idea being tried twice.</p>
      <ol class="timeline">${rows.map((r) => {
        const s = state(r.verdict);
        return `<li><div class="tl-head"><span class="tl-n">${clean(r.n)}</span>
          <span class="tl-change">${clean(r.change)}</span>
          <span class="pill ${s.cls}">${s.label}</span>
          <span class="tl-tps">${clean(r.tps)} txn/s</span></div>
          <p class="tl-bought">${clean(r.bought)}</p></li>`;
      }).join('')}</ol></section>`);
  }
}

// ── focus iteration ────────────────────────────────────────────────────────
if (focus?.m) {
  const m = focus.m;
  const gate = m.gates?.roundtrip_mean_ms_max ?? 200;
  const rates = (m.rates || []).slice().sort((a, b) => a.target_rate - b.target_rate);
  H.push(`<section class="focus"><h2>Iteration detail — ${esc(m.item)}</h2>
    <p class="lede">${esc(m.label)} · measured on ${(m.pacs002_rows_before ?? 0).toLocaleString('en-US')} pacs002 rows</p>`);

  if (rates.length) {
    H.push(`<h3>Latency against arrival rate</h3>
      <p class="lede">The knee, not the average, is what sets the certified number. A rate only counts if the
      mean sits under the gate <em>and</em> completion holds at 99.9 %.</p>
      ${lineChart(rates.filter((r) => r.roundtrip_ms?.mean != null).map((r) => ({ x: r.target_rate, y: r.roundtrip_ms.mean })),
        { gate, xlabel: 'arrival rate (txn/s)', ylabel: 'mean round trip (ms)' })}
      ${table(['rate', 'actual', 'submitted', 'completed', 'completion %', 'mean ms', 'p50', 'p95', 'p99'],
        rates.map((r) => [r.target_rate, r.actual_rate, r.submitted, r.evaluated, r.completion_pct,
          r.roundtrip_ms?.mean, r.roundtrip_ms?.p50, r.roundtrip_ms?.p95, r.roundtrip_ms?.p99]))}`);
  }

  const passing = rates.filter((r) => (r.roundtrip_ms?.mean ?? 9e9) < gate
    && (r.completion_pct ?? 0) >= (m.gates?.completion_pct_min ?? 99.9));
  const f = passing.length ? passing[passing.length - 1] : rates[0];

  if (f?.services?.core) {
    const rows = f.services.core.containers
      .filter((c) => (c.cpu_ms_per_txn ?? 0) > 0.05)
      .slice(0, 16)
      .map((c) => ({ label: c.container.replace(/^tazama-?/, ''), value: c.cpu_ms_per_txn, note: `${c.cpu_sec}s over the stage` }));
    const total = f.services.core.containers.reduce((a, c) => a + (c.cpu_ms_per_txn || 0), 0);
    H.push(`<h3>CPU per service, per transaction — core host</h3>
      <p class="lede">Measured at ${f.target_rate} txn/s from cgroup counters differenced across the load window,
      so this is CPU actually consumed, not a sampled rate. <strong>${total.toFixed(1)} CPU-ms per transaction</strong>
      across all containers${f.services.core.host ? `, host ${f.services.core.host.busy_pct} % busy with a run queue of ${f.services.core.host.procs_running_end}` : ''}.
      This is the cost available to remove — unlike a latency, it does not shrink by waiting less.</p>
      ${hbars(rows, { fmt: (v) => v.toFixed(2), unit: ' ms', labelW: 170 })}`);
  }

  if (f?.services?.rules) {
    const rows = f.services.rules.slice(0, 20).map((r) => ({ label: r.rule, value: r.mean_ms, note: `p95 ${r.p95_ms} ms over ${r.n} transactions` }));
    H.push(`<h3>Per-rule processing time</h3>
      <p class="lede">Self-reported <code>prcgTm</code>, averaged over ${f.evaluated} transactions. This is
      <em>wall</em> time, so a rule waiting on Postgres looks identical to a rule burning CPU — read it beside
      the CPU chart above, which separates them. Sum of means:
      <strong>${f.services.rules_total_mean_ms} ms</strong> of rule work per transaction, run 33 ways in parallel.</p>
      ${hbars(rows, { fmt: (v) => v.toFixed(2), unit: ' ms', labelW: 120 })}
      ${table(['rule', 'n', 'mean ms', 'p95 ms', 'max ms'], f.services.rules.map((r) => [r.rule, r.n, r.mean_ms, r.p95_ms, r.max_ms]))}`);
  }

  if (f?.stage_ms) {
    const st = [['TMS dataprep', f.stage_ms.dataprep_p95], ['event-director', f.stage_ms.eventdirector_p95],
      ['typology-processor', f.stage_ms.typology_p95], ['TADProc', f.stage_ms.tadp_p95]]
      .filter(([, v]) => v != null).map(([label, value]) => ({ label, value }));
    const measured = st.reduce((a, r) => a + r.value, 0);
    const rt = f.roundtrip_ms?.mean;
    H.push(`<h3>Pipeline stages (p95)</h3>
      ${hbars(st, { fmt: (v) => v.toFixed(1), unit: ' ms', labelW: 170 })}
      ${rt != null ? `<p class="lede">Stages sum to ${measured.toFixed(1)} ms against a ${rt.toFixed(1)} ms mean round trip —
      <strong>${(((rt - measured) / rt) * 100).toFixed(0)} % unattributed</strong>. That remainder is queueing, NATS
      transit and the rule fan-out, which is not a stage. High unattributed time with nothing saturated is the
      signature that found the APM agent.</p>` : ''}`);
  }
  H.push('</section>');
}

H.push(`<footer><p>Generated by <code>items/_lib/dashboard.js</code>. Every figure traces to a
<code>metrics.json</code> and its raw evidence directory.</p></footer>`);

// ── page ───────────────────────────────────────────────────────────────────
process.stdout.write(`<title>Tazama throughput — measured</title>
<style>
  .viz-root, body {
    color-scheme: light;
    --surface-1: #fcfcfb; --plane: #f9f9f7;
    --text-primary: #0b0b0b; --text-secondary: #52514e; --muted: #898781;
    --grid: #e1e0d9; --baseline: #c3c2b7; --border: rgba(11,11,11,0.10);
    --series-1: #2a78d6; --muted-mark: #c3c2b7;
    --status-good: #0ca30c; --status-critical: #d03b3b;
  }
  @media (prefers-color-scheme: dark) {
    :root:where(:not([data-theme="light"])) body {
      color-scheme: dark;
      --surface-1: #1a1a19; --plane: #0d0d0d;
      --text-primary: #ffffff; --text-secondary: #c3c2b7; --muted: #898781;
      --grid: #2c2c2a; --baseline: #383835; --border: rgba(255,255,255,0.10);
      --series-1: #3987e5; --muted-mark: #383835;
    }
  }
  :root[data-theme="dark"] body {
    color-scheme: dark;
    --surface-1: #1a1a19; --plane: #0d0d0d;
    --text-primary: #ffffff; --text-secondary: #c3c2b7; --muted: #898781;
    --grid: #2c2c2a; --baseline: #383835; --border: rgba(255,255,255,0.10);
    --series-1: #3987e5; --muted-mark: #383835;
  }
  body { background: var(--plane); color: var(--text-primary);
    font-family: system-ui, -apple-system, "Segoe UI", sans-serif; line-height: 1.55;
    margin: 0; padding: 32px 20px 64px; }
  main, header, section, footer { max-width: 860px; margin: 0 auto; }
  .hero { background: var(--surface-1); border: 1px solid var(--border); border-radius: 14px;
    padding: 28px 26px; margin-bottom: 28px; }
  .eyebrow { color: var(--muted); text-transform: uppercase; letter-spacing: .09em;
    font-size: 11px; margin: 0 0 14px; }
  .herofigs { display: flex; align-items: baseline; gap: 26px; flex-wrap: wrap; }
  .fig { display: flex; flex-direction: column; }
  .figval { font-size: 44px; font-weight: 650; line-height: 1; }
  .figval.accent { color: var(--series-1); }
  .figlab { color: var(--text-secondary); font-size: 13px; margin-top: 6px; }
  .arrow { color: var(--muted); font-size: 26px; }
  .sub, .lede { color: var(--text-secondary); font-size: 14px; }
  .sub { margin: 18px 0 0; }
  section { background: var(--surface-1); border: 1px solid var(--border); border-radius: 14px;
    padding: 24px 26px; margin-bottom: 24px; }
  h2 { font-size: 19px; margin: 0 0 6px; }
  h3 { font-size: 15px; margin: 30px 0 4px; }
  .chart { width: 100%; height: auto; display: block; margin: 14px 0 6px; overflow: visible; }
  .grid { stroke: var(--grid); stroke-width: 1; }
  .gate { stroke: var(--status-critical); stroke-width: 1.5; stroke-dasharray: 5 4; }
  .gatelabel { fill: var(--status-critical); font-size: 11px; }
  .tick { fill: var(--muted); font-size: 11px; font-variant-numeric: tabular-nums; }
  .axistitle { fill: var(--text-secondary); font-size: 12px; }
  .rowlabel { fill: var(--text-secondary); font-size: 12px; }
  .valuelabel { fill: var(--text-primary); font-size: 12px; font-variant-numeric: tabular-nums; }
  .mark { transition: opacity .12s; }
  .mark:hover { opacity: .78; }
  .timeline { list-style: none; padding: 0; margin: 16px 0 0; display: flex; flex-direction: column; gap: 14px; }
  .timeline li { border-left: 2px solid var(--grid); padding: 2px 0 2px 16px; }
  .tl-head { display: flex; align-items: baseline; gap: 10px; flex-wrap: wrap; }
  .tl-n { color: var(--muted); font-size: 12px; font-variant-numeric: tabular-nums; }
  .tl-change { font-weight: 600; font-size: 14px; }
  .tl-tps { margin-left: auto; font-size: 13px; font-variant-numeric: tabular-nums; color: var(--text-secondary); }
  .tl-bought { margin: 4px 0 0; font-size: 13px; color: var(--text-secondary); }
  .pill { font-size: 11px; font-weight: 600; padding: 1px 8px; border-radius: 999px;
    border: 1px solid currentColor; white-space: nowrap; }
  .pill.good { color: var(--status-good); }
  .pill.critical { color: var(--status-critical); }
  .pill.muted { color: var(--muted); }
  .failmark { color: var(--status-critical); font-weight: 600; white-space: nowrap; }
  .failmarksvg { fill: var(--status-critical); font-size: 11px; }
  .legend { display: flex; gap: 18px; margin: 10px 0 2px; font-size: 12.5px; color: var(--text-secondary); }
  .key { display: inline-flex; align-items: center; gap: 7px; }
  .key i { width: 11px; height: 11px; border-radius: 3px; display: inline-block; }
  .tablewrap { margin: 10px 0 4px; }
  .tablewrap summary { cursor: pointer; color: var(--text-secondary); font-size: 13px; }
  .scroll { overflow-x: auto; }
  table { border-collapse: collapse; font-size: 12.5px; margin-top: 10px; width: 100%; }
  th, td { text-align: right; padding: 5px 9px; border-bottom: 1px solid var(--grid);
    white-space: nowrap; font-variant-numeric: tabular-nums; }
  th:first-child, td:first-child, th:nth-child(2), td:nth-child(2) { text-align: left; }
  th { color: var(--muted); font-weight: 600; }
  code { font-size: .92em; background: var(--plane); padding: 1px 5px; border-radius: 4px; }
  .empty { color: var(--muted); font-size: 13px; }
  footer p { color: var(--muted); font-size: 12.5px; }
</style>
<main>${H.join('\n')}</main>
`);
