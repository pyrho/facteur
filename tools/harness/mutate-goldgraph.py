#!/usr/bin/env python3

"""
-- anchors: UI/GoldGraph.lua: Scale
-- anchors: Logic/Gold.lua: Snapshot
"""
"""mutate-goldgraph.py -- prove tools/harness/goldgraph.lua is not vacuous (QM-026).

Each mutant copies src/Facteur into scratch/qm-mut/goldgraph-<n>, changes
ONE spot (applied with str.replace, bail when the pattern is gone), and runs the
suite against that copy. CAUGHT means the suite printed a real ``FAIL`` line;
``0 PASS / 0 FAIL`` or a LOAD FAILED / SYNTAX error is SUITE-DID-NOT-RUN, never
caught, and a pattern that no longer exists is INVALID (the script rots otherwise).

    python3 tools/harness/mutate-goldgraph.py [--keep]
"""
import os
import shutil
import subprocess
import sys

# QM-155: resolve off this file, not one operator's home. A Windows default here
# made the copies land at C:\c\Users\... on the gateway, and the relocation kept a
# literal backslash inside the filename (`Logic\Gold.lua`), so the script died on
# the first mutant before printing a summary. QM_SRC / QM_HARNESS / QM_MUT /
# QM_NODE / QM_NODE_MODULES still win -- the sweep hands a frozen export in.
IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
MODULES = (os.environ.get("QM_NODE_MODULES")
           or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
               else "/home/pyrho/.local/facteur-tooling/node_modules"))
MUTROOT = os.environ.get("QM_MUT") or os.path.join(REPO, "scratch", "qm-mut")

G = "Logic/Gold.lua"
U = "UI/GoldGraph.lua"

