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
