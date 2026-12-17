#!/usr/bin/env python3
"""mutate-qm247.py -- prove the eased fade cannot be quietly reverted, and that
the ITEMS page stays a page.

QM-247 fixed two things and tools/harness/qm247.lua pins them:

  * the ITEMS view was drawn straight on the window, under every other page, so
    at any fade below 100 % it showed through SETTINGS / STOCK / ORDERS. It is
    now a page (`FacteurItemsPage`) that Main parents its own widgets to and
    Tabs.Apply hides like the others.
  * the hover lift / leave drop EASED (0.18 s, 12 C_Timer steps, smoothstep)
    instead of snapping between the saved value and 1.00.

Three mutants break exactly one promise each, and the suite must print a real
`FAIL  <check name>` naming it:

  MA  the ease replaced by a straight line (`return n`) -- CAUGHT by [7]
      ("the fixture's third step lands on the EASED value, not on the line";
      the curve checks at p = 0.25 / 0.75 fail first)
  MB  the cancelled curve is left RUNNING when the cursor comes back (the token
      check goes out of the step) -- CAUGHT by [5] ("the cancelled step is
      INERT"): the stale chain keeps writing alphas towards 0.65
  MC  the ITEMS page registered but Main's content left on the window (the
      0.29.47 defect, verbatim: the summary line back on `frame`) -- CAUGHT by
      [1] ("every ITEMS widget is parented to the items page")

The unmutated tree is scored FIRST: a red baseline refuses to score, because
from a red baseline a survivor and a broken check read the same.

Run:  python3 tools/harness/mutate-qm247.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or the pattern is not in the file EXACTLY ONCE.
           An unappliable mutant is a RED, never a skip.
-- anchors: Core/Core.lua: Fade.Ease, Fade.Animate, Step
-- anchors: UI/Main.lua: itemsPage, FacteurSummary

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

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm247"), "qm247")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

CORE = "Core/Core.lua"
MAIN = "UI/Main.lua"
SUITE = "qm247.lua"

# The ease, verbatim from Fade.Ease.
EASE = "    return n * n * (3 - 2 * n)"
# The same curve as a straight line: a fade that starts and stops at full speed.
LINEAR = "    return n"

# The token guard at the head of a step, verbatim from the local `Step`.
GUARD = """    if my ~= animToken then return end      -- a newer curve owns the surfaces
"""
# The step without its guard: the curve it belonged to is cancelled, but this
# chain keeps writing alphas (and keeps scheduling) alongside the new one.
NO_GUARD = ""

# The summary line, parented where QM-247 put it.
SUMMARY_ON_PAGE = '    summaryFS = Main.Px(ns.FontString(Main.itemsPage, "FacteurSummary"'
# The 0.29.47 defect: the window's own content back on the window frame, under
# every page and visible through them at any fade below 100 %.
SUMMARY_ON_WINDOW = '    summaryFS = Main.Px(ns.FontString(frame, "FacteurSummary"'

# The footer band and the chip row, parented where QM-247 put them (round 1 of
# this card left both unnamed and unpinned, so both could go back on the window
# with the suite green -- the reviewer's finding).
FOOTER_ON_PAGE = '    local footer = CreateFrame("Frame", "FacteurFooter", Main.itemsPage)'
FOOTER_ON_WINDOW = '    local footer = CreateFrame("Frame", "FacteurFooter", frame)'
CHIP_ON_PAGE = '        local chip = MakeChip(Main.itemsPage, "Button", "FacteurChip" .. v)'
CHIP_ON_WINDOW = '        local chip = MakeChip(frame, "Button", "FacteurChip" .. v)'

# Fade.Animate's "nothing on screen" clause, verbatim. Without it a hidden window
# still queues a 0.18 s, 12-step curve nobody can see (Part B.3).
LIVE_GUARD = "    if math.abs(from - target) < 1e-6 or not Fade.Live() or not timer then"
NO_LIVE_GUARD = "    if math.abs(from - target) < 1e-6 or not timer then"

# (tag, description, file, [(old, new), ...], expected FAIL substring)
MUTANTS = [
    ("MA", "the ease replaced by a straight line",
     CORE, [(EASE, LINEAR)],
     "[7] at p = 0.25 the eased progress is 0.15625"),
    ("MB", "the cancelled curve is left running on re-enter (no token check)",
     CORE, [(GUARD, NO_GUARD)],
     "[5] ...the cancelled step is INERT"),
    ("MC", "the ITEMS content back on the window (the 0.29.47 leak)",
     MAIN, [(SUMMARY_ON_PAGE, SUMMARY_ON_WINDOW)],
     "[1] every ITEMS widget is parented to the items page"),
    ("MD", "the FILL MAIL / REFRESH footer band back on the window",
     MAIN, [(FOOTER_ON_PAGE, FOOTER_ON_WINDOW)],
     "[1] the leaked ITEMS frame FacteurFooter is not visible under SETTINGS"),
    ("ME", "the filter chip row back on the window",
     MAIN, [(CHIP_ON_PAGE, CHIP_ON_WINDOW)],
     "[1] the leaked ITEMS frame FacteurChipkeep is not visible under SETTINGS"),
    ("MF", "the hidden-window guard deleted (a hidden window animates)",
     CORE, [(LIVE_GUARD, NO_LIVE_GUARD)],
     "[8] a HIDDEN window schedules NO timer when the cursor enters"),
]


def fresh(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = dst + "/src"
    shutil.copytree(SRC, root)
    return root


def apply(path, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines
              if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:] or [])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- baseline: the unmutated tree must be green, or nothing scores
    root = fresh("baseline-qm247")
    out = run_node(root, SUITE)
    passes, fails, errors = counts(out)
    print("baseline %-11s: %d PASS / %d FAIL" % (SUITE, len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, fname, patches, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, fname)
        applied, failed = True, None
        for old, new in patches:
            if not apply(target, old, new):
                applied = False
                failed = old
                break
        if not applied:
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, (failed or "")[:60], fname))
            invalid += 1
            continue
        out = run_node(root, SUITE)
        passes, fails, errors = counts(out)
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in errors[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails), named[0][:140]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, len(passes), len(fails), needle))
            if fails:
                print("         " + fails[0][:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
