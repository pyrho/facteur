#!/usr/bin/env python3
"""mutate-qm132.py -- prove posting step one (QM-132) is guarded, not described.

QM-132 ships the arithmetic and the gates for posting an auction from the AH
panel, and NO posting call. Each mutant is ONE literal replacement in a copy of
src (MH patches the SUITE instead -- see below); tools/harness/posting.lua must
print a real `FAIL  <check name>` line naming the check below.

  MA  the duration ratio threshold moves, so a 12x client reads as the modern set
  MB  the undercut is applied twice
  MC  the price lands ABOVE the row's quote
  MD  the vendor floor is ignored without Shift
  ME  the combat gate is dropped
  MF  the recorder-mid-scan gate is dropped
  MG  the probe CALLS a posting API (the guardrail must catch the call)
  MH  the guardrail's allowlist admits Market.lua (the rule is not vacuous)

MH is the one mutant that cannot be a src change: "the guardrail allows
Market.lua" IS a property of the rule, which lives in the suite. So it runs a
copy of tools/harness/posting.lua with the allowlist widened, and the check that
must go red is the one that feeds Market.lua a planted call.

Run:  python tools/harness/mutate-qm132.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Posting.lua: P.Duration
-- anchors: Logic/Posting.lua: P.Quote
-- anchors: Logic/Posting.lua: P.Preflight
-- anchors: Logic/Posting.lua: P.Probe
-- anchors: Logic/Posting.lua: FloorCheck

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm132"), "qm132")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

POSTING = "Logic/Posting.lua"
SUITE = "posting.lua"

RATIO = "if ratio > 8 then"
UNDERCUT = "        unit = quote - under.value"
PERCENT_BLOCK = ("    if under.kind == \"percent\" then\n"
                 "        -- FLOOR: a half copper is not a price, and rounding UP would post above\n"
                 "        -- the number the panel shows, which the rule forbids.\n"
                 "        unit = math.floor(quote * (100 - under.value) / 100)\n"
                 "    else\n"
                 "        unit = quote - under.value\n"
                 "    end\n"
                 "    if unit > quote then unit = quote end")
# QM-153 moved the vendor floor out of Quote's tail and into the shared
# FloorCheck (Quote and PostPlan both call it). QM-163 re-aimed MD at that gate:
# `minVendor ~= false` is the player's switch, `vendorValue > 0` keeps unpriced
# rows out of it, `unit < vendorValue` is the refusal itself.
VENDOR_FLOOR = "    if minVendor ~= false and vendorValue > 0 and unit < vendorValue then"
COMBAT_GATE = "    elseif ctx.combat then"
SCAN_GATE = "    elseif ctx.scanning then"
PROBE_HEAD = ("    local dur = P.Duration(probed)\n"
              "    local commodity = Commodity(row)")

# (tag, what, file, old, new, screen that must be caught, suite override)
MUTANTS = [
    ("MA", "the duration ratio threshold moved", POSTING, RATIO,
     "if ratio > 40 then",
     "[1] a 12x deposit ratio is the 2/8/24 set", None),
    ("MB", "the undercut applied twice", POSTING, UNDERCUT,
     "        unit = quote - under.value * 2",
     "[2] the default undercut is ONE copper", None),
    ("MC", "the price lands above the row's quote", POSTING, PERCENT_BLOCK,
     ("    if under.kind == \"percent\" then\n"
      "        unit = quote + under.value\n"
      "    else\n"
      "        unit = quote + under.value\n"
      "    end"),
     "[2] ...and it never exceeds the quote", None),
    ("MD", "the vendor floor ignored without Shift", POSTING, VENDOR_FLOOR,
     "    if false then",
     "[2] a price under the vendor value is refused", None),
    ("ME", "the combat gate dropped", POSTING, COMBAT_GATE,
     "    elseif false then",
     "[3] combat alone refuses: in combat", None),
    ("MF", "the recorder-mid-scan gate dropped", POSTING, SCAN_GATE,
     "    elseif false then",
     "[3] scanning alone refuses: the market scan is running", None),
    ("MG", "the probe calls a posting API", POSTING, PROBE_HEAD,
     ("    local dur = P.Duration(probed)\n"
      "    if type(rawget(_G, \"C_AuctionHouse\")) == \"table\" then\n"
      "        pcall(C_AuctionHouse.PostItem, 1, 1, 1, nil, nil)\n"
      "    end\n"
      "    local commodity = Commodity(row)"),
     "[7] Posting.lua made no posting call in this build", None),
    # MH: the RULE, not the source. Widen the allowlist to Market.lua.
    ("MH", "the guardrail allows Market.lua", SUITE,
     'local POSTING_FILE = "Logic/Posting.lua"',
     'local POSTING_FILE = "Logic/Market.lua"',
     "[7] a posting call in Logic/Market.lua is a hit", SUITE),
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
