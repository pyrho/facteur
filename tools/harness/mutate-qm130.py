#!/usr/bin/env python3
"""mutate-qm130.py -- prove the SUGGESTED block is a reading, never a write.

QM-130: a floor shortfall whose stock cannot be routed puts ONE suggested row on
the Orders page. It is derived from Judge.StockPass on every draw, it is never in
the header's `N open` count, and its click only PREFILLS the + ORDER popup -- the
player's ADD is the only write. Each mutant is ONE literal replacement in a copy
of src; orders.lua must print a real `FAIL  <check name>` line naming the check
below.

  MA  the block writes into the save while drawing (derived -> stored)
  MB  the suggestions are counted in the header's `N open`
  MC  the click saves the order itself, without the player's ADD
  MD  an item with `missing` 0 still draws a row
  ME  the skipped count is dropped (an unreadable roster goes silent)
  MF  the row goes back to a fixed 30-unit height

Run:  python tools/harness/mutate-qm130.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: Logic/Orders.lua: O.Suggest, O.Total
-- anchors: UI/Orders.lua: MakeSuggestRow, LayoutSuggest
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm130"), "qm130")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

LOGIC = "Logic/Orders.lua"
UI = "UI/Orders.lua"

LOW_GUARD = "        if item.low == true and units >= 1 then"
SKIPPED = "    out.skipped = math.max(0, math.floor(tonumber(pass.unknown) or 0))"
ROW_ADD = ("                out.rows[#out.rows + 1] = {\n"
           "                    itemID = id, name = QuietName(id) or (\"item \" .. tostring(id)),")
HEADER = "    local text = (\"ORDERS \\194\\183 %d open \\194\\183 %d units \\194\\183 est. %s\")"
CLICK = "        UI.AddOpen({ itemID = row.itemID, qty = row.units })"
HEIGHT = "    local rowH, labelBox, lineGap, _, topPad = RowBox()"

MUTANTS = [
    ("MA", "the block writes into the save while drawing (derived -> stored)", LOGIC, ROW_ADD,
     "                -- the suggestion is remembered in the save (the defect)\n"
     "                local book = Store(true)\n"
     "                if book then book.suggested = (tonumber(book.suggested) or 0) + 1 end\n"
     "                out.rows[#out.rows + 1] = {\n"
     "                    itemID = id, name = QuietName(id) or (\"item \" .. tostring(id)),",
     "[17e] db.stock is byte-identical after a page draw"),
    ("MB", "the suggestions are counted in the header's `N open`", LOGIC, HEADER,
     "    local suggested = O.Suggest()\n"
     "    t.open = t.open + #suggested.rows\n"
     "    local text = (\"ORDERS \\194\\183 %d open \\194\\183 %d units \\194\\183 est. %s\")",
     "[17c] the header counts the player's rows only"),
    ("MC", "the click saves the order itself, without the player's ADD", UI, CLICK,
     "        UI.AddOpen({ itemID = row.itemID, qty = row.units })\n"
     "        local orders = ns.Orders\n"
     "        if type(orders) == \"table\" and type(orders.Add) == \"function\" then\n"
     "            pcall(orders.Add, (S.add and S.add.toonValue) or \"\", row.itemID, row.units)\n"
     "        end",
     "[17d] ...and NOTHING is saved until ADD"),
    ("MD", "an item with `missing` 0 still draws a row", LOGIC, LOW_GUARD,
     "        if item.low ~= nil and units >= 0 then",
     "[17b] missing 0 -> no suggested row"),
    ("ME", "the skipped count is dropped (an unreadable roster goes silent)", LOGIC, SKIPPED,
     "    out.skipped = 0",
     "[17f] an unreadable roster -> 1 skipped, 1 row, no error"),
    ("MF", "the row goes back to a fixed 30-unit height", UI, HEIGHT,
     "    local rowH, labelBox, lineGap, _, topPad = 30, 13, 1, 11, 2.5",
     "[17h] at 0.5 the row is the content height (35), not 30"),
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
    return proc.stdout + proc.stderr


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
