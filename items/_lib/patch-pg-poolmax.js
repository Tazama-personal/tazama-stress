#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
//
// Bound the node-postgres connection pool.
//
// WHY -------------------------------------------------------------------------
// frms-coe-lib constructs every pool as `new Pool(conf)` with no `max`
// (src/builders/{configuration,rawHistory,eventHistory,evaluation}Builder.ts),
// so node-postgres applies its default of 10 connections PER POOL. Each rule
// opens three pools -- configuration, event_history, raw_history -- so 30 per
// rule, 990 across the 33-rule tier, before TMS/ED/TP/TADP/EF and their worker
// clusters are counted. TP is clustered to 8 workers, each with its own pools.
//
// Measured on this rig at 72 txn/s, sampling pg_stat_activity every 5 s:
//
//   00:43:16 |  10 conns |  1 active |   1 idle
//   00:43:28 | 602 conns |  3 active | 581 idle   <-- max_connections was 600
//   00:43:34 | 148 conns |  2 active | 138 idle
//
// 581 of 602 connections idle while three did work. Idle connections time out
// after 10 s, so every rate stage that follows a drain starts with a thundering
// herd, hits the ceiling, and services take `too many clients`. Raising
// max_connections to 1000 did not fix it -- TP alone then logged 635 of them.
// The demand is unbounded, so the ceiling is the wrong end to adjust.
//
// Peak CONCURRENT demand is what a pool needs to cover, and that measured 3-9.
// PG_POOL_MAX=4 per pool gives the rule tier 12 each (396 total) and TP 128,
// which fits inside 600 with room, while still being ~15x measured concurrency.
//
// WHY A SHIM ------------------------------------------------------------------
// The proper fix is a `max` in frms-coe-lib's builders, which means republishing
// the library and rebuilding all 33 rule images plus the core services. This
// wraps the Pool constructor in the container's writable layer instead, so the
// hypothesis can be tested in minutes and reverted by recreating the container.
// If it holds, do it properly upstream.
//
// SAFETY ----------------------------------------------------------------------
//  * Only sets `max` when the caller did not specify one, so an explicit choice
//    upstream always wins.
//  * PG_POOL_MAX=0 disables the shim entirely.
//  * Any failure inside the wrapper leaves pg untouched.
//  * Idempotent, backs up to .orig, and `node --check`s the result.
//
// USAGE -----------------------------------------------------------------------
//   node patch-pg-poolmax.js /path/to/node_modules/pg/lib/index.js

const fs = require('fs');

const target = process.argv[2];
if (!target) {
  console.error('usage: patch-pg-poolmax.js <path-to-pg/lib/index.js>');
  process.exit(2);
}

const src = fs.readFileSync(target, 'utf8');
if (src.includes('__pgPoolMaxPatch')) {
  console.error('ALREADY PATCHED - refusing to patch twice');
  process.exit(3);
}

const shim = `
/* __pgPoolMaxPatch: added by patch-pg-poolmax.js -- see tazama-stress/items/_lib/ */
;(function __pgPoolMaxPatch() {
  try {
    var _m = module.exports;
    var _Pool = _m && _m.Pool;
    if (!_Pool || _Pool.__pgPoolMaxed) return;

    var MAXCONN = Number(process.env.PG_POOL_MAX || 4);
    if (!MAXCONN || MAXCONN < 1) return;

    function BoundedPool(config) {
      // Only fill in a max the caller left unset -- an explicit upstream choice wins.
      if (config && typeof config === 'object' && config.max == null) {
        config = Object.assign({}, config, { max: MAXCONN });
      } else if (config == null) {
        config = { max: MAXCONN };
      }
      return new _Pool(config);
    }
    BoundedPool.prototype = _Pool.prototype;
    BoundedPool.__pgPoolMaxed = true;

    Object.defineProperty(_m, 'Pool', {
      value: BoundedPool, writable: true, enumerable: true, configurable: true,
    });
  } catch (_outer) {
    /* leave pg untouched on any failure */
  }
})();
`;

if (!fs.existsSync(target + '.orig')) {
  fs.copyFileSync(target, target + '.orig');
  console.log('backup written: ' + target + '.orig');
}

fs.writeFileSync(target, src + '\n' + shim);

try {
  require('child_process').execFileSync(process.execPath, ['--check', target]);
  console.log('PATCHED + syntax OK: ' + target);
} catch (e) {
  fs.copyFileSync(target + '.orig', target);
  console.error('SYNTAX ERROR - reverted from backup');
  process.exit(7);
}
