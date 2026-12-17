#!/usr/bin/env python3
"""mutate-qm176.py -- prove the GOLD-tab retirement checks are not vacuous.

-- anchors: UI/Tabs.lua: Tabs
-- anchors: UI/Main.lua: MailExcess

QM-176 retired the GOLD tab (UI/GoldGraph.lua, the gold sampler/ledger, the
uncharted settings controls) and left the tab bar with ITEMS/SETTINGS. Each
mutant copies src/Facteur into scratch/qm-mut/qm176-<n>, changes ONE thing, and
runs tabs.lua (the suite that owns the tab bar, the one-page rule, the entry
points and the retirement pointer). A mutant counts as CAUGHT only when a real
``FAIL`` line naming the expected check appears; ``0 PASS / 0 FAIL`` is
SUITE-DID-NOT-RUN and a pattern that no longer exists is INVALID -- never
"caught".

    python3 tools/harness/mutate-qm176.py [--keep]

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

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))
SUITE = "tabs.lua"

TABS = os.path.join("UI", "Tabs.lua")
MAIN = os.path.join("UI", "Main.lua")

# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i retired-key-selectable", TABS,
     "if not S.frame or not S.pages[key] then return false end",
     "if not S.frame then return false end   -- MUTANT: a key with no page is accepted",
     "[2] ...and the retired GOLD page does not exist to select",
     "a retired tab key still selects and hides the page that was up"),
    ("ii two-pages-shown", TABS,
     "if p and k ~= key and p:IsShown() then p:Hide() end",
     "if false then p:Hide() end   -- MUTANT: the other pages never hide",
     "[2] after every Select exactly ONE of the pages is shown",
     "a switch leaves the previous page up under the new one"),
    ("iii settings-never-repaint", TABS,
     '    if key == "settings" then',
     '    if key == "settings-off" then   -- MUTANT',
     "[5] switching to SETTINGS repaints the page",
     "the SETTINGS page shows a stale amount after a switch"),
    ("iv reopen-remembers-tab", TABS,
     'if oldHide then oldHide(self, ...) end\n        Apply("items")',
     'if oldHide then oldHide(self, ...) end\n        Apply(S.current)   -- MUTANT',
     "the next /fac after Escape from",
     "the window reopens on the tab it was closed on"),
    ("v gold-command-opens-window", MAIN,
     '        ns.Print("gold: retired - see Midas (net worth + /midas trades)")',
     '        ns.Tabs.Show("items")   -- MUTANT: the retired door still opens the window\n'
     '        ns.Print("gold: retired - see Midas (net worth + /midas trades)")',
     "[4] /fac gold graph answers with the retirement pointer and opens nothing",
     "a retired command keeps opening the window instead of only pointing at Midas"),
    ("vi page-under-the-rows", TABS,
     "Tabs.PAGE_LEVEL = 60",
     "Tabs.PAGE_LEVEL = 1   -- MUTANT",
     "[3] the page sits above every other frame of the window",
     "list rows draw (and take clicks) through the settings page"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", (addon_dir if os.name == "posix" else addon_dir.replace("/", "\\")), "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm176-base")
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
        work = os.path.join(MUTROOT, "qm176-%02d" % i)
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
