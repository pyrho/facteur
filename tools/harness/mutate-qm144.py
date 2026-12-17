#!/usr/bin/env python3

"""mutate-qm144.py -- prove the ITEM field's pick icon is sized from the FIELD, not described as such.

Player report (2026-12-06, uiScale 0.64): after a pick the icon in the `+ ORDER` popup's ITEM field was
~90-100% of the field's interior and crossed its TOP and BOTTOM borders. Cause: the icon was sized with
`SearchIconPx()` = 16 DEVICE px, which is 25 UI units at 0.64, in a 20-UI-unit field. The fix derives both
the icon's size and the name's left inset from ONE helper (`FieldIconFit`): field interior (height less the
one-physical-px border a side) less one physical px of air above and below, capped at the row's 16-device-px
icon. `tools/harness/orders.lua` [21a]-[21d] own the promises.

  MA  the FIELD icon sized with `SearchIconPx()` un-capped again (the shipped defect)
      -> "[21a] after a pick at 0.64 the icon fits between the field's borders"

A mutant counts as CAUGHT only when a real FAIL line naming the expected check appears. ``0 PASS / 0 FAIL``
is SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, a suite that fails elsewhere is not
"caught".

Run:  python3 tools/harness/mutate-qm144.py [MA]
-- anchors: UI/Orders.lua: FieldIconFit, PickSet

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
SRC = os.environ.get("QM_SRC") or os.path.join(REPO, "src", "Facteur")
HARNESS = os.environ.get("QM_HARNESS") or os.path.join(REPO, "tools", "harness")
MUT = os.path.join(os.environ.get("QM_MUT") or os.path.join(REPO, "scratch", "qm-mut-qm144"), "qm144")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
MODULES = (os.environ.get("NODE_PATH")
           or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
               else "/home/pyrho/.local/facteur-tooling/node_modules"))

ORDERS = "UI/Orders.lua"
SUITE = "orders.lua"


def native(p):
    """mutations.sh exports QM_* as MSYS paths (/c/Users/...); a native python would write to C:\\c\\Users\\..."""
    if IS_WIN and len(p) > 2 and p[0] == "/" and p[1].isalpha() and p[2] == "/":
        return p[1].upper() + ":" + p[2:]
    return p


SRC, HARNESS = native(SRC), native(HARNESS)

# The helper's own call site on the PICK path: this is what the player sees.
FIT_CALL = ("            local size, inset = FieldIconFit(box)\n"
            "            tex:SetSize(size, size)\n"
            "            box:SetTextInsets(inset, 6, 0, 0)")
# The shipped defect, stated with names that ARE in scope in PickSet (SearchIconPx
# itself is a later local -- calling it here would be a nil global, not the bug).
FIT_UNCAPPED = ("            local fx = (type(ns.Skin) == \"table\""
                " and type(ns.Skin.PhysPx) == \"function\")\n"
                "                and ns.Skin.PhysPx(SEARCH_ICON_PX) or SEARCH_ICON_PX\n"
                "            tex:SetSize(fx, fx)\n"
                "            box:SetTextInsets(fx + FIELD_INSET, 6, 0, 0)")

# (tag, what, old, new, the check that must name FAIL)
MUTANTS = [
    ("MA", "the field icon is SearchIconPx() un-capped again (the defect)", FIT_CALL,
     FIT_UNCAPPED,
     "[21a] after a pick at 0.64 the icon fits between the field's borders"),
]


def fresh(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = os.path.join(dst, "src")
    shutil.copytree(SRC, root)
    return root


def apply(path, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def run_suite(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        [NODE, os.path.join(HARNESS, "run.js"), addon_dir,
         os.path.join(HARNESS, "harness.lua"), os.path.join(HARNESS, SUITE)],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=1800,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def tally(out):
    lines = out.splitlines()
    return (sum(1 for l in lines if l.startswith("PASS")),
            sum(1 for l in lines if l.startswith("FAIL")), lines)


def main():
    only = set(sys.argv[1:])
    bp, bf, bl = tally(run_suite(SRC))
    print("baseline: %d PASS / %d FAIL" % (bp, bf))
    if bf or bp == 0:
        print("\n".join(bl[-12:]))
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        return 2
    caught = survived = invalid = total = 0
    for tag, what, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        if not apply(os.path.join(root, ORDERS), old, new):
            print("INVALID  %-3s APPLY FAILED: the pick-path call site is not in %s exactly once"
                  % (tag, ORDERS))
            invalid += 1
            continue
        out = run_suite(root)
        passes, fails, lines = tally(out)
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in lines if l.startswith("FAIL") and needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, passes, fails, named[0][:140]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, passes, fails, needle))
            for l in lines:
                if l.startswith("FAIL"):
                    print("         " + l[:170])
                    break
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
