// cj-verdicts.js -- QM-002: Quartermaster's AH-vs-vendor verdicts on the player's REAL
// Crafter's Journal save (WTF/.../SavedVariables/CraftersJournal.lua, ~3 MB).
//
//   node cj-verdicts.js <AddonDir> <CraftersJournal.lua> <AddOnsDir> [itemID:count[:classID] ...]   (classID default 7 = Trade Good, which never gets a vendor verdict; 15 = plain loot)
//
// 1. Independent parse (cj-save.js: a plain-JS Lua-table reader, field order irrelevant) of the last scan -> cheapest unit
//    buyout per item. Quartermaster's own Prices.lua (Lua VM, the real file) must agree on
//    EVERY item, or the run exits 1.
// 2. For the listed items (default: a spread of real ones) prints Judge:Verdict on a
//    synthetic bag entry: CJ min unit, net after the 5% cut, vendor value, verdict.
//    Vendor value is CJ's own shipped ES.Data.SellPrices (what CJ falls back to when
//    GetItemInfo is not cached) -- NOT read from the live client.
const fs = require('fs');
const path = require('path');
const { newestTrack } = require('./cj-save');
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require('fengari');

const [addonDir, svPath, addonsDir, ...argItems] = process.argv.slice(2);
if (!addonDir || !svPath || !addonsDir) {
  console.error('usage: node cj-verdicts.js <AddonDir> <CraftersJournal.lua> <AddOnsDir> [itemID:count[:classID] ...]   (classID default 7 = Trade Good, which never gets a vendor verdict; 15 = plain loot)');
  process.exit(2);
}

// ---------------------------------------------------------------- independent parse (JS)
// One record per house key under CraftersJournalDB.track: ["gm14-Alliance"] = { packed, time, v }.
// The game writes those three fields in HASH ORDER and the order changes between writes (the live
// file and its .bak have been seen as packed,time,v and v,time,packed with the same scan), so they
// are read BY NAME by cj-save.js, never by position.
const svText = fs.readFileSync(svPath, 'utf8');   // the Lua VM below gets this original text
const { all: records, rec } = newestTrack(svText);
if (records.length === 0) { console.error('no track record (packed + time) found in ' + svPath); process.exit(2); }
{
  const st = fs.statSync(svPath);
  const sha = require('crypto').createHash('sha256').update(fs.readFileSync(svPath)).digest('hex').slice(0, 12);
  console.log(`save file     : ${st.size} bytes, sha256 ${sha}, modified ${st.mtime.toISOString()}`);
}
console.log(`track records : ${records.map((r) => `${r.key} (v${r.v}, time ${r.time}, ${r.packed.length} bytes, fields ${r.order.join(',')})`).join('; ')}`);

const jsMin = new Map();   // id -> { min, auctions, sigs }
let sigCount = 0;
for (const m of rec.packed.matchAll(/;(\d+):(\d+):(\d+):[^;=]*=(\d+)/g)) {
  const id = Number(m[1]), count = Number(m[2]), buyout = Number(m[3]), packedN = Number(m[4]);
  if (!(count > 0 && buyout > 0)) continue;
  sigCount++;
  const unit = buyout / count;
  // CJ's AddAuction packs "auctions per time-left bucket" into one number: c1 + c2*1e3 + c3*1e6 + c4*1e9
  let rest = packedN, auctions = 0;
  for (let b = 3; b >= 0; b--) { const base = 10 ** (3 * b); const c = Math.floor(rest / base); rest -= c * base; auctions += c; }
  const e = jsMin.get(id);
  if (!e) jsMin.set(id, { min: unit, sigs: 1, auctions });
  else { if (unit < e.min) e.min = unit; e.sigs++; e.auctions += auctions; }
}
console.log(`independent   : ${jsMin.size} priced items from ${sigCount} listings (signatures)`);

