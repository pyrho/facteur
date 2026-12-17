#!/usr/bin/env python3
"""mutate-qm201.py -- prove the rules suite is not vacuous.

-- anchors: Core/Rules.lua: Rules.Resolve, LOCAL_ONLY, VERB, VerbWord

QM-201's promise is a MODEL, and every mutant below is a real way the model can
regress to the behaviour it replaced. Each one copies src/Facteur into
scratch/qm-mut/qm201-<n>, changes ONE thing in Core/Rules.lua, and runs
rules.lua (the suite that owns the promise). A mutant counts as CAUGHT only when
a real ``FAIL`` line naming the expected check appears; ``0 PASS / 0 FAIL`` is
SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, and a suite that
ends in ``RUN error`` is RUN-ERROR -- never "caught".

  M1  the keep veto eats the floor's surplus  (the QM-200 defect, verbatim:
      "I set keep and it stopped mailing the extra")
  M2  a hard gate no longer retires the floor  (a bound stack keeps 20 units of
      a quantity it can never mail)
  M3  the vendor route mails instead of selling  (the bank alt gets the surplus)
  M4  the split ADDS the floor instead of subtracting it  (qty > bags)
  M5  a quest item is routed  (stays-put is the one thing a quest item does)
  M6  the QM-100 ledger outranks the floor  (a floor-capped toon bounces itself
      below its own floor)
  M7  bank + mail counts are summed into `have`  (the three-numbers rule)
  M8  the ledger outranks a route the player named  (the round-1 review defect:
      `sentBy` becomes a fifth owner of the route, and a vendor override on a
      letter the bank sent is silently ignored)
  M9  a held row prints the FLOOR with no floor in force  ("Keep 0 (no bank alt)"
      on a row that keeps all 32)
  M10 a gated local route loses the sentence's capital  ("vendor 32" beside the
      ladder's pinned "Vendor 32")

    python3 tools/harness/mutate-qm201.py [--keep]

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

REPO = r"C:\Users\black\wow-addons\quartermaster"
# QM-105: mutations.sh runs this sweep against a FROZEN export and hands the
# tree over in QM_SRC / QM_HARNESS. A hardcoded repo would read the LIVE tree.
SRC = os.environ.get("QM_SRC", os.path.join(REPO, "src", "Facteur"))
HARNESS = os.environ.get("QM_HARNESS", os.path.join(REPO, "tools", "harness"))
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))
SUITE = "rules.lua"

RULES = os.path.join("Core", "Rules.lua")

# (name, original, replacement, expected FAIL text, what it breaks)
MUTANTS = [
    ("M1 the keep veto eats the floor's surplus",   # the pre-fix behaviour
     "    if route == \"keep\" and want == 0 then\n",
     "    if route == \"keep\" then   -- MUTANT M1: QM-200 is back\n",
     "[3] override.keep + floor -> the floor still mails the surplus",
     "the player's keep stops the floor mailing the extra (QM-200 verbatim)"),
    ("M2 a hard gate no longer retires the floor",
     "    local want = (sink or gate ~= nil) and 0 or (floor or 0)\n",
     "    local want = (sink) and 0 or (floor or 0)   -- MUTANT M2\n",
     "[5] ...the floor cannot retain units it cannot mail",
     "a bound stack is credited with 20 units it can never mail"),
    ("M3 the vendor route mails instead of selling",
     "    if route == \"mail\" or route == \"keep\" then\n",
     "    if route == \"mail\" or route == \"keep\" or route == \"vendor\" then   -- MUTANT M3\n",
     "[3] override.vendor + floor -> vendor the surplus",
     "the bank alt receives what the player asked to vendor"),
    ("M4 the split adds the floor instead of subtracting it",
     "        surplus = have > want and (have - want) or 0,\n",
     "        surplus = have > want and (have + want) or 0,   -- MUTANT M4\n",
     "[7] qty never exceeds the bags and is never negative (11 fixtures)",
     "a row can carry more units than the bags hold"),
    ("M5 a quest item is routed",
     "    if facts.quest then gate = \"quest\"\n",
     "    if false and facts.quest then gate = \"quest\"   -- MUTANT M5\n",
     "[5] quest + override.vendor -> keep, stays",
     "the one thing a quest item may not do is leave"),
    ("M6 the ledger outranks the floor",
     "    if want == 0 and route == \"mail\" and sentBy and dest and SameName(sentBy, dest) then\n",
     "    if route == \"mail\" and sentBy and dest and SameName(sentBy, dest) then   -- MUTANT M6\n",
     "[6] sentBy = bank + floor -> keeps want, mails only the surplus",
     "a floor-capped toon bounces itself below its own floor (QM-194 undone)"),
    ("M7 bank + mail are summed into have",
     "    local have = Count(held.bags)\n",
     "    local have = Count(held.bags) + Count(held.bank) + Count(held.mail)   -- MUTANT M7\n",
     "[7] bank + mail are carried, never summed: have stays 5",
     "a decision is made on a total the player cannot see anywhere"),
    ("M8 the ledger outranks a route the player named",
     "    if want == 0 and route == \"mail\" and sentBy and dest and SameName(sentBy, dest) then\n",
     "    if want == 0 and sentBy and dest and SameName(sentBy, dest) then   -- MUTANT M8\n",
     "[6] sentBy = bank + override.vendor -> the named route wins",
     "sentBy becomes a fifth owner of the route: a vendor override on a letter the bank sent is ignored"),
    ("M9 a held row prints the floor with no floor in force",
     "            result.why = (\"Keep %d (no bank alt)\"):format(want > 0 and want or have)\n",
     "            result.why = (\"Keep %d (no bank alt)\"):format(want)   -- MUTANT M9\n",
     "[3] ...a held stack is never reported as Keep 0",
     "a row that keeps all 32 units reads \"Keep 0 (no bank alt)\""),
    ("M10 a gated local route loses the sentence's capital",
     "            result.why = (\"%s %d\"):format(VerbWord(route), have)\n",
     "            result.why = (\"%s %d\"):format(VERB[route], have)   -- MUTANT M10\n",
     "[5] ...and the sentence is capitalised like the ladder's: Vendor 32",
     "one verb family, two spellings: a gated row reads \"vendor 32\", the ladder \"Vendor 32\""),
]


def env():
    e = dict(os.environ)
    e["PATH"] = NODE + os.pathsep + e.get("PATH", "")
    e["NODE_PATH"] = MODULES
    return e


def run_suite(addon_src):
    return subprocess.run(
        ["node", "run.js", addon_src.replace("\\", "/"), "harness.lua", SUITE],
        cwd=HARNESS, env=env(), capture_output=True, text=True, timeout=600,
    )


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base = run_suite(SRC)
    base_out = mutguard.guard_out(base)
    base_p = sum(1 for l in base_out.splitlines() if l.startswith("PASS"))
    base_f = sum(1 for l in base_out.splitlines() if l.startswith("FAIL"))
    print(f"baseline: {base_p} PASS / {base_f} FAIL")
    if base_f or base_p == 0:
        print(base_out)
        print("BASELINE FAILED -- every mutant verdict below would be meaningless")
        return 1

    caught = 0
    invalid = 0
    for n, (name, old, new, want, breaks) in enumerate(MUTANTS, 1):
        dest = os.path.join(MUTROOT, f"qm201-{n}")
        if os.path.isdir(dest):
            shutil.rmtree(dest)
        shutil.copytree(SRC, dest)
        path = os.path.join(dest, RULES)
        with open(path, encoding="utf-8") as fh:
            code = fh.read()
        if code.count(old) != 1:
            invalid += 1
            print(f"{name}: INVALID -- pattern not found exactly once in {RULES}")
            shutil.rmtree(dest, ignore_errors=True)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(code.replace(old, new))

        res = run_suite(dest)
        text = mutguard.guard_out(res)
        passes = sum(1 for l in text.splitlines() if l.startswith("PASS"))
        fails = sum(1 for l in text.splitlines() if l.startswith("FAIL"))
        if passes == 0 and fails == 0:
            verdict = "SUITE-DID-NOT-RUN"
        elif any(l.startswith("FAIL") and want in l for l in text.splitlines()):
            verdict = "CAUGHT"
            caught += 1
        elif "RUN error" in text:
            verdict = "RUN-ERROR"
        else:
            verdict = "SURVIVED"
        print(f"{name}: {verdict} ({passes} PASS / {fails} FAIL) -- {breaks}")
        if verdict != "CAUGHT":
            for line in text.splitlines():
                if line.startswith("FAIL") or "RUN error" in line:
                    print("    " + line)
        if not keep:
            shutil.rmtree(dest, ignore_errors=True)

    survived = len(MUTANTS) - caught - invalid
    print(f"\ncaught={caught} survived={survived} invalid={invalid} of {len(MUTANTS)}")
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