# (name, file, original, replacement, what it breaks)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   M4  total-current-toon-only -- Logic/Gold.lua's ns.Silent(api.GetAllCharacters) read
#       is gone: QM-067 moved the tracked-purse read onto Facteur's own ledger
#       (notes/thinking/QM-067.md). mutate-goldledger.py owns that read now.
#
#   M14 heights-inverted -- the minH + frac * (plotH - minH) ramp was replaced by
#       QM-048's dash/pitch geometry (notes/thinking/QM-048.md); mutate-goldaxis.py
#       owns the axis maths.
#
#   M30 ramp-computed-once -- LiveAccent() plus the per-bar colour table became
#       QM-072's segment ramp (0.26.7 b79a0aa). mutate-goldgraphgeom.py owns it.
#
#   M31 one-shade-for-all -- one shade for every bar IS the defect QM-072 removed;
#       a mutant that restores it would prove the bug, not the fix.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    # --- the four the card names
    ("M1 no-rate-limit", G,
     "if lastT and now - lastT < Gold.SAMPLE_GAP then",
     "if false and lastT and now - lastT < Gold.SAMPLE_GAP then",
     "every PLAYER_MONEY burst becomes a sample / replaces the row"),
    ("M2 no-hourly-rollup", G,
     "if lastT and math.floor(now / Gold.ROLLUP) == math.floor(lastT / Gold.ROLLUP) then",
     "if false then",
     "a second sample in the same hour appends instead of replacing"),
    ("M3 no-720-cap", G,
     "    while #hist > Gold.HISTORY_MAX do table.remove(hist, 1) end\n",
     "",
     "the series grows without bound"),
    # QM-046 re-pin: the ledger is gone; the total now comes from Syndicator's
    # character list, so "only this toon" means an empty list.
    # --- sampling
    ("M5 cap-drops-newest", G,
     "table.remove(hist, 1) end\n    info.last = how",
     "table.remove(hist) end\n    info.last = how",
     "NOPE"),
    ("M6 sample-in-combat", G,
     "if InCombat() then\n        info.combat",
     "if false then\n        info.combat",
     "the sampler runs mid-fight"),
    # QM-046 re-pin: nothing is written into a ledger first any more.
    # QM-050 removed the old M7 (the account-bank row's contribution to the
    # total): that code is gone on purpose, so the mutant has no pattern left.
    # The sentinel/total promises now live in mutate-qm050.py.
    ("M8 fill-hook-gold-only", "Logic/Mail.lua",
     "            attempt.result = \"gold-only mail (0 items)\"\n            SampleGold()\n",
     "            attempt.result = \"gold-only mail (0 items)\"\n",
     "a finished Fill never samples"),
    # --- pure helpers
    ("M9 window-7d-is-8d", G,
     "[\"7d\"] = 7 * 86400",
     "[\"7d\"] = 8 * 86400",
     "the 7d chip shows 8 days"),
    ("M10 window-edge-exclusive", G,
     "t >= now - span",
     "t > now - span",
     "a sample exactly 7 days old falls off"),
    ("M11 bucket-first-not-last", G,
     "local row = rows[upto]",
     "local row = rows[from]",
     "the last bar is no longer the current balance"),
    ("M12 bucket-uncapped", G,
     "if count <= n then",
     "if true then",
     "more bars than the plot is wide"),
    # --- drawing
    ("M13 no-flat-pad", U,
     "    if ceiling <= floor then ceiling = floor + GoldGraph.FLAT_PAD end\n",
     "",
     "a flat series gets no span and the bars divide by zero"),
    ("M15 esc-registered", U,
     "    S.frame = f\n    f:SetSize(W, H)\n",
     "    S.frame = f\n    ns.EscClose(\"FacteurGoldGraph\")   -- MUTANT: one ESC closes the graph\n    f:SetSize(W, H)\n",
     "one ESC closes the graph (and the 0.19.5 bug class comes back)"),
    ("M16 slash-not-hooked", U,
     "GoldGraph.HookSlash = HookSlash\nHookSlash()",
     "GoldGraph.HookSlash = HookSlash",
     "/fac gold graph does nothing"),
    ("M17 range-click-no-redraw", U,
     "    S.range = range\n    if S.frame and S.frame:IsShown() then GoldGraph.Draw() end\n",
     "    S.range = range\n",
     "the chips change nothing on screen"),
    ("M18 tooltip-swapped", U,
     "ns.Gold.Stamp(bar.t), ns.Gold.Coin(bar.total), chars,",
     "ns.Gold.Coin(bar.total), ns.Gold.Stamp(bar.t), chars,",
     "the tooltip reads total · date"),
    ("M19 one-sample-draws", U,
     "empty = stats.count < 2,",
     "empty = stats.count < 1,",
     "a single sample draws one lonely bar instead of the empty state"),
    ("M20 settings-button-open-only", "UI/Settings.lua",
     '            tabs.Select("gold")\n',
     '            if type(ns.Tabs.Current) == "function" and ns.Tabs.Current() == "gold" then\n                ns.Tabs.Select("items")   -- MUTANT: a toggle, not a switch\n            else\n                tabs.Select("gold")\n            end\n',
     "the Graph button can never close the window"),
    ("M21 debug-line-missing", "Logic/Debug.lua",
     '{ "gold", GoldSource }, { "goldgraph", GoldGraphLine },',
     '{ "gold", GoldSource },',
     "/fac debug has no goldgraph line"),
    ("M22 tooltip-never-hides", U,
     "        TipHide()\n        GameTooltip:Hide()\n    end)",
     "        TipHide()\n    end)",
     "the tooltip stays up after the mouse leaves a bar"),
    # --- QM-057/QM-112: the target rule, with no switch. The 2x pin, the note's
    # one-state rule, the ETA carry and the dead saved key.
    ("M23 target-pin-dropped", U,
     "    return target > 2 * hi",
     "    return target > 100 * hi",
     "a 4x target stretches the axis instead of pinning the line to the top"),
    ("M24 carry-still-pins-the-line", U,
     "    if target > 0 and not carryTarget then pinned = GoldGraph.TargetPinned(target, hi) end",
     "    if target > 0 then pinned = GoldGraph.TargetPinned(target, hi) end",
     "the ETA carry scales the axis but the line is still clamped to the top edge"),
    ("M25 off-chart-note-dropped", U,
     '    return "target " .. ns.Gold.Coin(target) .. " - off chart"',
     "    return nil",
     "a target off the chart disappears again with no explanation"),
    ("M26 switch-shown-without-target", U,
     "    local chartable = (not model.off) and (not model.empty) and tonumber(model.target) ~= nil",
     "    local chartable = (not model.off) and (not model.empty)",
     "a view switch on screen that cannot act (no target set)"),
    # QM-112: the switch is gone, so this mutant restores the DEAD READ instead:
    # the old saved key quietly deciding the scale again.
    ("M27 dead-key-read", U,
     "    local carryTarget = (domain ~= nil)",
     "    local carryTarget = (domain ~= nil) or (type(ns.db) == \"table\""
     " and type(ns.db.goldGraph) == \"table\" and ns.db.goldGraph.showTargetScale == true)",
     "the deleted TARGET switch walks back in through the saved file"),
    ("M28 note-shown-when-not-pinned", U,
     "        local text = chartable and GoldGraph.TargetNote(model.target, model.targetOffChart) or nil",
     "        local text = chartable and GoldGraph.TargetNote(model.target, model.target ~= nil) or nil",
     "the header still says 'off chart' while the line is drawn inside the plot"),
    # --- QM-058: the accent ramp. The four the card names.
    ("M29 old-contrast-palette", U,
     '''    local col = GoldGraph.SegRamp()[GoldGraph.RampStep(index)]
    local alpha = type(col[4]) == "number" and col[4] or 1''',
     '''    local steps = { 0.90, 0.74, 0.58, 0.42, 0.26 }
    local col, alpha = C.text, steps[GoldGraph.RampStep(index)]   -- MUTANT: the QM-044 white ramp
    local unused_alpha = 1''',
     "the white / grey / accent palette the player complained about is back"),
    ("M32 tooltip-stale-after-resort", U,
     "        row.col, row.alpha = GoldGraph.SegColor(i, at[row.name], model.now, model.span)",
     '''        S.tipCache = S.tipCache or {}   -- MUTANT: the chip colour is remembered per sample time
        local tkey = tostring(type(bar) == "table" and bar.t) .. ":" .. tostring(row.name)
        if not S.tipCache[tkey] then
            local c, a = GoldGraph.SegColor(i, at[row.name], model.now, model.span)
            S.tipCache[tkey] = { c, a }
        end
        row.col, row.alpha = S.tipCache[tkey][1], S.tipCache[tkey][2]''',
     "the tooltip keeps the colours of the order it first saw (a re-sort leaves it lying)"),
]
# M5 needs its own text check: the cap must drop the OLDEST row.
MUTANTS[4] = ("M5 cap-drops-newest", G,
              "while #hist > Gold.HISTORY_MAX do table.remove(hist, 1) end",
              "while #hist > Gold.HISTORY_MAX do table.remove(hist) end",
              "the cap throws away the newest sample instead of the oldest")


