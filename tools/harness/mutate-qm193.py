#!/usr/bin/env python3
"""mutate-qm193.py -- the mail delivery is capped by the DESTINATION's own floor.

Field report: the bank alt attached 2x20 Nightfin Soup to Brinwen, who already
held 47 against a per-character floor of 20 (`2 attached ... (x40)`). Five
defects would put that mail back, and each has a named check below:

  call      the cap pass never runs at all (the hint stays a hint)
            -> "[8] FirstDeliveryFrom attaches nothing"                (syndicator.lua)
  minpert   the cap is read from the EVERYONE-floor (`Judge:Minimum`) instead
            of the destination's own per-character hold, so a floor set on the
            STOCK page for one toon caps nothing
            -> "[8] FirstDeliveryFrom attaches nothing"                (syndicator.lua)
  unknown0  "held unknown" (Syndicator absent/throwing) is treated as 0, which
            suppresses the player's mail override and makes Syndicator REQUIRED
            -> "[10] no Syndicator: nothing is capped (the override stands)"
                                                                       (syndicator.lua)
  perrow    a second budget table beside the model -- one budget per ROW instead
            of one per (toon, item), so 2x20 all ride again
            -> "[9] the second stack is spent and says so"             (syndicator.lua)
  hintonly  the gate sentence is written but the DELIVERY is not trimmed
            -> "[8] the override still chooses WHO, the floor chooses HOW MUCH"
                                                                       (syndicator.lua)

Run:  python3 tools/harness/mutate-qm193.py
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = a pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Judge.lua: CapDeliveries, Verdicts, CapWord
-- suite:   syndicator.lua

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
import os, shutil, subprocess, tempfile
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

JUDGE = "/Logic/Judge.lua"

CALL_OLD = "    self:CapDeliveries(rows, heldCache)"
CALL_NEW = "    -- self:CapDeliveries(rows, heldCache)"

MINPERT_OLD = """                    local okRow, saved = pcall(rowFor, to, id)
                    if okRow and type(saved) == "table" then
                        floorDo = math.floor(tonumber(saved.hold) or 0)
                    end"""
MINPERT_NEW = """                    local okMin, nMin = pcall(Judge.Minimum, Judge, id)
                    floorDo = okMin and math.floor(tonumber(nMin) or 0) or 0"""

UNKNOWN_OLD = "                            h = (okHeld and math.floor(tonumber(got) or -1)) or -1"
UNKNOWN_NEW = "                            h = (okHeld and math.floor(tonumber(got) or 0)) or 0"

PERROW_OLD = '                local key = to .. ":" .. id'
PERROW_NEW = '                local key = to .. ":" .. tostring(row)'

HINTONLY_OLD = "                            row.sendCount = take"
HINTONLY_NEW = "                            row.sendCount = want"

MUTANTS = [
    ("call", CALL_OLD, CALL_NEW,
     "[8] FirstDeliveryFrom attaches nothing"),
    ("minpert", MINPERT_OLD, MINPERT_NEW,
     "[8] FirstDeliveryFrom attaches nothing"),
    ("unknown0", UNKNOWN_OLD, UNKNOWN_NEW,
     "[10] no Syndicator: nothing is capped (the override stands)"),
    ("perrow", PERROW_OLD, PERROW_NEW,
     "[9] the second stack is spent and says so"),
    ("hintonly", HINTONLY_OLD, HINTONLY_NEW,
     "[8] the override still chooses WHO, the floor chooses HOW MUCH"),
]


def run(src):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua",
                        HARNESS + "/syndicator.lua"],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=300)
    out = mutguard.guard_out(p)
    return ([x for x in out.splitlines() if x.startswith("PASS")],
            [x for x in out.splitlines() if x.startswith("FAIL")], out)


def main():
    tmp = tempfile.mkdtemp(prefix="mut-qm193-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        passes, fails, out = run(base)
        print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
        if not passes or fails or "RUN error" in out:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            return 2
        caught = survived = invalid = 0
        for name, old, new, needle in MUTANTS:
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + JUDGE
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result = run(dst)
            hit = next((line for line in fs if needle in line), None)
            if hit:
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
        shutil.rmtree(tmp)


if __name__ == "__main__":
    raise SystemExit(main())
