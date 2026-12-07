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

IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
OUT = os.path.join(os.environ.get("QM_MUT")
                   or os.path.join(REPO, "scratch", "qm-mut-qm021"), "qm021")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
MODULES = (os.environ.get("NODE_PATH")
           or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
               else "/home/pyrho/.local/facteur-tooling/node_modules"))
env = dict(os.environ, NODE_PATH=MODULES)

J = "Logic/Judge.lua"
# (tag, what, file, old, new, [suites that must FAIL])
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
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
 # QM-105: QM-097's Allocate rewrite moved the sink line (it now also has to skip
 # a bank alt that MAILED the item here, QM-100), so the old anchor no longer
 # applied. The idea is unchanged: the player's mail target is the fallback.
 ("A14", "the player's mail target is ignored as the fallback destination", J,
  "local sink = ovTo or (not onBank and not sentBy and st.bank) or nil",
  "local sink = (not onBank and not sentBy and st.bank) or nil", ["qm020b"]),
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
 # QM-097: the fair split when the stock cannot fill the floor. D1 restores the
 # greedy first-come loop; D2 / D2b are the two "obvious" fair-looking splits
 # (equal shares, shares proportional to need) that are NOT the water-fill; D3
 # lets a recipient be offered more than its need; D4 / D5 break the tie rule
 # (D5: the name before the bigger need); D6 / D9 forget what a toon already
 # holds; D7 / D8 / D10 break the shortfall sentence. NOTE the cap inside
 # WaterFill (`give[i] < s.need`) has no mutant: the water-fill can never reach
 # it (a full recipient sits at the floor, above every recipient still short),
 # so removing it is an EQUIVALENT mutant -- like QM-096's retired A9 it is
 # defence in depth. The cap that CAN be broken is the packing quota (D3, A1).
 ("D1", "the greedy first-come loop is back (the first toon takes up to its whole need)", J,
  "quota = WaterFill(shorts, supply)",
  "quota = (function() local q, left = {}, supply; "
  "for i, s in ipairs(shorts) do q[i] = math.min(s.need, left); left = left - q[i] end; "
  "return q end)()", ["qm021"]),
 ("D2", "equal shares with rounding, whatever each toon holds", J,
  "quota = WaterFill(shorts, supply)",
  "quota = (function() local q = {}; "
  "for i, s in ipairs(shorts) do q[i] = math.min(s.need, math.floor(supply / #shorts + 0.5)) end; "
  "return q end)()", ["qm021"]),
 ("D2b", "shares proportional to need with rounding", J,
  "quota = WaterFill(shorts, supply)",
  "quota = (function() local q = {}; "
  "for i, s in ipairs(shorts) do q[i] = math.floor(supply * s.need / demand + 0.5) end; "
  "return q end)()", ["qm021"]),
 ("D3", "a recipient is offered more than its own need (the whole stock)", J,
  "for i, s in ipairs(shorts) do quota[i] = s.need end",
  "for i, s in ipairs(shorts) do quota[i] = supply end", ["qm021"]),
 ("D4", "the name tie-break runs backwards (last name first)", J,
  "or (s.need == b.need and s.name < b.name))) then",
  "or (s.need == b.need and s.name > b.name))) then", ["qm021"]),
 ("D5", "a tie goes to the earlier NAME instead of the bigger need", J,
  "(mine == theirs and (s.need > b.need",
  "(mine == theirs and (s.name < b.name", ["qm021"]),
 ("D6", "water-fill ignores what a toon already holds (levels the grants, not the holdings)", J,
  "local mine, theirs = s.held + give[i], b.held + give[best]",
  "local mine, theirs = give[i], give[best]", ["qm021"]),
 ("D9", "the roster hands over held = 0 for everybody", J,
  "held = floor - owed }", "held = 0 }", ["qm021"]),
 ("D7", "the shortfall sentence is said even when the stock covered the floor", J,
  "shortBy > 0 and", "shortBy >= 0 and", ["qm021"]),
 ("D8", "the shortfall sentence is never said", J,
  "shortBy > 0 and", "false and", ["qm021", "qm020b"]),
 ("D10", "the sentence names the whole demand, not the part the stock could not cover", J,
  "return grants, math.max(0, demand - supply)", "return grants, demand", ["qm021"]),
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
