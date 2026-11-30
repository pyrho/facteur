#!/usr/bin/env python3
"""mutate-qm036.py -- prove the QM-036 checks are not vacuous.

QM-036 (decision B + the square-button rule):
  * the section header label carries the ACCENT, body text never does;
  * every button is square (radius 0): no rounded art, no nineslice, no corner
    flag, and every UIPanelButtonTemplate button is handed to EUI's flat Button
    skin (ApplyButton fades the rounded template art).

Each mutant copies src/Quartermaster into scratch/qm-mut/qm036-<n>, changes ONE
thing, and runs euitheme.lua (the suite that owns the promise). A mutant counts
as CAUGHT only when a real ``FAIL`` line naming the expected check appears;
``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer exists is
INVALID, and a suite that ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm036.py [--keep]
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
SUITE = "euitheme.lua"

MAIN = os.path.join("UI", "Main.lua")

FILL = '    mailButton = Make("Fill mail", 210, function() Main.FillMail() end, true)\n'

# (name, file, original, replacement, expected FAIL text, what it breaks)
MUTANTS = [
    ("i header-back-to-plain-A", MAIN,
     "ns.PaintText(h.label, C.accent)",
     "ns.PaintText(h.label, C.textSection)   -- MUTANT: the A variant",
     "[2] the section header label IS the accent",
     "the section header drops the accent and goes back to the .41 white"),
    ("ii accent-on-row-label", MAIN,
     "ns.PaintText(row.label, C.text)",
     "ns.PaintText(row.label, C.accent)   -- MUTANT: accent bleeds into body text",
     "[2] row labels are NOT the accent",
     "the accent bleeds onto every row's item name"),
    ("iii accent-on-section-count", MAIN,
     "ns.PaintText(h.count, C.textDim)",
     "ns.PaintText(h.count, C.accent)   -- MUTANT: accent on a count",
     "[2] the section count beside the header is NOT the accent",
     "the accent bleeds onto the section count"),
    ("iv corner-flag-on-fill", MAIN,
     FILL,
     FILL + "    mailButton.__qmRadius = 6   -- MUTANT: a rounded corner flag\n",
     "[7] every button reports radius 0",
     "the Fill button declares a rounded radius"),
    ("v rounded-art-on-fill", MAIN,
     FILL,
     FILL + '    local rt = mailButton:CreateTexture(nil, "BACKGROUND")   -- MUTANT\n'
            '    rt:SetTexture("Interface\\\\Buttons\\\\UI-Panel-Button-Up")\n',
     "[7] every button reports radius 0",
     "the Fill button draws the rounded panel-button art"),
    ("vi nineslice-on-fill", MAIN,
     FILL,
     FILL + '    local nt = mailButton:CreateTexture(nil, "BACKGROUND")   -- MUTANT\n'
            "    nt:SetTextureSliceMargins(8, 8, 8, 8)\n",
     "[7] every button reports radius 0",
     "the Fill button's texture is ninesliced into a rounded rect"),
    ("vii template-button-not-handed-over", MAIN,
     "        ns.Eui.Button(keepBtn)\n",
     "        -- MUTANT: the handoff is gone, the rounded template art stays\n",
     "[7] static: every UIPanelButtonTemplate button is handed to the flat button skin",
     "a lazily built template button keeps its rounded art (the defect QM-036 fixed)"),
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

    base_dir = os.path.join(MUTROOT, "qm036-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_pass, base_fail = score(run_suite(base_dir))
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
    for i, (name, rel, old, new, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm036-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-38s INVALID  (pattern not found in %s)" % (name, rel))
            missed.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-38s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            missed.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-38s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:120]))
        elif fails:
            print("%-38s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            if "RUN error" in out_text:
                print("%-38s RUN-ERROR (%d PASS, no named FAIL) -- the suite aborted: %s"
                      % (name, passes, [l for l in out_text.splitlines() if "RUN error" in l][0][:140]))
            else:
                print("%-38s SURVIVED (%d PASS) -- %s" % (name, passes, why))
            missed.append(name)
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\n%d of %d mutants CAUGHT" % (caught, len(MUTANTS)))
    if missed:
        print("not caught: " + ", ".join(missed))
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
