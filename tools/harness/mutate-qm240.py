#!/usr/bin/env python3
"""mutate-qm240.py -- prove the QM-240 checks are not vacuous.

-- anchors: Logic/Why.lua: Why.Explain, CapClause

`/fac why <item>` must name the gate that decided and print that gate's own
sentence. Two ways it can regress, one mutant each:

  M1  the vendor clause is REPHRASED in the reader ("AH 26s < 2x") instead of
      the gate's own sentence -- caught by [1] (it must equal RefusalText's
      string exactly, and the row's parenthetical is the same sentence)
  M2  an unknown number is printed as `0c` instead of `no price` -- caught by
      [3]/[5] (an unpriced order and an item with no row may never invent a
      copper amount)

Each mutant copies src/Facteur into <QM_MUT>/qm240-<n>, changes ONE thing and
runs qm240.lua. CAUGHT means a real ``FAIL`` line naming the expected check;
``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer exists is
INVALID, and a suite that ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm240.py [--keep]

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

IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
SRC = os.environ.get("QM_SRC", os.path.join(REPO, "src", "Facteur"))
HARNESS = os.environ.get("QM_HARNESS", os.path.join(REPO, "tools", "harness"))
SCRATCH = (r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
           if IS_WIN else os.path.join(REPO, "scratch"))
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))
SUITE = "qm240.lua"

if os.name != "nt":
    # The gateway: node is on PATH and the modules live in the durable tooling
    # root countall.sh uses, not the Windows paths above.
    NODE = os.environ.get("QM_NODE", "node")
    MODULES = os.environ.get("QM_NODE_MODULES",
                             os.path.join(os.environ.get("FACTEUR_TOOLING",
                                                         "/home/pyrho/.local/facteur-tooling"),
                                          "node_modules"))
else:
    NODE = os.environ.get("QM_NODE",
                          r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64\node.exe")
    MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

WHY = os.path.join("Logic", "Why.lua")

MUTANTS = [
    ("M1 (a) the vendor clause is rephrased instead of quoted", WHY,
     '            if okGate and type(gate) == "string" and gate ~= "" then clause = gate end\n',
     '            if okGate and type(gate) == "string" and gate ~= "" then\n'
     '                clause = "AH " .. tostring(info.net) .. " < 2x"   -- MUTANT M1\n'
     '            end\n',
     "[1] the vendor clause, exactly RefusalText's own sentence",
     "the reader invents its own words for the gate (two answers to one question)"),
    ("M2 (b) an unknown number prints as 0c", WHY,
     '        return ("your own call, cap %s: %s"):format(coin(cap), Why.NO_PRICE)\n',
     '        return ("your own call, cap %s: %s"):format(coin(cap), "0c")   -- MUTANT M2\n',
     "[5] an unpriced order prints `no price` and never `0c`",
     "a price nobody has reads as a real 0 copper quote"),
]


def env():
    e = dict(os.environ)
    e["NODE_PATH"] = MODULES
    return e


def run_suite(addon_src):
    return subprocess.run(
        [NODE, "run.js", addon_src.replace("\\", "/"), "harness.lua", SUITE],
        cwd=HARNESS, env=env(), capture_output=True, text=True, timeout=600,
    )


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base = run_suite(SRC)
    base_out = mutguard.guard_out(base)
    base_p = sum(1 for l in base_out.splitlines() if l.startswith("PASS"))
    base_f = sum(1 for l in base_out.splitlines() if l.startswith("FAIL"))
    print("baseline: %d PASS / %d FAIL" % (base_p, base_f))
    if base_f or base_p == 0:
        print(base_out)
        print("BASELINE FAILED -- every mutant verdict below would be meaningless")
        return 1

    caught = 0
    invalid = 0
    for n, (name, rel, old, new, want, breaks) in enumerate(MUTANTS, 1):
        dest = os.path.join(MUTROOT, "qm240-%d" % n)
        if os.path.isdir(dest):
            shutil.rmtree(dest)
        shutil.copytree(SRC, dest)
        path = os.path.join(dest, rel)
        with open(path, encoding="utf-8") as fh:
            code = fh.read()
        if code.count(old) != 1:
            print("M%d %s: INVALID -- pattern not found exactly once in %s" % (n, name, rel))
            invalid += 1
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
        print("M%d %s: %s (%d PASS / %d FAIL) -- %s" % (n, name, verdict, passes, fails, breaks))
        if verdict != "CAUGHT":
            for line in text.splitlines():
                if line.startswith("FAIL") or "RUN error" in line:
                    print("    " + line)
        if not keep:
            shutil.rmtree(dest, ignore_errors=True)

    print("\ncaught %d of %d, invalid %d" % (caught, len(MUTANTS), invalid))
    return 0 if (caught == len(MUTANTS) and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
