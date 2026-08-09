// SPDX-License-Identifier: Apache-2.0
//
// Per-host CPU benchmark shaped like the work typology-processor actually does.
// Run inside an IDENTICAL node container on every host, so the runtime is a
// constant and the only variable is the machine:
//
//   docker run --rm -v /tmp/bench-node.js:/b.js node:20-alpine node /b.js [workers]
//
// Why not a generic CPU benchmark: TP is 34.9 % of stack CPU and its cost is
// single-threaded object and string work -- protobuf decode into JS objects,
// a nested scan of 283 rule-instances in the network map, JSON serialisation of
// the transaction plus map plus DataCache on every send. Clock speed alone does
// not predict that; IPC and memory latency do. So the benchmark decodes, scans
// and re-serialises documents of the same shape and size the real pipeline moves.
//
// An earlier version of this audit used a python one-liner and concluded .32 had
// the fastest core in the rig. That was wrong: .32 ships python 3.11 and every
// other host ships 3.6, and the interpreter difference was larger than the
// hardware difference. Pinning the runtime is the entire point of this file.

const WORKERS = parseInt(process.argv[2] || '1', 10);

// ---- fixtures: a transaction-sized document and a 283-entry network map ----
function makeTxn(i) {
  return {
    TxTp: 'pacs.002.001.12',
    FIToFIPmtSts: {
      GrpHdr: { MsgId: `msg-${i}-0123456789abcdef`, CreDtTm: '2026-08-06T10:00:00.000Z' },
      TxInfAndSts: {
        OrgnlEndToEndId: `e2e-${i}-0123456789abcdef`,
        TxSts: 'ACCC',
        InstgAgt: { FinInstnId: { ClrSysMmbId: { MmbId: 'dfsp001' } } },
        InstdAgt: { FinInstnId: { ClrSysMmbId: { MmbId: 'dfsp002' } } },
      },
    },
    DataCache: {
      dbtrId: `dbtr-${i % 50}`, cdtrId: `cdtr-${i % 50}`,
      dbtrAcctId: `acct-d-${i % 50}`, cdtrAcctId: `acct-c-${i % 50}`,
      amt: { amt: 1000 + (i % 9000), ccy: 'USD' }, creDtTm: '2026-08-06T10:00:00.000Z',
    },
  };
}

// 31 typologies x ~9 rules each = 283 rule-instances, the production map shape
function makeNetworkMap() {
  const typologies = [];
  for (let t = 0; t < 31; t++) {
    const rules = [];
    for (let r = 0; r < 9; r++) {
      rules.push({
        id: `${900 + ((t * 9 + r) % 34)}@1.0.0`,
        cfg: '1.0.0',
        host: `nats://rule-${900 + ((t * 9 + r) % 34)}:4222`,
        wghts: [{ ref: '.err', wght: '0' }, { ref: '.x00', wght: '100' }, { ref: '.x01', wght: '200' }],
      });
    }
    typologies.push({
      id: `typology-processor@1.0.0`, cfg: `${t}.0.0`, desc: `typology ${t}`,
      rules, expression: [], workflow: { alertThreshold: '200', interdictionThreshold: '400' },
    });
  }
  return { active: true, messages: [{ id: 'event-director@1.0.0', cfg: '1.0.0', txTp: 'pacs.002.001.12', typologies }] };
}

const MAP = makeNetworkMap();
const MAP_JSON = JSON.stringify(MAP);

// ---- the three costs TP pays per transaction ----

// 1. decode: parse a serialised document back into objects. TP does this 595
//    times per transaction today because of the O(R^2) fan-in re-read.
function benchDecode(n) {
  const docs = [];
  for (let i = 0; i < 64; i++) docs.push(JSON.stringify(makeTxn(i)));
  let acc = 0;
  for (let i = 0; i < n; i++) {
    const o = JSON.parse(docs[i & 63]);
    acc += o.FIToFIPmtSts.TxInfAndSts.OrgnlEndToEndId.length;
  }
  return acc;
}

