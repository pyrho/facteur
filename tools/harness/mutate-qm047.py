#!/usr/bin/env python3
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

REPO = r"C:/Users/black/wow-addons/quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
MUT_ROOT = r"C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut"
NODE_PATH = r"C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
NODE = r"C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
# git-bash, NOT `bash` on PATH: a bare "bash" resolves to System32\bash.exe (WSL)
# when it exists, and WSL cannot see a C:/ path (rc=2 "no toc" on a file that is
# right there). toccheck must run in the same shell the gate uses.
GITBASH = r"C:/Users/black/AppData/Local/hermes/tools/git-2.56.1+1-win32-x64/usr/bin/bash.exe"

env = dict(os.environ)
env["NODE_PATH"] = NODE_PATH
env["PATH"] = os.path.dirname(NODE) + os.pathsep + env.get("PATH", "")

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
    return out.stdout + out.stderr


def run_toc(addon_dir):
    out = subprocess.run([GITBASH, "toccheck.sh", addon_dir],
                         cwd=HARNESS, env=env, capture_output=True, text=True, timeout=120)
    return out.stdout + out.stderr, out.returncode


def main():
    os.makedirs(MUT_ROOT, exist_ok=True)
    caught = 0
    for i, (tag, rel, old, new, kind) in enumerate(MUTANTS, 1):
        dst = MUT_ROOT + "/qm047-%d/Facteur" % i
        copy_tree(dst)
        path = os.path.join(dst, rel)
        with open(path, encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("APPLY FAILED  %-16s pattern not found in %s" % (tag, rel))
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
                print("INVALID       %-16s run died with no FAIL line:\n%s" % (tag, out[-800:]))
            else:
                print("SURVIVED      %-16s no FAIL line" % tag)
        else:
            out, rc = run_toc(dst)
            if rc == 1 and "FAIL" in out:
                caught += 1
                print("CAUGHT        %-16s %s" % (tag, [ln for ln in out.splitlines() if "FAIL" in ln][0][:110]))
            else:
                print("SURVIVED      %-16s toccheck rc=%s %s" % (tag, rc, out.strip()[:160]))
    print("\n%d of %d CAUGHT" % (caught, len(MUTANTS)))
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
