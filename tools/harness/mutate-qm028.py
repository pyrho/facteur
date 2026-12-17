#!/usr/bin/env python3

"""
-- anchors: Logic/Debug.lua: Debug
-- anchors: UI/Settings.lua: Settings

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
"""mutate-qm028.py -- QM-028 mutant sweep (one mutation per fresh tree copy).

The card's rule: a green suite proves nothing until it is broken on purpose.
Each mutant copies the addon tree, applies EXACTLY ONE edit, runs the qm022
suite (blocks [2]/[9] carry the QM-028 checks) against that copy and requires
the named check to print `FAIL`.  A mutant whose named check does not fail is
SURVIVED -- and a run that printed no PASS/FAIL at all is SUITE-DID-NOT-RUN,
never "caught".

QM-249: the runner reads the SWEEP's own contract (mutations.sh exports it) --
QM_NODE (absolute node, so a bare `node` on PATH is never assumed),
QM_NODE_MODULES (NODE_PATH), QM_SRC (the tree under test), QM_HARNESS (the
suites) and QM_MUT (a scratch root this run owns). The old version prepended a
hardcoded Windows NODEDIR to PATH with ';' and called bare `node`: under the
nightly fast sweep on the Linux gateway that died with
`FileNotFoundError: 'node'` and read as `NO SUMMARY (exit=1)`. A node
executable that cannot be resolved is now a NAMED runner error and exit 2
(the sweep prints NO SUMMARY for it), never a 0-mutant "clean" score.

    python mutate-qm028.py [srcDir] [outRoot]      # env vars win when set
"""

import os
import shutil
import subprocess
import sys

import mutguard   # QM-253: a mutant run must reach its suite's end line to count

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(HERE)))
# The sweep hands every script the same contract; see the docstring. Positional
# arguments stay for a hand-run, but an exported QM_* always wins.
_SRC_ARG = sys.argv[1] if len(sys.argv) > 1 else None
_OUT_ARG = sys.argv[2] if len(sys.argv) > 2 else None
SRC = os.environ.get("QM_SRC") or _SRC_ARG or os.path.join(REPO, "src", "Facteur")
HARNESS = os.environ.get("QM_HARNESS", HERE)
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))
_MUT_ROOT = os.environ.get("QM_MUT") or \
    (os.path.dirname(_OUT_ARG) if _OUT_ARG else os.path.join(REPO, "scratch", "qm-mut"))
OUTROOT = os.path.join(_MUT_ROOT, "qm028")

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
# QM-249: that resolution sits with the rest of the QM_* contract, above.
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


def resolve_node():
    """The executable to run, or None -- QM_NODE first, PATH only as its default."""
    if os.path.dirname(NODE):
        if os.path.isfile(NODE) and os.access(NODE, os.X_OK):
            return NODE
        return None
    return shutil.which(NODE)


def run_suite(node, addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [node, os.path.join(HARNESS, "run.js"), addon_dir,
         os.path.join(HARNESS, "harness.lua"), os.path.join(HARNESS, "qm022.lua")],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    # A runner that cannot start must SAY so: a traceback scores nothing, and a
    # silent 0-mutant summary would read as green. The sweep prints
    # `NO SUMMARY (exit=2)` for this, which is a red gate.
    node = resolve_node()
    if node is None:
        print("RUNNER ERROR  node executable %r not found (QM_NODE) -- nothing was scored"
              % NODE)
        return 2
    if not os.path.isfile(os.path.join(HARNESS, "run.js")):
        print("RUNNER ERROR  no run.js in %s (QM_HARNESS) -- nothing was scored" % HARNESS)
        return 2
    if not os.path.isdir(SRC):
        print("RUNNER ERROR  no addon tree at %s (QM_SRC) -- nothing was scored" % SRC)
        return 2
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

        out = run_suite(node, tree)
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
