#!/usr/bin/env python3

"""
-- anchors: Logic/Judge.lua: Judge
-- anchors: UI/Main.lua: Main
-- anchors: Logic/Debug.lua: Debug
"""
# mutate-qm021.py -- QM-021: each mutant is ONE literal replacement in a copy of
# src; the suite that owns the behaviour (qm021, plus the old floor suites for
# the shared ones) must print a real "FAIL <check name>" line. A LOAD/RUN error
# with no FAIL line is INVALID, a 0 PASS / 0 FAIL run is NOT-RUN.
#
#   python mutate-qm021.py [tag ...]
#
# Copies land in scratch/qm021/mut/<tag>.
import os, shutil, subprocess, sys

REPO = "C:/Users/black/wow-addons/quartermaster"
SRC = REPO + "/src/Facteur"
HARNESS = REPO + "/tools/harness"
SCR = "C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch"
OUT = os.path.join(os.environ.get("QM_MUT", SCR + "/qm-mut"), "qm021")
NODE = "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
env = dict(os.environ, NODE_PATH=SCR + "/luacheck/node_modules")

J = "Logic/Judge.lua"
# (tag, what, file, old, new, [suites that must FAIL])
M = [
 ("A1", "the short character is not capped at its shortfall (first one takes the lot)", J,
  "local take = math.min(need, pc.left)", "local take = pc.left", ["qm021"]),
 ("A2", "a floor no longer beats the player's MAIL override", J,
  'if floored and ov.verdict == "mail" then return nil end', "", ["qm021"]),
 ("A3", "a floor ALSO beats a keep override", J,
  'if floored and ov.verdict == "mail" then return nil end',
  "if floored then return nil end", ["qm021"]),
 ("A4", "the bank alt is exempt from the floor again (it keeps the lot)", J,
  "local budget = floor", "local budget = onBank and 0 or floor", ["qm021", "qm020b"]),
 ("A13", "the whole stack is surplus (nobody keeps the floor)", J,
  "local budget = floor", "local budget = 0", ["qm021", "qm020b"]),
 ("A5", "surplus pieces go largest-first (more splits)", J,
  "if a.qty ~= b.qty then return a.qty < b.qty end", "if a.qty ~= b.qty then return a.qty > b.qty end", ["qm021"]),
 ("A6", "FirstDeliveryFrom ignores a row's parts", J,
  'if type(row.parts) == "table" and #row.parts > 0 then', "if false then", ["qm020b"]),
 ("A7", "no keep row for what stays", J,
  "if kept > 0 then", "if false then", ["qm021", "qm020a"]),
 ("A8", "nobody is the fallback sink (the surplus just stays)", J,
  "if left > 0 and sink and not ns.SameToon(sink, st.me) then", "if false then", ["qm021", "qm020b"]),
 ("A14", "the player's mail target is ignored as the fallback destination", J,
  "local sink = ovTo or (not onBank and st.bank) or nil",
  "local sink = (not onBank and st.bank) or nil", ["qm020b"]),
 # QM-096 RETIRED A9 ("the bank alt competes on the short roster"), which removed
 # Judge's own `not (st.bank and ns.SameToon(name, st.bank))` filter: Short now
 # applies that policy upstream, so the filter is defence in depth that NO suite
 # can reach through the product path -- the mutant read SURVIVED because nothing
 # the player does can see the difference. The filter stays in Judge on purpose.
 ("A10", "with no roster the override no longer stands", J,
  "if #pieces > 0 and shorts == nil and g.override then", "if #pieces > 0 and shorts == nil and g.override and false then", ["qm021"]),
 ("A11", "mail rows lose their allocation rank", J,
  "            fillRank = k } }", "            fillRank = nil } }", ["qm021"]),
 ("A12", "the override's yielding is said every scan", J,
  "if g.override and #grants > 0 and not overrideWarned[id] then",
  "if g.override and #grants > 0 then", ["qm021"]),
 ("B1", "Fill pile counted in rows, not in stacks", "UI/Main.lua",
  "counts[to] = counts[to] + ((type(r.parts) == \"table\" and #r.parts > 0) and #r.parts or 1)",
  "counts[to] = counts[to] + 1", ["qm021"]),
 ("B2", "a tie ignores the allocation rank", "UI/Main.lua",
  "        if ra ~= rb then return ra < rb end\n", "", ["qm021"]),
 ("B3", "the window groups by the whole stack, not the share", "UI/Main.lua",
  "total = tonumber(r.units) or tonumber(e.count) or 1 }", "total = tonumber(e.count) or 1 }", ["qm021"]),
 ("C1", "/fac debug prints the whole stack, not the share", "Logic/Debug.lua",
  "Floor(row.units or e.count)", "Floor(e.count)", ["qm021"]),
]


def run(srcdir, suite):
    r = subprocess.run([NODE, "run.js", srcdir, "harness.lua", suite + ".lua"], cwd=HARNESS,
                       env=env, capture_output=True, text=True)
    lines = (r.stdout + r.stderr).splitlines()
    p = sum(1 for l in lines if l.startswith("PASS"))
    f = [l for l in lines if l.startswith("FAIL")]
    if p == 0 and not f:
        return "NOT-RUN", p, len(f), [l for l in lines if "rror" in l][:2]
    return ("CAUGHT" if f else "SURVIVED"), p, len(f), f[:3]


def main():
    only = set(sys.argv[1:])
    caught = survived = invalid = 0
    total = 0
    for tag, what, rel, old, new, suites in M:
        if only and tag not in only:
            continue
        total += 1
        d = f"{OUT}/{tag}"
        if os.path.exists(d):
            shutil.rmtree(d)
        shutil.copytree(SRC, d)
        p = f"{d}/{rel}"
        s = open(p, encoding="utf8", newline="").read()
        n = s.count(old)
        if n != 1:
            print(f"{tag} SKIPPED: pattern occurs {n}x in {rel}")
            invalid += 1
            continue
        open(p, "w", encoding="utf8", newline="").write(s.replace(old, new, 1))
        chk = subprocess.run([NODE, "check.js", d], cwd=HARNESS, env=env, capture_output=True, text=True)
        if chk.returncode != 0:
            print(f"{tag} BROKEN: mutant does not parse -- not counted")
            invalid += 1
            continue
        print(f"{tag}  {what}  [{rel}]")
        suite_invalid = suite_survived = False
        for suite in suites:
            st, pa, fa, why = run(d, suite)
            print(f"   {suite:8} {st:8} pass={pa} fail={fa}")
            for l in why:
                print("        " + l[:160])
            if st == "NOT-RUN":
                suite_invalid = True
            elif st != "CAUGHT":
                suite_survived = True
        if suite_invalid:
            invalid += 1
        elif suite_survived:
            survived += 1
        else:
            caught += 1

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


sys.exit(main())
