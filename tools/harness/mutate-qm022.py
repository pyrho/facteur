#!/usr/bin/env python3

"""
-- anchors: UI/DebugMenu.lua: DebugMenu
-- anchors: UI/Settings.lua: Settings

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
"""mutate-qm022.py -- prove tools/harness/qm022.lua is not vacuous.

Each mutant copies src/Facteur into scratch/qm-mut/qm022-<n>, changes
ONE line, and runs the suite against that copy. A mutant counts as CAUGHT only
when the suite prints a real ``FAIL`` line for it; ``0 PASS / 0 FAIL`` (or a
LOAD FAILED / SYNTAX error) is reported as SUITE-DID-NOT-RUN, never as caught.

    python3 tools/harness/mutate-qm022.py [--keep]
"""
import os
import shutil
import subprocess
import sys

import mutguard   # QM-253: a mutant run must reach its suite's end line to count

# QM-155: resolve off this file, not one operator's home. A Windows default here
# made the copies land at C:\c\Users\... on the gateway, and the relocation kept a
# literal backslash inside the filename (`UI\DebugMenu.lua`), so the script died on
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

# (name, file, original, replacement, what it breaks)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   A3  no-esc -- ns.EscClose("FacteurDebugMenu") is gone: the debug menu became a
#       tab in 0.23.0 (be14fef) and the window's escape handling moved to Tabs.
#
#   A12 no-window-restore -- the suite's window-restore assertion was dropped in
#       0.23.0's one-window rewrite (be14fef). The code path still exists but
#       nothing asserts it any more, so the mutant cannot prove anything: recorded
#       here as lost coverage, NOT as a passing check.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A1 render-null",
     "UI/DebugMenu.lua",
     "        state.edit:SetText(text)",
     '        state.edit:SetText("")',
     "the box no longer shows the dump"),
    ("A2 dump-uses-mail",
     "UI/DebugMenu.lua",
     "    local ok, text = Quiet(dbg.Build, arg)",
     '    local ok, text = Quiet(dbg.Build, "mail")',
     "plain Dump silently becomes the mail variant"),
    ("A4 copy-on-show",
     "UI/DebugMenu.lua",
     "    state.frame:Show()\n    return state.frame",
     "    state.frame:Show()\n    CopyText(state.text)\n    return state.frame",
     "the clipboard is touched on show, not on click"),
    ("A5 print-not-restored",
     "UI/DebugMenu.lua",
     "    ns.Print = saved\n",
     "",
     "every later chat line is swallowed by the capture"),
    ("A6 lines-drop-tail",
     "UI/DebugMenu.lua",
     "    local text = table.concat(lines, \"\\n\")",
     '    local text = table.concat(lines, "\\n", 1, math.max(1, #lines - 1))',
     "the last dump line is cut off the list"),
    ("A7 never-anchored",
     "UI/DebugMenu.lua",
     '        f:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 6)',
     '        f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)',
     "the popup ignores the button it belongs to"),
    ("A8 toggle-always-hides",
     "UI/DebugMenu.lua",
     "    if state.frame:IsShown() then",
     "    if true then",
     "the button can never reopen the popup"),
    ("A9 settings-calls-old-window",
     "UI/Settings.lua",
     "            menu:Toggle(self)",
     "            if ns.Debug then ns.Debug.Run() end",
     "the Diagnostics button opens the old copy window instead"),
    ("A10 copy-copies-nothing",
     "UI/DebugMenu.lua",
     "    state.text = text\n",
     '    state.text = ""\n',
     "Copy hands an empty string to the clipboard"),
    ("A11 mail-is-plain",
     "UI/DebugMenu.lua",
     '    local text = Dump("mail")',
     "    local text = Dump(nil)",
     "the Mail button renders the plain dump"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    node_dir = os.path.dirname(NODE)
    env["PATH"] = ((node_dir + os.pathsep + env.get("PATH", "")) if node_dir
                   else env.get("PATH", ""))
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        [NODE, "run.js", addon_dir, "harness.lua", "qm022.lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm022-base")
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
        work = os.path.join(MUTROOT, "qm022-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-26s INVALID  (pattern not found in %s)" % (name, rel))
            invalid += 1
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
        fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
        if passes == 0 and not fails:
            print("%-26s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            invalid += 1
            print("   " + out_text.strip().splitlines()[-1][:200] if out_text.strip() else "")
            continue
        if fails:
            caught += 1
            print("%-26s CAUGHT  %-4d FAIL  first: %s" % (name, len(fails), fails[0][:110]))
        else:
            survived += 1
            print("%-26s SURVIVED (%d PASS) -- %s" % (name, passes, why))
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
