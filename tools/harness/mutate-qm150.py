#!/usr/bin/env python3

"""mutate-qm150.py -- prove the Orders row buttons tell the truth.

Player report (2026-12-07): "the row buttons don't always work." Three silent
shapes lived in the click handlers (a stale pooled frame, a missing module, a
`pcall` with no sentence on the other side), and row SEND called the PAGE-WIDE
`ns.Orders.Fill`, so one press mailed the whole queue. The fix gives Fill an
optional row filter, prints one chat line per gate, and makes every press answer.

  MA  row SEND calls the global Fill again (the defect: one row, whole queue)
      -> "[23a] row SEND mails ONE order -- its own"
  MB  a refused order prints nothing (the silence: reasons only in /fac debug)
      -> "[23b] a closed mailbox prints its gate at press time"
  MC  a stale pooled row is a silent no-op again (the guard with no sentence)
      -> "[23c] a stale row click prints the stale sentence"
  MD  BUY claims the Auctionator tab opened even when Auctionator is absent
      -> "[23d] without Auctionator it tells the player to buy by hand"
  ME  a row scope that cannot name its order falls back to the page-wide walk
      -> "[23c] a scope with no itemID refuses instead of mailing the queue"
  MF  a missing module no longer names itself (the press says `nil` again)
      -> "[23c] a missing module names itself and mails nothing"

A mutant counts as CAUGHT only when a real FAIL line naming the expected check
appears. ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer
exists exactly once is INVALID (a RED, never a skip), and a suite that fails
elsewhere is not "caught".

Run:  python3 tools/harness/mutate-qm150.py [MA MB MC MD ME MF]
-- anchors: UI/Orders.lua: RowOf, Fire
-- anchors: Logic/Orders.lua: gate, Fill, Buy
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
MUT = os.path.join(os.environ.get("QM_MUT") or os.path.join(REPO, "scratch", "qm-mut-qm150"), "qm150")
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

# MA: the row press goes back to the page-wide call (the defect shape).
SEND_OK = '        local ok, why = Fire("Orders", "Fill", nil, r)'
SEND_BAD = '        local ok, why = Fire("Orders", "Fill")'

# MB: the refusal is recorded and NOT printed (the silence defect).
GATE_OK = "                gate(row, why)          -- QM-150: the refusal, in the gate's words"
GATE_BAD = "                -- the refusal is recorded in lastFill only (the defect shape)"

# MC: the stale row guard returns without a sentence (the silent no-op).
STALE_OK = ('    if type(r) ~= "table" then\n'
            '        ns.Print("orders: that row is stale - reopen the page")\n'
            '        return nil\n'
            '    end')
STALE_BAD = '    if type(r) ~= "table" then return nil end'

# MD: the tail claims the tab whatever happened (BUY lies about its path).
TAIL_OK = ('    local tail = served and " - Auctionator shopping tab opened"\n'
           '        or " - open the auction house and buy the stacks yourself"')
TAIL_BAD = '    local tail = " - Auctionator shopping tab opened"'

# ME: an unusable row scope falls back to the page-wide walk (the defect shape).
SCOPE_OK = ('    if only ~= nil then\n'
            '        if type(only) ~= "table" or only.toon == nil or only.itemID == nil then\n'
            '            say("orders: that row is stale - reopen the page")\n'
            '            return 0, sent\n'
            '        end\n'
            '        filter.toon, filter.itemID = only.toon, only.itemID\n'
            '    end')
SCOPE_BAD = ('    if type(only) == "table" and only.toon ~= nil and only.itemID ~= nil then\n'
             '        filter.toon, filter.itemID = only.toon, only.itemID\n'
             '    end')

# MF: the missing module no longer names itself (the press is left saying `nil`).
MISSING_OK = ('    if type(fn) ~= "function" then\n'
              '        return false, ("%s.%s is missing - reload the interface"):format(module, name)\n'
              '    end')
MISSING_BAD = '    if type(fn) ~= "function" then return false end'

MUTANTS = [
    ("MA", "row SEND calls the global Fill again", UI, SEND_OK, SEND_BAD,
     "row SEND mails ONE order"),
    ("MB", "a refused order prints nothing", LOGIC, GATE_OK, GATE_BAD,
     "a closed mailbox prints its gate at press time"),
    ("MC", "a stale row is a silent no-op again", UI, STALE_OK, STALE_BAD,
     "a stale row click prints the stale sentence"),
    ("MD", "BUY claims the tab opened when it did not", LOGIC, TAIL_OK, TAIL_BAD,
     "without Auctionator it tells the player to buy by hand"),
    ("ME", "an unusable row scope mails the whole queue", LOGIC, SCOPE_OK, SCOPE_BAD,
     "a scope with no itemID refuses"),
    ("MF", "a missing module swallows the press", UI, MISSING_OK, MISSING_BAD,
     "a missing module names itself"),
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
