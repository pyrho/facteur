#!/usr/bin/env python3
# mutate-qm020f.py -- QM-020f: the mutants QM-020d left SURVIVING, run against
# the suites BEFORE (a copy of the harness dir taken from git HEAD) and AFTER
# (this tree's tools/harness). Each mutant is ONE literal replacement in a copy
# of src; the replacement must occur exactly once, else the run is SKIPPED.
#
#   python mutate-qm020f.py <before-harness-dir> [tag ...]
#
# CAUGHT only counts a real "FAIL <check name>" line. A LOAD/RUN error with no
# FAIL line is INVALID (that is how B6 looked: the suite died, nothing named).
# A 0 PASS / 0 FAIL run is NOT-RUN. Mutant copies land in scratch/qm020f/mut.
import os, shutil, subprocess, sys

REPO = "C:/Users/black/wow-addons/quartermaster"
SRC = REPO + "/src/Quartermaster"
AFTER = REPO + "/tools/harness"
SCR = "C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch"
OUT = SCR + "/qm020f/mut"
NODE = "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
env = dict(os.environ, NODE_PATH=SCR + "/luacheck/node_modules")

# (tag, what, file, old, new, [suites])
M = [
 ("A1", "straddle off by one: already + count > floor + 1", "Logic/Judge.lua",
  "elseif already + count > floor then", "elseif already + count > floor + 1 then", ["qm020a"]),
 ("A5", "Held drops the mail term", "Logic/Syndicator.lua",
  "\n                + (tonumber(held.mail) or 0)", "", ["qm020a", "syndicator"]),
 ("A6", "Short returns {} when the API throws", "Logic/Syndicator.lua",
  'if not ok or not called or type(info) ~= "table" then return nil, "syndicator off" end',
  'if not ok or not called or type(info) ~= "table" then return {} end', ["qm020a", "qm020b"]),
 ("B5", "no-bank-alt floor early return restored", "Logic/Judge.lua",
  "        if not floors then return end\n        caps = nil\n", "        return\n", ["qm020b"]),
 ("B6", "RouteFloorSends row.floor guard dropped", "Logic/Judge.lua",
  'if row.floor and row.sendCount and row.verdict == "mail" and id then',
  'if row.sendCount and row.verdict == "mail" and id then', ["qm020b", "qm020a"]),
 ("C4", "FloorHint names 4 characters, not 3", "UI/Main.lua",
  "for i = 1, math.min(#list, 3) do\n            local who", "for i = 1, math.min(#list, 4) do\n            local who", ["ux4"]),
 ("C6", "settings '+N more' needs rows + 1", "UI/Settings.lua",
  "if #list > FLOOR_ROWS then", "if #list > FLOOR_ROWS + 1 then", ["ux4"]),
 ("C7", "floor prompt no longer counts as typing (Ctrl+A)", "UI/Main.lua",
  "            or (Main.minPrompt and Main.minPrompt:IsShown())\n", "\n", ["ux4"]),
]

def run(harn, d, suite):
    r = subprocess.run([NODE, "run.js", d, "harness.lua", suite + ".lua"], cwd=harn, env=env,
                       capture_output=True, text=True)
    lines = ((r.stdout or "") + (r.stderr or "")).splitlines()
    fails = [l for l in lines if l.startswith("FAIL")]
    passes = sum(1 for l in lines if l.startswith("PASS"))
    errs = [l for l in lines if ("LOAD FAILED" in l or "RUN error" in l or "SYNTAX" in l) and "failures:" not in l]
    if passes == 0 and not fails: status = "NOT-RUN"
    elif fails: status = "CAUGHT"
    elif errs: status = "INVALID"
    else: status = "SURVIVED"
    return status, passes, len(fails), (fails or errs)[:1]

def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__); return 2
    before = args[0].replace("\\", "/")
    only = set(args[1:])
    bad = 0
    for tag, what, rel, old, new, suites in M:
        if only and tag not in only: continue
        d = f"{OUT}/{tag}"
        if os.path.exists(d): shutil.rmtree(d)
        shutil.copytree(SRC, d)
        p = f"{d}/{rel}"
        s = open(p, encoding="utf8", newline="").read()
        n = s.count(old)
        if n != 1:
            print(f"{tag} SKIPPED: pattern occurs {n}x in {rel}"); bad += 1; continue
        open(p, "w", encoding="utf8", newline="").write(s.replace(old, new, 1))
        chk = subprocess.run([NODE, "check.js", d], cwd=AFTER, env=env, capture_output=True, text=True)
        if chk.returncode != 0:
            print(f"{tag} BROKEN: mutant does not parse -- not counted"); bad += 1; continue
        print(f"{tag}  {what}  [{rel}]")
        for suite in suites:
            b = run(before, d, suite)
            a = run(AFTER, d, suite)
            print(f"   {suite:9} BEFORE {b[0]:8} pass={b[1]} fail={b[2]}   AFTER {a[0]:8} pass={a[1]} fail={a[2]}")
            for l in a[3]: print("        " + l[:170])
        # the suite that owns the behaviour must end up CAUGHT
        if run(AFTER, d, suites[0])[0] != "CAUGHT": bad += 1
    print("ALL OWNING SUITES CAUGHT" if bad == 0 else f"{bad} NOT CAUGHT")
    return 1 if bad else 0

sys.exit(main())
