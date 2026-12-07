#!/usr/bin/env python3
"""mutate-qm141.py -- prove the AH panel's scan spinner is honest.

QM-141, UI/Auction.lua + Logic/Market.lua: the panel's header shows a text
spinner and one sentence for the state of the client's scan -- driven by the
addon's OWN observer of `C_AuctionHouse.ReplicateItems` (so it works with the
recorder OFF), hidden when it ends, one ticker, no percent it cannot know, a
`Scan stalled` tail that always expires, and no width or row movement.

The guards are ahpanel.lua's block [12] (the label, the request, the ticker,
the debug line) and market.lua's block [17] (the reader itself). Every mutant is
ONE literal replacement in a copy of src; the suite must print a real
`FAIL  <check name>` line naming the check below (a LOAD/RUN error is INVALID,
never a catch).

  MA  the spinner is tied to the recorder switch (hidden when it is OFF)
  MB  the label is never hidden when the scan ends
  MC  the ticker is not cancelled when the panel closes
  MD  a percent is printed when the reader has no fraction
  ME  the "stalled" window never expires
  MF  the label widens the panel (the QM-139 width rule)

NOTE on MF: the card names "rows relaid out while scanning". A relayout that
draws the SAME geometry is invisible to any check, so the width rule is the
mutation that can actually be caught; the row geometry itself is pinned by
[12] (h), which compares every row's box before, during and after a scan.

Run:  python tools/harness/mutate-qm141.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (invalid > 0), never a skip.

-- anchors: UI/Auction.lua: SpinnerStart
-- anchors: UI/Auction.lua: SpinnerStop
-- anchors: UI/Auction.lua: SyncScan
-- anchors: UI/Auction.lua: ScanLabel
-- anchors: Logic/Market.lua: ScanActive
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm141"), "qm141")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

AUCTION = "UI/Auction.lua"
MARKET = "Logic/Market.lua"
SUITE = "ahpanel.lua"

# The literals. Each must occur exactly once in its file.
START = ("    if scanTicker or not (frame and frame:IsShown() and scanFS) then return end\n")
HIDE = ("        else\n"
        "            scanFS:Hide()\n"
        "            scanGlyph:Hide()\n"
        "        end\n")
STOP = ("SpinnerStop = function()\n"
        "    scanToken = scanToken + 1\n"
        "    local t = scanTicker\n"
        "    scanTicker = nil\n"
        "    if type(t) == \"table\" and type(t.Cancel) == \"function\" then pcall(t.Cancel, t) end\n")
UNKNOWN = "        return \"Reading...\"\n"
SHOW = ("            FitText(scanFS, text, ScanRoom())\n"
        "            scanFS:Show()\n")
TEXT = "    local text = ScanLabel(active, phase, frac)\n"
STALL = ("        state.stall = nil\n"
         "    end\n")

G_SPIN = "[12] (a) the header shows the spinner (glyph + label)"
G_LABEL_GONE = "[12] (d) ...and the header label goes with it (no stale sentence)"
G_CANCEL = "[12] (d) ...and the ticker chain is CANCELLED (nothing re-arms)"
G_NOPCT = "[12] (f) ...Reading... WITHOUT one (never a made-up percent)"
G_STALL = "[12] (g) ...and it is gone 5 s later (the ticker stops too)"
G_WIDTH = "[12] (i) the spinner does not widen the panel"

# (tag, [(file, old, new), ...], needle that must appear in an ahpanel FAIL line)
MUTANTS = [
    ("MA", "the spinner is tied to the recorder switch (hidden when OFF)", [
        (AUCTION, TEXT,
         "    local text = (ns.Market and ns.Market.Enabled and ns.Market.Enabled())"
         " and ScanLabel(active, phase, frac) or nil   -- MUTANT MA: the recorder's gate\n"),
    ], G_SPIN),
    ("MB", "the label is never hidden when the scan ends", [
        (AUCTION, HIDE,
         "        else\n"
         "            scanFS:Show()\n"
         "            scanGlyph:Show()   -- MUTANT MB: the stale sentence stays\n"
         "        end\n"),
    ], G_LABEL_GONE),
    ("MC", "the ticker is not cancelled when the panel closes", [
        (AUCTION, STOP,
         "SpinnerStop = function()\n"
         "    local t = scanTicker   -- MUTANT MC: no token bump, no Cancel\n"
         "    scanTicker = nil\n"),
    ], G_CANCEL),
    ("MD", "a percent is printed when the reader has no fraction", [
        (AUCTION, UNKNOWN,
         "        return \"Reading 0%\"   -- MUTANT MD: a made-up percent\n"),
    ], G_NOPCT),
    ("ME", "the stalled window never expires", [
        (MARKET, STALL,
         "        return false, \"stalled\", nil, 0   -- MUTANT ME: the window never expires\n"
         "    end\n"),
    ], G_STALL),
    ("MF", "the label widens the panel (the QM-139 width rule)", [
        (AUCTION, SHOW,
         "            FitText(scanFS, text, ScanRoom())\n"
         "            panelW = panelW + Ink(scanFS)   -- MUTANT MF: the header moves the panel\n"
         "            scanFS:Show()\n"),
    ], G_WIDTH),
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
    for tag, what, edits, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        applied = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:60], rel))
                applied = False
                break
        if not applied:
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
