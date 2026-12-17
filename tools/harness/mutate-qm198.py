#!/usr/bin/env python3
"""mutate-qm198.py -- prove the QM-198 checks are not vacuous.

-- anchors: Core/Core.lua: PanelPos
-- anchors: UI/Auction.lua: RestorePos, ParkCorner
-- anchors: UI/Vendor.lua: RestorePos, ParkCorner
-- anchors: UI/DebugMenu.lua: ActResetPanels

QM-198 (a parked side panel is remembered across /reload) rests on seven
promises, each one mutation here:

  1  the saved key WINS over auto-placement (a rejected save auto-places)
  2  ONE position table -- no second store beside ns.db.panelPos
  3  a corrupt value is a NO-OP with a named reason, never a crash in the build
  4  the save lives in the SAVED VARIABLES table, not at module scope (an orphan
     table reads fine this session and is empty after /reload)
  5  one panel's save never overwrites another's (the book is keyed, not replaced)
  6  the position is captured by the DRAG EVENT, not by a poll
  7  the Diagnostics button clears the key (it is not a no-op)

Each mutant copies src/Facteur into scratch, changes ONE thing, and runs
ahpanel.lua, whose block [6c] owns these promises. A mutant counts as CAUGHT
only when a real ``FAIL`` line naming the expected check appears; ``0 PASS / 0
FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, and a
suite that ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm198.py [--keep]

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
import os
import shutil
import subprocess
import sys

import mutguard   # QM-253: a mutant run must reach its suite's end line to count

IS_WIN = os.name == "nt"
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
# QM-105: mutations.sh hands the frozen tree over in QM_SRC / QM_HARNESS, so a
# green mutant can never prove bytes nobody ships.
SRC = os.environ.get("QM_SRC") or os.path.join(REPO, "src", "Facteur")
HARNESS = os.environ.get("QM_HARNESS") or os.path.join(REPO, "tools", "harness")
MUTROOT = os.environ.get("QM_MUT") or os.path.join(REPO, "scratch", "qm-mut-qm198")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
MODULES = (os.environ.get("QM_NODE_MODULES") or os.environ.get("NODE_PATH")
           or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
               else "/home/pyrho/.local/facteur-tooling/node_modules"))

CORE = os.path.join("Core", "Core.lua")
AUCTION = os.path.join("UI", "Auction.lua")
VENDOR = os.path.join("UI", "Vendor.lua")

SUITE = "ahpanel.lua"

MUTANTS = [

    ("1 saved-key-ignored", AUCTION,
     '    local ok, recOrWhy = pos.Restore("ah", frame)',
     '    local ok, recOrWhy = false, "no saved key"   -- MUTANT: the save never wins',
     "[6c] a /reload opens the panel at the SAVED corner/offsets",
     "the parked spot is forgotten at every /reload"),

    ("2 a second position table", CORE,
     "    local book = db.panelPos\n    if book == nil then return nil, \"no saved key\" end",
     "    local book = db.panelPosLegacy\n    if book == nil then return nil, \"no saved key\" end"
     "   -- MUTANT: a second store",
     "[6c] a /reload opens the panel at the SAVED corner/offsets",
     "the reader and the writer disagree about which table is the save"),

    ("3 corrupt value crashes", CORE,
     "local function Offset(v)\n    v = tonumber(v)",
     "local function Offset(v)\n    v = v + 0   -- MUTANT: no tonumber, so a string crashes",
     "[6c] a non-numeric offset fails closed to auto-placement with a named reason",
     "a corrupt saved value throws inside the build instead of failing closed"),

    ("4 saved at file scope", CORE,
     "    local rec = { point = point, x = x, y = y }\n    book[id] = rec",
     "    local rec = { point = point, x = x, y = y }\n"
     "    PanelPos.book = PanelPos.book or {}\n"
     "    PanelPos.book[id] = rec   -- MUTANT: module scope, not the save",
     "[6c] a body drag saves ONE corner anchor under panelPos.ah",
     "the position is written to an orphan table and is empty after /reload"),

    ("5 one key overwrites the book", CORE,
     "    local rec = { point = point, x = x, y = y }\n    book[id] = rec",
     "    local rec = { point = point, x = x, y = y }\n"
     "    db.panelPos = { [id] = rec }   -- MUTANT: this panel replaces the whole book",
     "[6c] ...and a later AH drag rewrites only its own key",
     "parking one panel wipes the other panel's saved spot"),

    ("6 poll instead of drag event", AUCTION,
     "        ParkCorner(this)          -- QM-139: grow inward from the near edge",
     '        this:SetScript("OnUpdate", function() end)   -- MUTANT: a poll, no save',
     "[6c] a body drag saves ONE corner anchor under panelPos.ah",
     "the drag event never captures the position"),

    ("7 the reset button does not clear", CORE,
     "    db.panelPos = nil\n    local live = 0",
     "    -- MUTANT: the key stays\n    local live = 0",
     "[6c] clearing forgets the save and every live panel's session flag",
     "the Diagnostics button reports success and clears nothing"),
]


def run_suite(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        [NODE, "run.js", addon_dir, "harness.lua", suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=900)
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm198-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_pass, base_fail = score(run_suite(base_dir, SUITE))
    print("baseline %-12s %d PASS / %d FAIL" % (SUITE, base_pass, len(base_fail)))
    if base_fail or base_pass == 0:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for line in base_fail[:5]:
            print("   " + line[:160])
        return 2
    if not keep:
        shutil.rmtree(base_dir, ignore_errors=True)

    caught = 0
    missed = []
    invalid = []
    for i, (name, rel, old, new, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm198-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-34s INVALID  (pattern not found in %s)" % (name, rel))
            invalid.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work, SUITE)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-34s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-34s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:110]))
        elif fails:
            print("%-34s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            if "RUN error" in out_text:
                err = [l for l in out_text.splitlines() if "RUN error" in l][0]
                print("%-34s RUN-ERROR (%d PASS, no named FAIL) -- %s"
                      % (name, passes, err[:140]))
            else:
                print("%-34s SURVIVED (%d PASS) -- %s" % (name, passes, why))
            invalid.append(name)
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, len(missed), len(invalid), len(MUTANTS)))
    if missed:
        print("not caught: " + ", ".join(missed))
    if invalid:
        print("INVALID: " + ", ".join(invalid))
    return 0 if (not missed and not invalid) else 1


if __name__ == "__main__":
    sys.exit(main())
