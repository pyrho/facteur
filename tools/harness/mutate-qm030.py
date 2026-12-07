#!/usr/bin/env python3
"""mutate-qm030.py -- prove tools/harness/ux4.lua block [12] is not vacuous.

-- anchors: Core/Core.lua: glyph
-- anchors: UI/Eui.lua: Skin
-- anchors: UI/Skin.lua: caret

QM-030: one control, one glyph -- close buttons carry ONE "X" (no template
glyph, no SetText on the button, and the EllesmereUI skin's own glyph replaces
ours instead of stacking) and the fold caret is two hairlines with no third
mark. Each mutant copies src/Facteur into scratch/qm-mut/qm030-<n>,
changes ONE thing, and runs ux4 against that copy. A mutant counts as CAUGHT
only when a real ``FAIL`` line naming the expected check appears; ``0 PASS /
0 FAIL`` is SUITE-DID-NOT-RUN, never "caught" (the suite must have run).

    python3 tools/harness/mutate-qm030.py [--keep]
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
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))

# (name, file, original, replacement, expected FAIL text, what it breaks)
#
# NOTE on mutant A: UIMenuButtonStretchTemplate's own glyph is created by the
# CLIENT out of the template's XML, which the strict stub never materialises --
# re-adding the template line to a stub run is invisible and would "survive"
# for the wrong reason. The mutant injects the same second region that the
# template (and EUI's skin) draws, which is what the suite can count.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A template-glyph-region",
     os.path.join("Core", "Core.lua"),
     '    glyph:SetText("X")\n',
     '    glyph:SetText("X")\n    btn:CreateTexture(nil, "OVERLAY")   -- MUTANT: the template glyph\n',
     "exactly one X fontstring",
     "a second glyph region on the close button (the template/EUI texture)"),
    ("B settext-x-on-button",
     os.path.join("Core", "Core.lua"),
     '    glyph:SetText("X")\n',
     '    glyph:SetText("X")\n    btn:SetText("X")   -- MUTANT: the old SetText("X")\n',
     "carries no text",
     "the old SetText(\"X\") next to the template glyph"),
    ("C dart-back",
     os.path.join("UI", "Skin.lua"),
     "    c = { arms = { up, down }, open = true }\n",
     '    c = { arms = { up, down }, open = true }\n    c.dart = bar(px * 2, px * 2)   -- MUTANT\n',
     "no third mark",
     "the turned square in the caret's apex (the third mark)"),
    ("D one-arm-not-turned",
     os.path.join("UI", "Skin.lua"),
     "    up:SetRotation(math.rad(45))\n",
     "",
     "both hairlines turned",
     "one caret hairline never rotated (no chevron)"),
    ("E skin-glyph-stacks",
     os.path.join("UI", "Eui.lua"),
     '    if kind == "CloseButton" and ok and type(frame) == "table" then',
     '    if false and kind == "CloseButton" then   -- MUTANT: no hand-off',
     "the house glyph replaces ours",
     "our X stays visible under the skin's own glyph (two X's with EUI)"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", (addon_dir if os.name == "posix" else addon_dir.replace("/", "\\")), "harness.lua", "ux4.lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm030-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_out = run_suite(base_dir)
    base_pass = sum(1 for l in base_out.splitlines() if l.startswith("PASS"))
    base_fail = sum(1 for l in base_out.splitlines() if l.startswith("FAIL"))
    print("baseline: %d PASS / %d FAIL" % (base_pass, base_fail))
    if base_fail or base_pass == 0:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        print(base_out[-3000:])
        return 2
    if not keep:
        shutil.rmtree(base_dir, ignore_errors=True)

    caught = 0
    missed = []
    invalid = []
    for i, (name, rel, old, new, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm030-%02d" % i)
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

        out_text = run_suite(work)
        passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
        fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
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