def run_suite(addon_dir):
    env = dict(os.environ)
    node_dir = os.path.dirname(NODE)
    env["PATH"] = ((node_dir + os.pathsep + env.get("PATH", "")) if node_dir
                   else env.get("PATH", ""))
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        [NODE, "run.js", addon_dir, "harness.lua", "goldgraph.lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "goldgraph-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_out = run_suite(base_dir)
    base_pass = sum(1 for l in base_out.splitlines() if l.startswith("PASS"))
    base_fail = sum(1 for l in base_out.splitlines() if l.startswith("FAIL"))
    print("baseline: %d PASS / %d FAIL" % (base_pass, base_fail))
    if base_fail or base_pass == 0:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        print(base_out[-3000:])
        return 2

    caught = 0
    survived = 0
    invalid = 0
    for i, (name, rel, old, new, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "goldgraph-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-30s INVALID  (pattern not found in %s)" % (name, rel))
            invalid += 1
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        lines = out_text.splitlines()
        passes = sum(1 for l in lines if l.startswith("PASS"))
        fails = [l for l in lines if l.startswith("FAIL")]
        if passes == 0 and not fails:
            print("%-30s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            invalid += 1
            if out_text.strip():
                print("   " + out_text.strip().splitlines()[-1][:200])
            continue
        if fails:
            caught += 1
            print("%-30s CAUGHT  %2d FAIL  first: %s" % (name, len(fails), fails[0][:130]))
        else:
            survived += 1
            print("%-30s SURVIVED (%d PASS) -- %s" % (name, passes, why))
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
