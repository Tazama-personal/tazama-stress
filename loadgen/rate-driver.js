#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
//
// OPEN-LOOP rate driver for Tazama.
//
// Newman is closed-loop: a worker waits for a response before sending again, so
// offered load is capped by service time and the system is always driven into
// overload. That is fine for locating a knee, useless for answering "what rate
// can it actually sustain under 200ms". This driver fires transactions on a
// FIXED SCHEDULE regardless of how fast responses come back, which is what an
// arrival process actually looks like.
//
// Payload fidelity is preserved: it consumes the same payloads.json produced by
// generate-payloads.js from Tazama's own utils library.
//
// Usage:
//   node rate-driver.js --rate 8 --duration 60 --payloads payloads.json \
//        --tms http://10.10.80.32:5000 --out result.json [--offset 0]
//
// Within one transaction pacs.008 MUST precede pacs.002 (the .002 consumes the
// DataCache the .008 created), so the pair is sequential; transactions overlap.

const fs = require('fs');
const http = require('http');

function arg(name, def) {
  const i = process.argv.indexOf(`--${name}`);
  return i > -1 ? process.argv[i + 1] : def;
}

const RATE = parseFloat(arg('rate', '5'));
const DURATION = parseFloat(arg('duration', '60'));
const PAYLOADS = arg('payloads', 'payloads.json');
const TMS = arg('tms', 'http://10.10.80.32:5000');
const OUT = arg('out', 'result.json');
const OFFSET = parseInt(arg('offset', '0'), 10);

const P8 = '/v1/evaluate/iso20022/pacs.008.001.10';
const P2 = '/v1/evaluate/iso20022/pacs.002.001.12';

const url = new URL(TMS);
const agent = new http.Agent({ keepAlive: true, maxSockets: 512 });
const rows = JSON.parse(fs.readFileSync(PAYLOADS, 'utf8'));

const total = Math.max(1, Math.round(RATE * DURATION));
if (OFFSET + total > rows.length) {
  console.error(`need ${OFFSET + total} payloads, have ${rows.length}`);
  process.exit(1);
}

function post(path, body) {
  return new Promise((resolve) => {
    const t0 = process.hrtime.bigint();
    const req = http.request({
      hostname: url.hostname, port: url.port, path, method: 'POST', agent,
      headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body) },
    }, (res) => {
      res.resume(); // drain, we don't need the echoed body
      res.on('end', () => resolve({
        code: res.statusCode,
        ms: Number(process.hrtime.bigint() - t0) / 1e6,
      }));
    });
    req.on('error', (e) => resolve({
      code: 0, err: e.code || String(e.message),
      ms: Number(process.hrtime.bigint() - t0) / 1e6,
    }));
    req.write(body);
    req.end();
  });
}

const results = [];
let launched = 0, settled = 0;
const intervalMs = 1000 / RATE;
const startWall = Date.now();
const startHr = process.hrtime.bigint();

async function fireOne(i) {
  const r = rows[OFFSET + i];
  const submitted = Date.now();
  const a = await post(P8, r.pacs008);
  const b = await post(P2, r.pacs002);
  results.push({
    msgId: r.msgIdPacs002, submitted_ms: submitted,
    p8_code: a.code, p8_ms: +a.ms.toFixed(1), p8_err: a.err,
    p2_code: b.code, p2_ms: +b.ms.toFixed(1), p2_err: b.err,
  });
  settled++;
}

console.log(`open-loop: target ${RATE} txn/s for ${DURATION}s = ${total} transactions -> ${TMS}`);

// Absolute-deadline scheduling so we don't accumulate timer drift.
const timers = [];
for (let i = 0; i < total; i++) {
  const due = Number(startHr) / 1e6 + i * intervalMs;
  const delay = Math.max(0, due - Number(process.hrtime.bigint()) / 1e6);
  timers.push(setTimeout(() => { launched++; fireOne(i); }, delay));
}

const progress = setInterval(() => {
  process.stderr.write(`\r  launched=${launched}/${total} settled=${settled}   `);
}, 2000);

// Wait for the schedule to finish, then allow a grace period for in-flight requests.
const waitAll = () => new Promise((resolve) => {
  const check = setInterval(() => {
    const scheduleDone = launched >= total;
    if (scheduleDone && settled >= launched) { clearInterval(check); resolve(); }
  }, 200);
  setTimeout(() => { clearInterval(check); resolve(); }, (DURATION + 120) * 1000);
});

waitAll().then(() => {
  clearInterval(progress);
  process.stderr.write('\n');
  const elapsed = (Date.now() - startWall) / 1000;
  const ok2 = results.filter((r) => r.p2_code === 200).length;
  const ok8 = results.filter((r) => r.p8_code === 200).length;
  const errs = results.filter((r) => r.p8_code !== 200 || r.p2_code !== 200);
  const lat = results.map((r) => r.p2_ms).sort((a, b) => a - b);
  const p = (q) => (lat.length ? lat[Math.min(Math.floor(lat.length * q), lat.length - 1)] : null);

  const summary = {
    target_rate: RATE, duration_s: DURATION,
    launched, settled: results.length, elapsed_s: +elapsed.toFixed(2),
    actual_rate: +(results.length / elapsed).toFixed(2),
    pacs008_ok: ok8, pacs002_ok: ok2,
    http_errors: errs.length,
    error_sample: errs.slice(0, 5),
    ingest_p2_ms: { p50: p(0.5), p95: p(0.95), p99: p(0.99), max: p(1) },
  };
  fs.writeFileSync(OUT, JSON.stringify({ summary, results }, null, 0));
  console.log(`  actual ${summary.actual_rate} txn/s over ${summary.elapsed_s}s  ` +
              `ingest p2 p50=${summary.ingest_p2_ms.p50}ms p95=${summary.ingest_p2_ms.p95}ms  ` +
              `httpErrors=${summary.http_errors}`);
  console.log(`  -> ${OUT}`);
  process.exit(0);
});
