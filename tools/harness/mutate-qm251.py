#!/usr/bin/env python3
"""mutate-qm251.py -- prove the BUY cap cannot be quietly put back behind the
retired recorder store, and that a frozen line cannot wear the live sentence.

QM-251 fixed one behaviour: `B.MarketLine` now asks the LIVE price source
(Midas's GetCurrentPrice, Auctionator as the fallback) FIRST and only falls back
to the retired recorder's saved scans, which come back `frozen = true`; `Cap`
splits its age refusal by that flag, because "rescan before buying" is advice
nothing can satisfy for a store QM-174 stopped writing.

Three mutants break exactly one promise each, and tools/harness/buy.lua must
print a real `FAIL  <check name>` naming it:

  MA  the store-first order restored in B.MarketLine -- CAUGHT by [4]
      ("a live Midas line outranks a 9-day-old stored scan": the line comes
      back unit=100 kind="5th unit" and the press refuses on that age)
  MB  the `frozen` split dropped, so a frozen line prints the rescan sentence
      -- CAUGHT by [4] ("a frozen stored line names the retired recorder, not
      a rescan")
  MC  the stored line no longer MARKED frozen -- CAUGHT by [4] ("with no live
      source the stored line is marked frozen")

The unmutated tree is scored FIRST: a red baseline refuses to score, because
from a red baseline a survivor and a broken check read the same.

Run:  python3 tools/harness/mutate-qm251.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or the pattern is not in the file EXACTLY ONCE.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Buy.lua: B.MarketLine, Cap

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

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm251"), "qm251")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

BUY = "Logic/Buy.lua"
SUITE = "buy.lua"

# The live-first walk, verbatim from B.MarketLine.
LIVE_FIRST = """    local noLine = "no market line for it: the recorder has not scanned it"
    local live = SourceLine(id, noLine)
    if live then return live end
    local series = NewestSeries(market, id)
    if type(series) ~= "table" or #series == 0 then return nil, noLine end
"""
# The pre-QM-251 order: the retired store answers first and the live source is
# only reached when it has no series at all.
STORE_FIRST = """    local noLine = "no market line for it: the recorder has not scanned it"
    local series = NewestSeries(market, id)
    if type(series) ~= "table" or #series == 0 then return SourceLine(id, noLine) end
"""

# The frozen marker on a stored line.
FROZEN_MARKED = "    return { unit = unit, kind = kind, t = t, age = age, frozen = true }"
FROZEN_UNMARKED = "    return { unit = unit, kind = kind, t = t, age = age }"

# The age sentence split, verbatim from Cap.
SPLIT = """        local sentence = line.frozen
            and ("the saved market scan for it is %d days old and the recorder is "
                .. "retired: Facteur cannot price a buy from it")
            or ("the market line is %d days old: rescan before buying")
"""
# One sentence for every stale line: the live advice, aimed at a frozen store.
UNSPLIT = """        local sentence = ("the market line is %d days old: rescan before buying")
"""

# (tag, description, [(old, new), ...], expected FAIL substring)
MUTANTS = [
    ("MA", "the store-first order restored in B.MarketLine",
     [(LIVE_FIRST, STORE_FIRST)],
     "[4] (a) a live Midas line outranks a 9-day-old stored scan"),
    ("MB", "the frozen split dropped: one rescan sentence for every stale line",
     [(SPLIT, UNSPLIT)],
     "[4] (b) a frozen stored line names the retired recorder, not a rescan"),
    ("MC", "the stored line no longer marked frozen",
     [(FROZEN_MARKED, FROZEN_UNMARKED)],
     "[4] (b) with no live source the stored line is marked frozen"),
]


def fresh(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = dst + "/src"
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


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines
              if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:] or [])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- baseline: the unmutated tree must be green, or nothing scores
    root = fresh("baseline-qm251")
    out = run_node(root, SUITE)
    passes, fails, errors = counts(out)
    print("baseline %-11s: %d PASS / %d FAIL" % (SUITE, len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, patches, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, BUY)
        applied, failed = True, None
        for old, new in patches:
            if not apply(target, old, new):
                applied = False
                failed = old
                break
        if not applied:
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, (failed or "")[:60], BUY))
            invalid += 1
            continue
        out = run_node(root, SUITE)
        passes, fails, errors = counts(out)
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in errors[:1]:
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
