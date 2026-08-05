#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
//
// The per-service milliseconds view: one table per iteration, every service on
// the transaction path, CPU cost beside stage latency.
//
//   node service-table.js <item-dir> [baseline-dir]
//
// Two different milliseconds are shown side by side because they answer
// different questions and are routinely confused:
//
//   CPU ms/txn  -- CPU actually consumed per transaction, from cgroup counters.
//                  This is the cost you can REMOVE. It does not shrink by waiting
//                  less, and it is what sets the throughput ceiling.
//   stage ms    -- self-reported prcgTm, wall clock. Includes queueing and time
//                  spent waiting on other services. A service can show flat CPU
//                  and a stage time that quadruples: that is queueing, not work.
//
// Reading only the second is how the connection-pool ceiling stayed hidden for
// two sessions; reading only the first is how a change that made every component
// faster still made the metric worse.

const fs = require('fs');
const path = require('path');

const itemDir = process.argv[2];
if (!itemDir) { console.error('usage: service-table.js <item-dir> [baseline-dir]'); process.exit(1); }
const readJSON = (p) => { try { return JSON.parse(fs.readFileSync(p, 'utf8')); } catch { return null; } };

const M = readJSON(path.join(itemDir, 'metrics.json'));
if (!M) { console.error(`no metrics.json in ${itemDir}`); process.exit(1); }
let B = null;
if (process.argv[3] && path.resolve(process.argv[3]) !== path.resolve(itemDir)) {
  B = readJSON(path.join(process.argv[3], 'metrics.json'));
}

// Stage timings are reported per service; map them onto container names so both
// numbers land on the same row.
const STAGE_OF = {
  'tazama-tms-1': 'dataprep_p95',
  'tazama-ed-1': 'eventdirector_p95',
  'tazama-tp-1': 'typology_p95',
  'tazama-tadp-1': 'tadp_p95',
};
// Assigned capacity is the Node cluster worker count (MAX_CPU); no cgroup CPU
// limits are set on this deployment, so a service with MAX_CPU=2 can use at most
// two cores' worth and 100% utilisation means it is out of headroom.
// Valkey is genuinely single-threaded and caps at one core. NATS is Go and scales
// across cores, so it is assigned the host's full complement.
const ASSIGNED_CORES = {
  'tazama-tp-1': 8, 'tazama-ed-1': 4, 'tazama-tadp-1': 4, 'tazama-tms-1': 2,
  // NATS is Go (GOMAXPROCS across all cores), so it is not capped at one.
  'tazama-ef-1': 1, 'tazama-nats-1': 16, 'tazama-valkey-1': 1,
};
const RULE_CORES = 1;   // every rule container runs a single process

const PRETTY = {
  'tazama-tms-1': 'TMS', 'tazama-ed-1': 'event-director', 'tazama-tp-1': 'typology-proc',
  'tazama-tadp-1': 'TADProc', 'tazama-nats-1': 'NATS', 'tazama-valkey-1': 'Valkey',
  'tazama-ef-1': 'event-flow', 'tazama-stack-postgres-1': 'PostgreSQL',
};

function rateRow(m, target) {
  return (m?.rates || []).find((r) => r.target_rate === target);
}

