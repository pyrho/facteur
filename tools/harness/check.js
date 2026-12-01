// check.js -- the first thing to run on any change. Per file, in the WoW dialect:
//   1. parse as Lua 5.1 (luaparse);
//   2. count Lua 5.1 compile limits with upvalues.js: <= 60 upvalues per function, <= 200 active locals.
// fengari (the suite VM) is Lua 5.3 and never trips either limit, so a green suite proves neither:
// a 62-upvalue Main:Build once passed every suite and killed /fac in the client (QM-009 / QM-011).
// The counter proves itself first: upvalues-synth.lua (60 ok, 61 over, pass-through, shadowing, globals)
// must give its known answers or this script fails before it looks at a single addon file.
const fs = require('fs');
const path = require('path');
const luaparse = require('luaparse');
const upv = require('./upvalues');

const root = process.argv[2];
let bad = 0, good = 0, worstFile = '', worst = 0;

const selfProblems = upv.selftest();
if (selfProblems.length) {
  bad++;
  console.log('FAIL  upvalue counter selftest :: ' + selfProblems.join('; '));
} else {
  console.log('OK    upvalue counter selftest (ok60=60 bad61=61 outer=3 inner=3 shadow=1/2 globals=0 method=0)');
}

// Deploy rollback folders (deploy.sh writes backups/installed-<suffix>/ inside
// the install) and scratch work are not shipped code: a gate run against the
// INSTALL must not parse the old bytes that live there, or it certifies a tree
// nobody is running (QM-068).
const SKIP_DIRS = new Set(['backups', 'scratch']);
function walk(dir) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) {
      if (!SKIP_DIRS.has(e.name) && !e.name.includes('.bak')) walk(p);
    } else if (e.name.endsWith('.lua') && !e.name.includes('.bak')) {
      const rel = path.relative(root, p);
      const src = fs.readFileSync(p, 'utf8');
      try {
        luaparse.parse(src, { luaVersion: '5.1' });
      } catch (err) {
        bad++;
        console.log('FAIL  ' + rel + '  :: ' + err.message);
        return;
      }
      const a = upv.analyze(src);
      const j = upv.judge(a);
      const tag = `upvalues max=${j.max}/${upv.LIMIT_UPVALUES}, locals max=${a.maxLocals}/${upv.LIMIT_LOCALS}`;
      if (j.fail) {
        bad++;
        const w = j.over[0];
        const where = w ? ` :: function at line ${w.line} has ${w.n} upvalues (upvalue #${upv.LIMIT_UPVALUES + 1} is '${w.order[upv.LIMIT_UPVALUES].name}' first used on line ${w.order[upv.LIMIT_UPVALUES].line})` : ` :: ${a.maxLocals} active locals at line ${a.maxLocalsLine}`;
        console.log('FAIL  ' + rel + '  (' + tag + ')' + where);
      } else {
        good++;
        console.log((j.warn ? 'WARN  ' : 'OK    ') + rel + '  (' + tag + ')' + (j.warn ? ' over the ' + upv.TARGET_UPVALUES + ' target' : ''));
      }
      if (j.max > worst) { worst = j.max; worstFile = rel; }
    }
  }
}
walk(root);
console.log(`\n${good} ok, ${bad} failed; highest upvalue count in any function: ${worst} (${worstFile}; limit ${upv.LIMIT_UPVALUES}, target ${upv.TARGET_UPVALUES})`);
process.exit(bad ? 1 : 0);
