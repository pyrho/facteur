#!/usr/bin/env python3

"""
-- anchors: UI/Main.lua: Main
-- anchors: UI/Settings.lua: Settings

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
"""mutate-qm047.py -- QM-047 (rename to Facteur) mutation sweep.

Three mutants, one per acceptance claim the card names:
  1 frame-name-left  -- one frame keeps the old prefix (UI/Main.lua)
  2 qm-alias-back    -- the old /qm command is re-registered (Settings.lua)
  3 toc-savedvars    -- the toc declares the old save global (Facteur.toc)

Run from anywhere with node on PATH (native node wants C:/ paths):
  python3 tools/harness/mutate-qm047.py

CAUGHT requires a real `^FAIL` line from the suite (or a toccheck FAIL), never
`RUN error` -- an INVALID run is not evidence.
"""
import os
import re
import shutil
import subprocess
import sys
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

# QM-155: resolve off this file, not one operator's home. The Windows defaults
# sent every copy to a path the gateway cannot create, and MUT_ROOT was joined
# with a literal "/" against a C:\ string, so the script died before a summary.
# QM_REPO / QM_SRC / QM_HARNESS / QM_MUT / QM_NODE / QM_NODE_MODULES still win.
IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = (os.environ.get("QM_REPO")
        or ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
            else os.path.dirname(os.path.dirname(HERE))))
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
MUT_ROOT = os.environ.get("QM_MUT") or os.path.join(REPO, "scratch", "qm-mut")
NODE_PATH = (os.environ.get("QM_NODE_MODULES")
             or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
                 else "/home/pyrho/.local/facteur-tooling/node_modules"))
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
# git-bash, NOT `bash` on PATH, on Windows: a bare "bash" resolves to System32
# bash.exe (WSL) when it exists, and WSL cannot see a C:/ path (rc=2 "no toc" on
# a file that is right there). toccheck must run in the same shell the gate uses.
# The gateway IS the shell the gate uses, so plain bash is right there.
GITBASH = (r"C:/Users/black/AppData/Local/hermes/tools/git-2.56.1+1-win32-x64/usr/bin/bash.exe"
           if IS_WIN else (shutil.which("bash") or "bash"))

env = dict(os.environ)
env["NODE_PATH"] = NODE_PATH
node_dir = os.path.dirname(NODE)
env["PATH"] = ((node_dir + os.pathsep + env.get("PATH", "")) if node_dir
               else env.get("PATH", ""))

# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    # (tag, file, old, new, kind)
    ("frame-name-left", "UI/Main.lua",
     '"FacteurFrame"', '"QuartermasterFrame"', "suite"),
    ("qm-alias-back", "UI/Settings.lua",
     'SLASH_FACTEURS1 = "/fs"',
     'SLASH_QUARTERMASTER1 = "/qm"\n'
     'SlashCmdList["QUARTERMASTER"] = SlashCmdList["FACTEUR"]\n'
     'SLASH_FACTEURS1 = "/fs"', "suite"),
    ("toc-savedvars", "Facteur.toc",
     "## SavedVariables: FacteurDB", "## SavedVariables: QuartermasterDB", "toc"),
]


def copy_tree(dst):
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    shutil.copytree(SRC, dst)


def run_suite(addon_dir):
    out = subprocess.run(
        [NODE, "run.js", addon_dir, "harness.lua", "identity.lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=180)
    return mutguard.guard_out(out)


def run_toc(addon_dir):
    out = subprocess.run([GITBASH, "toccheck.sh", addon_dir],
                         cwd=HARNESS, env=env, capture_output=True, text=True, timeout=120)
    return out.stdout + out.stderr, out.returncode


def main():
    os.makedirs(MUT_ROOT, exist_ok=True)
    caught = 0
    survived = 0
    invalid = 0
    for i, (tag, rel, old, new, kind) in enumerate(MUTANTS, 1):
        dst = os.path.join(MUT_ROOT, "qm047-%d" % i, "Facteur")
        copy_tree(dst)
        path = os.path.join(dst, rel)
        with open(path, encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("APPLY FAILED  %-16s pattern not found in %s" % (tag, rel))
            invalid += 1
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        if kind == "suite":
            out = run_suite(dst)
            fails = [ln for ln in out.splitlines() if ln.startswith("FAIL")]
            if fails:
                caught += 1
                print("CAUGHT        %-16s %s" % (tag, fails[0][:110]))
            elif "RUN error" in out or "SYNTAX " in out or "LOAD FAILED" in out:
                invalid += 1
                print("INVALID       %-16s run died with no FAIL line:\n%s" % (tag, out[-800:]))
            else:
                survived += 1
                print("SURVIVED      %-16s no FAIL line" % tag)
        else:
            out, rc = run_toc(dst)
            if rc == 1 and "FAIL" in out:
                caught += 1
                print("CAUGHT        %-16s %s" % (tag, [ln for ln in out.splitlines() if "FAIL" in ln][0][:110]))
            else:
                survived += 1
                print("SURVIVED      %-16s toccheck rc=%s %s" % (tag, rc, out.strip()[:160]))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
