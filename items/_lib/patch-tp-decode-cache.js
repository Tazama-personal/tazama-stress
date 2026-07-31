#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
//
// Memoize protobuf decode in frms-coe-lib's addOneGetAll / getMemberValues.
//
// WHY -------------------------------------------------------------------------
// TP's fan-in keeps one Valkey SET per transaction (`${tenantId}:${transactionId}`)
// and calls addOneGetAll() once per inbound rule result. addOneGetAll does
// MULTI[SADD, SMEMBERS] and then FRMSMessage.decode() + toObject() on EVERY member
// returned. On the Nth rule result that is N decodes, so for 34 rules the
// transaction pays Sum(1..34) = 595 decode+toObject calls. Quadratic in rule count.
//
// Because the key is a SET, the member bytes already decoded on call N-1 are the
// exact same bytes on call N. Decoding them again is pure waste. This patch caches
// decode+toObject keyed by the member's raw bytes, turning 595 decodes into 34
// decodes plus 561 map hits.
//
// The results are byte-identical, so this changes NO behaviour: same objects, same
// order, same aggregation, same typology gating, same garbage collection. It is a
// pure CPU reduction, which is what matters because .32 is the CPU wall (14% idle,
// run queue 53) and TP is its largest single consumer at 297%.
//
// A deliberately-rejected alternative: gate on SCARD and skip aggregation until all
// rules arrive. That would be a bigger win but is NOT equivalent -- typologies have
// different rule counts, so a small typology that is already complete would be
// delayed until every other rule landed. Correctness/semantics change, so not done.
//
// USAGE ----------------------------------------------------------------------
//   node patch-tp-decode-cache.js <path-to-redis.js>
// Writes <path>.orig once as a backup. Idempotent: refuses to double-patch.
// To roll back: restore the .orig, or simply recreate the container (the patch
// lives in the container's writable layer, not the image).

const fs = require('fs');

const target = process.argv[2];
if (!target) {
  console.error('usage: patch-tp-decode-cache.js <path-to-compiled-redis.js>');
  process.exit(2);
}

let src = fs.readFileSync(target, 'utf8');

if (src.includes('__frmsDecodeCache')) {
  console.error('ALREADY PATCHED - refusing to patch twice');
  process.exit(3);
}

// The compiled protobuf import identifier varies by build (protobuf_1.default,
// FRMSMessage, etc). Discover it from the decode call itself rather than assuming.
const decodeCall = src.match(/([A-Za-z_$][\w$.]*)\.decode\(member\)/);
if (!decodeCall) {
  console.error('FAILED: could not find a `.decode(member)` call - build layout changed, aborting');
  process.exit(4);
}
const pb = decodeCall[1];
console.log(`detected protobuf accessor: ${pb}`);

// 1. Inject the bounded cache + memoized decoder at module scope, right after the
//    last require/import line so it is defined before the class body runs.
const helper = `
// --- injected by patch-tp-decode-cache.js -----------------------------------
// Bounded memo for protobuf decode+toObject, keyed by raw member bytes. Members of a
// Valkey SET are immutable, so identical bytes always decode to an identical object.
//
// IMPORTANT (correctness): the original code returned a FRESHLY built object on every
// call, so any caller was free to mutate it. Returning the cached object directly
// would let a mutation leak into every later transaction that shares those bytes.
// We therefore structuredClone() on each hit. That is still far cheaper than
// protobuf decode + toObject, and preserves the original aliasing semantics exactly.
// Set FRMS_DECODE_CACHE_CLONE=0 to skip cloning (faster, but only safe if no consumer
// mutates the returned objects -- verified true for typology-processor 3.0.0, whose
// ruleResultAggregation() shallow-copies each entry via {...r} before use).
const __frmsDecodeCacheMax = Number(process.env.FRMS_DECODE_CACHE_MAX || 20000);
const __frmsDecodeCacheClone = process.env.FRMS_DECODE_CACHE_CLONE !== '0';
const __frmsDecodeCache = new Map();
function __frmsDecodeMember(member) {
  // latin1 gives a 1:1 byte->char mapping and is far cheaper than a crypto hash.
  const k = Buffer.isBuffer(member) ? member.toString('latin1') : Buffer.from(member).toString('latin1');
  let hit = __frmsDecodeCache.get(k);
  if (hit === undefined) {
    hit = ${pb}.toObject(${pb}.decode(member));
    if (__frmsDecodeCache.size >= __frmsDecodeCacheMax) {
      // cheap FIFO eviction: drop the oldest insertion
      const oldest = __frmsDecodeCache.keys().next().value;
      if (oldest !== undefined) __frmsDecodeCache.delete(oldest);
    }
    __frmsDecodeCache.set(k, hit);
  }
  return __frmsDecodeCacheClone ? structuredClone(hit) : hit;
}
// --- end injected -----------------------------------------------------------
`;

const requireLines = [...src.matchAll(/^(?:const|var|let)\s+.*require\(.*\);\s*$/gm)];
if (!requireLines.length) {
  console.error('FAILED: no require() lines found to anchor the injection');
  process.exit(5);
}
const last = requireLines[requireLines.length - 1];
const at = last.index + last[0].length;
src = src.slice(0, at) + '\n' + helper + src.slice(at);

// 2. Replace every decode+toObject member mapping with the memoized call.
//    Matches the compiled two-statement arrow body, tolerating whitespace.
const bodyRe = new RegExp(
  String.raw`\(\s*member\s*\)\s*=>\s*\{\s*const\s+decodedMember\s*=\s*` +
    pb.replace(/[.$]/g, (c) => '\\' + c) +
    String.raw`\.decode\(\s*member\s*\)\s*;\s*return\s+` +
    pb.replace(/[.$]/g, (c) => '\\' + c) +
    String.raw`\.toObject\(\s*decodedMember\s*\)\s*;\s*\}`,
  'g',
);

const before = (src.match(bodyRe) || []).length;
if (before === 0) {
  console.error('FAILED: found no decode+toObject member mappings to replace - aborting without writing');
  process.exit(6);
}
src = src.replace(bodyRe, '(member) => __frmsDecodeMember(member)');

if (!fs.existsSync(target + '.orig')) {
  fs.copyFileSync(target, target + '.orig');
  console.log(`backup written: ${target}.orig`);
}
fs.writeFileSync(target, src);
console.log(`PATCHED ${before} decode site(s) in ${target}`);

// 3. Syntax-check what we just wrote. A broken file would crashloop the container.
try {
  new (require('module').wrap ? Function : Function)(fs.readFileSync(target, 'utf8'));
  console.log('syntax check: OK');
} catch (e) {
  fs.copyFileSync(target + '.orig', target);
  console.error('SYNTAX ERROR - reverted from backup:', e.message);
  process.exit(7);
}
