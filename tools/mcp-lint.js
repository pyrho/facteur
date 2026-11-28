// tools/mcp-lint.js -- run hated-wow-mcp's wow_lua_lint over src/Quartermaster
// against the WoW Forever (16001) index and save the raw tool output.
//
//   node tools/mcp-lint.js            -> notes/lint-forever.txt
//
// Why this exists: inside a Hermes session the MCP server confines `path` to the
// AddOns folder of the first install it detects (the _retail_ one), so absolute
// repo paths are refused. This script starts its OWN server process with
// WOW_ADDON_PATH pointed at ./src, so the config.yaml entry is left alone.
// Read-only: nothing is written to the game install or the MCP package dir.
//
// Override the npx location with HATED_WOW_NPX if the Hermes tools dir moves.
const { spawn } = require('child_process');
const fs = require('fs');
const path = require('path');

const root = path.resolve(__dirname, '..');
const srcRoot = path.join(root, 'src');
const outFile = path.join(root, 'notes', 'lint-forever.txt');
const npx = process.env.HATED_WOW_NPX ||
  'C:\\Users\\black\\AppData\\Local\\hermes\\tools\\npm-12.2.2-win32-x64\\npx.cmd';

function walk(dir, acc) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) walk(p, acc);
    else if (e.name.endsWith('.lua')) acc.push(p);
  }
  return acc;
}
const files = walk(path.join(srcRoot, 'Quartermaster'), []).sort();

const child = spawn('"' + npx + '"', ['-y', 'hated-wow-mcp'], {
  shell: true,
  env: Object.assign({}, process.env, {
    WOW_ADDON_PATH: srcRoot,
    WOW_DEFAULT_FLAVOR: 'forever',
  }),
});

let buf = '';
let nextId = 1;
const pending = new Map();
const send = (obj) => child.stdin.write(JSON.stringify(obj) + '\n');
const rpc = (method, params) =>
  new Promise((resolve, reject) => {
    const id = nextId++;
    pending.set(id, { resolve, reject });
    send({ jsonrpc: '2.0', id, method, params });
  });

child.stdout.on('data', (d) => {
  buf += d.toString();
  let i;
  while ((i = buf.indexOf('\n')) >= 0) {
    const line = buf.slice(0, i).trim();
    buf = buf.slice(i + 1);
    if (!line.startsWith('{')) continue;
    let msg;
    try { msg = JSON.parse(line); } catch (e) { continue; }
    const p = pending.get(msg.id);
    if (p) { pending.delete(msg.id); msg.error ? p.reject(new Error(JSON.stringify(msg.error))) : p.resolve(msg.result); }
  }
});
child.stderr.on('data', () => {});

(async () => {
  const timer = setTimeout(() => { console.error('timeout'); child.kill(); process.exit(2); }, 240000);
  await rpc('initialize', {
    protocolVersion: '2024-11-05', capabilities: {},
    clientInfo: { name: 'qm-lint', version: '1' },
  });
  send({ jsonrpc: '2.0', method: 'notifications/initialized' });

  const out = [];
  out.push('# wow_lua_lint, flavor=forever, WOW_ADDON_PATH=' + srcRoot);
  out.push('# files: ' + files.length);
  for (const f of files) {
    const rel = path.relative(srcRoot, f).split(path.sep).join('/');
    const res = await rpc('tools/call', {
      name: 'wow_lua_lint',
      arguments: { path: rel, flavor: 'forever' },
    });
    const text = (res.content || []).map((c) => c.text || '').join('\n');
    out.push('\n===== ' + rel + (res.isError ? '  (tool error)' : '') + ' =====\n' + text);
  }
  clearTimeout(timer);
  fs.mkdirSync(path.dirname(outFile), { recursive: true });
  fs.writeFileSync(outFile, out.join('\n') + '\n', 'utf8');
  console.log('wrote ' + outFile + ' (' + files.length + ' files)');
  child.kill();
  process.exit(0);
})().catch((e) => { console.error('failed:', e.message); child.kill(); process.exit(1); });