// ---------------------------------------------------------------- names + vendor prices
function readAll(dir, pattern) {
  const out = [];
  (function walk(d) {
    for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, e.name);
      if (e.isDirectory()) walk(p); else if (pattern.test(e.name)) out.push(p);
    }
  })(dir);
  return out;
}
const names = new Map();
for (const f of readAll(path.join(addonsDir, 'GoldwrightData_Names_enUS'), /^Names\.lua$/)) {
  for (const m of fs.readFileSync(f, 'utf8').matchAll(/^\[(\d+)\]="((?:[^"\\]|\\.)*)"/gm)) names.set(Number(m[1]), m[2]);
}
const sell = new Map();
for (const f of readAll(path.join(addonsDir, 'CraftersJournal', 'Data'), /\.lua$/)) {
  for (const m of fs.readFileSync(f, 'utf8').matchAll(/ES\.Data\.SellPrices\[(\d+)\]\s*=\s*(\d+)/g)) sell.set(Number(m[1]), Number(m[2]));
}
console.log(`names         : ${names.size} (GoldwrightData_Names_enUS);  vendor prices: ${sell.size} (CJ Data/*.lua SellPrices)`);

// ---------------------------------------------------------------- Lua VM with the real save + real addon files
const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);
function dostring(code, label) {
  if (lauxlib.luaL_dostring(L, to_luastring(code)) !== lua.LUA_OK) {
    console.error(label + ': ' + to_jsstring(lua.lua_tostring(L, -1)));
    process.exit(1);
  }
}
dostring(`
unpack = unpack or table.unpack
time = os.time
SlashCmdList = {}
UIParent = {}
function CreateFrame() return { RegisterEvent = function() end, SetScript = function() end } end
function UnitName() return "Brinwen" end
function UnitClass() return "Paladin", "PALADIN" end
`, 'stub');
const t0 = Date.now();
dostring(svText, 'CraftersJournalDB');
console.log(`lua parse     : CraftersJournalDB loaded in ${Date.now() - t0} ms`);

dostring('ns = {}', 'ns');
for (const rel of ['Core/Core.lua', 'Data/Professions.lua', 'Data/Prices.lua', 'Logic/Alts.lua', 'Logic/Judge.lua']) {
  const code = fs.readFileSync(path.join(addonDir, rel), 'utf8');
  if (lauxlib.luaL_loadbuffer(L, to_luastring(code), null, to_luastring('@' + rel)) !== lua.LUA_OK) {
    console.error('load ' + rel + ': ' + to_jsstring(lua.lua_tostring(L, -1)));
    process.exit(1);
  }
  lua.lua_pushstring(L, to_luastring('Quartermaster'));
  lua.lua_getglobal(L, to_luastring('ns'));
  if (lua.lua_pcall(L, 2, 0, 0) !== lua.LUA_OK) {
    console.error('run ' + rel + ': ' + to_jsstring(lua.lua_tostring(L, -1)));
    process.exit(1);
  }
}

// 1. every item: Lua Prices.Unit must equal the independent JS minimum (rounded like Prices.Unit)
let mismatches = 0;
const ids = [...jsMin.keys()];
dostring(`__ids = { ${ids.join(',')} }; __out = {}
local P = Quartermaster.Prices
for i, id in ipairs(__ids) do __out[i] = tostring(P.Unit(id)) end
__joined = table.concat(__out, ',')`, 'unit-all');
lua.lua_getglobal(L, to_luastring('__joined'));
const luaUnits = to_jsstring(lua.lua_tostring(L, -1)).split(',');
lua.lua_pop(L, 1);
ids.forEach((id, i) => {
  const want = Math.floor(jsMin.get(id).min + 0.5);
  if (Number(luaUnits[i]) !== want) {
    if (mismatches < 10) console.log(`  MISMATCH ${id}: Prices.Unit=${luaUnits[i]} independent=${want}`);
    mismatches++;
  }
});
dostring(`__covered = Quartermaster.Prices.Covered()`, 'covered');
lua.lua_getglobal(L, to_luastring('__covered'));
const covered = lua.lua_tonumber(L, -1);
lua.lua_pop(L, 1);
console.log(`cross-check   : Prices.Covered()=${covered} vs independent ${jsMin.size}; per-item mismatches ${mismatches}/${ids.length}`);

