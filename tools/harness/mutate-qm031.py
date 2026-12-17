#!/usr/bin/env python3
"""mutate-qm031.py -- prove the QM-031 checks are not vacuous.

-- anchors: Core/Core.lua: profession
-- anchors: UI/Settings.lua: profession

QM-031: the who-is-who is the bank alt alone. The profession role boxes, the
client-side "fill the roles from this character's professions" machinery and the
professions= column are gone. Each mutant copies src/Facteur into
scratch/qm-mut/qm031-<n>, changes ONE thing, and runs the suite that owns the
promise against that copy. A mutant counts as CAUGHT only when a real ``FAIL``
line naming the expected check appears; ``0 PASS / 0 FAIL`` is
SUITE-DID-NOT-RUN, never "caught".

    python3 tools/harness/mutate-qm031.py [--keep]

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

# The block QM-031 deleted from Core/Core.lua. Mutant C puts it back verbatim:
# the roles it fills no longer exist, so the only thing that can print
# "recorded this toon's professions" is a revived PLAYER_LOGIN filler.
OLD_CORE_BLOCK = '''local SKILLLINE_ROLE = {
    [171] = "alchemy",
    [164] = "blacksmithing",
    [333] = "enchanting",
    [165] = "leatherworking",
    [197] = "tailoring",
    [185] = "cooking",
}

function ns.MyProfessions()
    local out = {}
    local ok = pcall(function()
        if type(GetProfessions) ~= "function" then return end
        local profs = { GetProfessions() }
        for _, index in ipairs(profs) do
            if index then
                local name, icon, rank, maxRank, _, _, skillLine = GetProfessionInfo(index)
                local role = skillLine and SKILLLINE_ROLE[skillLine]
                if role then out[role] = { name = name, rank = rank, maxRank = maxRank } end
            end
        end
    end)
    if not ok then return {} end
    return out
end

function ns.FillRolesFromProfessions()
    local filled = {}
    if not (ns.Alts and ns.PlayerName) then return filled end
    local me = ns.PlayerName()
    if me == "" then return filled end
    local profs = ns.MyProfessions()
    for role in pairs(profs) do
        local current = ns.Alts:Toon(role)
        if not current or current == "" then
            ns.Alts:Set(role, me)
            filled[#filled + 1] = role
        end
    end
    table.sort(filled)
    return filled
end

local filler = CreateFrame("Frame")
filler:RegisterEvent("PLAYER_LOGIN")
filler:SetScript("OnEvent", function()
    local ok, filled = pcall(ns.FillRolesFromProfessions)
    if ok and type(filled) == "table" and #filled > 0 then
        ns.Print(("recorded this toon's professions: %s"):format(table.concat(filled, ", ")))
    end
end)

'''

# (name, suite, file, original, replacement, expected FAIL text, what it breaks)
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A bank-box-stops-saving", "autocomplete.lua",
     os.path.join("UI", "Settings.lua"),
     "    Alts:Set(role, text)\n",
     "    if role ~= \"bank\" then Alts:Set(role, text) end   -- MUTANT: the bank box never saves\n",
     "QM-031: the bank alt box saves on Enter",
     "Enter in the one box the page still has does nothing"),
    ("B profession-box-back", "autocomplete.lua",
     os.path.join("UI", "Settings.lua"),
     "        RoleBox(role, role.label)\n    end\n",
     "        RoleBox(role, role.label)\n    end\n"
     "    RoleBox({ key = \"tailoring\", label = \"Tailoring\" }, \"Tailoring\")   -- MUTANT\n"
     "    -- QM-092 re-aim: the expected FAIL is the two-box pin now; a third\n"
     "    -- (profession) box breaks it exactly as it broke QM-031's one-box pin.\n"
     "    -- QM-245 re-aim: RoleBox no longer takes a cursor argument (the block\n"
     "    -- consumes the page cursor itself), so the mutant appends one more call\n"
     "    -- in the shape the loop emits instead of re-splicing the old two lines.\n",
     "QM-092: two role boxes on the page",
     "a third (profession) role box on the page"),
    ("C login-filler-back", "harness.lua",
     os.path.join("Core", "Core.lua"),
     "--- QM-030: the one close-button factory",
     OLD_CORE_BLOCK + "--- QM-030: the one close-button factory",
     "QM-031: the PLAYER_LOGIN filler is gone",
     "PLAYER_LOGIN filling roles again from this character's professions"),
]


def run_suite(addon_dir, suite):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", (addon_dir if os.name == "posix" else addon_dir.replace("/", "\\")), "harness.lua", suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm031-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    for suite in ("autocomplete.lua", "harness.lua"):
        base_pass, base_fail = score(run_suite(base_dir, suite))
        print("baseline %-16s %d PASS / %d FAIL" % (suite, base_pass, len(base_fail)))
        if base_fail or base_pass == 0:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            return 2
    if not keep:
        shutil.rmtree(base_dir, ignore_errors=True)

    caught = 0
    missed = []
    invalid = []
    for i, (name, suite, rel, old, new, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm031-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-26s INVALID  (pattern not found in %s)" % (name, rel))
            invalid.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work, suite)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-26s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-26s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:110]))
        elif fails:
            print("%-26s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            print("%-26s SURVIVED (%d PASS) -- %s" % (name, passes, why))
            missed.append(name)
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
