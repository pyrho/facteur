#!/usr/bin/env python3

"""mutate-qm180.py -- prove the Orders X clears what it says it cleared.

Player report (2026-12-08, v0.29.27): "still can't clear orders", with
`/fac debug` reading `orders: on, 3 open, 0 units` and the X printing NOTHING.
Two defects, one class (QM-150: every refusal prints its gate):
  * QM-168's band X did `if not ok then return end` -- a failed funnel fire was
    a silent no-op (the fix re-created the defect one level up);
  * the page could not be cleared at all: the player's three KEEP FLOORS were
    drawn as `ready` orders (a floor is a minimum, not an order), and a recipe
    group whose rows were all cancelled kept drawing its band for ever.

  MA  the band's failed fire returns silently again (the QM-180 smoking gun)
      -> "[24h] a broken CancelGroup registration PRINTS its gate"
  MB  the funnel drops its reason (a bare `false`): the line cannot name what
      refused -> "[24h] a broken CancelGroup registration PRINTS its gate"
  MC  a cancelled row still counts as a member of a live group (the band stays)
      -> "[24f] ...and the group leaves the model (RecipeGroups)"
  MG  a band is drawn when the page draws no row under it (a delivered group
      leaves a stale X) -> "[24j] a group with no drawn row draws no band"
  MD  the OPEN list counts a keep floor as an order again (the player's
      `3 open, 0 units` phantom rows) -> "[24e] the player's three keep floors
      are not drawn as orders"
  ME  CancelGroup re-stamps rows that are already cancelled (a fake
      "cancelled N" on every press) -> "[24f] a second press on that band names
      its gate (no silent return)"
  MF  the ROW X's failed fire returns silently again
      -> "[24h] the ROW X on a broken funnel prints its gate too"

A mutant counts as CAUGHT only when a real FAIL line naming the expected check
appears. ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer
exists exactly once is INVALID (a RED, never a skip), and a suite that fails
elsewhere is not "caught".

Run:  python3 tools/harness/mutate-qm180.py [MA MB MC MD ME MF]
-- anchors: UI/Orders.lua: Fire, Refused, row.cancel, host.cancel
-- anchors: Logic/Orders.lua: Deficits, CancelGroup
-- anchors: Logic/Orders.lua: Page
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
MUT = os.path.join(os.environ.get("QM_MUT") or os.path.join(REPO, "scratch", "qm-mut-qm180"), "qm180")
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

# MA: the band's failed funnel fire returns bare again (QM-168's own edit).
BAND_REFUSE_OK = ('        if not ok then\n'
                  '            Refused(("X on recipe %s"):format(tostring(recipe)), cancelled)\n'
                  '            return\n'
                  '        end')
BAND_REFUSE_BAD = ('        if not ok then return end')

# MB: the funnel keeps the failure but drops the reason.
FIRE_REASON_OK = '        return false, ("%s.%s is missing - reload the interface"):format(module, name)'
FIRE_REASON_BAD = '        return false'

# MC: a CANCELLED row still counts as a member of a live group (the band stays
# drawn for ever -- "the X clears nothing").
GROUPS_SKIP_OK = '        if id and not r.row.cancelled and (not wantToon or r.toonKey == wantToon) then'
GROUPS_SKIP_BAD = '        if id and (not wantToon or r.toonKey == wantToon) then'

# MG: O.Page emits a band even when the page draws no row under it (a group
# whose reagents are all filled/delivered leaves a stale X behind).
PAGE_BAND_OK = '        if #mine > 0 then'
PAGE_BAND_BAD = '        if true then'

# MD: a keep floor counts as an OPEN order again (the player's phantom rows).
OPEN_FILTER_OK = ('            keep = (tonumber(row.requested) or 0) > 0\n'
                  '                and row.state ~= "filled" and row.state ~= "cancelled"')
OPEN_FILTER_BAD = '            keep = row.state ~= "filled" and row.state ~= "cancelled"'

# ME: CancelGroup re-stamps rows that are already cancelled (a fake count).
GROUP_ONCE_OK = ('    for _, r in ipairs(rows) do\n'
                 '        if not r.row.cancelled then\n')
GROUP_ONCE_BAD = ('    for _, r in ipairs(rows) do\n'
                  '        if true then\n')

# MF: the row X's failed funnel fire returns bare again.
ROW_REFUSE_OK = ('        local ok, why = Fire("Orders", "Cancel", r.toon, r.itemID)\n'
                 '        if not ok then Refused("X on " .. tostring(r.name), why) return end')
ROW_REFUSE_BAD = ('        local ok, why = Fire("Orders", "Cancel", r.toon, r.itemID)\n'
                  '        if not ok then return end')

MUTANTS = [
    ("MA", "the band's failed fire returns silently again", UI,
     BAND_REFUSE_OK, BAND_REFUSE_BAD,
     "a broken CancelGroup registration PRINTS its gate"),
    ("MB", "the funnel drops its reason (a bare false)", UI,
     FIRE_REASON_OK, FIRE_REASON_BAD,
     "a broken CancelGroup registration PRINTS its gate"),
    ("MC", "a cancelled row still counts as a live group", LOGIC,
     GROUPS_SKIP_OK, GROUPS_SKIP_BAD,
     "the group leaves the model"),
    ("MG", "a band is drawn with no row under it", LOGIC,
     PAGE_BAND_OK, PAGE_BAND_BAD,
     "a group with no drawn row draws no band"),
    ("MD", "a keep floor counts as an open order again", LOGIC,
     OPEN_FILTER_OK, OPEN_FILTER_BAD,
     "the player's three keep floors are not drawn as orders"),
    ("ME", "CancelGroup re-stamps already-cancelled rows", LOGIC,
     GROUP_ONCE_OK, GROUP_ONCE_BAD,
     "a second press on that band names its gate"),
    ("MF", "the row X's failed fire returns silently again", UI,
     ROW_REFUSE_OK, ROW_REFUSE_BAD,
     "the ROW X on a broken funnel prints its gate too"),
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
