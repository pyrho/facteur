#!/usr/bin/env python3
"""mutate-qm060.py -- prove the QM-060 gold-in-transit checks are not vacuous.

QM-060 models money the account mailed to itself: Logic/Transfers.lua (the
ledger), Logic/Gold.lua (the adjusted sample + the repair of a raced row) and
UI/GoldGraph.lua (the cap, the account line). One mutant per promise, all of
them from the card's list:

  M1  the ledger is ignored: the sample total stays the purses alone -- the
      player's reported regression (6g 83s instead of the account's 21g 77s).
  M2  the transfer is double-counted (purses + 2 x transit).
  M3  reconciliation never clears.
  M4  reconciliation is keyed on the SENDER instead of the destination.
  M5  only Facteur's own fills are captured (a hand-typed Send Money is missed).
  M6  expiry drops the entry silently (no chat line).
  M7  the cap is never drawn (the total is right, the chart lies).
  M8  the outline branch is never taken (a sub-4px cap everywhere).
  M9  the account line hides the addition.
  M10 the raced row is never repaired (PLAYER_MONEY first -> the fake cliff).

A mutant counts as CAUGHT only when a real FAIL line naming the expected check
appears. `0 PASS / 0 FAIL` is SUITE-DID-NOT-RUN, a pattern that no longer
exists exactly once is INVALID, and a FAIL-free run is SURVIVED -- never
"caught".

    python3 tools/harness/mutate-qm060.py [--keep]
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

GOLD = os.path.join("Logic", "Gold.lua")
TRANSFERS = os.path.join("Logic", "Transfers.lua")
GRAPH = os.path.join("UI", "GoldGraph.lua")

# (name, [(file, original, replacement)], expected FAIL text, what it breaks)
MUTANTS = [
    ("M1 the ledger ignored (total falls to the purses alone)", [
        (GOLD, "total = total + transit", "total = total"),
    ], "[3] the sample's total is the adjusted one", "the reported bug: a transfer reads as a loss"),

    ("M2 the transfer double-counted", [
        (GOLD, "total = total + transit", "total = total + 2 * transit"),
    ], "[3] the sample's total is the adjusted one", "money counted twice"),

    ("M3 reconciliation never clears", [
        (TRANSFERS, "    if cleared == 0 then return 0 end",
         "    if true then return 0 end"),
    ], "[4] the destination holding the money clears the transfer", "the ledger grows forever"),

    ("M4 reconciliation keyed on the sender", [
        (TRANSFERS, "            if Same(entry.to, name) then match = name; break end",
         "            if Same(entry.from, name) then match = name; break end"),
    ], "[4] the SENDER's purse is never evidence", "the sender's own drop clears the transfer"),

    ("M5 only Facteur's own fills captured", [
        (TRANSFERS, "    local to = T.Recipient()",
         "    if not (ns.Mail and ns.Mail.lastMoney and ns.Mail.lastMoney.prepared) then return nil, \"not ours\" end\n"
         "    local to = T.Recipient()"),
    ], "[2] MAIL_SEND_SUCCESS records the send from the STASH", "a hand-typed Send Money is invisible"),

    ("M6 expiry drops the entry silently", [
        (TRANSFERS,
         '    for _, entry in ipairs(dropped) do\n'
         '        ns.Print(("transfer to %s expired - was it returned?"):format(tostring(entry.to)))\n'
         '    end\n',
         ""),
    ], "[5] ...with one chat line naming the recipient", "money disappears with no explanation"),

    ("M7 the cap is never drawn", [
        (GRAPH, "        if not gap and transit > 0 and (h - solidH) > 0 then",
         "        if false and transit > 0 and (h - solidH) > 0 then"),
    ], "[6] exactly one bucket wears a cap", "the total is right, the chart draws a cliff"),

    ("M8 the outline branch is never taken", [
        (GRAPH, "    local solid = height < CAP_MIN_H", "    local solid = true"),
    ], "[6] ...with a 1px accent outline on all four edges", "a 148px cap drawn as a plain wash"),

    ("M9 the account line hides the addition", [
        (GRAPH,
         '    if transit > 0 then\n'
         '        money = ("%s (incl. %s in transit)"):format(money, ns.Gold.Coin(transit))\n'
         '    end\n',
         ""),
    ], "[3] the account line carries the in-transit addition", "the number is right and unexplained"),

    ("M10 the raced row is never repaired", [
        (GRAPH, "            if type(ns.Gold.Refresh) == \"function\" then pcall(ns.Gold.Refresh) end",
         ""),
    ], "[3] ...and the send event repairs that row in place", "PLAYER_MONEY first leaves the fake cliff"),
]


def env():
    e = dict(os.environ)
    e["PATH"] = NODE + os.pathsep + e.get("PATH", "")
    e["NODE_PATH"] = MODULES
    return e


def run_suite(addon_src):
    return subprocess.run(
        ["node", "run.js", addon_src.replace("\\", "/"), "harness.lua", "goldtransfers.lua"],
        cwd=HARNESS, env=env(), capture_output=True, text=True, timeout=600,
    )


def judge(addon_src, want, breaks, verbose=True):
    res = run_suite(addon_src)
    text = res.stdout + res.stderr
    lines = text.splitlines()
    passes = sum(1 for l in lines if l.startswith("PASS"))
    fails = sum(1 for l in lines if l.startswith("FAIL"))
    if any(l.startswith("FAIL") and want in l for l in lines):
        verdict = "CAUGHT"
    elif passes == 0 and fails == 0:
        verdict = "SUITE-DID-NOT-RUN"
    elif fails == 0:
        verdict = "SURVIVED"
    else:
        verdict = "SURVIVED (failed elsewhere)"
    if verbose:
        print(f"{verdict} ({passes} PASS / {fails} FAIL) -- {breaks}")
    if verdict != "CAUGHT" and verbose:
        for line in lines:
            if line.startswith("FAIL") or "RUN error" in line:
                print("    " + line)
    return verdict == "CAUGHT"


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_text = run_suite(SRC)
    base = base_text.stdout + base_text.stderr
    base_p = sum(1 for l in base.splitlines() if l.startswith("PASS"))
    base_f = sum(1 for l in base.splitlines() if l.startswith("FAIL"))
    print(f"baseline: {base_p} PASS / {base_f} FAIL")
    if base_f or base_p == 0:
        print(base)
        print("BASELINE FAILED -- every mutant verdict below would be meaningless")
        return 1

    caught, total = 0, 0
    for n, (name, edits, want, breaks) in enumerate(MUTANTS, 1):
        total += 1
        dest = os.path.join(MUTROOT, f"qm060-{n}")
        if os.path.isdir(dest):
            shutil.rmtree(dest)
        shutil.copytree(SRC, dest)
        bad = None
        for rel, old, new in edits:
            path = os.path.join(dest, rel)
            with open(path, encoding="utf-8", newline="") as fh:
                code = fh.read()
            if code.count(old) != 1:
                bad = f"pattern not found exactly once in {rel} ({code.count(old)} hits)"
                break
            with open(path, "w", encoding="utf-8", newline="") as fh:
                fh.write(code.replace(old, new))
        if bad:
            print(f"{name}: INVALID -- {bad}")
            if not keep:
                shutil.rmtree(dest, ignore_errors=True)
            continue
        print(f"{name}: ", end="")
        if judge(dest, want, breaks):
            caught += 1
        if not keep:
            shutil.rmtree(dest, ignore_errors=True)

    print(f"\ncaught {caught} of {total}")
    return 0 if caught == total else 1


if __name__ == "__main__":
    sys.exit(main())
