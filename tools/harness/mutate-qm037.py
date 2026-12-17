#!/usr/bin/env python3
"""mutate-qm037.py -- prove the QM-037 checks are not vacuous.

-- anchors: UI/Main.lua: FooterLabel
-- anchors: UI/Skin.lua: ActionFont

QM-037 (the footer rework):
  * the ITEMS footer carries NO Settings button and NO Copy debug button (the tab
    bar is the door to Settings, Copy debug lives on that page);
  * the Fill button is the ONE primary action: a filled accent rectangle
    (rgba(accent, .75)) with the accent's own near-black ink at full opacity, a
    fixed wide-enough width, 10.5px letterspaced type, taller than its ghost;
  * hover .90 / press .65, and a disabled CTA with NOTHING of the accent on it
    that takes no clicks;
  * the mail summary is chained off the ghost, so no count can push into it.

Each mutant copies src/Facteur into scratch/qm-mut/qm037-<n>, changes ONE
thing, and runs the suite that owns the promise (ux1.lua for the footer, ux3.lua
for the token). A mutant counts as CAUGHT only when a real ``FAIL`` line naming
the expected check appears; ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern
that no longer exists is INVALID, and a suite that ends in ``RUN error`` is
RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm037.py [--keep]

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

MAIN = os.path.join("UI", "Main.lua")
SKIN = os.path.join("UI", "Skin.lua")

CTA_BG = 'ns.PaintTex(mailButton.bg, C.accent, (step and act[step]) or act.fill)'
GHOST_MAKE = '    local refreshButton = Make("REFRESH", 92, function() Refresh() end)\n'
GHOST_BORDER = ('        local b = CreateFrame("Button", nil, footer)\n'
                '        b:SetSize(width, 26)\n'
                '\n'
                '        local bBg = Solid(b, "BACKGROUND", -4, C.panelAlt)\n'
                '        bBg:SetAllPoints(b)\n'
                '        AddBorder(b, C.borderControl, px)\n')
CTA_ENTER = ('        self.__step = "hover"\n'
             '        ActionStep(self, "hover")\n'
             '        if not GameTooltip then return end\n')
CTA_INK = "        ns.PaintText(mailButton.label, C.onAccent or C.text)"
DISABLED_BG = "            ns.PaintTex(mailButton.bg, C.text, act.off)"

# (name, file, original, replacement, expected FAIL text, suite, what it breaks)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   i  fill-flat-like-the-ghost -- QM-070: the CTA and the ghost were only 'different'
#      because the CTA was OUTLINED; the fill mutant proved the outline, which is gone.
#
#   ii settings-button-back-on-items / iii copy-debug-back-on-items -- the items page's
#      REFRESH button was replaced by QM-052's re-judging pass (notes/thinking/QM-052.md);
#      Make('REFRESH', 92, ...) no longer exists.
#
#   iv ink-painted-white / v disabled-keeps-the-accent -- the ink model moved into
#      Skin.TextPx/ApplyPx in 0.26.4 (7c7da54); Main.lua no longer paints colours.
#
#   vii hover-step-dropped -- the button step machine (self.__step) was removed with
#      QM-070's CTA rework.
#
#   viii cta-same-height-as-ghost -- QM-070: the two buttons no longer share a height by
#      construction; mutate-qm070.py owns the height.
#
#   x  no-letterspacing -- letterspacing became a Skin token in 0.26.4 (7c7da54) and
#      QM-072 moved the CTA's text into FooterLabel; the literal is gone.
#
#   xii ghost-wears-the-accent -- the ghost's accent came from the shared action-button
#      factory QM-070 split into the ActionFont/ghost paths; the factory line is gone.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [

    ("vi disabled-still-clickable", MAIN,
     "    mailButton:SetEnabled(live)",
     "    mailButton:SetEnabled(true)   -- MUTANT: never disabled",
     "[7] with nothing to mail the CTA is disabled", "ux1.lua",
     "the dead CTA keeps taking clicks"),

    ("ix note-anchored-to-the-cta", MAIN,
     '    note:SetPoint("LEFT", refreshButton, "RIGHT", 12, 0)',
     '    note:SetPoint("LEFT", mailButton, "RIGHT", 12, 0)   -- MUTANT: the CTA can reach it',
     "[7] a 3-digit count widens nothing", "ux1.lua",
     "the summary is no longer chained clear of the CTA"),

    ("xi count-off-the-button", MAIN,
     '    mailButton.label:SetText(live and (("FILL %s %d"):format(DOT, count)) or "FILL MAIL")',
     '    mailButton.label:SetText("FILL MAIL")   -- MUTANT: the CTA hides its effect',
     "[7] the CTA states its effect", "ux1.lua",
     "the CTA stops stating how many items it will send"),

    ("xiii onAccent-becomes-white", SKIN,
     '    Put("onAccent", ar * ACTION_INK, ag * ACTION_INK, ab * ACTION_INK, 1)',
     '    Put("onAccent", 1, 1, 1, 1)   -- MUTANT: white ink on the accent',
     "[1] onAccent is near-black and derived from the accent", "ux3.lua",
     "the ink token stops being derived near-black and goes white"),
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

    suites = sorted({m[5] for m in MUTANTS})
    base_dir = os.path.join(MUTROOT, "qm037-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    for suite in suites:
        base_pass, base_fail = score(run_suite(base_dir, suite))
        print("baseline %-12s %d PASS / %d FAIL" % (suite, base_pass, len(base_fail)))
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
    for i, (name, rel, old, new, expect, suite, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm037-%02d" % i)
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

        out_text = run_suite(work, suite)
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
