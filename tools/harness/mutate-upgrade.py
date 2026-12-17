#!/usr/bin/env python3
"""mutate-upgrade.py -- prove the upgrade checks are not vacuous.

-- anchors: Logic/Judge.lua: CanWear, PickAnswer, WEAR_SHAPES

QM-083 repaired this list: QM-077 replaced the code M1's anchor matched, so the
mutant could no longer be applied (an INVALID mutant is a missing test wearing a
green hat), and nothing proved the THREE-SHAPE probe -- the bug that shipped was
a bare itemID, which this client answers false for.

  M1  every weapon passes WearGate again ("weapon skills not modelled"), so a
      paladin's dagger becomes a keep as soon as a slot is free (D1 undone).
      Re-anchored on WearGate's client-answer block, not on the old CanWear body.
  M2  the old `if not wornID then return true end` early-return is restored, so
      the EMPTY half of a slot pair makes the pair free (D2's reported shape:
      a one-hand sword over a worn two-hander)
  M3  a two-hander in the main hand is treated as a free off hand -- the
      shield/holdable path AND the one-hand path (the Painwalker Buckler row)
  M4  the reason collapses to "Upgrade for you" with no numbers (D3 undone)
  M5  the probe consults the BARE ID alone -- the shipped QM-077 bug, on demand:
      the strict stub answers false for an id, so the hunter's bow is refused
  M6  the preference is ignored: the FIRST answer wins, so id's false beats
      link's true
  M7  a false from one shape vetoes a true from another (a TRUE must win)
  M8  `requires level` collapses back into the client's "cannot use": the item's
      own level gate stops being its own sentence

Each mutant copies src/Facteur into scratch/qm-mut/upgrade-<n>, changes only
what the mutant names, and runs upgrade.lua (the suite that owns the promise).
A mutant counts as CAUGHT only when a real ``FAIL`` line naming the expected
check appears; ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no
longer exists is INVALID, and a suite that ends in ``RUN error`` is RUN-ERROR
-- never "caught". A clean tree must report ``caught 8 of 8, invalid 0``.

    python3 tools/harness/mutate-upgrade.py [--keep]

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
SUITE = "upgrade.lua"

JUDGE = os.path.join("Logic", "Judge.lua")

# The current PickAnswer: a TRUE wins outright, else the first FALSE in PREFER
# order. M6 and M7 each replace it with the wrong rule.
PICK_ANSWER = (
    'local function PickAnswer(row)\n'
    '    for _, shape in ipairs(WEAR_SHAPES) do\n'
    '        if row[shape] == true then return true, shape end\n'
    '    end\n'
    '    for _, shape in ipairs(WEAR_PREFER) do\n'
    '        if row[shape] == false then return false, shape end\n'
    '    end\n'
    '    return nil, nil\n'
    'end\n'
)

BOW_REFUSED = "[8] A1: a hunter's bow at a sufficient level is NOT refused"

# (name, file, [(original, replacement), ...], expected FAIL text, what it breaks)
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("M1 every weapon passes WearGate again", JUDGE,
     [('        if probe.answer == nil then return true end\n',
       '        if true then return true end   -- MUTANT M1: every weapon is wearable again (D1)\n')],
     "[5] a dagger with a free slot is STILL not wearable",
     "a paladin's dagger with a free slot is a keep again (the reported bug, D1)"),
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
    # -- QM-083: the three-shape probe. M5 is the bug that shipped.
    ("M5 the bare id only (the shipped bug)", JUDGE,
     [('local WEAR_SHAPES = { "id", "link", "table" }\n'
       'local WEAR_PREFER = { "link", "table", "id" }\n',
       'local WEAR_SHAPES = { "id" }   -- MUTANT M5: the shipped bare-id probe\n'
       'local WEAR_PREFER = { "id" }\n')],
     BOW_REFUSED,
     "the client's id-only answer is believed again: the hunter's bow is refused"),
    ("M6 the preference is ignored (first answer wins)", JUDGE,
     [(PICK_ANSWER,
       'local function PickAnswer(row)   -- MUTANT M6: first answer wins\n'
       '    for _, shape in ipairs(WEAR_SHAPES) do\n'
       '        if row[shape] ~= nil then return row[shape], shape end\n'
       '    end\n'
       '    return nil, nil\n'
       'end\n')],
     BOW_REFUSED,
     "id's false beats link's true: the bow is refused again"),
    ("M7 one false vetoes every true", JUDGE,
     [(PICK_ANSWER,
       'local function PickAnswer(row)   -- MUTANT M7: a false vetoes a true\n'
       '    for _, shape in ipairs(WEAR_SHAPES) do\n'
       '        if row[shape] == false then return false, shape end\n'
       '    end\n'
       '    for _, shape in ipairs(WEAR_SHAPES) do\n'
       '        if row[shape] == true then return true, shape end\n'
       '    end\n'
       '    return nil, nil\n'
       'end\n')],
     BOW_REFUSED,
     "a TRUE from any consulted shape no longer wins: the bow is refused again"),
    ("M8 requires-level collapses into the client's refusal", JUDGE,
     [('        local lvlOk, code, detail = LevelGate(entry, probe.minLevel)\n'
       '        if not lvlOk then return false, code, detail end\n',
       '        local lvlOk, code, detail = LevelGate(entry, probe.minLevel)\n'
       '        if false then return false, code, detail end   -- MUTANT M8: level is "can\'t use"\n')],
     "[9] A2: ...with \"(requires level 45)\" in the sentence",
     "the item's own level floor is answered by the class gate again"),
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

    caught, invalid, survived = 0, 0, 0
    results = []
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
            invalid += 1
            results.append((f"M{n} {name}", "INVALID", breaks))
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
        if verdict in ("SUITE-DID-NOT-RUN", "SURVIVED"):
            survived += 1
        results.append((f"M{n} {name}", verdict, breaks))
        print(f"M{n} {name}: {verdict} ({passes} PASS / {fails} FAIL) -- {breaks}")
        if verdict != "CAUGHT":
            for line in text.splitlines():
                if line.startswith("FAIL") or "RUN error" in line:
                    print("    " + line)
        if not keep:
            shutil.rmtree(dest, ignore_errors=True)

    print("\n-- every mutant that must be caught --")
    for name, verdict, breaks in results:
        print(f"  {verdict:<16} {name}")
    print(f"\ncaught {caught} of {len(MUTANTS)}, invalid {invalid}, "
          f"not-caught {survived}")
    return 0 if caught == len(MUTANTS) and invalid == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
