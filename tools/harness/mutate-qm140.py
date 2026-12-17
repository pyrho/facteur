#!/usr/bin/env python3
"""mutate-qm140.py -- prove the Orders page's layout is MEASURED, not asserted.

QM-140 fixed seven layout defects on the ORDERS page: seven header labels on one
line over a two-line row (ITEM/HAVE and STATE/PRICE overprinted), the `+N
suggested` chip touching the header, `0 ()` in BUY, ACTIONS hanging over empty
space, a subtitle repeating ORDERS, a disabled-looking suggested block, and
black order-row slabs. Every mutant is ONE literal replacement in a copy of src;
tools/harness/orders.lua must print a real `FAIL  <check name>` line naming the
check below.

  MA  every header word placed at the page's left edge (the overprint)
  MC  the requested row's verb says SEND (a wrong word on the one button)
  MD  ACTIONS left-aligned at the page's left edge
  ME  the `ORDERS · ` prefix restored on the subtitle
  MF  the pill's ink back to the muted grey (contrast < 4.5:1)   [RETIRED: QM-148]
  MG  the order row ground back to the black stripe

QM-148 RETIRED two of QM-140's seven, with the code they aimed at:
  MB (the header back at the chip's own band) -- the `+N suggested` chip is gone
     with QM-130's block, so the gap it measured no longer exists; there is no
     second band to smear into. orders.lua [19] now pins that the block draws
     NOTHING in every mode, and mutate-qm148.py breaks that pin on purpose.
  MF (the pill's muted ink) -- the pill was the suggested row's, also gone.

Run:  python tools/harness/mutate-qm140.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
-- anchors: UI/Orders.lua: VerbOf, Subtitle, LayoutHeader, MakeRow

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm140"), "qm140")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

UI = "UI/Orders.lua"

# QM-233: the two-tier header is gone, so QM-140's overprint is now "every
# header word placed at the page's left edge" -- one anchor table, one line.
HEADS = '        h.fs:SetPoint("TOPLEFT", page, "TOPLEFT", PAD + h.col, -top1)'
HEADS_BAD = '        h.fs:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -top1)'
# QM-233: the BUY cell became the row's one verb; the `()` defect it guarded is
# now "the requested row's verb says SEND" (a wrong word on the one button).
# QM-239: the verb moved from UI.BuyText into the local VerbOf, which is what
# wears the word now -- the anchor header names that live owner.
BUYTEXT = '    if r.state == "requested" then return "BUY" end'
ACTIONS = '        S.actionsHead:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD + (w - X_W) / 2, -top1)'
SUBTITLE = '    t = t:gsub("^ORDERS%s*\\194\\183%s*", "", 1)'
WASH = '    row.wash = Solid(row, "BACKGROUND", -6, C.panelAlt or C.panel, 0.5)'

MUTANTS = [
    # QM-149/QM-233 moved the header into ONE anchor table on ONE line, so the
    # overprint is "every word at the left edge".
    ("MA", "every header word placed at the page's left edge (the overprint)", UI, HEADS,
     HEADS_BAD,
     "no two header labels' rects intersect"),
    ("MC", "the requested row's verb says SEND (a wrong word on the one button)", UI, BUYTEXT,
     '    if r.state == "requested" then return "SEND" end',
     "the verb is BUY while the order is requested"),
    ("MD", "ACTIONS left-aligned at the page's left edge", UI, ACTIONS,
     '        S.actionsHead:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD + (w - X_W) / 2 - 400, -top1)',
     "ACTIONS sits over the X"),
    ("ME", "the `ORDERS · ` prefix restored on the subtitle", UI, SUBTITLE,
     "    t = t",
     "the subtitle does not say ORDERS twice"),
    ("MG", "the order row ground back to the black stripe", UI, WASH,
     '    row.wash = Solid(row, "BACKGROUND", -6, C.stripeOdd or C.panelAlt, 0.5)',
     "the order row ground is not pure black"),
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
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "orders.lua")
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