// 2. map scan: find one rule's cfg by walking every typology and every rule,
//    which is what each rule and TP do on the unindexed map.
function benchMapScan(n) {
  let hits = 0;
  const tgt = '917@1.0.0';
  for (let i = 0; i < n; i++) {
    const tys = MAP.messages[0].typologies;
    for (let t = 0; t < tys.length; t++) {
      const rs = tys[t].rules;
      for (let r = 0; r < rs.length; r++) if (rs[r].id === tgt) { hits++; break; }
    }
  }
  return hits;
}

// 3. re-serialise: TP re-sends transaction + map + DataCache on every send.
function benchSerialise(n) {
  let bytes = 0;
  for (let i = 0; i < n; i++) {
    bytes += JSON.stringify({ txn: makeTxn(i), map: MAP, cache: { a: i } }).length;
  }
  return bytes;
}

function benchStringHash(n) {
  let h = 0;
  for (let i = 0; i < n; i++) {
    const s = `e2e-${i}-0123456789abcdef`;
    for (let j = 0; j < s.length; j++) h = ((h * 31 + s.charCodeAt(j)) & 0xffffffff) >>> 0;
  }
  return h;
}

function time(fn, n) {
  fn(Math.floor(n / 20));            // warm V8 / let JIT settle
  const t = process.hrtime.bigint();
  fn(n);
  return Number(process.hrtime.bigint() - t) / 1e6;   // ms
}

function runOnce() {
  return {
    decode_ms: time(benchDecode, 200000),
    mapscan_ms: time(benchMapScan, 20000),
    serialise_ms: time(benchSerialise, 3000),
    strhash_ms: time(benchStringHash, 300000),
  };
}

// isMainThread MUST be tested before WORKERS. A spawned Worker gets argv ['0'],
// so testing WORKERS first sends every worker down the single-thread branch where
// it prints its own JSON line instead of reporting back -- which makes the
// aggregate line vanish and `tail -1` return an arbitrary worker's numbers.
const { Worker, isMainThread, parentPort } = require('worker_threads');

if (!isMainThread) {
  parentPort.postMessage(runOnce());
} else if (WORKERS <= 1) {
  const r = runOnce();
  const total = r.decode_ms + r.mapscan_ms + r.serialise_ms + r.strhash_ms;
  console.log('RESULT ' + JSON.stringify({
    node: process.version, workers: 1, map_json_bytes: MAP_JSON.length,
    ...Object.fromEntries(Object.entries(r).map(([k, v]) => [k, +v.toFixed(1)])),
    total_ms: +total.toFixed(1),
    score: +(100000 / total).toFixed(2),           // higher is faster
  }));
} else {
  // Parallel scaling: N independent workers, all doing the same work at once.
  // This is the number that says how many stacks a host can really host, as
  // opposed to how many cores it advertises.
  const t0 = process.hrtime.bigint();
  let done = 0; const results = [];
  for (let i = 0; i < WORKERS; i++) {
    const w = new Worker(__filename, { argv: ['0'] });
    w.on('message', (m) => {
      results.push(m);
      if (++done === WORKERS) {
        const wall = Number(process.hrtime.bigint() - t0) / 1e6;
        const per = results.map(r => r.decode_ms + r.mapscan_ms + r.serialise_ms + r.strhash_ms);
        const mean = per.reduce((a, b) => a + b, 0) / per.length;
        console.log('RESULT ' + JSON.stringify({
          node: process.version, workers: WORKERS,
          wall_ms: +wall.toFixed(1),
          per_worker_mean_ms: +mean.toFixed(1),
          per_worker_min_ms: +Math.min(...per).toFixed(1),
          per_worker_max_ms: +Math.max(...per).toFixed(1),
          // one worker alone scores ~40; N workers scoring ~40N means the host
          // really has N usable cores for this workload.
          aggregate_score: +((100000 * WORKERS) / wall).toFixed(2),
          per_worker_score: +((100000 * WORKERS) / wall / WORKERS).toFixed(2),
        }));
      }
    });
  }
}
