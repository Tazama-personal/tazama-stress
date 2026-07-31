#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
//
// Auto-name parameterized SELECTs so node-postgres uses NAMED prepared statements
// and Postgres stops re-planning identical SQL on every execution.
//
// WHY -------------------------------------------------------------------------
// The deployed rules call `databaseManager._rawHistory.query(queryString, [...])`
// -- the POSITIONAL form, which node-postgres sends as an unnamed statement, so the
// plan is thrown away and rebuilt every single call. Measured on the real deployed
// rule-074 query against live data (raw_history, ~285k pacs008 rows):
//
//                planning     execution
//   unnamed       0.874 ms     0.706 ms
//   prepared      0.303 ms     0.200 ms
//
// Planning alone drops ~0.57 ms per query. With ~34 rule queries per transaction
// that is ~19 ms of Postgres CPU per transaction, ~160% of a core at 84 txn/s --
// roughly half of everything Postgres is doing.
//
// WHY A WRAPPER, NOT 33 EDITS -------------------------------------------------
// Each rule ships its SQL in its own `rule/lib/rule-XXX.js`, so the per-rule fix
// described in CONTINUE.md would mean 33 separate multiline edits with balanced-paren
// rewriting. Wrapping Pool.prototype.query once is a single, uniform change that also
// covers frms-coe-lib's builder queries, and is trivial to reverse.
//
// SAFETY --------------------------------------------------------------------
//  * Only rewrites the (text, values) form where text is a parameterized SELECT/WITH.
//    INSERT/UPDATE and non-parameterized SQL are left completely alone.
//  * Names are derived from a SHA1 of the SQL text, so distinct SQL can never collide
//    onto one name (which would make Postgres error).
//  * A text is only named from its SECOND sighting onward, so one-off/dynamic SQL
//    never consumes a prepared-statement slot.
//  * Total distinct names is capped (PG_AUTONAME_MAX, default 200) so a pathological
//    caller cannot exhaust server memory.
//  * Any unexpected error inside the wrapper falls through to the original query.
//  * Idempotent, keeps a .orig backup, and `node --check`s the result.
//
// KNOWN RISK ----------------------------------------------------------------
// Prepared statements can use a GENERIC plan, which for skewed parameter
// distributions may be worse than a per-call custom plan. Postgres' default
// plan_cache_mode=auto only adopts a generic plan when it does not look worse, so the
// risk is bounded -- but this MUST be measured, and rolled back if latency regresses.
// Rollback: restore the .orig, or just recreate the container (the patch lives in the
// container's writable layer, not the image).
//
// USAGE ---------------------------------------------------------------------
//   node patch-pg-autoname.js /path/to/node_modules/pg/lib/index.js

const fs = require('fs');

const target = process.argv[2];
if (!target) {
  console.error('usage: patch-pg-autoname.js <path-to-pg/lib/index.js>');
  process.exit(2);
}

let src = fs.readFileSync(target, 'utf8');
if (src.includes('__pgAutoNamePatch')) {
  console.error('ALREADY PATCHED - refusing to patch twice');
  process.exit(3);
}

const shim = `
/* __pgAutoNamePatch: added by patch-pg-autoname.js -- see tazama-stress/items/_lib/ */
;(function __pgAutoNamePatch() {
  try {
    var _m = module.exports;
    var _Pool = _m && _m.Pool;
    if (!_Pool || !_Pool.prototype || _Pool.prototype.__pgAutoNamed) return;

    var crypto = require('crypto');
    var MAX_NAMED = Number(process.env.PG_AUTONAME_MAX || 200);
    var ENABLED = process.env.PG_AUTONAME !== '0';
    if (!ENABLED) return;

    var seen = new Map();   // sql text -> { n: sightings, name: string|null }
    var assigned = 0;
    var _origQuery = _Pool.prototype.query;

    _Pool.prototype.query = function (config, values, cb) {
      try {
        // Only the positional (text, values) form. Anything else is untouched.
        if (typeof config === 'string' && Array.isArray(values)) {
          var text = config;
          // Parameterized read-only statements only.
          if (text.indexOf('$1') !== -1 && /^\\s*(WITH|SELECT)\\b/i.test(text)) {
            var e = seen.get(text);
            if (!e) { e = { n: 0, name: null }; seen.set(text, e); }
            e.n++;
            // Name from the 2nd sighting on: SQL seen once may be dynamic.
            if (!e.name && e.n >= 2 && assigned < MAX_NAMED) {
              e.name = 'an_' + crypto.createHash('sha1').update(text).digest('hex').slice(0, 24);
              assigned++;
            }
            if (e.name) {
              return _origQuery.call(this, { name: e.name, text: text, values: values }, cb);
            }
          }
        }
      } catch (_err) {
        /* never break the query path */
      }
      return _origQuery.call(this, config, values, cb);
    };

    _Pool.prototype.__pgAutoNamed = true;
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
