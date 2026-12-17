#!/usr/bin/env python3
"""mutate-qm245.py -- prove the SETTINGS page's vertical rule cannot be quietly
reverted.

QM-245 replaced the page's per-block `top` literals with ONE cursor
(UI/Settings.lua: `Column` / `Take` / `TextBlock`) and pinned the whole page
with tools/harness/qm245.lua. Two mutants put the defect back, one way each, and
the suite must print a real `FAIL  <check name>` naming it:

  MA  the digest row and the fade row are anchored to the same `top` literal
      again (the 0.29.46 report: a switch drawn through the slider) -- CAUGHT by
      [4] "the digest row and the fade row are at DIFFERENT tops"
  MB  the digest row reserves no height for its own hint -- CAUGHT by [2]
      "every child sits inside its block's own measured box"
  MC  the digest hint is placed inside its own row's control band, same block
      on the cursor -- CAUGHT by [2] "no two visible children intersect (same
      block included)", the assertion the round-2 review asked for by name

The unmutated tree is scored FIRST: a red baseline refuses to score, because
from a red baseline a survivor and a broken check read the same.

Run:  python3 tools/harness/mutate-qm245.py [MA MB ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or a pattern is not in the file EXACTLY ONCE.
           An unappliable mutant is a RED, never a skip.
-- anchors: UI/Settings.lua: BuildDigestSwitch, BuildFade, Take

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm245"), "qm245")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

SETTINGS = "UI/Settings.lua"
SUITE = "qm245.lua"

# The digest row's cursor line, verbatim from BuildDigestSwitch.
DIGEST_TAKE = '    local top = Take("who", 20 + HINT_AIR + hintH)'
# The fade row's, verbatim from BuildFade.
FADE_TAKE = '    local top = Take("who", rowH + HINT_AIR + hintH)'
# The defect: neither row consumes the cursor any more, both state the literal
# the pre-merge page had for the fade slider (306).
DIGEST_LITERAL = "    local top = 306"
FADE_LITERAL = "    local top = 306"
# The other half of the class: the row is on the cursor but its box forgets the
# hint's own line -- the next row is then only 8 units below the CONTROL.
DIGEST_NO_HEIGHT = '    local top = Take("who", 20)'
# The review's third case (QM-245 round 2): the guard that said "only compare
# children of different blocks" let a hint drawn through its own row's control
# pass. Same block, both children inside the box, and still unreadable.
DIGEST_HINT_PLACE = '    hint:SetPoint("TOPLEFT", 20, -(top + 20 + HINT_AIR))'
DIGEST_HINT_IN_ROW = '    hint:SetPoint("TOPLEFT", 20, -(top + 4))   -- MUTANT: inside the button band'

# (tag, description, file, [(old, new), ...], expected FAIL substring)
MUTANTS = [
    ("MA", "both rows anchored to the same `top` literal again (the 0.29.46 report)",
     SETTINGS, [(DIGEST_TAKE, DIGEST_LITERAL), (FADE_TAKE, FADE_LITERAL)],
     "[4] the digest row and the fade row are at DIFFERENT tops"),
    ("MB", "the digest row reserves no height for its own hint",
     SETTINGS, [(DIGEST_TAKE, DIGEST_NO_HEIGHT)],
     "[2] 0.64: every child sits inside its block's own measured box"),
    ("MC", "the digest hint is drawn inside its own row's control band (same block)",
     SETTINGS, [(DIGEST_HINT_PLACE, DIGEST_HINT_IN_ROW)],
     "[2] 0.64: no two visible children intersect"),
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
    root = fresh("baseline-qm245")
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
