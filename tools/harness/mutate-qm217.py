#!/usr/bin/env python3
"""mutate-qm217.py -- prove the + ORDER cap autofill never takes a typed cap (QM-217).

QM-217: when a pick resolves in the + ORDER popup, the cap box is filled with
Midas's fair price -- but ONLY when the box is empty or still holds exactly the
string the autofill wrote. A number the player typed is never replaced, and a
"Midas has no price for this item" answer leaves the box alone (never a 0c cap).

orders.lua block [25] drives the real player path (the field's OnTextChanged,
the ADD button) with the harness's Midas fixture:

  MC  the free-box guard is gone (the autofill writes over anything)
      -> kills "[25] acceptance 2: a later item never overwrites the typed cap"
         (and the same-item re-resolve check, which the cache would otherwise
         answer before the rule is even reached)
  MZ  "no fair price" falls through to the fill (a 0c cap is planted)
      -> kills "[25] acceptance 3: an unpriced item leaves the cap box EMPTY"
  MB  the no-answer branch clears WHATEVER the box holds, not only our own string
      -> kills "[25] acceptance 3 guard: a typed cap survives an unpriced pick"

Run:  python3 tools/harness/mutate-qm217.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
Env: QM_SRC (the addon dir to copy), QM_MUT (scratch root), QM_REPO, QM_HARNESS.
-- anchors: UI/Orders.lua: CapSync, CAP_LABEL_NONE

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

IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
HARNESS = os.environ.get("QM_HARNESS") or os.path.join(REPO, "tools", "harness")
SRC = os.environ.get("QM_SRC") or os.path.join(REPO, "src", "Facteur")
MUT = os.path.join(os.environ.get("QM_MUT")
                   or os.path.join(REPO, "scratch", "qm-mut-qm217"), "qm217")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
NODE_PATH = (os.environ.get("NODE_PATH")
             or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
                 else "/home/pyrho/.local/facteur-tooling/node_modules"))

ORDERS = "UI/Orders.lua"

# the free-box rule: empty, or still holding exactly what the autofill wrote
FREE = '    if held ~= "" and (type(auto) ~= "string" or held ~= auto) then'
# the no-answer branch: label it, clear OUR earlier string, leave a typed one
NOANSWER = '    if not fair then'
# ...and the guard that keeps that branch from touching a typed cap
OURS = '        if type(auto) == "string" and held == auto then'

CLOBBER = "[25] acceptance 2: a later item never overwrites the typed cap"
ZEROCAP = "[25] acceptance 3: an unpriced item leaves the cap box EMPTY"
TYPEDKEEP = "[25] acceptance 3 guard: a typed cap survives an unpriced pick"

MUTANTS = [
    ("MC", "the free-box guard is gone: the autofill writes over a typed cap",
     ORDERS, FREE,
     '    if false and held ~= "" and (type(auto) ~= "string" or held ~= auto) then',
     (CLOBBER,)),
    ("MZ", "'no fair price' falls through to the fill: a 0c cap is planted",
     ORDERS, NOANSWER,
     '    if not fair and false then',
     (ZEROCAP,)),
    ("MB", "the no-answer branch clears a TYPED cap too, not only our own",
     ORDERS, OURS,
     '        if true then',
     (TYPEDKEEP,)),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, os.path.join(dst, "src"))
    return os.path.join(dst, "src")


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
    for tag, what, rel, old, new, needles in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "orders.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = {needle: [l for l in fails if needle in l] for needle in needles}
        missing = [needle for needle in needles if not named[needle]]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif not missing:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails),
                     " | ".join(named[n][0][:110] for n in needles)))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %s)"
                  % (tag, what, len(passes), len(fails), repr(missing)))
            for l in fails[:2]:
                print("         " + l[:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
