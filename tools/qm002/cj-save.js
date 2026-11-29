// cj-save.js -- QM-002: read the `track` records out of CraftersJournal.lua (the SavedVariables
// file) WITHOUT assuming anything about key order, line ends or extra fields.
//
// Why this exists: the game re-serialises that file in hash order every time it writes it, so the
// same scan comes out as { packed, time, v } one session and { v, time, packed } the next (seen on
// the player's own save, same scan time 1795899123). A regex that hard-codes the order stops matching
// the live file the moment the client rewrites it. This is a small Lua-table reader instead.
//
//   const { readTrack } = require('./cj-save');
//   readTrack(text) -> [{ key: 'gm14-Alliance', packed: '...', time: 1795899123, v: 3, order: ['v','time','packed'] }, ...]
//
// Only CraftersJournalDB.track is parsed; every other top-level value is skipped (bracket-matched,
// string-aware), so unrelated tables cannot break it. Records without a string `packed` and a
// numeric `time` are returned with those fields undefined -- callers decide what to do with them.
'use strict';

const ESC = { a: '\x07', b: '\b', f: '\f', n: '\n', r: '\r', t: '\t', v: '\v', '\\': '\\', '"': '"', "'": "'", '\n': '\n' };

class Reader {
  constructor(s) { this.s = s; this.i = 0; }
  fail(msg) { throw new Error(`CraftersJournal.lua: ${msg} at offset ${this.i} (line ${this.s.slice(0, this.i).split('\n').length})`); }
  ws() {
    const s = this.s;
    for (;;) {
      const c = s[this.i];
      if (c === ' ' || c === '\t' || c === '\r' || c === '\n') { this.i++; continue; }
      if (c === '-' && s[this.i + 1] === '-') {            // -- comment (WoW writes `-- [1]` markers)
        const nl = s.indexOf('\n', this.i);
        this.i = nl < 0 ? s.length : nl + 1;
        continue;
      }
      return;
    }
  }
  eat(ch) { this.ws(); if (this.s[this.i] !== ch) this.fail(`expected '${ch}' got '${this.s[this.i]}'`); this.i++; }
  peek() { this.ws(); return this.s[this.i]; }
  str() {                                                   // "..." with Lua escapes; i is on the opening quote
    const s = this.s, q = s[this.i++];
    let out = '';
    for (;;) {
      const c = s[this.i++];
      if (c === undefined) this.fail('unterminated string');
      if (c === q) return out;
      if (c !== '\\') { out += c; continue; }
      const e = s[this.i++];
      if (e >= '0' && e <= '9') {                           // \ddd (up to 3 digits)
        let d = e;
        while (d.length < 3 && s[this.i] >= '0' && s[this.i] <= '9') d += s[this.i++];
        out += String.fromCharCode(Number(d));
      } else if (e === 'x') {                               // \xHH (not Lua 5.1, harmless)
        out += String.fromCharCode(parseInt(s.substr(this.i, 2), 16)); this.i += 2;
      } else if (e === '\r' && s[this.i] === '\n') { this.i++; out += '\n'; }
      else if (e in ESC) out += ESC[e];
      else this.fail(`bad escape \\${e}`);
    }
  }
  key() {                                                   // ["name"] | [123] | bare_identifier ; then '='
    this.ws();
    let k;
    if (this.s[this.i] === '[') {
      this.i++; this.ws();
      k = (this.s[this.i] === '"' || this.s[this.i] === "'") ? this.str() : this.num();
      this.eat(']');
    } else {
      const m = /^[A-Za-z_][A-Za-z0-9_]*/.exec(this.s.slice(this.i, this.i + 80));
      if (!m) this.fail('expected a table key');
      k = m[0]; this.i += k.length;
    }
    this.eat('=');
    return k;
  }
  num() {
    this.ws();
    const m = /^-?(?:inf|nan|0[xX][0-9a-fA-F]+|\d+(?:\.\d*)?(?:[eE][+-]?\d+)?|\.\d+)/.exec(this.s.slice(this.i, this.i + 40));
    if (!m) this.fail('expected a number');
    this.i += m[0].length;
    return Number(m[0].replace(/^(-?)inf$/, '$1Infinity'));
  }
  value() {
    const c = this.peek();
    if (c === '{') return this.table();
    if (c === '"' || c === "'") return this.str();
    const m = /^(true|false|nil)\b/.exec(this.s.slice(this.i, this.i + 6));
    if (m) { this.i += m[0].length; return m[0] === 'true' ? true : m[0] === 'false' ? false : null; }
    return this.num();
  }
  table() {                                                 // returns { keys: [...in file order], map: Map }
    this.eat('{');
    const keys = [], map = new Map();
    let n = 0;
    for (;;) {
      const c = this.peek();
      if (c === '}') { this.i++; return { keys, map }; }
      if (c === undefined) this.fail('unterminated table');
      let k;
      const save = this.i;
      const lookahead = /^(?:\[|[A-Za-z_][A-Za-z0-9_]*\s*=)/.test(this.s.slice(this.i, this.i + 40));
      if (lookahead) {
        // `[...]` is either a key or (never in SavedVariables) an expression; treat as key
        try { k = this.key(); } catch (e) { this.i = save; throw e; }
      } else { k = ++n; }
      const v = this.value();
      keys.push(k); map.set(k, v);
      const d = this.peek();
      if (d === ',' || d === ';') this.i++;
    }
  }
  skip() {                                                  // skip one value without building it
    const c = this.peek();
    if (c !== '{') { this.value(); return; }
    let depth = 0;
    for (;;) {
      const ch = this.s[this.i];
      if (ch === undefined) this.fail('unterminated table while skipping');
      if (ch === '"' || ch === "'") { this.str(); continue; }
      if (ch === '-' && this.s[this.i + 1] === '-') { this.ws(); continue; }
      this.i++;
      if (ch === '{') depth++;
      else if (ch === '}' && --depth === 0) return;
    }
  }
}

function readTrack(text) {
  const root = /(?:^|\n)\s*CraftersJournalDB\s*=\s*\{/.exec(text);
  if (!root) throw new Error('CraftersJournal.lua: no CraftersJournalDB table');
  const r = new Reader(text);
  r.i = root.index + root[0].length - 1;                    // on the '{'
  r.eat('{');
  const out = [];
  for (;;) {
    const c = r.peek();
    if (c === '}' || c === undefined) return out;
    const k = r.key();
    if (k !== 'track') { r.skip(); const d = r.peek(); if (d === ',' || d === ';') r.i++; continue; }
    const houses = r.table();
    for (const house of houses.keys) {
      const rec = houses.map.get(house);
      if (!rec || !rec.map) continue;
      const g = (name) => rec.map.get(name);
      out.push({
        key: String(house),
        packed: typeof g('packed') === 'string' ? g('packed') : undefined,
        time: typeof g('time') === 'number' ? g('time') : undefined,
        v: typeof g('v') === 'number' ? g('v') : undefined,
        order: rec.keys.map(String),
      });
    }
    return out;
  }
}

// The record the tools use: the newest scan that actually has a packed string and a time.
function newestTrack(text) {
  const all = readTrack(text).filter((r) => r.packed !== undefined && r.time !== undefined);
  all.sort((a, b) => b.time - a.time);
  return { all, rec: all[0] };
}

module.exports = { readTrack, newestTrack };
