#!/usr/bin/env python3
"""mutate-qm032.py -- prove the QM-032 checks are not vacuous.

-- anchors: Logic/Debug.lua: Tabs
-- anchors: UI/Tabs.lua: Tabs

QM-032: one window, three tabs (UI/Tabs.lua). The settings page and the gold graph
are pages of FacteurFrame. Each mutant copies src/Facteur into
scratch/qm-mut/qm032-<n>, changes ONE thing, and runs tabs.lua (the suite that owns
the promise) against that copy. A mutant counts as CAUGHT only when a real ``FAIL``
line naming the expected check appears; ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN and
a pattern that no longer exists is INVALID -- never "caught".

The card's three: (i) two pages shown at once, (ii) an entry point lands on the wrong
tab (two of them), (iii) the gold page does not redraw on switch. The rest pin the
other promises of the suite.

    python3 tools/harness/mutate-qm032.py [--keep]
"""
import os
import shutil
import subprocess
import sys

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))
SUITE = "tabs.lua"

TABS = os.path.join("UI", "Tabs.lua")
SETTINGS = os.path.join("UI", "Settings.lua")
GRAPH = os.path.join("UI", "GoldGraph.lua")
DEBUG = os.path.join("Logic", "Debug.lua")

# (name, file, original, replacement, expected FAIL text, what it breaks)
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i two-pages-shown", TABS,
     "if p and k ~= key and p:IsShown() then p:Hide() end",
     "if false then p:Hide() end   -- MUTANT: the other pages never hide",
     "[2] after every Select exactly ONE of the three pages is shown",
     "a switch leaves the previous page up under the new one"),
    ("ii-a qms-lands-on-gold", SETTINGS,
     'if not tabs.Show("settings") then return false end',
     'if not tabs.Show("gold") then return false end   -- MUTANT',
     "[4] /fs lands on SETTINGS",
     "/fs, /fac s, the minimap right-click and /gold land on the wrong tab"),
    ("ii-b graph-slash-lands-on-settings", GRAPH,
     'return tabs.Toggle("gold")',
     'return tabs.Toggle("settings")   -- MUTANT',
     "[4] /fac gold graph lands on GOLD",
     "/fac gold graph opens the wrong tab"),
    ("ii-c graph-open-lands-on-settings", GRAPH,
     'local ok = tabs.Show("gold")',
     'local ok = tabs.Show("settings")   -- MUTANT',
     "[4] GoldGraph.Open() (the module's own door) lands on GOLD",
     "GoldGraph.Open opens the wrong tab"),
    ("iii gold-does-not-redraw", TABS,
     '    elseif key == "gold" then',
     '    elseif key == "gold-off" then   -- MUTANT',
     "[5] switching to GOLD redraws the graph",
     "the GOLD page shows stale bars after a switch"),
    ("iv settings-does-not-repaint", TABS,
     '    if key == "settings" then',
     '    if key == "settings-off" then   -- MUTANT',
     "[5] switching to SETTINGS repaints the page",
     "the SETTINGS page shows a stale ledger after a switch"),
    ("v reopen-remembers-tab", TABS,
     'if oldHide then oldHide(self, ...) end\n        Apply("items")',
     'if oldHide then oldHide(self, ...) end\n        Apply(S.current)   -- MUTANT',
     "the next /fac after Escape from",
     "the window reopens on the tab it was closed on"),
    ("vi page-under-the-rows", TABS,
     "Tabs.PAGE_LEVEL = 60",
     "Tabs.PAGE_LEVEL = 1   -- MUTANT",
     "[3] both pages sit above every other frame of the window",
     "list rows draw (and take clicks) through a page"),
    ("vii graph-onupdate", GRAPH,
     'f:SetScript("OnHide", function() GameTooltip:Hide() end)',
     'f:SetScript("OnUpdate", function() end)   -- MUTANT\n    f:SetScript("OnHide", function() GameTooltip:Hide() end)',
     "[7] the graph page and everything on it has no OnUpdate",
     "a per-frame loop on the graph page"),
    ("viii settings-is-top-level", SETTINGS,
     'frame = CreateFrame("Frame", "FacteurSettings", parent)',
     'frame = CreateFrame("Frame", "FacteurSettings", UIParent)   -- MUTANT',
     "[3] FacteurSettings is a child of FacteurFrame",
     "the settings page is a second top-level frame again"),
    ("ix debug-tab-token", DEBUG,
     'and ns.Tabs.Current() or "-"',
     'and "-" or "-"   -- MUTANT',
     "[9] /fac debug names the tab on the frames line",
     "the frames line stops naming the tab"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", (addon_dir if os.name == "posix" else addon_dir.replace("/", "\\")), "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm032-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_pass, base_fail = score(run_suite(base_dir))
    print("baseline %-10s %d PASS / %d FAIL" % (SUITE, base_pass, len(base_fail)))
    if base_fail or base_pass == 0:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        return 2
    if not keep:
        shutil.rmtree(base_dir, ignore_errors=True)

    caught = 0
    missed = []
    invalid = []
    for i, (name, rel, old, new, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm032-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-34s INVALID  (pattern not found in %s)" % (name, rel))
            invalid.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-34s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-34s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:120]))
        elif fails:
            print("%-34s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            print("%-34s SURVIVED (%d PASS) -- %s" % (name, passes, why))
            missed.append(name)
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, len(missed), len(invalid), len(MUTANTS)))
    if missed:
        print("not caught: " + ", ".join(missed))
    if invalid:
        print("INVALID: " + ", ".join(invalid))
    return 0 if (not missed and not invalid) else 1


if __name__ == "__main__":
    sys.exit(main())
