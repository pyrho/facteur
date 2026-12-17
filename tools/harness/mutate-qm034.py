#!/usr/bin/env python3
"""mutate-qm034.py -- prove the QM-034 checks are not vacuous.

-- anchors: Logic/Debug.lua: quest
-- anchors: UI/Main.lua: quest

QM-034: quest items are never drawn. The Settings switch is gone, ShownRows
filters unconditionally (so a stale saved key cannot bring them back), /fac mail
reads the same list, and /fac debug keeps printing the flag (Judge untouched).

Each mutant copies src/Facteur into scratch/qm-mut/qm034-<n>, changes ONE
thing, and runs qm016.lua (the suite that owns the promise -- it holds the only
quest-item fixture). A mutant counts as CAUGHT only when a real ``FAIL`` line
naming the expected check appears; ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN and
a pattern that no longer exists is INVALID -- never "caught".

    python3 tools/harness/mutate-qm034.py [--keep]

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
SUITE = "qm016.lua"

MAIN = os.path.join("UI", "Main.lua")
SETTINGS = os.path.join("UI", "Settings.lua")
DEBUG = os.path.join("Logic", "Debug.lua")

# (name, file, original, replacement, expected FAIL text, what it breaks)
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i filter-reversed", MAIN,
     '        if not IsQuestRow(r) then out[#out + 1] = r end',
     '        out[#out + 1] = r   -- MUTANT: quest rows are drawn again',
     "[2] ...and the quest row is not drawn at all",
     "the filter is gone: the quest row is drawn, counted and sectioned again"),
    ("ii toggle-read-restored", MAIN,
     "    if type(rows) ~= \"table\" then return rows end\n    local out = {}",
     "    if ns.db.showQuestItems or type(rows) ~= \"table\" then return rows end   -- MUTANT\n    local out = {}",
     "[2] a hand-written quest-items key brings no quest row back",
     "the deleted setting is read again, so a stale saved true shows quest rows"),
    ("iii dump-hides-the-flag", DEBUG,
     '                lines[#lines + 1] = ("%s %dx %s %s -> %s [%s]"):format(',
     '                if row.questItem then reason = nil end   -- MUTANT: the dump drops the flag\n'
     '                lines[#lines + 1] = ("%s %dx %s %s -> %s [%s]"):format(',
     "[2] /fac debug still prints the quest item",
     "the state dump stops naming the quest row while the window hides it"),
    ("iv settings-mentions-quests", SETTINGS,
     '    foot:SetText("Saved account wide - every toon reads the same list.")',
     '    foot:SetText("Saved account wide - quest items are hidden.")   -- MUTANT',
     "[2] no settings control mentions quest items",
     "a settings string still talks about quest items"),
    ("v entry-mark-ignored", MAIN,
     '    if r.questItem then return true end\n'
     '    local e = type(r.entry) == "table" and r.entry or nil\n'
     '    return e ~= nil and (e.quest ~= nil or e.classID == 12)',
     "    return r.questItem ~= nil   -- MUTANT: only Judge's flag is read",
     "[2c] the window still hides the quest row",
     "a stale override turns the row into a mail row and it comes back on screen"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", (addon_dir if os.name == "posix" else addon_dir.replace("/", "\\")), "harness.lua", SUITE],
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

    base_dir = os.path.join(MUTROOT, "qm034-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_pass, base_fail = score(run_suite(base_dir))
    print("baseline %-10s %d PASS / %d FAIL" % (SUITE, base_pass, len(base_fail)))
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
        work = os.path.join(MUTROOT, "qm034-%02d" % i)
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

        out_text = run_suite(work)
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
            print("%-34s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:120]))
        elif fails:
            print("%-34s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            print("%-34s SURVIVED (%d PASS) -- %s" % (name, passes, why))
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
