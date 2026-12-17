#!/usr/bin/env python3
"""mutate-qm102.py -- prove the one-word-per-item rule, once around the loop.

QM-102: the word a BOUND row prints must be the client's own word for that item.
bindType 1 ("binds when picked up") is what the client's tooltip shows as BoP, so
that is the row's word; anything else bound (an equipped BoE, the container flag
alone, a nil bindType) is "Soulbound". The suite that owns the behaviour (qm102)
must print a real `FAIL  <check name>` line that NAMES the check below.

  MA  the helper always says Soulbound            -> the BoP item's row goes back
                                                     to the bug the player reported
  MB  any bindType at all -> BoP                  -> a bound BoE claims BoP
                                                     although its tooltip has no
                                                     BoP line
  MC  the flag alone decides (bindType ignored)   -> a flag-only bound item claims
                                                     BoP with no evidence

Run:  python tools/harness/mutate-qm102.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
-- anchors: Logic/Judge.lua: Judge.BindWord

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

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm102"), "qm102")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

JUDGE = "Logic/Judge.lua"

# The body of Judge.BindWord, exactly as it ships (must occur exactly once).
BODY = (
    "    if type(entry) == \"table\" and tonumber(entry.bindType) == BIND_ON_PICKUP then\n"
    "        return \"BoP\"\n"
    "    end\n"
    "    return \"Soulbound\""
)
SOULBOUND_ALWAYS = "    return \"Soulbound\""
ANY_BINDTYPE = (
    "    if type(entry) == \"table\" and tonumber(entry.bindType) ~= nil then\n"
    "        return \"BoP\"\n"
    "    end\n"
    "    return \"Soulbound\""
)
FLAG_ONLY = (
    "    if type(entry) == \"table\" and entry.bound then\n"
    "        return \"BoP\"\n"
    "    end\n"
    "    return \"Soulbound\""
)

# (tag, what, file, old, new, needle that must appear in a FAIL line of qm102)
MUTANTS = [
    ("MA", "the word is always Soulbound (the reported bug returns)", JUDGE, BODY,
     SOULBOUND_ALWAYS,
     "[2] the BoP row's word is BoP"),
    ("MB", "ANY bindType -> BoP (a bound BoE claims it)", JUDGE, BODY,
     ANY_BINDTYPE,
     "[2] a bound BoE says Soulbound, never BoP"),
    ("MC", "the container flag alone decides (bindType ignored)", JUDGE, BODY,
     FLAG_ONLY,
     "[2] a flag-only bound item says Soulbound"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "qm102.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails), named[0][:140]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, len(passes), len(fails), needle))
            if fails:
                print("         " + fails[0][:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
