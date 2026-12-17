#!/usr/bin/env python3
"""mutate-orders-recipe.py -- prove the QM-082 recipe-orders suite is not vacuous.

-- anchors: Logic/Recipes.lua: Derive, Normalize, CraftsFor, Read
-- anchors: Logic/Orders.lua: WriteRecipe, Crafts, RecipeGroups
-- anchors: UI/Orders.lua: CraftsEntry

Seven mutants, one broken tree each, one suite run -- `orders-recipe`, the suite
the recipe half owns (Logic/Recipes.lua + Logic/Orders.lua's recipe block +
UI/Orders.lua's group bands).

  (a) the multiplier applied to only the FIRST reagent.
        -> must FAIL: [3] every reagent is re-derived (Feather 50, Leather 30)
  (b) the optional (skill-up) slot ordered.
        -> must FAIL: [1] the optional slot is NOT ordered (no Coarse Thread row)
  (c) the craft count overwrites a reagent the player detached.
        -> must FAIL: [4] the detached reagent keeps 7 through the multiplier
  (d) `crafts = 0` accepted (both the UI guard and the model guard gone, so a
      zero-craft order really is stored).
        -> must FAIL: [8] the UI refuses a zero-craft order
  (e) the yield assumed to be 1 ("4 items" -> 4 crafts instead of 2).
        -> must FAIL: [2] 4 items at a yield of 2 = 2 crafts
  (f) a changed schematic silently rewritten on read (no player action).
        -> must FAIL: [6] ...the old quantities stay (Feather 50, Leather 30)
  (g) an order auto-created from the tracked list (no confirmation).
        -> must FAIL: [11] tracking alone creates NO order

Run:  python tools/harness/mutate-orders-recipe.py
CAUGHT   = the run printed the ASSERTION the mutant was aimed at.
CAUGHT?  = it printed some other FAIL -- a broken tree, not proof of this rule.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error.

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

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

R = "Logic/Recipes.lua"
L = "Logic/Orders.lua"
U = "UI/Orders.lua"
SUITE = "orders-recipe"

DERIVE = "        out[#out + 1] = { itemID = d.itemID, qty = d.qty * n, orText = d.orText }"

REQUIRED = "        if row.required and not row.hidden and row.itemID and row.qty > 0 then"

DETACH = "            if not (opts.keepDetached and row.detached) then"

CRAFTS_GUARD = ('function O.Crafts(toon, recipeID, crafts)\n'
                '    if not O.On() then return false, "orders off" end\n'
                '    local n = math.floor(tonumber(crafts) or 0)\n'
                '    if n <= 0 then return false, "a zero-craft order is a cancelled order" end')

UI_GUARD = '    if n <= 0 then return nil, mode, "a zero-craft order is a cancelled order" end'

YIELD = "    local yield = tonumber(sch.yieldMin)"

FINISH = "        out[#out + 1] = FinishGroup(g)"

READ_LOOP = ('    for _, id in ipairs(want) do\n'
             '        local sch = R.Schematic(id, true)')

MUTANTS = [
    ("A-multiplier-first-reagent-only", [
        (R, DERIVE,
         "        out[#out + 1] = { itemID = d.itemID,"
         " qty = (#out == 0) and (d.qty * n) or d.qty, orText = d.orText }"),
    ], "[3] every reagent is re-derived"),
    ("B-optional-slot-ordered", [
        (R, REQUIRED, "        if row.itemID and row.qty > 0 then"),
    ], "[1] the optional slot is NOT ordered"),
    ("C-detach-overwritten", [
        (L, DETACH, "            if true then"),
    ], "[4] the detached reagent keeps 7"),
    ("D-crafts-zero-accepted", [
        (U, UI_GUARD,
         '    if false then return nil, mode, "a zero-craft order is a cancelled order" end'),
        (L, CRAFTS_GUARD,
         'function O.Crafts(toon, recipeID, crafts)\n'
         '    if not O.On() then return false, "orders off" end\n'
         '    local n = math.floor(tonumber(crafts) or 0)\n'
         '    if false then return false, "a zero-craft order is a cancelled order" end'),
    ], "[8] the UI refuses a zero-craft order"),
    ("E-yield-assumed-one", [
        (R, YIELD, "    local yield = 1"),
    ], "[2] 4 items at a yield of 2 = 2 crafts"),
    ("F-changed-schematic-rewritten", [
        (L, FINISH,
         FINISH + '\n'
         '        if out[#out].state == "changed" then\n'
         '            pcall(O.Reapply, g.toon, g.recipeID)\n'
         '        end'),
    ], "[6] ...the old quantities stay"),
    ("G-order-auto-created-from-tracking", [
        (R, READ_LOOP,
         READ_LOOP + '\n'
         '        if sch and type(ns.Orders) == "table"\n'
         '            and type(ns.Orders.AddRecipe) == "function" then\n'
         '            pcall(ns.Orders.AddRecipe, "Nocturne", id, 1)\n'
         '        end'),
    ], "[11] tracking alone creates NO order"),
]


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite + ".lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def fresh_copy(tag):
    dst = MUT + "/qm082-" + tag
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, must in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-34s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root, SUITE)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-34s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        named = [l for l in fails if must in l]
        if fails:
            caught += 1
            state = "CAUGHT  " if named else "CAUGHT? "
            print("%s %-34s %d PASS / %d FAIL  (%s)"
                  % (state, tag, len(passes), len(fails),
                     "named assertion" if named else "NOT the named assertion: " + must))
            for l in (named or fails)[:3]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-34s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0 and caught == len(MUTANTS)) else 1


if __name__ == "__main__":
    sys.exit(main())
