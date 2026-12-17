#!/usr/bin/env python3
"""mutate-qm197.py -- prove the window RESIZE cannot be walked around.

QM-197: the window is resizable from one bottom-right grip, its floor is the
default 620x560, its ceiling is the screen at the live UI scale, and every
derived width follows the LIVE frame from ONE place (Main.Relayout's table `L`)
while the pages re-derive their own column tables. Every mutant below breaks ONE
of those promises in a copy of src; the named check in ux1.lua must print a real
`FAIL  <check name>` line naming it. The suite's baseline runs FIRST: a red
baseline refuses to score.

  QA  the min-size clamp is ignored -- a drag below the floor leaves the window
      at 400x300 and the floor is a silent no-op
      QM-232 nested the clamp under the resize kill switch (`if on then`), so the
      re-aim carries the 8-space indent; the clamp itself is unchanged.
  QB  a hardcoded 592 in a layout path -- the content area stops following the
      frame and a wider window keeps the default row width
  QC  the pages are not told the frame moved -- STOCK's ONE column table stays
      at the load-time 594 while the page grew around it (the QM-149 zig-zag)
  QD  UI_SCALE_CHANGED re-states the bounds but never re-derives the layout
  QE  the window POLLS with an OnUpdate instead of subscribing to the event
  QF  the grip's drag calls StartMoving -- sizing becomes a second MOVE handle
  QG  the derived name-column width is frozen at the default 289

Run:  python3 tools/harness/mutate-qm197.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Main.lua: ApplyLayout, ApplyBounds, OnSize, OnDisplayEvent,
            BuildGrip, Build, Relayout; UI/Tabs.lua: Tabs.Resize; UI/Stock.lua:
            UI.Relayout, PlaceColumns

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm197"), "qm197")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

MAIN = "UI/Main.lua"
TABS = "UI/Tabs.lua"
SUITE = "ux1.lua"

# The floor, applied in the addon's own OnSizeChanged (the client's bounds are
# the other half; this is the half that still answers a refused SetResizeBounds).
FLOOR = """        if fw < WIN_W then fw = WIN_W end
        if fh < WIN_H then fh = WIN_H end"""
# The ONE derivation of the content area.
CONTENT = "    L.content = w - GUTTER"
# The ONE derivation of the name column (it absorbs the slack; REASON_W/CHIP_W keep theirs).
LABEL = """    L.content = w - GUTTER
    L.label = L.content - 33 - 8 - REASON_W - 8 - CHIP_W - 10"""
# The page hook Tabs.Resize calls (a page's own column re-derivation).
HOOK = '            local hook = rawget(page, "__qmRelayout")'
# UI_SCALE_CHANGED: bounds AND layout.
SCALEEVENT = """        Main.ApplyBounds()
        Main.Relayout(true)"""
# The subscription (never a poll).
EVENT = '    events:RegisterEvent("UI_SCALE_CHANGED")'
# The grip's drag is SIZING, not moving.
GRIP = '        local ok = pcall(frame.StartSizing, frame, "BOTTOMRIGHT")'

MUTANTS = [
    ("QA", "the min-size clamp is ignored (a drag below the floor is allowed)", MAIN, FLOOR,
     """        if false then fw = WIN_W end
        if false then fh = WIN_H end""",
     SUITE, "[18] dragging below the floor clamps to exactly 620x560"),
    ("QB", "a hardcoded 592 in a layout path (the content stops following the frame)", MAIN, CONTENT,
     "    L.content = 592",
     SUITE, "[18] the scroll content is the window less its 28px gutter"),
    ("QC", "the pages are never told the frame moved (their columns stay at 594)", TABS, HOOK,
     "            local hook = nil",
     SUITE, "[18] a page re-derives its ONE column table on a resize"),
    ("QD", "UI_SCALE_CHANGED never re-derives the layout", MAIN, SCALEEVENT,
     "        Main.ApplyBounds()",
     SUITE, "[18] UI_SCALE_CHANGED re-runs the layout"),
    ("QE", "the window POLLS with an OnUpdate instead of subscribing", MAIN, EVENT,
     '    events:SetScript("OnUpdate", function() Main.OnDisplayEvent("UI_SCALE_CHANGED") end)',
     SUITE, "[18] the window SUBSCRIBES to UI_SCALE_CHANGED"),
    ("QF", "the grip's drag moves the window instead of sizing it", MAIN, GRIP,
     "        local ok = pcall(frame.StartMoving, frame)",
     SUITE, "[18] a grip drag starts SIZING the window"),
    ("QG", "the derived name-column width is frozen at the default", MAIN, LABEL,
     """    L.content = w - GUTTER
    L.label = 289""",
     SUITE, "[18] ...and the name column grew with it"),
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
    for suite in sorted(set(m[5] for m in MUTANTS if m[0] in only or not only)):
        root = fresh("baseline-" + suite.rsplit(".", 1)[0])
        out = run_node(root, suite)
        passes, fails, errors = counts(out)
        print("baseline %-11s: %d PASS / %d FAIL" % (suite, len(passes), len(fails)))
        if not passes or fails or errors:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            for l in (fails + errors)[:3]:
                print("         " + l[:170])
            return 2

    caught = survived = invalid = total = 0
    for tag, what, fname, old, new, suite, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, fname)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], fname))
            invalid += 1
            continue
        out = run_node(root, suite)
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
