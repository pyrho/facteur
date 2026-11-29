// upvalues.js -- Lua 5.1 compile-limit counter for the Quartermaster harness (QM-009 round 2 / QM-011).
//
// WHY: the client compiles Lua 5.1; fengari (the harness VM) is Lua 5.3 and has no such limits, so a
// 100%-green suite once shipped a UI file that failed to compile in the game ("function at line 1824 has
// more than 60 upvalues"). luaparse parses the syntax but checks no limits. This does.
//
// MODEL (Lua 5.1 lparser.c / lvm limits):
//   * LUAI_MAXUPVALUES = 60: a function may reference at most 60 DISTINCT variables declared in enclosing
//     functions. A nested closure that uses a chunk local makes EVERY function between it and the
//     declaring function carry that upvalue too (pass-through). Each identifier is resolved to its
//     declaring variable, so a shadowed name is a different variable and the same name declared in two
//     scopes counts twice. Globals are not upvalues.
//   * LUAI_MAXVARS = 200: active locals in one function at one time (params, `self`, locals; every for loop
//     also holds 3 hidden slots).
//
// USE:  node upvalues.js [--limit N] [--target N] [--top K] [--trace] file.lua ...   (exit 1 on any FAIL)
//       node upvalues.js --selftest      (known-answer file must give 60/61/3/1/2 -- see SELFTEST below)
// As a module: require("./upvalues").analyze(src) -> { rows, maxLocals, maxLocalsLine }, .selftest().
"use strict";
const fs = require("fs");
const path = require("path");
const luaparse = require("luaparse");

const LIMIT_UPVALUES = 60;
const LIMIT_LOCALS = 200;
const TARGET_UPVALUES = 40; // "comfortably under": one more feature must not re-land us at the wall

