#!/usr/bin/env python3
"""mutate-qm165.py -- prove the shortfall row's icon (QM-165) is tested.

QM-165: the FLOOR SHORTFALL rows drew the "?" placeholder on every row while
their names and prices were right. On 16001 the icon is a texture FILE ID (a
NUMBER) and C_Item.GetItemInfo answers nil until the id is cached, so the row
must accept the number, keep the "?" only while the face is in flight, ask the
client for the load ONCE per draw (C_Item.RequestLoadItemDataByID) and redraw
when ITEM_DATA_LOAD_RESULT lands. Each mutant is ONE literal replacement in a
copy of src; tools/harness/ahpanel.lua must print a real `FAIL  <check name>`
line naming the check below. The suite's baseline is run FIRST: a red baseline
refuses to score, because from there a survivor and a broken check are the same
reading.

  MA  an unresolved icon draws the "?" and never asks the client to load it
      (the defect shipped, half 2: nothing requests the item)
  MB  the load result no longer redraws the panel (the icon stays "?" forever)
  MC  the load is asked for on EVERY draw, cached rows included (a poll)
  MD  a numeric texture fileID is thrown away again (the defect shipped, half 1:
      the player's "?" on every row)

Run:  python3 tools/harness/mutate-qm165.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Auction.lua: Panel.Shortfalls, ItemFace, Panel.LayShorts, Panel.IconFailed, RequestLoadItemDataByID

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm165"), "qm165")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

PANEL = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# The unresolved-icon branch in Panel.LayShorts: the "?" and its ONE ask.
ICON_BRANCH = (
    "        local icon = d.icon\n"
    "        if type(icon) == \"string\" and icon ~= \"\" then\n"
    "            row.icon:SetTexture(icon)\n"
    "        elseif type(icon) == \"number\" then\n"
    "            row.icon:SetTexture(icon)\n"
    "        else\n"
    "            row.icon:SetTexture(QUESTION_ICON)\n"
    "            if not iconDead[d.itemID] then\n"
    "                iconWait[d.itemID] = true\n"
    "                AskIcon(d.itemID)\n"
    "            end\n"
    "        end"
)
# The boot OnEvent tail: the one call that turns a load result into a redraw.
BOOT_TAIL = "    end\n    Panel.QueueRefresh()\nend)"
# The icon's type guard in ItemFace.
ICON_GUARD = "    if type(icon) ~= \"string\" and type(icon) ~= \"number\" then icon = nil end"

# (tag, what, old, new, the check the suite must FAIL on)
MUTANTS = [
    ("MA", "an unresolved icon never asks the client to load the item",
     ICON_BRANCH,
     ICON_BRANCH.replace("                AskIcon(d.itemID)", "                -- AskIcon(d.itemID)", 1),
     "[13] (i) ...and ONE load request per draw names that row's itemID"),
    ("MB", "ITEM_DATA_LOAD_RESULT does not redraw the panel",
     BOOT_TAIL,
     "    end\n    if event ~= \"ITEM_DATA_LOAD_RESULT\" then Panel.QueueRefresh() end\nend)",
     "[13] (i) ITEM_DATA_LOAD_RESULT redraws the row's icon with the returned texture"),
    ("MC", "the load is asked for on every draw, cached rows included (a poll)",
     ICON_BRANCH,
     ICON_BRANCH.replace("        local icon = d.icon\n",
                         "        local icon = d.icon\n        AskIcon(d.itemID)\n", 1),
     "[13] (i) a cached item draws its fileID icon and asks for nothing"),
    ("MD", "a numeric texture fileID is thrown away again",
     ICON_GUARD,
     "    if type(icon) ~= \"string\" then icon = nil end",
     "[13] (i) a cached item draws its fileID icon and asks for nothing"),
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


def run_node(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + SUITE],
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
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- the baseline: an unmutated tree must be green, or nothing is scored.
    root = fresh("baseline")
    out = run_node(root)
    passes, fails, errors = counts(out)
    print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, PANEL)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], PANEL))
            invalid += 1
            continue
        out = run_node(root)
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
