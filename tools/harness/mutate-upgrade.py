#!/usr/bin/env python3
"""mutate-upgrade.py -- prove the QM-054 checks are not vacuous.

QM-054 has three promises, and four ways they can regress, one mutant each:

  M1  CanWear returns true for every weapon again ("weapon skills not
      modelled"), so a paladin's dagger becomes a keep as soon as a slot is
      free (D1 undone)
  M2  the old `if not wornID then return true end` early-return is restored, so
      the EMPTY half of a slot pair makes the pair free (D2's reported shape:
      a one-hand sword over a worn two-hander)
  M3  a two-hander in the main hand is treated as a free off hand -- the
      shield/holdable path AND the one-hand path (the Painwalker Buckler row)
  M4  the reason collapses to "Upgrade for you" with no numbers (D3 undone)

Each mutant copies src/Facteur into scratch/qm-mut/upgrade-<n>, changes only
what the mutant names, and runs upgrade.lua (the suite that owns the promise).
A mutant counts as CAUGHT only when a real ``FAIL`` line naming the expected
check appears; ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no
longer exists is INVALID, and a suite that ends in ``RUN error`` is RUN-ERROR
-- never "caught".

    python3 tools/harness/mutate-upgrade.py [--keep]
"""
import os
import shutil
import subprocess
import sys

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.path.join(SCRATCH, "luacheck", "node_modules")
MUTROOT = os.path.join(SCRATCH, "qm-mut")
SUITE = "upgrade.lua"

JUDGE = os.path.join("Logic", "Judge.lua")

# (name, file, [(original, replacement), ...], expected FAIL text, what it breaks)
MUTANTS = [
    ("M1 every weapon passes CanWear again", JUDGE,
     [('    if entry.classID == WEAPON then\n'
       '        -- QM-054: no hand-built weapon-skill table -- ask the client, and fall\n'
       '        -- back to the old "assume wearable" only when it cannot answer.\n'
       '        local usable = ClientUsable(entry.itemID)\n'
       '        if usable ~= nil then return usable end\n'
       '        return true\n'
       '    end\n',
       '    if entry.classID == WEAPON then return true end   -- MUTANT M1: D1 undone\n')],
     "[5] a dagger with a free slot is STILL not wearable",
     "a paladin's dagger is a free upgrade again (the reported bug, D1)"),
    ("M2 an empty sibling slot makes the pair free", JUDGE,
     [('        local wornID = tonumber(tostring(link):match("item:(%d+)"))\n'
       '        if wornID then\n',
       '        local wornID = tonumber(tostring(link):match("item:(%d+)"))\n'
       '        if not wornID then return true end   -- MUTANT M2: D2 undone\n'
       '        if wornID then\n')],
     "[2] D2: a one-hand sword is not a keep while a 2H is worn (ilvl alone)",
     "the empty off hand of a two-hander reads as a free upgrade again"),
    ("M3 a worn two-hander leaves the off hand free", JUDGE,
     [('    if pairHasOff and not pairHasMain and MainHandIsTwoHander() then return false end\n',
       '    if false then return false end   -- MUTANT M3a: the off hand is "free"\n'),
      ('    if twoHand and family ~= "twohand" then return false end\n',
       '    if false then return false end   -- MUTANT M3b: 2H is not in the way\n')],
     "[2] D2: a shield is not a keep while a 2H fills the main hand",
     "a shield and a one-hander both beat a worn two-hander on ilvl alone"),
    ("M4 the reason is the bare conclusion again", JUDGE,
     [('    if type(detail.worn) ~= "number" then\n'
       '        return ("Upgrade: iLvl %d (slot empty)"):format(detail.ilvl)\n'
       '    end\n'
       '    return ("Upgrade: iLvl %d vs %d worn"):format(detail.ilvl, detail.worn)\n',
       '    return "Upgrade for you"   -- MUTANT M4: no evidence on the row\n')],
     "[1] D3: ...and the reason carries both numbers",
     "the row states a conclusion with no iLvl numbers (D3)"),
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
    base_out = base.stdout + base.stderr
    base_p = sum(1 for l in base_out.splitlines() if l.startswith("PASS"))
    base_f = sum(1 for l in base_out.splitlines() if l.startswith("FAIL"))
    print(f"baseline: {base_p} PASS / {base_f} FAIL")
    if base_f or base_p == 0:
        print(base_out)
        print("BASELINE FAILED -- every mutant verdict below would be meaningless")
        return 1

    caught = 0
    for n, (name, rel, edits, want, breaks) in enumerate(MUTANTS, 1):
        dest = os.path.join(MUTROOT, f"upgrade-{n}")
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
        text = res.stdout + res.stderr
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
