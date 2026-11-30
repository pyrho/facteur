#!/usr/bin/env python3
"""mutate-goldgraph.py -- prove tools/harness/goldgraph.lua is not vacuous (QM-026).

Each mutant copies src/Quartermaster into scratch/qm-mut/goldgraph-<n>, changes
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

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Quartermaster")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.path.join(SCRATCH, "luacheck", "node_modules")
MUTROOT = os.path.join(SCRATCH, "qm-mut")

G = r"Logic\Gold.lua"
U = r"UI\GoldGraph.lua"

# (name, file, original, replacement, what it breaks)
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
    ("M4 total-current-toon-only", G,
     "    local okList, names = ns.Silent(api.GetAllCharacters)\n",
     "    local okList, names = true, {}   -- MUTANT: only this toon is counted\n",
     "total sums only the character you are on"),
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
    ("M8 fill-hook-gold-only", r"Logic\Mail.lua",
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
    ("M14 heights-inverted", U,
     "            out[i] = minH + frac * (plotH - minH)\n",
     "            out[i] = minH + (1 - frac) * (plotH - minH)   -- MUTANT: richer bars shorter\n",
     "richer bars are drawn shorter"),
    ("M15 esc-registered", U,
     "    S.frame = f\n    f:SetSize(W, H)\n",
     "    S.frame = f\n    ns.EscClose(\"QuartermasterGoldGraph\")   -- MUTANT: one ESC closes the graph\n    f:SetSize(W, H)\n",
     "one ESC closes the graph (and the 0.19.5 bug class comes back)"),
    ("M16 slash-not-hooked", U,
     "GoldGraph.HookSlash = HookSlash\nHookSlash()",
     "GoldGraph.HookSlash = HookSlash",
     "/qm gold graph does nothing"),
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
    ("M20 settings-button-open-only", r"UI\Settings.lua",
     '            tabs.Select("gold")\n',
     '            if type(ns.Tabs.Current) == "function" and ns.Tabs.Current() == "gold" then\n                ns.Tabs.Select("items")   -- MUTANT: a toggle, not a switch\n            else\n                tabs.Select("gold")\n            end\n',
     "the Graph button can never close the window"),
    ("M21 debug-line-missing", r"Logic\Debug.lua",
     '{ "gold", GoldSource }, { "goldgraph", GoldGraphLine },',
     '{ "gold", GoldSource },',
     "/qm debug has no goldgraph line"),
    ("M22 tooltip-never-hides", U,
     "        TipHide()\n        GameTooltip:Hide()\n    end)",
     "        TipHide()\n    end)",
     "the tooltip stays up after the mouse leaves a bar"),
]
# M5 needs its own text check: the cap must drop the OLDEST row.
MUTANTS[4] = ("M5 cap-drops-newest", G,
              "while #hist > Gold.HISTORY_MAX do table.remove(hist, 1) end",
              "while #hist > Gold.HISTORY_MAX do table.remove(hist) end",
              "the cap throws away the newest sample instead of the oldest")


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", addon_dir, "harness.lua", "goldgraph.lua"],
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
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        lines = out_text.splitlines()
        passes = sum(1 for l in lines if l.startswith("PASS"))
        fails = [l for l in lines if l.startswith("FAIL")]
        if passes == 0 and not fails:
            print("%-30s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            if out_text.strip():
                print("   " + out_text.strip().splitlines()[-1][:200])
            continue
        if fails:
            caught += 1
            print("%-30s CAUGHT  %2d FAIL  first: %s" % (name, len(fails), fails[0][:130]))
        else:
            print("%-30s SURVIVED (%d PASS) -- %s" % (name, passes, why))
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\n%d of %d mutants CAUGHT" % (caught, len(MUTANTS)))
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
