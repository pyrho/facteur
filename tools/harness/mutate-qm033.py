#!/usr/bin/env python3
"""mutate-qm033.py -- prove the QM-033 checks are not vacuous.

QM-033: QM's text is re-fonted into EllesmereUI's face (Skin.Font), the
per-module key wins, and the EUI skin replay re-applies it. Each mutant copies
src/Quartermaster into scratch/qm-mut/qm033-<n>, changes ONE thing, and runs
font.lua (the suite that owns the promise) against that copy. A mutant counts
as CAUGHT only when a real ``FAIL`` line naming the expected check appears;
``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN and a pattern that no longer exists is
INVALID -- never "caught".

The card's three: (i) the helper no-ops, (ii) the size is dropped while
re-fonting, (iii) the per-module override is ignored. The rest pin the replay
path, the factory, and the static one-creation-path check.

    python3 tools/harness/mutate-qm033.py [--keep]
"""
import os
import shutil
import subprocess
import sys

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Quartermaster")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.path.join(SCRATCH, "luacheck", "node_modules")
MUTROOT = os.path.join(SCRATCH, "qm-mut")
SUITE = "font.lua"

CORE = os.path.join("Core", "Core.lua")
SKIN = os.path.join("UI", "Skin.lua")
EUI = os.path.join("UI", "Eui.lua")
VENDOR = os.path.join("UI", "Vendor.lua")

# (name, file, original, replacement, expected FAIL text, what it breaks)
MUTANTS = [
    ("i helper-no-ops", SKIN,
     "    local path = Skin.FontPath()\n    if not path then return fs end",
     "    local path = nil   -- MUTANT: the face is never resolved\n    if not path then return fs end",
     "[1] every fontstring carries EllesmereUI's EXPRESSWAY face",
     "the helper no-ops: nothing is ever re-fonted"),
    ("ii size-dropped", SKIN,
     'fs:SetFont(path, tonumber(sz) or 12, fl or "")',
     'fs:SetFont(path, 12, fl or "")   -- MUTANT: one size fits all',
     "[1] ...each at the size its Blizzard template gave it (family only)",
     "re-fonting drops the template's size (the 16px title becomes 12)"),
    ("iii override-ignored", SKIN,
     "    if type(get) == \"function\" then",
     "    if false and type(get) == \"function\" then   -- MUTANT: key never asked",
     "[2] GetFontPath('quartermaster') beats EXPRESSWAY",
     "the per-module font override is ignored; EXPRESSWAY always wins"),
    ("iv replay-does-not-refont", EUI,
     "    RefreshFonts()\nend\n\nlocal function Register()",
     "    -- MUTANT: the replay never re-fonts\nend\n\nlocal function Register()",
     "[4] a later EUI skin callback re-applies the moved face",
     "after EUI re-themes, the old face stays on every string"),
    ("v static-escape", VENDOR,
     '    titleFS = ns.FontString(frame, nil, "OVERLAY", "GameFontNormalSmall")',
     '    titleFS = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")   -- MUTANT',
     "[5] no shipped file creates a fontstring outside ns.FontString",
     "a surface can create a fontstring the skin never sees"),
    ("vi factory-skips-the-face", CORE,
     "        return skin.Font(fs, size, flags)",
     "        return fs   -- MUTANT: create, never font",
     "[1] every fontstring carries EllesmereUI's EXPRESSWAY face",
     "the factory builds the string but never hands it to the skin"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", addon_dir.replace("/", "\\"), "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm033-base")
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
    for i, (name, rel, old, new, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm033-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-34s INVALID  (pattern not found in %s)" % (name, rel))
            missed.append(name)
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
            missed.append(name)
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

    print("\n%d of %d mutants CAUGHT" % (caught, len(MUTANTS)))
    if missed:
        print("not caught: " + ", ".join(missed))
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
