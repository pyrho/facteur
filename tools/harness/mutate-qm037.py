#!/usr/bin/env python3
"""mutate-qm037.py -- prove the QM-037 checks are not vacuous.

QM-037 (the footer rework):
  * the ITEMS footer carries NO Settings button and NO Copy debug button (the tab
    bar is the door to Settings, Copy debug lives on that page);
  * the Fill button is the ONE primary action: a filled accent rectangle
    (rgba(accent, .75)) with the accent's own near-black ink at full opacity, a
    fixed wide-enough width, 10.5px letterspaced type, taller than its ghost;
  * hover .90 / press .65, and a disabled CTA with NOTHING of the accent on it
    that takes no clicks;
  * the mail summary is chained off the ghost, so no count can push into it.

Each mutant copies src/Quartermaster into scratch/qm-mut/qm037-<n>, changes ONE
thing, and runs the suite that owns the promise (ux1.lua for the footer, ux3.lua
for the token). A mutant counts as CAUGHT only when a real ``FAIL`` line naming
the expected check appears; ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern
that no longer exists is INVALID, and a suite that ends in ``RUN error`` is
RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm037.py [--keep]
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
MUTANTS = [
    ("i  fill-flat-like-the-ghost", MAIN,
     CTA_BG,
     "ns.PaintTex(mailButton.bg, C.panelAlt)   -- MUTANT: the CTA reads as a ghost",
     "[7] the CTA is an accent FILL at .75", "ux1.lua",
     "the primary action loses its accent fill and looks like the ghost"),

    ("ii settings-button-back-on-items", MAIN,
     GHOST_MAKE,
     '    local whoBtn = Make("Settings", 96, function() end)   -- MUTANT: the redundant button\n'
     + GHOST_MAKE,
     "[7] no Settings button and no Copy debug button is built with the ITEMS tab", "ux1.lua",
     "the ITEMS footer gets its Settings button back (the tab bar already owns Settings)"),

    ("iii copy-debug-back-on-items", MAIN,
     GHOST_MAKE,
     '    local dbgBtn = Make("Copy debug", 96, function() end)   -- MUTANT: the duplicate\n'
     + GHOST_MAKE,
     "[7] no Settings button and no Copy debug button is built with the ITEMS tab", "ux1.lua",
     "the ITEMS footer gets a second Copy debug button beside the one on SETTINGS"),

    ("iv ink-painted-white", MAIN,
     CTA_INK,
     "        ns.PaintText(mailButton.label, C.text)   -- MUTANT: white on a .75 accent fill",
     "[7] the CTA's text is near-black at full opacity", "ux1.lua",
     "the CTA keeps white body ink on the accent fill (unreadable)"),

    ("v disabled-keeps-the-accent", MAIN,
     DISABLED_BG,
     "            ns.PaintTex(mailButton.bg, C.accent, act.fill)   -- MUTANT: still accent",
     "[7] ...its surface drops the accent for white .11", "ux1.lua",
     "an empty Fill still wears the accent, so it looks pressable"),

    ("vi disabled-still-clickable", MAIN,
     "    mailButton:SetEnabled(live)",
     "    mailButton:SetEnabled(true)   -- MUTANT: never disabled",
     "[7] with nothing to mail the CTA is disabled", "ux1.lua",
     "the dead CTA keeps taking clicks"),

    ("vii hover-step-dropped", MAIN,
     CTA_ENTER,
     "        self.__step = nil   -- MUTANT: no hover lift\n"
     '        if not GameTooltip then return end\n',
     "[7] hover takes the fill to .90", "ux1.lua",
     "hovering never lifts the fill to .90"),

    ("viii cta-same-height-as-ghost", MAIN,
     "        b:SetSize(width, 32)",
     "        b:SetSize(width, 26)   -- MUTANT: the CTA is not taller",
     "[7] the CTA is taller than the ghost", "ux1.lua",
     "the primary action stops standing above the ghost"),

    ("ix note-anchored-to-the-cta", MAIN,
     '    note:SetPoint("LEFT", refreshButton, "RIGHT", 12, 0)',
     '    note:SetPoint("LEFT", mailButton, "RIGHT", 12, 0)   -- MUTANT: the CTA can reach it',
     "[7] a 3-digit count widens nothing", "ux1.lua",
     "the summary is no longer chained clear of the CTA"),

    ("x  no-letterspacing", MAIN,
     "            b.label:SetSpacing(ACT.spacing)",
     "            b.label:SetSpacing(0)   -- MUTANT: no .06em",
     "[7] the CTA label is 10.5px with .06em letterspacing", "ux1.lua",
     "the CTA loses its letterspacing"),

    ("xi count-off-the-button", MAIN,
     '    mailButton.label:SetText(live and (("FILL %s %d"):format(DOT, count)) or "FILL MAIL")',
     '    mailButton.label:SetText("FILL MAIL")   -- MUTANT: the CTA hides its effect',
     "[7] the CTA states its effect", "ux1.lua",
     "the CTA stops stating how many items it will send"),

    ("xii ghost-wears-the-accent", MAIN,
     GHOST_BORDER,
     GHOST_BORDER.replace(
         "        AddBorder(b, C.borderControl, px)\n",
         "        AddBorder(b, C.accent, px)   -- MUTANT: two accent controls in the footer\n"),
     "[7] ...and it is the only accent surface in the footer", "ux1.lua",
     "the ghost borrows the accent, so nothing reads as THE action"),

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
        ["node", "run.js", addon_dir.replace("/", "\\"), "harness.lua", suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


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
            missed.append(name)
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
            missed.append(name)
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
            missed.append(name)
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\n%d of %d mutants CAUGHT" % (caught, len(MUTANTS)))
    if missed:
        print("not caught: " + ", ".join(missed))
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
