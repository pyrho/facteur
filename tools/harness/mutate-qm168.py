#!/usr/bin/env python3

"""mutate-qm168.py -- prove the Orders row X always answers, in ONE line.

Player report (2026-12-07, v0.29.25): three rows reading `item 1710 / item
279981 / item 6149`, all `ready` with NEED 0, and the row X "does nothing".
Those rows are the save's KEEP FLOORS drawn as orders (reported: the page's
drawing question is the PM's). What this card actually fixed is the ANSWER:
O.Cancel names what the row IS (an order / a keep floor / nothing), always in
one chat line, and matches its order by TOON KEY + itemID -- never by the
display name, which an unresolved row does not have.

  MA  the row X cancels EVERY open order (the old page-wide defect class)
      -> "[24a] X on a live order cancels exactly that order"
  MB  a refused cancel prints nothing (the silence the player reported)
      -> "[24e] a keep floor's cancel still names its gate, once"
  MC  the cancel matches its order by display NAME (an unresolved name cannot
      match -- QM-169's suspicion, and the shape that would make this row dead)
      -> "[24c] ...and X still cancels it (identity is toon + itemID)"

A mutant counts as CAUGHT only when a real FAIL line naming the expected check
appears. ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer
exists exactly once is INVALID (a RED, never a skip), and a suite that fails
elsewhere is not "caught".

Run:  python3 tools/harness/mutate-qm168.py [MA MB MC]
-- anchors: UI/Orders.lua: Fire, cancel
-- anchors: Logic/Orders.lua: Cancel, O.Row
-- suite:   orders.lua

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
MUT = os.path.join(os.environ.get("QM_MUT") or os.path.join(REPO, "scratch", "qm-mut-qm168"), "qm168")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
MODULES = (os.environ.get("NODE_PATH")
           or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
               else "/home/pyrho/.local/facteur-tooling/node_modules"))

UI = "UI/Orders.lua"
LOGIC = "Logic/Orders.lua"
SUITE = "orders.lua"


def native(p):
    """mutations.sh exports QM_* as MSYS paths (/c/Users/...); a native python would write to C:\\c\\Users\\..."""
    if IS_WIN and len(p) > 2 and p[0] == "/" and p[1].isalpha() and p[2] == "/":
        return p[1].upper() + ":" + p[2:]
    return p


SRC, HARNESS = native(SRC), native(HARNESS)

# MA: the press cancels the whole queue again (the page-wide defect class).
CANCEL_ONE_OK = '        local ok, why = Fire("Orders", "Cancel", r.toon, r.itemID)'
CANCEL_ONE_BAD = ('        local ok, why = true, nil\n'
                  '        for _, x in ipairs(S.rows or {}) do   -- MUTANT MA: cancel every open order\n'
                  '            local okOne, whyOne = Fire("Orders", "Cancel", x.toon, x.itemID)\n'
                  '            if not okOne then ok, why = false, whyOne end\n'
                  '        end')

# MB: a refused cancel says nothing (the silence the player reported).
REFUSE_OK = ('        local floor = math.floor(tonumber(row.hold) or 0)\n'
             '        if floor > 0 then\n'
             '            ns.Print(("orders: %s is a keep floor (%d), not an order - nothing to cancel here")\n'
             '                :format(tostring(label), floor))\n'
             '        else\n'
             '            ns.Print(("orders: %s has no order on it - nothing to cancel"):format(tostring(label)))\n'
             '        end\n'
             '        return false, "no order"')
REFUSE_BAD = '        return false, "no order"'

# MC: the match goes back to the display NAME (an unresolved name cannot match).
IDENTITY_OK = ('    local row = O.Row(toon, itemID)\n'
               '    local label = (type(row) == "table" and row.name) or O.Name(itemID)')
IDENTITY_BAD = ('    local row\n'
                '    for _, s in ipairs(O.Rows()) do\n'
                '        if s.row.name ~= nil and s.row.name == O.Name(itemID) then row = s.row end\n'
                '    end\n'
                '    local label = (type(row) == "table" and row.name) or O.Name(itemID)')

MUTANTS = [
    ("MA", "the row X cancels every open order", UI, CANCEL_ONE_OK, CANCEL_ONE_BAD,
     "X on a live order cancels exactly that order"),
    ("MB", "a refused cancel prints nothing", LOGIC, REFUSE_OK, REFUSE_BAD,
     "[24e] a keep floor's cancel still names its gate, once"),
    ("MC", "the cancel matches its order by display name", LOGIC, IDENTITY_OK, IDENTITY_BAD,
     "X still cancels it"),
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
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=2400,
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
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:70], rel))
            invalid += 1
            continue
        out = run_node(root, SUITE)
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
                  % (tag, what, len(passes), len(fails), named[0][:150]))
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