// 1b. bulk: every priced item that also has a vendor price, as a 1-stack and a 20-stack, once as
//     a Trade Good (class 7: never "vendor") and once as plain loot (class 15). Judge:Verdict
//     must agree with an independent JS statement of the same rule on all of them.
const AH_CUT = 0.95, MIN_NET = 1000, VENDOR_RATIO = 2, TRADE_GOODS = 7; // ratio 2: matches Prices.lua (user decision 2026-11-29)
function expectedVerdict(id, count, classID) {
  const e = jsMin.get(id);
  const vend = (sell.get(id) || 0) * count;
  if (e) {
    const net = Math.floor(Math.floor(e.min + 0.5) * count * AH_CUT);
    if (net >= MIN_NET && !(vend > 0 && net < vend * VENDOR_RATIO)) return 'auction';
  }
  return vend > 0 && classID !== TRADE_GOODS ? 'vendor' : 'look';
}
{
  const both = ids.filter((id) => sell.has(id));
  dostring(`
local ns = Quartermaster
ns.db.roles = {}; ns.db.overrides = {}
local out, n = {}, 0
local sell = { ${both.map((id) => `[${id}]=${sell.get(id)}`).join(',')} }
for _, id in ipairs({ ${both.join(',')} }) do
  for _, count in ipairs({ 1, 20 }) do
    for _, class in ipairs({ 7, 15 }) do
      local v = ns.Judge:Verdict({ itemID = id, count = count, sellPrice = sell[id], classID = class,
        subclassID = 99, bound = false, noValue = false })
      n = n + 1
      out[n] = id .. ':' .. count .. ':' .. class .. ':' .. v
    end
  end
end
__bulk = table.concat(out, ';')`, 'bulk');
  lua.lua_getglobal(L, to_luastring('__bulk'));
  const bulk = to_jsstring(lua.lua_tostring(L, -1)).split(';');
  lua.lua_pop(L, 1);
  let disagree = 0;
  const tally = { auction: 0, vendor: 0, look: 0 };
  for (const item of bulk) {
    const [id, count, cls, verdict] = item.split(':');
    tally[verdict] = (tally[verdict] || 0) + 1;
    const want = expectedVerdict(Number(id), Number(count), Number(cls));
    if (want !== verdict) {
      if (disagree < 10) console.log(`  DISAGREE ${id} x${count} class ${cls}: Judge=${verdict} independent=${want}`);
      disagree++;
    }
  }
  console.log(`bulk verdicts : ${bulk.length} (${both.length} items x 2 stacks x 2 classes) -> auction ${tally.auction}, vendor ${tally.vendor}, look ${tally.look}; disagreements ${disagree}`);
  mismatches += disagree;
}

// 2. verdicts for chosen real items
const defaults = [2589, 2318, 2770, 2592, 4306, 2447, 765, 2459, 6361, 3464, 7005, 3030];
const wanted = (argItems.length ? argItems : defaults.map(String)).map((s) => {
  const [id, n, cls] = s.split(":").map(Number);
  return { id, count: n || 20, cls: cls || 7 };
});
console.log('\nitem                                  id      stack cls  CJ min/unit   AH net     vendor   verdict  reason');
const rows = [];
for (const w of wanted) {
  const entry = `{ itemID = ${w.id}, count = ${w.count}, sellPrice = ${sell.get(w.id) || 0}, classID = ${w.cls}, subclassID = 99, bound = false, noValue = false }`;
  dostring(`
local ns = Quartermaster
ns.db.roles = {}
ns.db.overrides = {}
local entry = ${entry}
local worth, net, vendor = ns.Prices:Compare(entry)
local verdict, reason = ns.Judge:Verdict(entry)
__row = table.concat({ tostring(ns.Prices.Unit(entry.itemID)), tostring(net), tostring(vendor), tostring(worth), verdict, reason or '' }, '|')`, 'verdict');
  lua.lua_getglobal(L, to_luastring('__row'));
  const [unit, net, vendor, worth, verdict, reason] = to_jsstring(lua.lua_tostring(L, -1)).split('|');
  lua.lua_pop(L, 1);
  // independent expectation for the same rule (5% cut, >=10s net, >=3x vendor), in plain JS
  const ok = expectedVerdict(w.id, w.count, w.cls) === verdict;
  rows.push({ id: w.id, ok });
  console.log(`${(names.get(w.id) || '?').padEnd(36)} ${String(w.id).padEnd(7)} ${String(w.count).padStart(5)} c${String(w.cls).padEnd(2)} ${String(unit).padStart(9)}c ${String(net).padStart(8)}c ${String(vendor).padStart(8)}c  ${verdict.padEnd(8)} ${reason}${ok ? '' : '   <-- DISAGREES with independent rule'}`);
}
const bad = rows.filter((r) => !r.ok).length;
console.log(`\nverdict vs independent rule: ${rows.length - bad}/${rows.length} agree`);
process.exit(mismatches || bad ? 1 : 0);
