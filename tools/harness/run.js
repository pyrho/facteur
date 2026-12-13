// run.js -- boots fengari (Lua 5.3 VM) and executes harness.lua, which loads
// the real addon files against a strict WoW API stub.
const fs = require('fs');
const path = require('path');
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require('fengari');

const argv = process.argv.slice(2).filter((a) => a !== '--trace-load');
const traceFlag = process.argv.includes('--trace-load');
const onlyLoad = (process.env.LOAD || '').trim();
const addonDir = argv[0];
const files = [
  'Core/Core.lua',
  'Core/Rules.lua',
  'Data/Professions.lua',
  'Data/Prices.lua',
  'Logic/Alts.lua',
  'Logic/Gold.lua',
  'Logic/Credits.lua',
  'Logic/Scan.lua',
  'Logic/Equip.lua',
  'Logic/Disenchant.lua',
  'Logic/Judge.lua',
  'Logic/Why.lua',
  'Logic/Syndicator.lua',
  'Logic/Mail.lua',
  'Logic/Recipes.lua',
  'Logic/Orders.lua',
  'Logic/Digest.lua',
  'Logic/ItemIndex.lua',
  'Logic/Market.lua',
  'Logic/Posting.lua',
  'Logic/Buy.lua',
  'Logic/Auctionator.lua',
  'Logic/Debug.lua',
  'UI/Eui.lua',
  'UI/Skin.lua',
  'UI/Vendor.lua',
  'UI/Auction.lua',
  'UI/Bank.lua',
  'UI/Orders.lua',
  'UI/Stock.lua',
  'UI/Settings.lua',
  'UI/DebugMenu.lua',
  'UI/Tabs.lua',
  'UI/Main.lua',
  'UI/Minimap.lua',
  'UI/Tooltip.lua',
].map((rel) => ({
  name: rel,
  code: fs.readFileSync(path.join(addonDir, rel), 'utf8'),
}));

// ---------------------------------------------------------------- QM-086
// The list above, the shipped manifest and the run must agree. A funnel handed
// a SHORT list loads every file it was given, prints nothing, and the suite
// reads a nil module three hundred checks later -- exactly the shape that
// looked like "four files were skipped". They were never handed in: the run
// used a frozen copy of this file that predates them. The .toc is the only
// source of truth for what ships, so compare against it BEFORE loading, and
// refuse the run by name when they disagree.
const norm = (rel) => String(rel).replace(/\\/g, '/').replace(/^\.\//, '');

function readToc(dir) {
  let tocs;
  try {
    tocs = fs.readdirSync(dir).filter((n) => /\.toc$/i.test(n));
  } catch (e) {
    return { error: 'cannot read the addon dir ' + dir + ': ' + e.message };
  }
  if (tocs.length === 0) return { entries: null };
  if (tocs.length > 1) return { error: 'more than one .toc in ' + dir + ': ' + tocs.join(', ') };
  const text = fs.readFileSync(path.join(dir, tocs[0]), 'utf8');
  const entries = text
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l !== '' && !l.startsWith('#'))
    .map(norm);
  return { toc: tocs[0], entries };
}

let selected = files;
const trace = traceFlag || onlyLoad !== '';

if (onlyLoad) {
  // LOAD=<file> -- load ONE shipped file and trace it, the QM-085 hand-check
  // turned into a flag: the rest of the list is named, never silently dropped.
  const want = norm(onlyLoad);
  selected = files.filter((f) => {
    const n = norm(f.name);
    return n === want || n.endsWith('/' + want);
  });
  for (const f of files) {
    if (!selected.includes(f)) console.log('skipped ' + f.name + ' -> not selected by LOAD=' + onlyLoad);
  }
  if (selected.length === 0) {
    console.error('RUN error: LOAD=' + onlyLoad + ' matches none of the ' + files.length + ' files in the list');
    process.exit(1);
  }
  console.log('LOAD=' + onlyLoad + ': ' + selected.length + ' file(s) selected, trace-load on');
} else {
  const manifest = readToc(addonDir);
  if (manifest.error) {
    console.error('RUN error: ' + manifest.error);
    process.exit(1);
  }
  if (manifest.entries) {
    const listed = files.map((f) => norm(f.name));
    const missing = manifest.entries.filter((e) => !listed.includes(e));
    const extra = listed.filter((n) => !manifest.entries.includes(n));
    if (missing.length || extra.length) {
      console.error('RUN error: the file list and ' + manifest.toc + ' disagree');
      if (missing.length) console.error('  never loaded (' + missing.length + '): ' + missing.join(', '));
      if (extra.length) console.error('  loaded but not shipped (' + extra.length + '): ' + extra.join(', '));
      process.exit(1);
    }
    console.log('toc coverage: ' + manifest.entries.length + '/' + manifest.entries.length
      + ' files in ' + manifest.toc + ' handed to the funnel');
  } else {
    console.log('toc coverage: no .toc in ' + addonDir + ' -- manifest check skipped');
  }
}

if (trace) {
  console.log('trace-load: ' + selected.length + ' file(s) handed in, in order:');
  selected.forEach((f, i) => {
    console.log('  ' + String(i + 1).padStart(2) + '. ' + norm(f.name) + ' (' + Buffer.byteLength(f.code, 'utf8') + ' bytes)');
  });
}

const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);

