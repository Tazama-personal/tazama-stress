#!/usr/bin/env node
/* SPDX-License-Identifier: Apache-2.0
 * Pre-generate ISO20022 pacs.008/pacs.002 payload pairs for Newman load testing.
 *
 * WHY: Tazama's Postman collection builds each message inside a 2982-line
 * pre-request script that runs on EVERY iteration. Under load that JS execution
 * becomes load-generator CPU cost and pollutes the measurement. We run the
 * platform's OWN utils library once, up front, so payloads are byte-identical
 * to what the official collection produces -- then feed them to Newman as flat
 * iteration data.
 *
 * Usage: node generate-payloads.js <count> <outfile.json> [--hot-accounts N]
 */
const fs = require('fs');
const path = require('path');

const LIB = process.env.TAZAMA_UTILS_LIB ||
  '/home/sohaib/Documents/frms/postman/Tazama-Postman-Global-Pre-Request.js';

const count = parseInt(process.argv[2] || '100', 10);
const outfile = process.argv[3] || 'payloads.json';
const hotIdx = process.argv.indexOf('--hot-accounts');
const hotAccounts = hotIdx > -1 ? parseInt(process.argv[hotIdx + 1], 10) : 0;

// ---- Stub the Postman `pm` sandbox the utils library expects -----------------
const envValues = {
  activePain001: 'false',
  hasuraUrl: 'http://10.10.80.32:6100',
  hasuraPassword: 'password',
  db_raw_history: 'transactionHistory',
  db_event_history: 'event_history',
  db_event_history_entity: 'entity',
  db_event_history_account_holder: 'account_holder',
  db_event_history_account: 'account',
  db_event_history_transaction: 'transaction',
  db_event_history_condition: 'condition',
  db_raw_history_pain001: 'pain001',
  db_raw_history_pain013: 'pain013',
  db_raw_history_pacs008: 'pacs008',
  db_raw_history_pacs002: 'pacs002',
};
const globalStore = {};
const pm = {
  environment: { get: (k) => envValues[k], set: (k, v) => { envValues[k] = v; } },
  globals: {
    get: (k) => globalStore[k],
    set: (k, v) => { globalStore[k] = v; },
    unset: (k) => { delete globalStore[k]; },
    clear: () => { for (const k of Object.keys(globalStore)) delete globalStore[k]; },
  },
  variables: { set: (k, v) => { globalStore[k] = v; }, get: (k) => globalStore[k] },
};

// The library is a bare script (not a module): eval it with `pm` + require in scope.
const src = fs.readFileSync(LIB, 'utf8');
const sandboxRequire = (m) => require(m); // resolved from loadgen/node_modules
let utils;
// Silence the library's DEBUG console spam during bulk generation.
const realLog = console.log; const realErr = console.error;
console.log = () => {}; console.error = () => {};
try {
  // eslint-disable-next-line no-new-func
  utils = new Function('pm', 'require', src + '\n; return utils;')(pm, sandboxRequire);
} finally {
  console.log = realLog; console.error = realErr;
}
utils.setPm(pm);

// ---- Generate ---------------------------------------------------------------
// A pool of reused debtor/creditor accounts models REAL traffic, where rules
// find transaction history to scan. Fully-random accounts (hotAccounts=0) make
// history-scanning rules take their cheapest path and UNDERSTATE rule cost.
const pool = [];
for (let i = 0; i < hotAccounts; i++) {
  pool.push({
    dbtrId: utils.createISOUUID(), dbtrAcctId: utils.createISOUUID(),
    cdtrId: utils.createISOUUID(), cdtrAcctId: utils.createISOUUID(),
  });
}

const rows = [];
for (let i = 0; i < count; i++) {
  pm.globals.clear();
  let set;
  console.log = () => {}; console.error = () => {};
  try {
    if (hotAccounts > 0) {
      const p = pool[i % pool.length];
      set = utils.createTransactionSetInMemory(
        null, null, null, null,
        p.dbtrId, p.dbtrAcctId, null,
        p.cdtrId, p.cdtrAcctId, null);
    } else {
      set = utils.createTransactionSetInMemory();
    }
  } finally { console.log = realLog; console.error = realErr; }

  rows.push({
    seq: i,
    msgIdPacs008: pm.globals.get('messageIdPacs008'),
    msgIdPacs002: pm.globals.get('messageIdPacs002'),
    endToEndId: pm.globals.get('endToEndId'),
    // Stored as STRINGS so Newman injects them raw into the request body.
    pacs008: typeof set.pacs008 === 'string' ? set.pacs008 : JSON.stringify(set.pacs008),
    pacs002: typeof set.pacs002 === 'string' ? set.pacs002 : JSON.stringify(set.pacs002),
  });
  if ((i + 1) % 500 === 0) process.stderr.write(`  generated ${i + 1}/${count}\n`);
}

fs.writeFileSync(outfile, JSON.stringify(rows));
const bytes = fs.statSync(outfile).size;
realLog(`OK  ${rows.length} payload pairs -> ${outfile}  (${(bytes / 1048576).toFixed(1)} MiB)`);
realLog(`    hotAccounts=${hotAccounts || 'off (all-random accounts)'}`);
realLog(`    sample msgIdPacs002=${rows[0].msgIdPacs002}`);
