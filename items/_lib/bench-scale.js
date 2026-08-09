// SPDX-License-Identifier: Apache-2.0
//
// Why parallel throughput saturates far below core count. Two workloads, same
// harness, run at the same worker counts:
//
//   docker run --rm -v /tmp/bench-scale.js:/b.js node:20-alpine node /b.js <mode> <workers>
//     mode=alu   near-zero allocation, pure integer ALU in a tiny working set
//     mode=mem   allocation and copy heavy, working set far past L3
//
// bench-node.js showed .20 delivering only ~10x its single-core score across 26
// cores, and degrading past 16 workers. Two explanations imply opposite
// deployments and the allocation-heavy benchmark cannot separate them:
//
//   hypervisor oversubscription -> the vCPUs are not really there. Nothing helps.
//     Stack density must be capped at the measured effective core count, and the
//     extra vCPUs are a lie to be ignored in every capacity calculation.
//
//   memory bandwidth saturation -> the cores are real but starved. Then density
//     is limited only for allocation-heavy services (typology-processor, which is
//     JSON/protobuf), while the 33 rules -- which are mostly IO wait on Postgres
//     and Valkey -- still pack fine. TP placement becomes the whole question, and
//     spreading TP across hosts while packing rules is the right move.
//
// If alu scales ~linearly and mem does not, it is bandwidth, not the hypervisor.
// If neither scales, the vCPUs are oversubscribed.

const MODE = process.argv[2] || 'alu';
const WORKERS = parseInt(process.argv[3] || '1', 10);
const { Worker, isMainThread, parentPort } = require('worker_threads');

// ---- alu: 4 KB working set, stays in L1, essentially no allocation ----------
function alu(iters) {
  const buf = new Int32Array(1024);
  for (let i = 0; i < 1024; i++) buf[i] = i * 2654435761 | 0;
  let h = 1;
  for (let i = 0; i < iters; i++) {
    const j = i & 1023;
    h = (h * 31 + buf[j]) | 0;
    h ^= h >>> 13;
    h = (h * 1274126177) | 0;
  }
  return h;
}

// ---- mem: 64 MB working set per worker, random stride, plus real allocation --
function mem(iters) {
  const N = 16 * 1024 * 1024;            // 64 MB of Int32 per worker
  const big = new Int32Array(N);
  for (let i = 0; i < N; i += 4096) big[i] = i;
  let acc = 0;
  const stride = 65537;                  // prime, defeats the prefetcher
  let idx = 0;
  for (let i = 0; i < iters; i++) {
    idx = (idx + stride) & (N - 1);
    acc = (acc + big[idx]) | 0;
    big[idx] = acc;
  }
  // allocation churn, the part that makes TP's profile what it is
  let s = 0;
  for (let i = 0; i < iters / 2000; i++) {
    const o = { a: i, b: 'x'.repeat(64), c: [i, i + 1, i + 2] };
    s += JSON.stringify(o).length;
  }
  return acc + s;
}

function runOnce() {
  const fn = MODE === 'mem' ? mem : alu;
  const iters = MODE === 'mem' ? 8_000_000 : 60_000_000;
  fn(Math.floor(iters / 20));                          // warm
  const t = process.hrtime.bigint();
  fn(iters);
  return Number(process.hrtime.bigint() - t) / 1e6;
}

if (!isMainThread) {
  parentPort.postMessage(runOnce());
} else if (WORKERS <= 1) {
  const ms = runOnce();
  console.log('RESULT ' + JSON.stringify({
    mode: MODE, workers: 1, wall_ms: +ms.toFixed(1),
    aggregate: +(100000 / ms).toFixed(2),
  }));
} else {
  const t0 = process.hrtime.bigint();
  let done = 0; const per = [];
  for (let i = 0; i < WORKERS; i++) {
    const w = new Worker(__filename, { argv: [MODE, '1'] });
    w.on('message', (ms) => {
      per.push(ms);
      if (++done === WORKERS) {
        const wall = Number(process.hrtime.bigint() - t0) / 1e6;
        console.log('RESULT ' + JSON.stringify({
          mode: MODE, workers: WORKERS, wall_ms: +wall.toFixed(1),
          per_worker_mean_ms: +(per.reduce((a, b) => a + b, 0) / per.length).toFixed(1),
          per_worker_max_ms: +Math.max(...per).toFixed(1),
          aggregate: +((100000 * WORKERS) / wall).toFixed(2),
        }));
      }
    });
  }
}
