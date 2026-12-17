#!/usr/bin/env python3
"""mutate-qm020f.py -- QM-020f: the mutants QM-020d left SURVIVING.

-- anchors: Logic/Judge.lua: Judge
-- anchors: Logic/Syndicator.lua: Syndicator
-- anchors: UI/Main.lua: Main

Each mutant is ONE literal replacement in a copy of src; the replacement must
occur exactly once, else the run is INVALID.

    python mutate-qm020f.py [tag ...]

QM-086 removed the BEFORE column: it needed a copy of the harness taken from
git HEAD, which a release gate cannot have. The owning suite must catch the
mutant against THIS harness.

CAUGHT only counts a real "FAIL <check name>" line. A LOAD/RUN error with no
FAIL line is INVALID (that is how B6 looked: the suite died, nothing named).
A 0 PASS / 0 FAIL run is NOT-RUN. Mutant copies land under QM_MUT.

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
import os, shutil, subprocess, sys
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
SRC = os.path.join(REPO, "src", "Facteur")
AFTER = os.path.join(REPO, "tools", "harness")
OUT = os.path.join(os.environ.get("QM_MUT")
                   or os.path.join(REPO, "scratch", "qm-mut-qm020f"), "qm020f")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
MODULES = (os.environ.get("NODE_PATH")
           or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
               else "/home/pyrho/.local/facteur-tooling/node_modules"))
env = dict(os.environ, NODE_PATH=MODULES)

# (tag, what, file, old, new, [suites])
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   B6 RouteFloorSends-row.floor-guard-dropped -- the guard does not exist any more:
#       Judge:ApplyKeepCounts sets row.floor/sendCount itself and Mail:Fill reads them
#       (0.26.0, commit 3f741ab, rewrote the floors/caps pass). The surplus split is
#       asserted by qm020a/qm020b's current checks; there is no separate RouteFloorSends
#       call left to remove a guard from.
#
# RETIRED BY QM-205 (2026-12-10) -- the floor model QM-199 (fa39480) deleted.
# These four could not be re-aimed because the code they patched is gone, not
# moved; the fifth applies but nothing asserts the rule any more:
#
#   A1  straddle-off-by-one (`local keep = math.min(budget, count)`) -- this was
#       Judge:Allocate's per-toon floor packing. QM-199 deleted Judge:Allocate
#       with the account-wide floor; the cap that replaced it is
#       Judge:ApplyKeepCounts' `cap`, proven by mutate-qm194 (minpert, floormail)
#       and mutate-qm196 (floorfrommin, perstack).
#   B5  no-bank-alt early return -- the `floors`/`caps` locals it guarded were
#       deleted by the same card.
#   C4  FloorHint naming 4 characters -- UI.FloorHint and the floor prompt were
#       deleted with the model; the surface does not exist, so no check can name it.
#   C7  the floor prompt counting as typing (Ctrl+A) -- `Main.minPrompt` went with
#       the same model.
#   A6  Short returns {} when the API throws -- the mutant APPLIES and the suite
#       passes: the check that named it was deleted when QM-199 cut qm020a
#       (676 -> ~200 lines) and qm020b (547 -> ~260), and neither suite drives a
#       THROWING Syndicator any more. The behaviour still ships (Short returns
#       nil, "syndicator off"), so this is a COVERAGE LOSS, not a fixed guard:
#       a follow-up card must re-pin it, and the retirement stays on the record
#       until it does.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
AFTER = os.environ.get("QM_HARNESS", AFTER)
M = [
 ("A5", "Held drops the mail term", "Logic/Syndicator.lua",
  "\n                + (tonumber(held.mail) or 0)", "", ["syndicator", "qm020a"]),
 # C6 "settings '+N more' needs rows + 1" -- RETIRED BY QM-109: the "+N more"
 # sentence and the `if #list > FLOOR_ROWS then` line it patched are deleted (the
 # list scrolls now). Its replacement is mutate-qm109.py M3, which restores the
 # sentence and must be caught by ux4's "no text says 'see the next'" check.
]

def run(harn, d, suite):
    r = subprocess.run([NODE, "run.js", d, "harness.lua", suite + ".lua"], cwd=harn, env=env,
                       capture_output=True, text=True)
    lines = mutguard.guard_out(r).splitlines()
    fails = [l for l in lines if l.startswith("FAIL")]
    passes = sum(1 for l in lines if l.startswith("PASS"))
    errs = [l for l in lines if ("LOAD FAILED" in l or "RUN error" in l or "SYNTAX" in l) and "failures:" not in l]
    if passes == 0 and not fails: status = "NOT-RUN"
    elif fails: status = "CAUGHT"
    elif errs: status = "INVALID"
    else: status = "SURVIVED"
    return status, passes, len(fails), (fails or errs)[:1]

def main():
    # QM-086: this was an A/B instrument -- it needed a copy of the harness from
    # git HEAD to show a mutant going from SURVIVED to CAUGHT. The chevron it was
    # built for landed in QM-020d, and a gate cannot depend on a git checkout, so
    # the BEFORE column is gone: the owning suite must catch it against THIS
    # harness. The mutant list is unchanged.
    only = set(a for a in sys.argv[1:] if not a.startswith("-"))
    caught = survived = invalid = 0
    total = 0
    for tag, what, rel, old, new, suites in M:
        if only and tag not in only: continue
        total += 1
        d = f"{OUT}/{tag}"
        if os.path.exists(d): shutil.rmtree(d)
        shutil.copytree(SRC, d)
        p = f"{d}/{rel}"
        s = open(p, encoding="utf8", newline="").read()
        n = s.count(old)
        if n != 1:
            print(f"{tag} SKIPPED: pattern occurs {n}x in {rel}"); invalid += 1; continue
        open(p, "w", encoding="utf8", newline="").write(s.replace(old, new, 1))
        chk = subprocess.run([NODE, "check.js", d], cwd=AFTER, env=env, capture_output=True, text=True)
        if chk.returncode != 0:
            print(f"{tag} BROKEN: mutant does not parse -- not counted"); invalid += 1; continue
        print(f"{tag}  {what}  [{rel}]")
        statuses = []
        for suite in suites:
            a = run(AFTER, d, suite)
            statuses.append(a[0])
            print(f"   {suite:9} AFTER {a[0]:8} pass={a[1]} fail={a[2]}")
            for l in a[3]: print("        " + l[:170])
        # QM-205: a mutant is CAUGHT when ANY suite it names catches it. Scoring
        # only suites[0] read A5 as SURVIVED while syndicator.lua [7] named it
        # ("Held = bags 3 + bank 4 + mail 5 = 12") -- qm020a simply has no such
        # check, so the first suite was never the owning one.
        if "CAUGHT" in statuses:
            caught += 1
        elif statuses and statuses[0] == "NOT-RUN":
            invalid += 1
        elif "SURVIVED" in statuses:
            survived += 1
        else:
            invalid += 1
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1

sys.exit(main())