function analyze(src) {
  const ast = luaparse.parse(src, { luaVersion: "5.1", locations: true, comments: false });
  const globals = new Map(); // name -> reads+writes of names that are not locals anywhere
  const funcs = [];
  const mkFunc = (parent, line, endLine) => {
    const f = { parent, line, endLine, upvals: new Map(), order: [], maxLocals: 0, maxLocalsLine: line };
    funcs.push(f);
    return f;
  };
  const chunk = mkFunc(null, 1, 0);
  const mkScope = (parent, func) => ({ vars: new Map(), hidden: 0, parent, func });
  const active = (scope) => {
    let n = 0;
    for (let t = scope; t && t.func === scope.func; t = t.parent) n += t.vars.size + t.hidden;
    return n;
  };
  const noteLocals = (scope, line) => {
    const n = active(scope);
    if (n > scope.func.maxLocals) { scope.func.maxLocals = n; scope.func.maxLocalsLine = line; }
  };
  const declare = (scope, name, line) => {
    scope.vars.set(name, { name, func: scope.func, line });
    noteLocals(scope, line);
  };
  const ref = (scope, name, cur, line) => {
    for (let s = scope; s; s = s.parent) {
      const v = s.vars.get(name);
      if (!v) continue;
      if (v.func !== cur) {
        for (let f = cur; f && f !== v.func; f = f.parent) {
          if (!f.upvals.has(v)) { f.upvals.set(v, v.name); f.order.push({ name: v.name, line }); }
        }
      }
      return;
    }
    globals.set(name, (globals.get(name) || 0) + 1); // not a local anywhere: a global read/write
  };
  function block(stmts, scope, cur) { for (const s of stmts) stmt(s, scope, cur); }
  function fn(node, scope, cur, selfParam) {
    const f = mkFunc(cur, node.loc.start.line, node.loc.end.line);
    const s = mkScope(scope, f);
    if (selfParam) declare(s, "self", node.loc.start.line);
    for (const p of node.parameters) if (p.type === "Identifier") declare(s, p.name, node.loc.start.line);
    block(node.body, s, f);
  }
  function stmt(n, scope, cur) {
    switch (n.type) {
      case "LocalStatement":
        n.init.forEach((e) => expr(e, scope, cur));
        n.variables.forEach((v) => declare(scope, v.name, n.loc.start.line));
        break;
      case "FunctionDeclaration":
        if (n.isLocal && n.identifier) {
          declare(scope, n.identifier.name, n.loc.start.line);
          fn(n, scope, cur, false);
        } else {
          let selfParam = false;
          if (n.identifier) {
            expr(n.identifier, scope, cur);
            if (n.identifier.type === "MemberExpression" && n.identifier.indexer === ":") selfParam = true;
          }
          fn(n, scope, cur, selfParam);
        }
        break;
      case "AssignmentStatement":
        n.variables.forEach((e) => expr(e, scope, cur));
        n.init.forEach((e) => expr(e, scope, cur));
        break;
      case "CallStatement": expr(n.expression, scope, cur); break;
      case "ReturnStatement": n.arguments.forEach((e) => expr(e, scope, cur)); break;
      case "BreakStatement": case "GotoStatement": case "LabelStatement": break;
      case "DoStatement": block(n.body, mkScope(scope, cur), cur); break;
      case "WhileStatement": expr(n.condition, scope, cur); block(n.body, mkScope(scope, cur), cur); break;
      case "RepeatStatement": {
        const s = mkScope(scope, cur);
        block(n.body, s, cur);
        expr(n.condition, s, cur);
        break;
      }
      case "IfStatement":
        for (const c of n.clauses) {
          if (c.condition) expr(c.condition, scope, cur);
          block(c.body, mkScope(scope, cur), cur);
        }
        break;
      case "ForNumericStatement": {
        expr(n.start, scope, cur); expr(n.end, scope, cur); if (n.step) expr(n.step, scope, cur);
        const s = mkScope(scope, cur);
        s.hidden = 3; // (for index) (for limit) (for step)
        declare(s, n.variable.name, n.loc.start.line);
        block(n.body, s, cur);
        break;
      }
      case "ForGenericStatement": {
        n.iterators.forEach((e) => expr(e, scope, cur));
        const s = mkScope(scope, cur);
        s.hidden = 3; // (for generator) (for state) (for control)
        n.variables.forEach((v) => declare(s, v.name, n.loc.start.line));
        block(n.body, s, cur);
        break;
      }
      default: throw new Error("unhandled stmt " + n.type);
    }
  }
  function expr(n, scope, cur) {
    if (!n) return;
    switch (n.type) {
      case "Identifier": ref(scope, n.name, cur, n.loc.start.line); break;
      case "StringLiteral": case "NumericLiteral": case "BooleanLiteral": case "NilLiteral": case "VarargLiteral": break;
      case "FunctionDeclaration": fn(n, scope, cur, false); break;
      case "MemberExpression": expr(n.base, scope, cur); break;
      case "IndexExpression": expr(n.base, scope, cur); expr(n.index, scope, cur); break;
      case "CallExpression": expr(n.base, scope, cur); n.arguments.forEach((e) => expr(e, scope, cur)); break;
      case "StringCallExpression": expr(n.base, scope, cur); break;
      case "TableCallExpression": expr(n.base, scope, cur); expr(n.arguments, scope, cur); break;
      case "BinaryExpression": case "LogicalExpression": expr(n.left, scope, cur); expr(n.right, scope, cur); break;
      case "UnaryExpression": expr(n.argument, scope, cur); break;
      case "TableConstructorExpression":
        for (const f of n.fields) {
          if (f.type === "TableKey") { expr(f.key, scope, cur); expr(f.value, scope, cur); }
          else expr(f.value, scope, cur);
        }
        break;
      case "ParenthesizedExpression": expr(n.expression, scope, cur); break;
      default: throw new Error("unhandled expr " + n.type);
    }
  }
  block(ast.body, mkScope(null, chunk), chunk);
  const rows = funcs.filter((f) => f.parent).map((f) => ({
    line: f.line, end: f.endLine, n: f.upvals.size, order: f.order,
    maxLocals: f.maxLocals, maxLocalsLine: f.maxLocalsLine,
  }));
  rows.sort((a, b) => b.n - a.n);
  const worst = funcs.reduce((a, f) => (f.maxLocals > a.maxLocals ? f : a), chunk);
  return { rows, maxLocals: worst.maxLocals, maxLocalsLine: worst.maxLocalsLine, chunkLocals: chunk.maxLocals, globals };
}

