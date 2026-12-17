#!/usr/bin/env python3
"""mutate-qm123.py -- prove the + ORDER popup's item SEARCH enforces its rules.

QM-123 turns the popup's ITEM field into a search box (ns.ItemIndex), adds a
result list, drag-and-drop from the bags and a ChatFrameUtil.InsertLink listener.
Each mutant is ONE literal replacement in a copy of src; tools/harness/orders.lua
must print a real `FAIL  <check name>` line naming the check below.

  MA  a row click stores no id (ADD falls back to the old text path)
  MB  Enter with no highlight takes the first match (the guess)
  MC  a drop never calls ReleaseCursor (the item stays on the cursor)
  MD  the result list's level is not above the popup
  ME  the cursor poll never stops after the popup hides
  MF  the InsertLink listener ignores focus
  MG  the list never repaints when the index reports a name

Run:  python tools/harness/mutate-qm123.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
-- anchors: UI/Orders.lua: PickSet, SearchEnter, ItemDrop, SearchEnsureList, DropPollStop, EnsureInsertHook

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

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm123"), "qm123")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

UI = "UI/Orders.lua"

PICK_SET = "    pop.itemID = math.floor(id)"
ENTER_RESOLVE = ('        local id, why = UI.ResolveItem(tostring(box and box.GetText'
                 ' and box:GetText() or ""))')
DROP_RELEASE = ("    if type(main) == \"table\" and type(main.ReleaseCursor) == \"function\" then\n"
                "        pcall(main.ReleaseCursor)\n"
                "    end\n"
                "    return id ~= nil\n"
                "end\n"
                "\n"
                "--- A drop on the page-level")
LIST_LEVEL = ("    -- QTY/CAP row under it never draws through a result row.\n"
              "    list:SetFrameStrata(\"DIALOG\")\n"
              "    list:SetFrameLevel(popLevel + 20)")
POLL_STOP = "    if type(pop.SetScript) == \"function\" then pop:SetScript(\"OnUpdate\", nil) end"
LINK_FOCUS = "        if type(box.HasFocus) ~= \"function\" or not box:HasFocus() then return end"
READY_REPAINT = "        pcall(index.OnReady, function() if UI.SearchIsOpen() then SearchRepaint() end end)"

# (tag, what, file, old, new, needle that must appear in a FAIL line)
MUTANTS = [
    ("MA", "a row click stores no id", UI, PICK_SET,
     "    pop.itemID = nil",
     "[20a] clicking a row picks THAT item"),
    ("MB", "Enter with no highlight takes the first match", UI, ENTER_RESOLVE,
     ("        local first = (tonumber(pop.searchOffset) or 0) + 1\n"
      "        local hit = pop.searchHits and pop.searchHits[first]\n"
      "        local id, why = hit and hit.itemID, nil"),
     "[20b] Enter with NO highlight and an ambiguous name stores nothing"),
    ("MC", "a drop never hands the cursor back", UI, DROP_RELEASE,
     ("    return id ~= nil\n"
      "end\n"
      "\n"
      "--- A drop on the page-level"),
     "[20e] ...hands the cursor back EXACTLY once"),
    ("MD", "the result list is not above the popup", UI, LIST_LEVEL,
     ("    -- QTY/CAP row under it never draws through a result row.\n"
      "    list:SetFrameStrata(\"DIALOG\")\n"
      "    list:SetFrameLevel(popLevel)"),
     "[20i] the list is DIALOG and ABOVE the popup"),
    ("ME", "the cursor poll survives the popup hiding", UI, POLL_STOP,
     "    if false then end",
     "[20g] hiding the popup REMOVES the OnUpdate script"),
    ("MF", "the InsertLink listener ignores focus", UI, LINK_FOCUS,
     "        if type(box) ~= \"table\" then return end",
     "[20h] with another field focused NOTHING is inserted"),
    ("MG", "the list never repaints on the index's report", UI, READY_REPAINT,
     "        pcall(index.OnReady, function() return end)",
     "[20d] ...and when the name lands the list fills WITHOUT a keystroke"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    path = os.path.join(root, rel)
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
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "orders.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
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
