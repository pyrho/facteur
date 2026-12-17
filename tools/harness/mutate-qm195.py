#!/usr/bin/env python3
"""mutate-qm195.py -- "holds none" and "cannot answer" are two different facts.

Field report (live 71346, addon 0.29.32): Brinwen's STOCK row for Clamlette
Surprise (16971) read `have ?` / `short ?` while Syndicator HAD answered -- its
`characters` list simply has no Brinwen record for that item. `HeldFrom` returned
nil for "no record", the same value it returns for "the API could not answer", so
a real zero read as unknown everywhere (row, hover, /fac debug, the delivery cap).
Four defects would put that back, plus one in the UI half:

  apifail0    a THROWING API answers 0 instead of nil -- an unknown holding
              becomes a fabricated `have 0`
              -> "[12] throwing: nil, never 0"                     (syndicator.lua)
  nochars0    an answer with no `characters` table (a changed neighbour shape)
              answers 0 instead of nil
              -> "[12] a changed shape (no `characters` table): nil, never 0"
                                                                   (syndicator.lua)
  absent0     the neighbour is no longer SOFT: with Syndicator absent the reader
              invents "holds none" instead of "unknown" (the required-neighbour
              failure -- every row would say `have 0` on a client without it)
              -> "[12] absent: nil, and Status says off"            (syndicator.lua)
  norecordnil the original defect: a name absent from an ANSWERED list still
              comes back nil
              -> "[12] answered, no record for the toon: 0 (a real zero, not unknown)"
                                                                   (syndicator.lua)
  ui0         the UI wrapper turns the module's nil into 0 (the row draws
              `have 0` while the addon says "cannot say")
              -> "[13] the API THREW: the same row is `have ?` / `short ?`, never 0"
                                                                      (stockux.lua)

Run:  python3 tools/harness/mutate-qm195.py
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = a pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Syndicator.lua: HeldFrom, Synd.Held
-- anchors: UI/Stock.lua: Held
-- anchors (card spelling): src/Facteur/Logic/Syndicator.lua: HeldFrom, Synd.Held
-- suite:   syndicator.lua, stockux.lua

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.

THIS runner runs more than one suite per mutant, so it also names the dead
suite itself (`mutguard.is_complete`): the OTHER suite's PASS lines would keep
`if not passes` from firing, and a masking run must read INVALID too.
"""
import os, shutil, subprocess, tempfile
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

SYND = "/Logic/Syndicator.lua"
STOCK = "/UI/Stock.lua"

# Synd.Held: the pcall guard -- "it threw" is an unknown, not a zero.
APIFAIL0_OLD = "    if not ok or not called or type(info) ~= \"table\" then return nil end\n    return HeldFrom(info, toon)"
APIFAIL0_NEW = "    if not ok or not called or type(info) ~= \"table\" then return 0 end\n    return HeldFrom(info, toon)"

# HeldFrom: no `characters` table at all is a changed neighbour shape.
NOCHARS0_OLD = "    if type(info.characters) ~= \"table\" then return nil end"
NOCHARS0_NEW = "    if type(info.characters) ~= \"table\" then return 0 end"

# Synd.Held: the absent guard -- the neighbour stays soft.
ABSENT0_OLD = "    if not Probe() or not itemID or type(toon) ~= \"string\" or toon == \"\" then return nil end"
ABSENT0_NEW = "    if not Probe() or not itemID or type(toon) ~= \"string\" or toon == \"\" then return 0 end"

# HeldFrom: the card's own defect -- a name with no record still reads unknown.
NORECORD_OLD = "    return total or 0\nend"
NORECORD_NEW = "    return total\nend"

# UI/Stock.Held: the wrapper invents a zero where the module said "cannot say".
UI0_OLD = """    local ok, n = pcall(synd.Held, toon, itemID)
    if ok then return Num(n) end
    return nil"""
UI0_NEW = """    local ok, n = pcall(synd.Held, toon, itemID)
    if ok then return Num(n) or 0 end
    return nil"""

MUTANTS = [
    ("apifail0", SYND, APIFAIL0_OLD, APIFAIL0_NEW,
     "[12] throwing: nil, never 0"),
    ("nochars0", SYND, NOCHARS0_OLD, NOCHARS0_NEW,
     "[12] a changed shape (no `characters` table): nil, never 0"),
    ("absent0", SYND, ABSENT0_OLD, ABSENT0_NEW,
     "[12] absent: nil, and Status says off"),
    ("norecordnil", SYND, NORECORD_OLD, NORECORD_NEW,
     "[12] answered, no record for the toon: 0 (a real zero, not unknown)"),
    ("ui0", STOCK, UI0_OLD, UI0_NEW,
     "[13] the API THREW: the same row is `have ?` / `short ?`, never 0"),
]

SUITES = ["syndicator.lua", "stockux.lua"]


def run(src):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    passes, fails, out, cut = [], [], "", []
    for suite in SUITES:
        p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua",
                            HARNESS + "/" + suite],
                           cwd=HARNESS, env=env, capture_output=True, text=True, timeout=300)
        # QM-253: a suite that stopped before its own end line has no scoreable
        # evidence; the guard hands back one RUN error line and we name it here,
        # because `passes` also carries the OTHER suite's lines.
        text = mutguard.guard_out(p)
        if not mutguard.is_complete(text):
            cut.append(suite)
        out += text
        passes += [x for x in text.splitlines() if x.startswith("PASS")]
        fails += [x for x in text.splitlines() if x.startswith("FAIL")]
    return passes, fails, out, cut


def main():
    tmp = tempfile.mkdtemp(prefix="mut-qm195-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        passes, fails, out, cut = run(base)
        print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
        if not passes or fails or cut or "RUN error" in out:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            return 2
        caught = survived = invalid = 0
        for name, target, old, new, needle in MUTANTS:
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + target
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result, cuts = run(dst)
            hit = next((line for line in fs if needle in line), None)
            if cuts:
                print("INVALID %s: %s stopped before its end line (nothing scoreable)"
                      % (name, ", ".join(cuts)))
                invalid += 1
            elif hit:
                print("CAUGHT %s: %s" % (name, hit))
                caught += 1
            elif not ps:
                print("INVALID %s: the suite did not RUN (%s)" % (name, result.strip()[-160:]))
                invalid += 1
            else:
                print("SURVIVED %s: named failure missing (%d PASS / %d FAIL)"
                      % (name, len(ps), len(fs)))
                survived += 1
        print("caught=%d survived=%d invalid=%d of %d"
              % (caught, survived, invalid, len(MUTANTS)))
        return 0 if caught == len(MUTANTS) and (survived + invalid) == 0 else 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
