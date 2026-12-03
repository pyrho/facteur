#!/usr/bin/env python3

"""
-- anchors: Logic/Debug.lua: Debug
-- anchors: UI/Settings.lua: Settings
"""
"""mutate-qm028.py -- QM-028 mutant sweep (one mutation per fresh tree copy).

The card's rule: a green suite proves nothing until it is broken on purpose.
Each mutant copies the addon tree, applies EXACTLY ONE edit, runs the qm022
suite (blocks [2]/[9] carry the QM-028 checks) against that copy and requires
the named check to print `FAIL`.  A mutant whose named check does not fail is
SURVIVED -- and a run that printed no PASS/FAIL at all is SUITE-DID-NOT-RUN,
never "caught".

    python mutate-qm028.py [srcDir] [outRoot]
"""

import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = sys.argv[1] if len(sys.argv) > 1 else \
    "C:/Users/black/wow-addons/quartermaster/src/Facteur"
OUTROOT = sys.argv[2] if len(sys.argv) > 2 else \
    "C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut/qm028"
NODEDIR = "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64"
NODE_PATH = "C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"

# (tag, file, search, replace, the check name that MUST fail)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   esc-settings / no-child-hide -- the settings page's own escape and child-hide
#       block was rewritten when Settings became a tab page (QM-080, the Orders tab
#       card rebuilt the page contract). The `return frame` tail and the pcall(dbg.Hide)
#       line the mutants patched no longer exist in UI/Settings.lua.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
OUTROOT = os.path.join(os.environ.get("QM_MUT", os.path.dirname(OUTROOT)), "qm028")
MUTANTS = [
    ("esc-debug", "Logic/Debug.lua",
     "    win = { frame = f, edit = edit, scroll = scroll }\n    return win\nend",
     "    ns.EscClose(\"FacteurDebug\")\n"
     "    win = { frame = f, edit = edit, scroll = scroll }\n    return win\nend",
     "[9] ...and NOT the debug dump window"),
]


def fresh_out(tag, index):
    base = os.path.join(OUTROOT, "%s-%d" % (tag, index)).replace("\\", "/")
    dst = base
    n = 1
    while os.path.isdir(dst):
        n += 1
        dst = base + "-" + str(n)
    shutil.copytree(SRC, dst)
    return dst


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODEDIR + ";" + env.get("PATH", "")
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        ["node", "run.js", addon_dir, "harness.lua", "qm022.lua"],
        cwd=HERE, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


def main():
    survived, caught, broken = 0, 0, 0
    for i, (tag, rel, search, replace, expect) in enumerate(MUTANTS, start=1):
        tree = fresh_out(tag, i)
        path = os.path.join(tree, rel)
        with open(path, "r", encoding="utf-8") as fh:
            body = fh.read()
        if search not in body:
            print("APPLY FAILED  %-14s (%s: pattern not found)" % (tag, rel))
            broken += 1
            continue
        body = body.replace(search, replace, 1)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(body)

        out = run_suite(tree)
        passes = sum(1 for line in out.splitlines() if line.startswith("PASS"))
        fails = [line for line in out.splitlines() if line.startswith("FAIL")]
        if passes == 0 and not fails:
            print("SUITE-DID-NOT-RUN  %-14s" % tag)
            broken += 1
            continue
        hit = [line for line in fails if expect in line]
        if hit:
            caught += 1
            print("CAUGHT  %-14s :: %s" % (tag, hit[0]))
            # a mutant that makes the code THROW ends the suite with no FAIL
            # line; the named line above proves it was a real check failure.
        else:
            survived += 1
            print("SURVIVED  %-14s (%d FAIL lines, none named '%s')"
                  % (tag, len(fails), expect))
            for line in fails[:5]:
                print("    " + line)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, broken, len(MUTANTS)))
    return 0 if (survived == 0 and broken == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
