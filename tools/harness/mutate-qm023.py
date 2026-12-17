#!/usr/bin/env python3

"""
-- anchors: Logic/Judge.lua: Judge

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
# mutate-qm023.py -- QM-023: professions affinity off. Each mutant is ONE literal
# replacement in a copy of src/Facteur; the suite that owns the behaviour
# must print a real "FAIL <check name>" line. A copy that does not parse is
# BROKEN (not counted), a 0 PASS / 0 FAIL run is NOT-RUN.
#
#   python mutate-qm023.py [tag ...]
#
# Copies land in scratch/qm023/mut/<tag>.
import os, shutil, subprocess, sys
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
OUT = os.path.join(os.environ.get("QM_MUT")
                   or os.path.join(REPO, "scratch", "qm-mut-qm023"), "qm023")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
MODULES = (os.environ.get("NODE_PATH")
           or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
               else "/home/pyrho/.local/facteur-tooling/node_modules"))
env = dict(os.environ, NODE_PATH=MODULES)

J = "Logic/Judge.lua"
# (tag, what, file, old, new, [suites that must FAIL])
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   A1/A2 -- the material -> profession route was deleted on purpose: QM-079 made
#       reagents always go to the AH and QM-087 removed the last `look` fallback for
#       an unquoted reagent (notes/thinking/QM-079.md). goldfoot.lua and pricesgate.lua
#       assert the new rule, pinned by mutate-qm087.py M1/M2.
#   A3  -- "a DE number above the vendor/AH mails the item to the enchanter again"
#       anchored on the hint-only block `if disenchant and disenchant > math.max(...)`.
#       QM-092 turned that block into the shipped `disenchant` route (gated on the
#       `enchanter` role), so the anchor is gone by design and the old mutant would
#       now re-test a behaviour the addon is supposed to have. Superseded by
#       mutate-qm092.py MB (route without an enchanter) and MA (a bound item routed
#       to another toon -- the mail a mailbox cannot make).
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
M = [

 ("A4", "a bound item is kept for disenchanting when the enchanter is this toon", J,
  "            if vendor > 0 then\n"
  "                return \"vendor\", (\"Vendor %s\"):format(Money(vendor)), nil, hint\n"
  "            end\n",
  "            if disenchant and IsMe(ns.Alts:Toon(\"enchanting\")) then\n"
  "                return \"keep\", (\"DE ~%s\"):format(Money(disenchant))\n"
  "            end\n"
  "            if vendor > 0 then\n"
  "                return \"vendor\", (\"Vendor %s\"):format(Money(vendor)), nil, hint\n"
  "            end\n",
  ["qm016"]),
]


def run(srcdir, suite):
    r = subprocess.run([NODE, "run.js", srcdir, "harness.lua", suite + ".lua"], cwd=HARNESS,
                       env=env, capture_output=True, text=True)
    lines = mutguard.guard_out(r).splitlines()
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
                print("        " + l[:170])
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
