#!/usr/bin/env python3
"""mutate-qm140.py -- prove the Orders page's layout is MEASURED, not asserted.

QM-140 fixed seven layout defects on the ORDERS page: seven header labels on one
line over a two-line row (ITEM/HAVE and STATE/PRICE overprinted), the `+N
suggested` chip touching the header, `0 ()` in BUY, ACTIONS hanging over empty
space, a subtitle repeating ORDERS, a disabled-looking suggested block, and
black order-row slabs. Every mutant is ONE literal replacement in a copy of src;
tools/harness/orders.lua must print a real `FAIL  <check name>` line naming the
check below.

  MA  HAVE back on the FIRST header line, on top of ITEM (the overprint)
  MB  the header back at the chip's own band (gap 0, the smear)
  MC  the `()` format restored in the BUY cell
  MD  ACTIONS left-aligned at the page's left edge
  ME  the `ORDERS · ` prefix restored on the subtitle
  MF  the pill's ink back to the muted grey (contrast < 4.5:1)
  MG  the order row ground back to the black stripe

Run:  python tools/harness/mutate-qm140.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: UI/Orders.lua: UI.BuyText, Subtitle, LayoutHeader, MakeRow, MakeSuggestRow, PaintSuggest
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm140"), "qm140")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

UI = "UI/Orders.lua"

HEADS = ('        if c.head2 then\n'
         '            local fs2 = FS(page, "GameFontNormalSmall", "meta", c.head2)\n'
         '            S.headFs[c.line2 or c.key] = fs2\n'
         '            S.headTier2[#S.headTier2 + 1] = { fs = fs2, col = c.x, w = c.w }')
GAP = "local HDR_GAP = 8          -- chip bottom -> tier 1 (the spec asks >= 6 px)"
BUYTEXT = ('    if plan == "" then return n end\n'
           '    return n .. " (" .. plan .. ")"')
ACTIONS = '        S.actionsHead:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -top1)'
SUBTITLE = '    t = t:gsub("^ORDERS%s*\\194\\183%s*", "", 1)'
PILL_INK = '    ns.PaintText(host.fsTag, Ink("onAccent"))'
WASH = '    row.wash = Solid(row, "BACKGROUND", -6, C.panelAlt or C.panel, 0.5)'

MUTANTS = [
    # QM-149 moved the tiers into ONE anchor table, so the overprint is now
    # "the tier-2 band collapsed onto tier 1" (QM-140's defect, same intent:
    # HAVE lands on ITEM at x=0).
    ("MA", "the tier-2 band collapsed onto tier 1, HAVE on top of ITEM (the overprint)", UI, HEADS,
     HEADS.replace("S.headTier2[#S.headTier2 + 1] = { fs = fs2, col = c.x, w = c.w }",
                   "S.headTier1[#S.headTier1 + 1] = { fs = fs2, col = c.x, w = c.w }"),
     "no two header labels' rects intersect"),
    ("MB", "the header back at the chip's own band (gap 0, the smear)", UI, GAP,
     "local HDR_GAP = 0",
     "the suggested chip clears the header by >= 6 px"),
    ("MC", "the `()` format restored in the BUY cell", UI, BUYTEXT,
     '    return n .. " (" .. plan .. ")"',
     "the BUY column says `0` when there is nothing to buy"),
    ("MD", "ACTIONS left-aligned at the page's left edge", UI, ACTIONS,
     '        S.actionsHead:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -top1)',
     "ACTIONS is centred over the buttons that are drawn"),
    ("ME", "the `ORDERS · ` prefix restored on the subtitle", UI, SUBTITLE,
     "    t = t",
     "the subtitle does not say ORDERS twice"),
    ("MF", "the pill's ink back to the muted grey (contrast < 4.5:1)", UI, PILL_INK,
     '    ns.PaintText(host.fsTag, Ink("textMuted"))',
     "the pill's contrast is >= 4.5:1 (painted tokens)"),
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
    return proc.stdout + proc.stderr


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
