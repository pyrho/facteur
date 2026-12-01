// run.js -- boots fengari (Lua 5.3 VM) and executes harness.lua, which loads
// the real addon files against a strict WoW API stub.
const fs = require('fs');
const path = require('path');
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require('fengari');

const addonDir = process.argv[2];
const harnessPath = process.argv[3];
const files = [
  'Core/Core.lua',
  'Data/Professions.lua',
  'Data/Prices.lua',
  'Logic/Alts.lua',
  'Logic/Gold.lua',
  'Logic/Transfers.lua',
  'Logic/Scan.lua',
  'Logic/Disenchant.lua',
  'Logic/Judge.lua',
  'Logic/Syndicator.lua',
  'Logic/Mail.lua',
  'Logic/Debug.lua',
  'UI/Eui.lua',
  'UI/Skin.lua',
  'UI/Vendor.lua',
  'UI/Settings.lua',
  'UI/DebugMenu.lua',
  'UI/Tabs.lua',
  'UI/Main.lua',
  'UI/GoldGraph.lua',
  'UI/Minimap.lua',
  'UI/Tooltip.lua',
].map((rel) => ({
  name: rel,
  code: fs.readFileSync(path.join(addonDir, rel), 'utf8'),
}));

const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);

// Push the file list as a Lua table into the global FILES.
lua.lua_newtable(L);
files.forEach((f, i) => {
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
for (const rel of ['Media/FacteurIcon32.tga', 'Media/FacteurIcon64.tga', 'Media/FacteurMark16-white.tga']) {
  let hex = null;
  try { hex = fs.readFileSync(path.join(addonDir, rel)).toString('hex'); } catch (e) { hex = null; }
  if (hex === null) continue;
  lua.lua_pushstring(L, to_luastring(hex));
  lua.lua_setfield(L, -2, to_luastring(rel));
}
lua.lua_setglobal(L, to_luastring('MEDIA_HEX'));
lua.lua_pushstring(L, to_luastring(addonDir));
lua.lua_setglobal(L, to_luastring('ADDON_DIR'));

const harnessPaths = process.argv.slice(3);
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