// Judge one analysis. fail = real compile errors in Lua 5.1; warn = over the "comfortably under" target.
function judge(a, opt) {
  const limit = (opt && opt.limit) || LIMIT_UPVALUES;
  const target = (opt && opt.target) || TARGET_UPVALUES;
  const over = a.rows.filter((r) => r.n > limit);
  const overLocals = a.maxLocals > LIMIT_LOCALS;
  const max = a.rows.length ? a.rows[0].n : 0;
  return { over, overLocals, max, fail: over.length > 0 || overLocals, warn: max > target };
}

// Known answers (upvalues-synth.lua). If the counter cannot reproduce them it is not evidence of anything.
// outer/inner: a pass-through function carries what its closure uses. shadowouter/shadowinner: a local that
// shadows a chunk local is NOT an upvalue of its own function, only of the closure (a2 passes through).
const SELFTEST = { ok60: 60, bad61: 61, outer: 3, inner: 3, shadowouter: 1, shadowinner: 2, globals: 0, method: 0 };
function selftest(synthPath) {
  const src = fs.readFileSync(synthPath || path.join(__dirname, "upvalues-synth.lua"), "utf8");
  const a = analyze(src);
  const byLine = {};
  for (const r of a.rows) byLine[r.line] = r.n;
  // lines of each probe function in upvalues-synth.lua (search for the marker comment "-- probe: <name>")
  const lines = src.split("\n");
  const problems = [];
  for (const [name, want] of Object.entries(SELFTEST)) {
    const i = lines.findIndex((l) => l.includes("-- probe: " + name));
    if (i < 0) { problems.push(name + ": marker missing"); continue; }
    const got = byLine[i + 2]; // function header is on the line after the marker
    if (got !== want) problems.push(`${name}: want ${want} got ${got}`);
  }
  const j = judge(a);
  if (!j.fail) problems.push("the 61-upvalue probe did not FAIL");
  return problems;
}

module.exports = { analyze, judge, selftest, LIMIT_UPVALUES, LIMIT_LOCALS, TARGET_UPVALUES };

if (require.main === module) {
  const av = process.argv.slice(2);
  let limit = LIMIT_UPVALUES, target = TARGET_UPVALUES, top = 3, trace = false, names = false, showGlobals = false, self = false;
  const files = [];
  for (let i = 0; i < av.length; i++) {
    if (av[i] === "--limit") limit = parseInt(av[++i], 10);
    else if (av[i] === "--target") target = parseInt(av[++i], 10);
    else if (av[i] === "--top") top = parseInt(av[++i], 10);
    else if (av[i] === "--trace") trace = true;
    else if (av[i] === "--names") names = true;
    else if (av[i] === "--globals") showGlobals = true;
    else if (av[i] === "--selftest") self = true;
    else files.push(av[i]);
  }
  let anyFail = false;
  if (self) {
    const p = selftest();
    console.log(p.length ? "FAIL selftest: " + p.join("; ") : "ok   selftest: ok60=60 bad61=61 outer=3 inner=3 shadowouter=1 shadowinner=2 globals=0 method=0");
    if (p.length) anyFail = true;
  }
  for (const file of files) {
    const a = analyze(fs.readFileSync(file, "utf8"));
    const j = judge(a, { limit, target });
    console.log(`${j.fail ? "FAIL" : j.warn ? "warn" : "ok  "} ${file}: functions=${a.rows.length} max-upvalues=${j.max} (limit ${limit}, target ${target}) over=${j.over.length} max-locals=${a.maxLocals}/${LIMIT_LOCALS}`);
    for (const r of a.rows.slice(0, top)) console.log(`      line ${r.line}-${r.end}: ${r.n} upvalues${r.n > limit ? "  <-- OVER" : ""}`);
    if (trace) for (const r of j.over) console.log(`      upvalue #${limit + 1} of ${r.line}-${r.end} is '${r.order[limit].name}' first referenced on line ${r.order[limit].line}`);
    if (names) for (const r of a.rows.slice(0, top)) console.log(`      ${r.line}-${r.end} upvalues in order of first use: ` + r.order.map((o) => o.name + "@" + o.line).join(" "));
    if (showGlobals) console.log("      globals: " + [...a.globals.keys()].sort().map((k) => k + "x" + a.globals.get(k)).join(" "));
    if (j.fail) anyFail = true;
  }
  process.exit(anyFail ? 1 : 0);
}