// Push the file list as a Lua table into the global FILES.
lua.lua_newtable(L);
selected.forEach((f, i) => {
  lua.lua_newtable(L);
  lua.lua_pushstring(L, to_luastring('name'));
  lua.lua_pushstring(L, to_luastring(f.name));
  lua.lua_settable(L, -3);
  lua.lua_pushstring(L, to_luastring('code'));
  lua.lua_pushstring(L, to_luastring(f.code));
  lua.lua_settable(L, -3);
  lua.lua_rawseti(L, -2, i + 1);
});
lua.lua_setglobal(L, to_luastring('FILES'));

// QM-056: a suite that pins the SHIPPED TREE needs two things fengari cannot
// reach on its own -- it has no io.open, and a .tga is not Lua.
//   SRC_TEXT   every text file under the addon dir (lua, toc, xml), relative
//              name + content, so "no Blizzard icon path anywhere in src/"
//              can be asserted over the whole tree and not just the 21 files
//              above;
//   MEDIA_HEX  the bytes of the shipped textures, hex-encoded (a JS string of
//              raw bytes would be mangled by fengari's UTF-8 conversion). The
//              suite parses the TGA header itself; a file that is missing is
//              simply absent from the table, and the suite fails by name
//              instead of crashing here.
const TEXT_EXT = new Set(['.lua', '.toc', '.xml']);
const srcText = [];
(function walk(dir, prefix) {
  for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
    const rel = prefix ? prefix + '/' + ent.name : ent.name;
    const full = path.join(dir, ent.name);
    if (ent.isDirectory()) { walk(full, rel); continue; }
    if (!TEXT_EXT.has(path.extname(ent.name).toLowerCase())) continue;
    srcText.push({ name: rel, code: fs.readFileSync(full, 'utf8') });
  }
})(addonDir, '');

lua.lua_newtable(L);
srcText.forEach((f, i) => {
  lua.lua_newtable(L);
  lua.lua_pushstring(L, to_luastring('name'));
  lua.lua_pushstring(L, to_luastring(f.name));
  lua.lua_settable(L, -3);
  lua.lua_pushstring(L, to_luastring('code'));
  lua.lua_pushstring(L, to_luastring(f.code));
  lua.lua_settable(L, -3);
  lua.lua_rawseti(L, -2, i + 1);
});
lua.lua_setglobal(L, to_luastring('SRC_TEXT'));

lua.lua_newtable(L);
for (const rel of ['Media/FacteurIcon128.tga', 'Media/FacteurIcon64.tga']) {
  let hex = null;
  try { hex = fs.readFileSync(path.join(addonDir, rel)).toString('hex'); } catch (e) { hex = null; }
  if (hex === null) continue;
  lua.lua_pushstring(L, to_luastring(hex));
  lua.lua_setfield(L, -2, to_luastring(rel));
}
lua.lua_setglobal(L, to_luastring('MEDIA_HEX'));

// QM-202: FIXTURES -- the harness's own data chunks. fengari has no io.open, so
// a suite's corpus under <harness dir>/fixtures/ is unreachable unless the
// runner hands it over the same way it hands over SRC_TEXT. Additive: a suite
// that never reads FIXTURES is untouched, and a missing directory is an empty
// table (the suite fails by name, like MEDIA_HEX).
const fixturesDir = path.resolve(path.dirname(argv[1] || '.'), 'fixtures');
const fixtures = [];
try {
  for (const ent of fs.readdirSync(fixturesDir, { withFileTypes: true })) {
    if (!ent.isFile() || !/\.lua$/i.test(ent.name)) continue;
    fixtures.push({ name: ent.name,
      code: fs.readFileSync(path.join(fixturesDir, ent.name), 'utf8') });
  }
} catch (e) { /* no fixtures dir: the suite says so by name */ }
lua.lua_newtable(L);
fixtures.forEach((f) => {
  lua.lua_pushstring(L, to_luastring(f.code));
  lua.lua_setfield(L, -2, to_luastring(f.name));
});
lua.lua_setglobal(L, to_luastring('FIXTURES'));

lua.lua_pushstring(L, to_luastring(addonDir));
lua.lua_setglobal(L, to_luastring('ADDON_DIR'));
lua.lua_pushboolean(L, trace ? 1 : 0);
lua.lua_setglobal(L, to_luastring('TRACE_LOAD'));

const harnessPaths = argv.slice(1);
for (const h of harnessPaths) {
  const harness = fs.readFileSync(h, 'utf8');
  if (lauxlib.luaL_dostring(L, to_luastring(harness)) !== lua.LUA_OK) {
    console.error('harness load error (' + h + '): ' + to_jsstring(lua.lua_tostring(L, -1)));
    process.exit(2);
  }
}

// RUN(FILES)
lua.lua_getglobal(L, to_luastring('RUN'));
lua.lua_getglobal(L, to_luastring('FILES'));
if (lua.lua_pcall(L, 1, 0, 0) !== lua.LUA_OK) {
  console.error('RUN error: ' + to_jsstring(lua.lua_tostring(L, -1)));
  process.exit(1);
}

// QM-085: a module that threw while it was being loaded is a FAILED RUN. The
// loader printed `LOAD error: <file>: <why>` by name; this is the half that
// makes it exit non-zero, so countall.sh's TOTAL cannot be green while a file
// never loaded -- even when every remaining check happened to pass.
lua.lua_getglobal(L, to_luastring('LOAD_FAIL_COUNT'));
const loadFails = Number(lua.lua_tonumber(L, -1)) || 0;
lua.lua_pop(L, 1);
if (loadFails > 0) {
  console.error('RUN error: ' + loadFails + ' file(s) failed to load');
  process.exit(1);
}
