#!/usr/bin/env python3
"""mutate-pricesgate.py -- prove the pricesgate checks are not vacuous.

-- anchors: Logic/Judge.lua: Judge:Verdict, Judge.RefusalText

Two cards own this suite. QM-053 promised that a refusal names the REAL gate
(and that a material is not gated by a vendor comparison it never reaches);
QM-079 promised that a reagent ALWAYS routes to the auction house, with any
refused quote kept as a warning in the reason. One mutant per way each promise
can regress:

  M1  (a) a refused quote parks the reagent in `look` again
  M2      the 2x vendor rule is re-applied to trade goods (D2 undone in Prices)
  M3      MIN_NET is ignored, so every priced item is "worth the AH"
  M4      thin_margin and under_floor are collapsed into ONE sentence
  M5  (b) an unquoted reagent parks in `look` again
  M6  (c) the AH route bypasses a keep minimum -- RETIRED BY QM-205, see below
  M7  (d) a refused reagent is vendored because the vendor pays more
  M8  (e) the "reagent, posting anyway" clause is dropped from the reason
  M9  (f) EVERYTHING is treated as a reagent (the potion is swept in)

RETIRED BY QM-205 (2026-12-10). M6 ("the AH route bypasses a keep minimum, the
floor loses") patched `Judge:Verdict`'s `local floor = id and floors and ...`
and expected "[8] a reagent with a keep minimum -> keep, not auction". Both are
gone: QM-199 (fa39480) retired the account-wide floor, so there is no `floors`
local left in Logic/Judge.lua, and pricesgate block [8] now asserts the INVERSE
rule -- "an old floor leaves the reagent on the AH route", "no reason says
Everyone needs", "no FLOOR is read for it". The mutant cannot express the retired
rule any more; the surviving rule is pinned by that [8] block itself. NOTE the
cost: [8] is now a suite check with no mutant behind it, and it is the exact
guard that would catch the floor creeping back into the reagent route -- a
follow-up card should re-pin it against the current auction path.

Each mutant copies src/Facteur into scratch/qm-mut/pricesgate-<n>, changes ONE
thing, and runs pricesgate.lua (the suite that owns the promise). A mutant
counts as CAUGHT only when a real ``FAIL`` line naming the expected check
appears; ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer
exists is INVALID, and a suite that ends in ``RUN error`` is RUN-ERROR --
never "caught".

    python3 tools/harness/mutate-pricesgate.py [--keep]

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
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))
SUITE = "pricesgate.lua"

PRICES = os.path.join("Data", "Prices.lua")
JUDGE = os.path.join("Logic", "Judge.lua")

# (name, file, original, replacement, expected FAIL text, what it breaks)
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("M1 (a) a refused reagent is parked in look again", JUDGE,
     '        if refused then\n'
     '            return AuctionVerdict(refused .. "; reagent, posting anyway", hint)\n'
     '        end\n',
     '        if refused then\n'
     '            return "look", refused, nil, hint   -- MUTANT M1: the pile is back\n'
     '        end\n',
     "[1] Wool Cloth 4x @1s 70c: net 6s 46c under the floor -> STILL auction",
     "QM-079 undone: a refused reagent sits in Look forever"),
    ("M2 the 2x vendor rule is re-applied to trade goods", PRICES,
     '    if not tradeGood and liquid > 0 then\n',
     '    if liquid > 0 then   -- MUTANT M2: mats again\n',
     "[1] ...the value sentence, then where it goes",
     "a material is gated by a vendor comparison Judge never uses for it"),
    ("M3 MIN_NET ignored", PRICES,
     '    if net < MIN_NET then return false, net, vendor, unit, source, ageDays, "under_floor", quote end\n',
     '    if false then return false, net, vendor, unit, source, ageDays, "under_floor", quote end   -- MUTANT M3\n',
     "[1] ...the reason names the floor, the number AND the override",
     "the 10s floor stops holding: 6s 46c of mats ride the AH as a priced row"),
    ("M4 thin_margin and under_floor share one sentence", JUDGE,
     '        return ("AH nets %s - under %dx %s (%s)"):format(Money(net), ratio, word,\n'
     '            ShortMoney(base * ratio))\n',
     '        return ("AH %s for this stack - under the %s floor"):format(Money(net),   -- MUTANT M4\n'
     '            ShortMoney(floor))\n',
     "[4] RefusalText(thin_margin) = \"AH nets 18s 52c - under 2x vendor (30s)\"",
     "the row cannot say which gate refused it"),
    ("M5 (b) an unquoted reagent is parked in look again", JUDGE,
     '        if ns.Prices and ns.Prices.AuctionatorReady and not ns.Prices.AuctionatorReady() then\n'
     '            return AuctionVerdict("reagent -> AH (Auctionator not loaded)", hint)\n'
     '        end\n'
     '        return AuctionVerdict("reagent -> AH (no Auctionator price yet)", hint)\n',
     '        return "look", "No AH price yet", nil, hint   -- MUTANT M5\n',
     "[1] Mageweave Cloth 1x, no quote -> auction",
     "QM-079 undone for the no-quote half: an unpriced reagent sits in Look"),
    ("M7 (d) a refused reagent is vendored for the vendor's copper", JUDGE,
     '        if vendor > 0 and not tradeGood then\n',
     '        if vendor > 0 then   -- MUTANT M7: the vendor takes the reagent\n',
     "[1] Wool Cloth 4x @1s 70c: net 6s 46c under the floor -> STILL auction",
     "a reagent worth less on the AH is sold to the vendor instead"),
    ("M8 (e) the override clause is dropped from the reason", JUDGE,
     'return AuctionVerdict(refused .. "; reagent, posting anyway", hint)',
     'return AuctionVerdict(refused, hint)   -- MUTANT M8: the row hides the override',
     "[1] ...the reason names the floor, the number AND the override",
     "the row reads as the floor being silently dropped"),
    ("M9 (f) every item is treated as a reagent", JUDGE,
     '    local tradeGood = entry.classID == Professions.TRADE_GOODS\n',
     '    local tradeGood = true   -- MUTANT M9: the rule eats the whole bag\n',
     "[7] Healing Potion, quote refused by the floor -> vendor, not auction",
     "the new rule is not 'reagents only': a consumable rides the AH too"),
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
    for n, (name, rel, old, new, want, breaks) in enumerate(MUTANTS, 1):
        dest = os.path.join(MUTROOT, f"pricesgate-{n}")
        if os.path.isdir(dest):
            shutil.rmtree(dest)
        shutil.copytree(SRC, dest)
        path = os.path.join(dest, rel)
        with open(path, encoding="utf-8") as fh:
            code = fh.read()
        if code.count(old) != 1:
            print(f"M{n} {name}: INVALID -- pattern not found exactly once in {rel}")
            continue
        with open(path, "w", encoding="utf-8") as fh:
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
        print(f"M{n} {name}: {verdict} ({passes} PASS / {fails} FAIL) -- {breaks}")
        if verdict != "CAUGHT":
            for line in text.splitlines():
                if line.startswith("FAIL") or "RUN error" in line:
                    print("    " + line)
        if not keep:
            shutil.rmtree(dest, ignore_errors=True)

    print(f"\ncaught {caught} of {len(MUTANTS)}")
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
