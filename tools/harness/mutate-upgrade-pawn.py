#!/usr/bin/env python3
"""mutate-upgrade-pawn.py -- prove the QM-055 checks are not vacuous.

-- anchors: Logic/Judge.lua: Judge:Upgrade

QM-055 promises Pawn's answer wins when it has one, and five ways that can
regress, one mutant each:

  a  Pawn is never consulted (the card's "Pawn ignored"): every item falls back
     to raw iLvl, so a lower-iLvl item Pawn likes stops being a keep
  b  Pawn's nil ("no opinion") is read as a yes: every ring, neck and relic the
     ilvl rule refuses becomes an upgrade
  c  Pawn is asked BEFORE the client's cannot-use answer: a dagger a paladin
     cannot wield scores on a scale and becomes a keep again (QM-054 undone)
  d  Pawn is called without pcall: an uninitialised Pawn throws all the way to
     the player instead of falling back to ilvl
  e  the reason line loses its source marker: the row states a conclusion again

Each mutant copies src/Facteur into scratch/qm-mut/upgrade-pawn-<n>, changes
only what the mutant names, and runs upgrade_pawn.lua (the suite that owns the
promise). A mutant counts as CAUGHT only when a real ``FAIL`` line naming the
expected check appears; ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that
no longer exists is INVALID, and a suite that ends in ``RUN error`` is RUN-ERROR
-- never "caught".

    python3 tools/harness/mutate-upgrade-pawn.py [--keep]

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

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))
SUITE = "upgrade_pawn.lua"

JUDGE = os.path.join("Logic", "Judge.lua")

# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("M1 Pawn is never consulted", JUDGE,
     [('    local definitive = PawnFunction("PawnIsItemDefinitivelyAnUpgrade")\n',
       '    local definitive = nil   -- MUTANT a: Pawn ignored\n')],
     "[1] Pawn yes on a LOWER-iLvl mace is still a keep (Pawn outranks iLvl)",
     "every item falls back to raw iLvl again"),
    ("M2 Pawn's nil is read as a yes", JUDGE,
     [('    if not ok or type(answer) ~= "boolean" then return nil end\n',
       '    if not ok then return nil end\n'
       '    if type(answer) ~= "boolean" then return true end   -- MUTANT b: nil is a yes\n')],
     "[4] Pawn nil + a lower iLvl is not an upgrade",
     "an item Pawn has no opinion on becomes an upgrade"),
    ("M3 Pawn bypasses the usability gate", JUDGE,
     [('    if not CanWear(entry) then return false end\n'
       '    local loc = entry.equipLoc\n',
       '    local loc = entry.equipLoc   -- MUTANT c: usability moves below Pawn\n'),
      ('    -- 3. The ilvl fallback, unchanged -- QM-054\'s pair-slot correction included.\n',
       '    if not CanWear(entry) then return false end   -- MUTANT c: too late\n'
       '    -- 3. The ilvl fallback, unchanged -- QM-054\'s pair-slot correction included.\n')],
     "[7] a Pawn yes never overrides the client's cannot-use",
     "a dagger a paladin cannot wield is a keep again (QM-054 undone)"),
    ("M4 Pawn is called without pcall", JUDGE,
     [('    local ok, answer = pcall(definitive, link, true)\n',
       '    local ok, answer = true, definitive(link, true)   -- MUTANT d: unguarded\n')],
     "[6] a throwing Pawn does not break the pass",
     "an uninitialised Pawn throws to the player instead of falling back"),
    ("M5 the reason loses its source marker", JUDGE,
     [('    if detail.source == "pawn" then\n',
       '    if false then   -- MUTANT e: the row forgets Pawn decided\n')],
     "[1] ...and the reason names Pawn, its scale and the percent",
     "the row states a conclusion with no authority named"),
]


def env():
    e = dict(os.environ)
    e["PATH"] = NODE + os.pathsep + e.get("PATH", "")
    e["NODE_PATH"] = MODULES
    return e


def run_suite(addon_src):
    return subprocess.run(
        ["node", "run.js", addon_src.replace("\\", "/"), "harness.lua", SUITE],
        cwd=HARNESS, env=env(), capture_output=True, text=True, timeout=600,
    )


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base = run_suite(SRC)
    base_out = mutguard.guard_out(base)
    base_p = sum(1 for l in base_out.splitlines() if l.startswith("PASS"))
    base_f = sum(1 for l in base_out.splitlines() if l.startswith("FAIL"))
    print(f"baseline: {base_p} PASS / {base_f} FAIL")
    if base_f or base_p == 0:
        print(base_out)
        print("BASELINE FAILED -- every mutant verdict below would be meaningless")
        return 1

    caught = 0
    for n, (name, rel, edits, want, breaks) in enumerate(MUTANTS, 1):
        dest = os.path.join(MUTROOT, f"upgrade-pawn-{n}")
        if os.path.isdir(dest):
            shutil.rmtree(dest)
        shutil.copytree(SRC, dest)
        path = os.path.join(dest, rel)
        with open(path, encoding="utf-8") as fh:
            code = fh.read()
        bad = None
        for old, new in edits:
            if code.count(old) != 1:
                bad = f"pattern not found exactly once in {rel}"
                break
            code = code.replace(old, new)
        if bad:
            print(f"M{n} {name}: INVALID -- {bad}")
            continue
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(code)

        res = run_suite(dest)
        text = mutguard.guard_out(res)
        passes = sum(1 for l in text.splitlines() if l.startswith("PASS"))
        fails = sum(1 for l in text.splitlines() if l.startswith("FAIL"))
        if "RUN error" in text or (passes == 0 and fails == 0):
            verdict = "SUITE-DID-NOT-RUN"
        elif any(l.startswith("FAIL") and want in l for l in text.splitlines()):
            verdict = "CAUGHT"
            caught += 1
        else:
            verdict = "SURVIVED"
        print(f"M{n} {name}: {verdict} ({passes} PASS / {fails} FAIL) -- {breaks}")
        if verdict != "CAUGHT":
            for line in text.splitlines():
                if line.startswith("FAIL") or "RUN error" in line:
                    print("    " + line)
        if not keep:
            shutil.rmtree(dest, ignore_errors=True)

    print(f"\ncaught {caught} of {len(MUTANTS)}")
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