function serviceRows(r) {
  if (!r?.services) return [];
  const out = [];
  const winCpu = r.services?.core?.host?.window_cpu_sec;
  const winSec = winCpu ? winCpu / 16 : null;   // 16 vCPU host
  for (const hostKey of ['core', 'pg']) {
    for (const c of r.services[hostKey]?.containers || []) {
      if ((c.cpu_ms_per_txn ?? 0) < 0.05) continue;
      const cores = ASSIGNED_CORES[c.container] ?? (/rule-/.test(c.container) ? RULE_CORES : null);
      out.push({
        container: c.container,
        name: PRETTY[c.container] || c.container.replace(/^tazama-/, '').replace(/-1$/, ''),
        cpu: c.cpu_ms_per_txn,
        cores,
        // Share of the CPU this service was actually given, from CPU-seconds burned
        // over the load window. Deliberately NOT cpu_ms_per_txn x rate: that divides
        // by COMPLETED transactions, so a run losing work reads above 100% as an
        // artifact. 100% here means genuinely no headroom left.
        util: cores && winSec ? (c.cpu_sec / winSec / cores) * 100 : null,
        stage: STAGE_OF[c.container] ? r.stage_ms?.[STAGE_OF[c.container]] : null,
        host: hostKey,
      });
    }
  }
  // Rules are 33 near-identical containers; collapsed into one row so they do not
  // bury the four services that actually differ.
  const rules = out.filter((x) => /^rule-/.test(x.name));
  const rest = out.filter((x) => !/^rule-/.test(x.name));
  if (rules.length) {
    // Each rule has its own core, so the meaningful utilisation is the BUSIEST
    // one, not the sum: 33 rules at 20% each are all fine, one at 95% is not.
    const busiest = rules.reduce((a, x) => ((x.util ?? 0) > (a.util ?? 0) ? x : a), rules[0]);
    rest.push({
      name: `33 rules (busiest: ${busiest.name})`,
      cpu: Math.round(rules.reduce((a, x) => a + x.cpu, 0) * 100) / 100,
      cores: rules.length, util: busiest.util, stage: null, host: 'core', combined: rules.length,
    });
  }
  return rest.sort((a, b) => b.cpu - a.cpu);
}

const gate = M.gates?.roundtrip_mean_ms_max ?? 200;
const passing = (M.rates || []).filter((r) => (r.roundtrip_ms?.p99 ?? 9e9) < gate
  && (r.completion_pct ?? 0) >= (M.gates?.completion_pct_min ?? 99.9));
const focus = passing.length ? passing[passing.length - 1] : (M.rates || [])[0];
if (!focus) { console.error('no rates in metrics.json'); process.exit(1); }

const rows = serviceRows(focus);
const brows = B ? serviceRows(rateRow(B, focus.target_rate)) : [];
const bByName = new Map(brows.map((r) => [r.name, r]));

const n = (v, d = 2) => (v == null ? '—' : Number(v).toFixed(d));
// A ten-cell meter, so "is this service running out of room" is answerable at a
// glance rather than by comparing numbers.
const meter = (pct) => {
  const filled = Math.max(0, Math.min(10, Math.round(pct / 10)));
  return '█'.repeat(filled) + '░'.repeat(10 - filled);
};
const delta = (now, before) => {
  if (now == null || before == null || before === 0) return '';
  const pctChange = ((now - before) / before) * 100;
  if (Math.abs(pctChange) < 2) return ' ·';
  return ` ${pctChange > 0 ? '+' : ''}${pctChange.toFixed(0)}%`;
};

const out = [];
out.push(`## Per-service milliseconds @ ${focus.target_rate} txn/s`);
out.push('');
out.push(`Round trip mean **${n(focus.roundtrip_ms?.mean, 1)} ms**, completion **${n(focus.completion_pct, 1)} %**`
  + (B ? `, compared against \`${path.basename(process.argv[3])}\` at the same rate.` : '.'));
out.push('');
out.push('| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |');
out.push('|---|---:|:--|---:|---:|---:|');
for (const r of rows) {
  const b = bByName.get(r.name);
  const used = r.util != null ? `${r.util.toFixed(0)} %` : '—';
  const bar = r.util != null ? meter(r.util) : '';
  out.push(`| ${r.name} | ${used} | ${bar} ${r.cores ? `of ${r.cores} core${r.cores > 1 ? 's' : ''}` : ''} | `
    + `${n(r.stage, 1)} |${delta(r.stage, b?.stage)} | ${n(r.cpu)}${delta(r.cpu, b?.cpu)} |`);
}
out.push('');

const coreHost = focus.services?.core?.host;
if (coreHost) {
  out.push(`Core host **${coreHost.busy_pct} % busy**, run queue **${coreHost.procs_running_end}**.`
    + ` A high run queue with spare CPU means queueing, not saturation.`);
  out.push('');
}

const nats = focus.services?.core?.nats;
if (nats) {
  out.push(`NATS carried **${nats.msgs_in_per_txn} messages in / ${nats.msgs_out_per_txn} out per transaction**, `
    + `**${nats.kb_in_per_txn} KB in / ${nats.kb_out_per_txn} KB out**. `
    + `Every one of those bytes is encoded once and decoded once by services on the path, `
    + `so this is the cause behind the CPU column.`);
  out.push('');
}

process.stdout.write(out.join('\n') + '\n');
