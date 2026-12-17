#!/usr/bin/env python3
"""mutate-qm033.py -- prove the QM-033 checks are not vacuous.

-- anchors: UI/Skin.lua: FontPath
-- anchors: UI/Eui.lua: RefreshFonts
-- anchors: UI/Vendor.lua: FontString
-- anchors: Core/Core.lua: FontString

QM-033: QM's text is re-fonted into EllesmereUI's face (Skin.Font), the
per-module key wins, and the EUI skin replay re-applies it. Each mutant copies
src/Facteur into scratch/qm-mut/qm033-<n>, changes ONE thing, and runs
font.lua (the suite that owns the promise) against that copy. A mutant counts
as CAUGHT only when a real ``FAIL`` line naming the expected check appears;
``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN and a pattern that no longer exists is
INVALID -- never "caught".

The card's three: (i) the helper no-ops, (ii) the size is dropped while
re-fonting, (iii) the per-module override is ignored. The rest pin the replay
path, the factory, and the static one-creation-path check.

    python3 tools/harness/mutate-qm033.py [--keep]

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
SUITE = "font.lua"

CORE = os.path.join("Core", "Core.lua")
SKIN = os.path.join("UI", "Skin.lua")
EUI = os.path.join("UI", "Eui.lua")
VENDOR = os.path.join("UI", "Vendor.lua")

# (name, file, original, replacement, expected FAIL text, what it breaks)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   vi factory-skips-the-face -- the face is applied AFTER the factory now:
#       Skin.TextPx sets size and face on the physical-pixel path (0.26.4 7c7da54),
#       so skipping skin.Font at creation is invisible to font.lua [1] (the mutant
#       applies and the suite stays green). The rule moved, not the file: retired
#       here as lost coverage rather than scored as a pass.
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   iv replay-does-not-refont -- Sketch() re-applies the current face by itself
#       (0.26.4 7c7da54 moved face resolution into Skin), so dropping the
#       RefreshFonts() call from Replay() changes nothing font.lua [4] can see: it
#       passes either way. The face is still pinned by i (the helper no-ops) and by
#       [4]'s own stale-face audit.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i helper-no-ops", SKIN,
     "    local path = Skin.FontPath()\n    if not path then return fs end",
     "    local path = nil   -- MUTANT: the face is never resolved\n    if not path then return fs end",
     "[1] every fontstring carries EllesmereUI's EXPRESSWAY face",
     "the helper no-ops: nothing is ever re-fonted"),
    ("ii size-dropped", SKIN,
     'fs:SetFont(path, tonumber(sz) or 12, fl or "")',
     'fs:SetFont(path, 12, fl or "")   -- MUTANT: one size fits all',
     "[1] ...each at its PHYSICAL-pixel size (or its template's when it states none)",
     "re-fonting drops the template's size (the 16px title becomes 12)"),
    ("iii override-ignored", SKIN,
     "    local get = eui.GetFontPath\n    if type(get) == \"function\" then",
     "    local get = eui.GetFontPath\n    if false and type(get) == \"function\" then   -- MUTANT: key never asked",
     "[2] GetFontPath('facteur') beats EXPRESSWAY",
     "the per-module font override is ignored; EXPRESSWAY always wins"),
    ("v static-escape", VENDOR,
     '    local fs = ns.FontString(parent, nil, "OVERLAY", template)',
     '    local fs = parent:CreateFontString(nil, "OVERLAY", template)   -- MUTANT',
     "[5] no shipped file creates a fontstring outside ns.FontString",
     "a surface can create a fontstring the skin never sees"),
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
    invalid = []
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
