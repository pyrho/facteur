#!/usr/bin/env python3
"""mutate-qm022.py -- prove tools/harness/qm022.lua is not vacuous.

Each mutant copies src/Quartermaster into scratch/qm-mut/qm022-<n>, changes
ONE line, and runs the suite against that copy. A mutant counts as CAUGHT only
when the suite prints a real ``FAIL`` line for it; ``0 PASS / 0 FAIL`` (or a
LOAD FAILED / SYNTAX error) is reported as SUITE-DID-NOT-RUN, never as caught.

    python3 tools/harness/mutate-qm022.py [--keep]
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

# (name, file, original, replacement, what it breaks)
MUTANTS = [
    ("A1 render-null",
     r"UI\DebugMenu.lua",
     "        state.edit:SetText(text)",
     '        state.edit:SetText("")',
     "the box no longer shows the dump"),
    ("A2 dump-uses-mail",
     r"UI\DebugMenu.lua",
     "    local ok, text = Quiet(dbg.Build, arg)",
     '    local ok, text = Quiet(dbg.Build, "mail")',
     "plain Dump silently becomes the mail variant"),
    ("A3 no-esc",
     r"UI\DebugMenu.lua",
     '    ns.EscClose("QuartermasterDebugMenu")\n',
     "",
     "Esc does not close the popup"),
    ("A4 copy-on-show",
     r"UI\DebugMenu.lua",
     "    state.frame:Show()\n    return state.frame",
     "    state.frame:Show()\n    CopyText(state.text)\n    return state.frame",
     "the clipboard is touched on show, not on click"),
    ("A5 print-not-restored",
     r"UI\DebugMenu.lua",
     "    ns.Print = saved\n",
     "",
     "every later chat line is swallowed by the capture"),
    ("A6 lines-drop-tail",
     r"UI\DebugMenu.lua",
     "    local text = table.concat(lines, \"\\n\")",
     '    local text = table.concat(lines, "\\n", 1, math.max(1, #lines - 1))',
     "the last dump line is cut off the list"),
    ("A7 never-anchored",
     r"UI\DebugMenu.lua",
     '        f:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 6)',
     '        f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)',
     "the popup ignores the button it belongs to"),
    ("A8 toggle-always-hides",
     r"UI\DebugMenu.lua",
     "    if state.frame:IsShown() then",
     "    if true then",
     "the button can never reopen the popup"),
    ("A9 settings-calls-old-window",
     r"UI\Settings.lua",
     "            menu:Toggle(self)",
     "            if ns.Debug then ns.Debug.Run() end",
     "the Diagnostics button opens the old copy window instead"),
    ("A10 copy-copies-nothing",
     r"UI\DebugMenu.lua",
     "    state.text = text\n",
     '    state.text = ""\n',
     "Copy hands an empty string to the clipboard"),
    ("A11 mail-is-plain",
     r"UI\DebugMenu.lua",
     '    local text = Dump("mail")',
     "    local text = Dump(nil)",
     "the Mail button renders the plain dump"),
    ("A12 no-window-restore",
     r"UI\DebugMenu.lua",
     "        if okShown and not shown then pcall(main.Show, main) end",
     "        -- (restore removed)",
     "Self-test leaves a window the player had up hidden"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", addon_dir.replace("/", "\\"), "harness.lua", "qm022.lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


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
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
        fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
        if passes == 0 and not fails:
            print("%-26s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            print("   " + out_text.strip().splitlines()[-1][:200] if out_text.strip() else "")
            continue
        if fails:
            caught += 1
            print("%-26s CAUGHT  %-4d FAIL  first: %s" % (name, len(fails), fails[0][:110]))
        else:
            print("%-26s SURVIVED (%d PASS) -- %s" % (name, passes, why))
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\n%d of %d mutants CAUGHT" % (caught, len(MUTANTS)))
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
