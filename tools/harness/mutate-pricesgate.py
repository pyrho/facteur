#!/usr/bin/env python3
"""mutate-pricesgate.py -- prove the QM-053 checks are not vacuous.

QM-053 has two promises, and four ways they can regress, one mutant each:

  M1  the refusal falls back to the old hard-coded "No AH price yet" line even
      though Compare named the gate (D1 undone at the row)
  M2  the vendor ratio is re-applied to trade goods (D2 undone in Prices)
  M3  MIN_NET is ignored, so every priced item is "worth the AH" (the floor
      stops holding, for mats and for the non-trade-good control alike)
  M4  thin_margin and under_floor are collapsed into ONE sentence (the gate
      that refused stops being distinguishable)

Each mutant copies src/Facteur into scratch/qm-mut/pricesgate-<n>, changes ONE
thing, and runs pricesgate.lua (the suite that owns the promise). A mutant
counts as CAUGHT only when a real ``FAIL`` line naming the expected check
appears; ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer
exists is INVALID, and a suite that ends in ``RUN error`` is RUN-ERROR --
never "caught".

    python3 tools/harness/mutate-pricesgate.py [--keep]
"""
import os
import shutil
import subprocess
import sys

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.path.join(SCRATCH, "luacheck", "node_modules")
MUTROOT = os.path.join(SCRATCH, "qm-mut")
SUITE = "pricesgate.lua"

PRICES = os.path.join("Data", "Prices.lua")
JUDGE = os.path.join("Logic", "Judge.lua")

# (name, file, original, replacement, expected FAIL text, what it breaks)
MUTANTS = [
    ("M1 the refusal says 'No AH price yet' again", JUDGE,
     '        local refused = ahWhy and Judge.RefusalText(ahWhy, ahNet, ahVendor)\n'
     '        if refused then return "look", refused, nil, hint end\n',
     '        local refused = nil   -- MUTANT M1: blame the price anyway\n',
     "[1] ...the reason names the floor and the number it saw (D1)",
     "a refused price is reported as a missing price (the reported bug)"),
    ("M2 the 2x vendor rule is re-applied to trade goods", PRICES,
     '    if not tradeGood and vendor > 0 and net < vendor * VENDOR_RATIO then\n',
     '    if vendor > 0 and net < vendor * VENDOR_RATIO then   -- MUTANT M2: mats again\n',
     "[1] Silk Cloth 10x @1s 95c, vendor 1s 50c: net 18s 52c -> auction (D2)",
     "a material is gated by a vendor comparison Judge never uses for it"),
    ("M3 MIN_NET ignored", PRICES,
     '    if net < MIN_NET then return false, net, vendor, unit, source, ageDays, "under_floor" end\n',
     '    if false then return false, net, vendor, unit, source, ageDays, "under_floor" end   -- MUTANT M3\n',
     "[1] Wool Cloth 4x @1s 70c: net 6s 46c -> look, under the floor (MIN_NET holds)",
     "the 10s floor stops holding: 6s 46c of mats ride the AH"),
    ("M4 thin_margin and under_floor share one sentence", JUDGE,
     '        return ("AH nets %s - under %dx vendor (%s)"):format(Money(net), ratio,\n'
     '            ShortMoney(vendor * ratio))\n',
     '        return ("AH %s for this stack - under the %s floor"):format(Money(net),   -- MUTANT M4\n'
     '            ShortMoney(floor))\n',
     "[4] RefusalText(thin_margin) = \"AH nets 18s 52c - under 2x vendor (30s)\"",
     "the row cannot say which gate refused it"),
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
    base_out = base.stdout + base.stderr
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
        text = res.stdout + res.stderr
        passes = sum(1 for l in text.splitlines() if l.startswith("PASS"))
        fails = sum(1 for l in text.splitlines() if l.startswith("FAIL"))
        if "RUN error" in text or (passes == 0 and fails == 0):
            verdict = "SUITE-DID-NOT-RUN"
        elif any(l.startswith("FAIL") and want in l for l in text.splitlines()):
            verdict = "CAUGHT"
            caught += 1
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
