#!/usr/bin/env python3
"""mutate-qm137.py -- prove the AH-window rule (QM-137) is guarded, not described.

The Post probe read `AuctionFrame` -- the Classic-era global -- on a client whose
window is `AuctionHouseFrame`, so `ahOpen` printed `no` with the auction house
open, and the deposit fields printed `-` with no reason at all. Every mutant is
ONE literal replacement in a copy of src; tools/harness/posting.lua must print a
real `FAIL  <check name>` line naming the check below.

  MA  the Classic-era global is asked FIRST again (the wrong global, exactly the
      defect: the stub's frame answers and the real one is ignored)
  MB  `unknown` prints as `no` again (a client that cannot answer reads closed)
  MC  the real frame is ignored when the legacy one is absent (the shipped bug's
      other half: only AuctionFrame is ever read)
  MD  a throwing IsShown propagates (a refusing client crashes the probe instead
      of answering `unknown`)
  ME  the deposit/commodity questions are skipped when the probe's own AH flag
      is false ("the window is shut, so do not ask")
  MF  a SECOND `AuctionFrame` read is planted elsewhere in src (the grep guard
      must bite, or the name can quietly come back)

Run:  python tools/harness/mutate-qm137.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Posting.lua: AHOpen, FrameShown, AHText, Preflight, CommodityWhy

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm137"), "qm137")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

POSTING = "Logic/Posting.lua"
SUITE = "posting.lua"

# The block the shipped file has: the REAL window first, the Classic-era name as
# a legacy fallback only.
REAL_FIRST = ("    local real = FrameShown(rawget(_G, \"AuctionHouseFrame\"))\n"
              "    if real ~= nil then return real end\n"
              "    local legacy = FrameShown(rawget(_G, \"AuctionFrame\"))\n"
              "    if legacy ~= nil then return legacy end")
WRONG_FIRST = ("    local legacy = FrameShown(rawget(_G, \"AuctionFrame\"))\n"
               "    if legacy ~= nil then return legacy end\n"
               "    local real = FrameShown(rawget(_G, \"AuctionHouseFrame\"))\n"
               "    if real ~= nil then return real end")
REAL_ONLY = ("    local real = FrameShown(rawget(_G, \"AuctionHouseFrame\"))\n"
             "    if real ~= nil then return real end")
FRAME_PCALL = ("    local ok, shown = pcall(frame.IsShown, frame)\n"
               "    if not ok then return nil end\n"
               "    return shown and true or false")
FRAME_RAW = ("    local shown = frame:IsShown()\n"
             "    return shown and true or false")
PROBE_HEAD = ("    local dur = P.Duration(probed)\n"
              "    local commodity = Commodity(row)")
PROBE_GATED = ("    local dur = AHOpen() and P.Duration(probed)\n"
               "        or { set = \"?\", rule = \"?\", d1 = nil, d3 = nil, why = nil }\n"
               "    local commodity = AHOpen() and Commodity(row) or \"unknown\"")
WHY_HEAD = ("local function CommodityWhy(row)\n"
            "    local ah = rawget(_G, \"C_AuctionHouse\")")
WHY_LEGACY = ("local function CommodityWhy(row)\n"
              "    local ah = rawget(_G, \"AuctionHouseFrame\")\n"
              "        or rawget(_G, \"AuctionFrame\")")

# (tag, what, file, old, new, screen that must be caught, suite override)
MUTANTS = [
    ("MA", "the Classic-era global asked FIRST again", POSTING, REAL_FIRST,
     WRONG_FIRST,
     "[8] AuctionFrame shown but AuctionHouseFrame hidden: ahOpen=no", None),
    ("MB", "`unknown` printed as `no`", POSTING,
     "local function AHText(v)\n    if v == nil then return \"unknown\" end",
     "local function AHText(v)\n    if v == nil then return \"no\" end",
     "[8] no source answers: ahOpen=unknown, never `no`", None),
    ("MC", "the real frame ignored (the shipped bug)", POSTING, REAL_FIRST,
     ("    local real = nil\n"
      "    local legacy = FrameShown(rawget(_G, \"AuctionFrame\"))\n"
      "    if legacy ~= nil then return legacy end"),
     "[8] AuctionHouseFrame shown: the probe says ahOpen=yes", None),
    ("MD", "a throwing IsShown propagates", POSTING, FRAME_PCALL, FRAME_RAW,
     "[8] a throwing IsShown is `unknown`, not an error", None),
    ("ME", "the deposits skipped when the probe's AH flag is false", POSTING,
     PROBE_HEAD, PROBE_GATED,
     "[8] with the window CLOSED the probe still asks the client", None),
    ("MF", "a SECOND AuctionFrame read planted in src", POSTING, WHY_HEAD,
     WHY_LEGACY,
     "[8] the Classic-era global is READ in exactly one place, in Posting.lua", None),
]


def fresh(tag, src=True, suite=False):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = dst + "/src"
    if src:
        shutil.copytree(SRC, root)
    if suite:
        shutil.copyfile(os.path.join(HARNESS, SUITE), os.path.join(dst, "posting-mut.lua"))
    return root, dst


def apply(path, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def run_node(addon_dir, suite_path):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", suite_path],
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
    for tag, what, rel, old, new, needle, suite_override in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root, dst = fresh(tag, src=True, suite=(suite_override is not None))
        target = os.path.join(dst, "posting-mut.lua") if suite_override else os.path.join(root, rel)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        suite_path = os.path.join(dst, "posting-mut.lua") if suite_override else HARNESS + "/" + SUITE
        out = run_node(root, suite_path)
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
