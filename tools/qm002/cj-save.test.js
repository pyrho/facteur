// cj-save.test.js -- QM-002: cj-save.js must read the same record whatever order the game writes
// the fields in. No dependencies:   node tools/qm002/cj-save.test.js [CraftersJournal.lua ...]
// Extra file arguments (e.g. the live save and its .bak) are parsed and must agree on packed/time/v.
'use strict';
const fs = require('fs');
const { readTrack, newestTrack } = require('./cj-save');

let pass = 0, fail = 0;
function check(name, cond, detail) {
  if (cond) { pass++; console.log('PASS  ' + name); }
  else { fail++; console.log('FAIL  ' + name + (detail !== undefined ? '  :: ' + JSON.stringify(detail) : '')); }
}

// as written in the file (Lua escapes: \" and \\), and what it must decode to
const PACKED = ';2318:20:1560:?=3;2589:1:22:?=1000000;99:1:5:\\"x{}\\\\y=7;';
const PACKED_DECODED = ';2318:20:1560:?=3;2589:1:22:?=1000000;99:1:5:"x{}\\y=7;';
const field = {
  packed: `["packed"] = "${PACKED}",`,
  time: '["time"] = 1795899123,',
  v: '["v"] = 3,',
};
function perms(a) { return a.length < 2 ? [a] : a.flatMap((x, i) => perms([...a.slice(0, i), ...a.slice(i + 1)]).map((p) => [x, ...p])); }
function save(order, nl, house = 'gm14-Alliance', extra = '') {
  const rec = order.map((k) => field[k]).join(nl) + (extra ? nl + extra : '');
  return ['CraftersJournalDB = {', '["track"] = {', `["${house}"] = {`, rec, '},', '},', '["earnHidden"] = {', '},', '}', ''].join(nl);
}

// the regex the three scripts used before: only matches packed, time, v
const legacy = (text) => /\["([^"]+)"\] = \{\n\["packed"\] = "((?:[^"\\]|\\.)*)",\n\["time"\] = (\d+),\n\["v"\] = (\d+)/.test(text.replace(/\r/g, ''));

let legacyHits = 0;
for (const nl of ['\n', '\r\n']) {
  for (const order of perms(['packed', 'time', 'v'])) {
    const text = save(order, nl);
    const label = `${order.join(',')} ${nl === '\n' ? 'LF' : 'CRLF'}`;
    const recs = readTrack(text);
    check(`order ${label}: one record`, recs.length === 1, recs.length);
    const r = recs[0] || {};
    check(`order ${label}: packed/time/v read by name`, r.packed === PACKED_DECODED && r.time === 1795899123 && r.v === 3, { time: r.time, v: r.v, packedOk: r.packed === PACKED_DECODED });
    check(`order ${label}: field order reported as written`, JSON.stringify(r.order) === JSON.stringify(order), r.order);
    if (legacy(text)) legacyHits++;
  }
}
check('the OLD regex only ever matched packed,time,v (2 of 12 variants: LF + CRLF)', legacyHits === 2, legacyHits);

{ // extra fields, nested tables, comments, strings that look like structure
  const extra = '["note"] = "}, [\\"track\\"] = { fake",' + '\n["deep"] = { { 1, 2 }, ["x"] = { ["packed"] = "NOT THIS ONE", ["time"] = 1 } }, -- trailing } comment "';
  const text = save(['time', 'packed', 'v'], '\n', 'gm14-Alliance', extra);
  const r = readTrack(text);
  check('extra/nested fields and brace-looking strings do not confuse the reader', r.length === 1 && r[0].packed === PACKED_DECODED && r[0].time === 1795899123 && r[0].v === 3, r);
}
{ // other top-level tables mentioning "track" are skipped; the real one still found
  const text = 'CraftersJournalDB = {\n["scans"] = {\n["track"] = {\n["bogus"] = { ["packed"] = "x", ["time"] = 5 },\n},\n},\n["track"] = {\n["gm14-Alliance"] = {\n["v"] = 3,\n["packed"] = ";1:1:1:?=1;",\n["time"] = 42,\n},\n},\n}\n';
  const r = readTrack(text);
  check('only CraftersJournalDB.track is read (a nested "track" elsewhere is ignored)', r.length === 1 && r[0].key === 'gm14-Alliance' && r[0].time === 42, r);
}
{ // two houses, different field order each; newest wins
  const t = 'CraftersJournalDB = {\n["track"] = {\n["gm14-Alliance"] = {\n["packed"] = ";1:1:1:?=1;",\n["time"] = 100,\n["v"] = 3,\n},\n["gm15-Horde"] = {\n["v"] = 3,\n["time"] = 200,\n["packed"] = ";2:1:2:?=1;",\n},\n},\n}\n';
  const { all, rec } = newestTrack(t);
  check('two houses written in different orders: both read, newest picked', all.length === 2 && rec && rec.key === 'gm15-Horde' && rec.packed === ';2:1:2:?=1;', all.map((x) => x.key));
}
{ // incomplete record is reported but not picked
  const t = 'CraftersJournalDB = {\n["track"] = {\n["gm14-Alliance"] = {\n["v"] = 3,\n},\n["gm9-Alliance"] = {\n["time"] = 7,\n["packed"] = ";3:1:3:?=1;",\n},\n},\n}\n';
  const recs = readTrack(t);
  const { rec } = newestTrack(t);
  check('record without packed/time is returned undefined and never picked', recs.length === 2 && recs[0].packed === undefined && rec && rec.key === 'gm9-Alliance', recs);
}
{
  let threw = false; try { readTrack('nothing here'); } catch { threw = true; }
  check('a file with no CraftersJournalDB table throws (not an empty result)', threw);
  threw = false; try { readTrack('CraftersJournalDB = {\n["track"] = {\n["a"] = {\n["packed"] = "unterminated,\n}'); } catch { threw = true; }
  check('a truncated file throws (not a silent empty result)', threw);
}

// real files given on the command line
const files = process.argv.slice(2);
const seen = [];
for (const f of files) {
  const text = fs.readFileSync(f, 'utf8');
  const { all, rec } = newestTrack(text);
  check(`${f}: track record found`, !!rec, all.length);
  if (rec) {
    console.log(`      ${rec.key} v${rec.v} time ${rec.time} packed ${rec.packed.length} bytes, field order ${rec.order.join(',')}`);
    seen.push(rec);
  }
}
if (seen.length > 1) {
  const a = seen[0];
  check(`all ${seen.length} real files carry the same scan (key, time, v, packed)`, seen.every((r) => r.key === a.key && r.time === a.time && r.v === a.v && r.packed === a.packed));
  const orders = new Set(seen.map((r) => r.order.join(',')));
  console.log(`      distinct field orders among the real files: ${[...orders].join(' | ')}`);
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
