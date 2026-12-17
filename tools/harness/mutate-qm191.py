#!/usr/bin/env python3
"""mutate-qm191.py -- prove the header MINIMIZE (QM-191) is tested, not just wired.

QM-191 adds a MINIMIZE button to Facteur's header that collapses the window to
the round minimap button which already ships (its left-click is
ns.Main:Toggle()). Both header buttons come from ONE builder, the collapse hides
the window AND its popups, a collapse keeps the selection (a close does not),
combat queues the hide on PLAYER_REGEN_ENABLED, and nothing is added to
UISpecialFrames.

The gate's real risk is not a typo: it is one of those six facts quietly
missing while the suite still reads green. Each mutant is a literal replacement
in a copy of src; its suite must print a real `FAIL  <check name>` line naming
the check below. THE BASELINE RUNS FIRST: a red baseline refuses to score,
because from there a survivor and a broken check are the same reading.

  MA  MINIMIZE hides the minimap icon too -> "the minimap icon is still there,
      still shown (nothing destroyed it)"
  MB  the new button is named and registered in UISpecialFrames -> "UISpecialFrames
      still lists the window alone (no button, no icon)"
  MC  a popup is parented to UIParent (outside the window) -> "and the minimum
      prompt"
  MD  combat hides without the lockdown guard -> "in combat MINIMIZE queues
      instead of touching the frame"
  ME  the collapse forgets the selection like a close -> "with the selection
      intact (a collapse is not a close)"
  MF  a second glyph on the minimize control -> "[8] ...and MINIMIZE draws ONE
      rule texture, no glyph string" (QM-227 moved MINIMIZE from the '_' glyph
      to the rule, so the mutant plants a SECOND fontstring on that button)

Run:  python3 tools/harness/mutate-qm191.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Main.lua: Main.HeaderButton, Main.Minimize, Main.BuildHeader, ClearSelection
-- suite:   ux2.lua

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

REPO = os.environ.get("QM_REPO",
                      os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm191"), "qm191")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))

MAIN = "UI/Main.lua"

# MA: the collapse takes the restore point down with it.
MIN_OK = ('    Main.minimizePending = false\n'
          '    Main.minimized = true\n'
          '    frame:Hide()\n')
MIN_BAD = ('    Main.minimizePending = false\n'
           '    Main.minimized = true\n'
           '    -- MUTANT MA: the new icon dies with the window\n'
           '    if ns.MinimapButtonPos then\n'
           '        local mm = ns.MinimapButtonPos()\n'
           '        if mm then mm:Hide() end\n'
           '    end\n'
           '    frame:Hide()\n')

# MB: the button is named and handed to the client's ESC list.
FRAME_OK = '    local b = CreateFrame("Button", nil, frame)\n'
FRAME_BAD = ('    local b = CreateFrame("Button", (slot == 1) and "FacteurMinimizeButton" or nil, frame)'
             '   -- MUTANT MB\n')
ESC_OK = ('    local minimize = Main.HeaderButton("_", 1)\n'
          '    minimize:SetScript("OnClick", function() Main.Minimize() end)\n')
ESC_BAD = ('    local minimize = Main.HeaderButton("_", 1)\n'
           '    minimize:SetScript("OnClick", function() Main.Minimize() end)\n'
           '    ns.EscClose("FacteurMinimizeButton")   -- MUTANT MB: one ESC hides the window AND the button\n')

# MC: a popup that neither the parent cascade nor OnHide owns survives the
# collapse -- the house-rule failure the OnHide hides exist for.
PROMPT_OK = '    local p = CreateFrame("Frame", "FacteurMinPrompt", frame, "BackdropTemplate")\n'
PROMPT_BAD = ('    local p = CreateFrame("Frame", "FacteurMinPrompt", UIParent, "BackdropTemplate")'
              '   -- MUTANT MC: not the window\'s child\n')
PROMPT_HIDE_OK = '        if Main.minPrompt then Main.minPrompt:Hide() end\n'
PROMPT_HIDE_BAD = '        -- MUTANT MC: OnHide no longer owns the prompt\n'

# MD: combat writes the protected frame anyway.
GUARD_OK = ('    if InCombat() then\n'
            '        Main.minimizePending = true\n'
            '        ns.Print("the window minimizes when combat ends")\n'
            '        return\n'
            '    end\n')
GUARD_BAD = '    -- MUTANT MD: the lockdown is not asked\n'

# ME: the collapse clears the selection like a close.
KEEP_OK = ('        if not Main.minimized then\n'
           '            if Main.ClearSelection then Main.ClearSelection() end\n'
           '        end\n')
KEEP_BAD = '        if Main.ClearSelection then Main.ClearSelection() end   -- MUTANT ME\n'

# MF: a second glyph on one control (the QM-030 defect class). QM-227 draws
# MINIMIZE as a rule texture, so the second mark is a fontstring planted beside
# it -- ux2 [8] pins `mf == 0` (one rule, no glyph string).
GLYPH_OK = '        b.rule = rule\n    else\n'
GLYPH_BAD = ('        b.rule = rule\n'
             '        -- MUTANT MF: a second glyph on the same control\n'
             '        local extra = ns.FontString(b, nil, "OVERLAY", "GameFontNormal")\n'
             '        extra:SetPoint("CENTER", b, "CENTER", 10, 0)\n'
             '        extra:SetText("X")\n'
             '    else\n')

MUTANTS = [
    ("MA", "the collapse hides the minimap icon too",
     MAIN, [(MIN_OK, MIN_BAD)], "ux2.lua",
     "the minimap icon is still there, still shown"),
    ("MB", "the new button is registered in UISpecialFrames",
     MAIN, [(FRAME_OK, FRAME_BAD), (ESC_OK, ESC_BAD)], "ux2.lua",
     "UISpecialFrames still lists the window alone"),
    # QM-205 RETIRED MC ("a popup nobody hides survives the collapse"): it patched
    # `Main.BuildMinPrompt`'s CreateFrame and `if Main.minPrompt then ...` -- the
    # minimum prompt was deleted by QM-199 (fa39480), and ux2 block [8] now
    # asserts the OPPOSITE ("the retired minimum prompt is not even a frame any
    # more"). A mutant that recreates the prompt would be the only way to break
    # that, and the code to make it a child of the window no longer exists.
    ("MD", "combat hides without the lockdown guard",
     MAIN, [(GUARD_OK, GUARD_BAD)], "ux2.lua",
     "in combat MINIMIZE queues instead of touching the frame"),
    ("ME", "the collapse forgets the selection like a close",
     MAIN, [(KEEP_OK, KEEP_BAD)], "ux2.lua",
     "with the selection intact"),
    ("MF", "a second glyph on the minimize control",
     MAIN, [(GLYPH_OK, GLYPH_BAD)], "ux2.lua",
     "and MINIMIZE draws ONE rule texture, no glyph string"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, pairs):
    """Replace every (old, new) ONCE; False when a pattern is not there exactly once."""
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    for old, new in pairs:
        if text.count(old) != 1:
            print("         pattern %r appears %d times" % (old[:60], text.count(old)))
            return False
        text = text.replace(old, new, 1)
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text)
    return True


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=2400,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines if l.startswith("RUN error") or "LOAD error" in l
              or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- the baseline: an unmutated tree must be green, or nothing is scored.
    root = fresh_copy("baseline")
    passes, fails, errors = counts(run_node(root, "ux2.lua"))
    print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, rel, pairs, suite, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, pairs):
            print("INVALID  %-3s APPLY FAILED: %s (not in %s exactly once)" % (tag, what, rel))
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
                  % (tag, what, len(passes), len(fails), named[0][:150]))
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
