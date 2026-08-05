#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
//
// Where does each service run out of CPU?
//
//   node saturation.js <item-dir>
//
// One row per service, one column per measured arrival rate, showing utilisation
// of the CPU that service was ACTUALLY GIVEN -- its Node cluster worker count.
// The breaking point is the first service to approach 100%: past that, more
// arrival rate only builds queue.
//
// Services that cannot be scaled are marked. Valkey is genuinely single-threaded
// (C, one event loop), so no configuration change gives it more CPU. NATS is Go
// and uses GOMAXPROCS across every core -- it was previously mislabelled as
// single-threaded here, which made 32% of one core read as near-saturation when
// it was 2% of the host.

const fs = require('fs');
const path = require('path');

const itemDir = process.argv[2];
if (!itemDir) { console.error('usage: saturation.js <item-dir>'); process.exit(1); }
const M = JSON.parse(fs.readFileSync(path.join(itemDir, 'metrics.json'), 'utf8'));

const ASSIGNED = {
  'tazama-tp-1': { cores: 8, name: 'typology-proc', scalable: true },
  'tazama-ed-1': { cores: 4, name: 'event-director', scalable: true },
  'tazama-tadp-1': { cores: 4, name: 'TADProc', scalable: true },
  'tazama-tms-1': { cores: 2, name: 'TMS', scalable: true },
  'tazama-ef-1': { cores: 1, name: 'event-flow', scalable: true },
  // NATS is Go and uses GOMAXPROCS across every core -- it is NOT single-threaded.
  // Labelling it as one core made 32% of one core read as near-saturation when it
  // was 2% of the host. Highest ever observed on this rig: 44% of a single core.
  'tazama-nats-1': { cores: 16, name: 'NATS', scalable: true },
  'tazama-valkey-1': { cores: 1, name: 'Valkey', scalable: false },
};

const rates = (M.rates || []).slice().sort((a, b) => a.target_rate - b.target_rate);
if (!rates.length) { console.error('no rates'); process.exit(1); }

// Utilisation from CPU-SECONDS actually burned over the load window, not from
// cpu_ms_per_txn x rate. The per-transaction figure divides by COMPLETED
// transactions, so when completion drops the same CPU is attributed to fewer
// transactions and utilisation reads above 100% -- an artifact, not saturation.
// cpu_sec / window_sec / cores is exact regardless of how many finished.
const windowSec = (r) => {
  const h = r.services?.core?.host;
  return h?.window_cpu_sec ? h.window_cpu_sec / 16 : null;   // 16 vCPU host
};
const util = (cpuSec, win, cores) => (win ? (cpuSec / win / cores) * 100 : null);

const series = new Map();   // display name -> { cores, scalable, byRate: Map }
for (const r of rates) {
  const containers = r.services?.core?.containers || [];
  const win = windowSec(r);
  const ruleUtils = [];
  for (const c of containers) {
    const meta = ASSIGNED[c.container];
    if (meta) {
      if (!series.has(meta.name)) series.set(meta.name, { ...meta, byRate: new Map() });
      series.get(meta.name).byRate.set(r.target_rate, util(c.cpu_sec, win, meta.cores));
    } else if (/^tazama-rule-/.test(c.container)) {
      const u = util(c.cpu_sec, win, 1);
      if (u != null) ruleUtils.push(u);
    }
  }
  if (ruleUtils.length) {
    const key = 'busiest rule';
    if (!series.has(key)) series.set(key, { cores: 1, name: key, scalable: true, byRate: new Map() });
    series.get(key).byRate.set(r.target_rate, Math.max(...ruleUtils));
  }
}

const gate = M.gates?.roundtrip_mean_ms_max ?? 200;
const pass = (r) => (r.roundtrip_ms?.p99 ?? 9e9) < gate && (r.completion_pct ?? 0) >= 99.9;

const out = [];
out.push(`## Where it breaks — CPU utilisation of assigned cores`);
out.push('');
out.push('| service | assigned | ' + rates.map((r) => `${r.target_rate}/s`).join(' | ') + ' |');
out.push('|---|---:|' + rates.map(() => '---:').join('|') + '|');

const ordered = [...series.values()].sort((a, b) => {
  const last = rates[rates.length - 1].target_rate;
  return (b.byRate.get(last) ?? 0) - (a.byRate.get(last) ?? 0);
});

for (const s of ordered) {
  const cells = rates.map((r) => {
    const v = s.byRate.get(r.target_rate);
    if (v == null) return '—';
    const mark = v >= 90 ? ' 🔴' : v >= 70 ? ' 🟠' : '';
    return `${v.toFixed(0)} %${mark}`;
  });
  out.push(`| ${s.name}${s.scalable ? '' : ' **(single-threaded)**'} | ${s.cores} core${s.cores > 1 ? 's' : ''} | `
    + cells.join(' | ') + ' |');
}

const hostRow = rates.map((r) => {
  const h = r.services?.core?.host;
  return h ? `${h.busy_pct} %` : '—';
});
out.push(`| *core host overall* | 16 cores | ${hostRow.join(' | ')} |`);
out.push('');

out.push('| | ' + rates.map((r) => `${r.target_rate}/s`).join(' | ') + ' |');
out.push('|---|' + rates.map(() => '---:').join('|') + '|');
out.push('| round trip mean | ' + rates.map((r) => `${(r.roundtrip_ms?.mean ?? 0).toFixed(0)} ms`).join(' | ') + ' |');
out.push('| completion | ' + rates.map((r) => `${(r.completion_pct ?? 0).toFixed(1)} %`).join(' | ') + ' |');
out.push('| SLA | ' + rates.map((r) => (pass(r) ? '✅' : '❌')).join(' | ') + ' |');
out.push('');

// The breaking point: highest passing rate, and what was closest to its ceiling there.
const passing = rates.filter(pass);
if (passing.length) {
  const best = passing[passing.length - 1];
  const at = [...series.values()]
    .map((s) => ({ name: s.name, scalable: s.scalable, v: s.byRate.get(best.target_rate) ?? 0 }))
    .sort((a, b) => b.v - a.v)[0];
  out.push(`**Breaking point: above ${best.target_rate} txn/s.** At that rate the most loaded service is `
    + `**${at.name} at ${at.v.toFixed(0)} % of its assigned CPU**`
    + (at.scalable ? '.' : ' — and it is single-threaded, so it cannot be given more.'));
} else {
  out.push('**No rate met the SLA.**');
}
out.push('');

process.stdout.write(out.join('\n') + '\n');
