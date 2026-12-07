#!/usr/bin/env python3
"""mutate-qm038.py -- prove the QM-038 checks are not vacuous.

-- anchors: UI/GoldGraph.lua: GOLD
-- anchors: UI/Settings.lua: GOLD

QM-038 (the settings page's GOLD column): the column keeps ONLY the two keep
inputs (`keep on each toon`, `keep on this toon`). The per-character ledger, the
account total and the surplus sentence left for the GOLD tab, so:
  * no FontString on the page renders a gold value (`\\d+g` / `\\d+s` / `\\d+c`);
  * no purse name, no "toon(s)" total and no "over the keep" sentence is drawn;
  * both labels and both EditBoxes stay, and the column shrinks to fit them
    (the rows sit under the header, 52px apart for a 22px box);
  * switching to SETTINGS still refills the boxes from saved state, and the
    readout is where it moved to (the GOLD tab's details section).

Each mutant copies src/Facteur into scratch/qm-mut/qm038-<n>, changes ONE
thing, and runs the suite that owns the promise (tabs.lua for the page, qm014.lua
for the gold path, autocomplete.lua for the box refill). A mutant counts as
CAUGHT only when a real ``FAIL`` line naming the expected check appears; 0
PASS / 0 FAIL is SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID,
and a suite that ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm038.py [--keep]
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
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))

SETTINGS = os.path.join("UI", "Settings.lua")
GRAPH = os.path.join("UI", "GoldGraph.lua")

HINT = '    accountHint:SetText("blank clears it")'
TOON_HINT = ('    toonHint:SetText("blank = the account amount")\n'
             '    ns.PaintText(toonHint, ns.Ink("textMuted"))\n')
TOON_BOX = '    toonBox = CreateFrame("EditBox", "FacteurKeepToon", frame, "InputBoxTemplate")'
REFRESH_HEAD = ("local function RefreshGold()\n"
                "    if not frame or not ns.Gold then return end\n")
ACCOUNT_FILL = '        accountBox:SetText(account > 0 and ns.Gold.BoxMoney(account) or "")'
TOON_Y = "    local toonY = accountY + GOLD_ROW_STEP"
DETAIL_NAME = "            r.name:SetText(row.name)"

DEFAULT_KEEP = "set a keep amount - a Fill mail to the bank alt then carries whatever is over the keep"

# (name, file, original, replacement, expected FAIL text, suite, what it breaks)
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i  total-line-back", SETTINGS,
     TOON_HINT,
     TOON_HINT
     + '    local mutTotal = ns.FontString(frame, nil, "OVERLAY", "GameFontNormalSmall")\n'
       '    mutTotal:SetPoint("TOPLEFT", COL_G, -170)\n'
       '    mutTotal:SetText(("total %s across %d toon(s)"):format(ns.Gold.BoxMoney(0), 0))\n',
     "[8] QM-038: no fontstring on the page renders a formatted gold value", "tabs.lua",
     "the account total is drawn again (a money fontstring is back in the column)"),

    ("ii surplus-sentence-back", SETTINGS,
     TOON_HINT,
     TOON_HINT
     + '    local mutRule = ns.FontString(frame, nil, "OVERLAY", "GameFontNormalSmall")\n'
       '    mutRule:SetPoint("TOPLEFT", COL_G, -170)\n'
       '    mutRule:SetText("' + DEFAULT_KEEP + '")\n',
     "[8] QM-038: no purse, total or surplus sentence is left on the page", "tabs.lua",
     "the surplus sentence (no money in it) is drawn again under the inputs"),

    ("iii toon-input-deleted", SETTINGS,
     TOON_BOX,
     '    toonBox = CreateFrame("EditBox", "FacteurKeepToonGone", frame, "InputBoxTemplate")'
     '   -- MUTANT: the second input is gone',
     "[8] the gold keep box and the per-toon keep box are on the page", "tabs.lua",
     "the card's own bad fix: an INPUT deleted instead of the display"),

    ("iv refresh-skips-the-boxes", SETTINGS,
     REFRESH_HEAD,
     REFRESH_HEAD + "    if true then return end   -- MUTANT: the boxes never refill\n",
     "[5] switching to SETTINGS repaints the page", "tabs.lua",
     "the page stops refilling the keep boxes from saved state"),

    ("v  hint-shows-money-again", SETTINGS,
     HINT,
     '    accountHint:SetText("e.g. 500 / 5g 41s / 1c")   -- MUTANT: a gold value in the column',
     "[8] QM-038: no fontstring on the page renders a formatted gold value", "tabs.lua",
     "the inline example puts '5g 41s' back on the page"),

    ("vi account-box-never-refilled", SETTINGS,
     ACCOUNT_FILL,
     '        accountBox:SetText("")   -- MUTANT: the saved amount is not shown',
     "ui: settings gold shows the account row as 300g", "autocomplete.lua",
     "a reopen/refresh shows an empty account box although an amount is saved"),

    ("vii keep-rows-overlap", SETTINGS,
     TOON_Y,
     "    local toonY = accountY   -- MUTANT: the two rows land on top of each other",
     "[8] QM-038: ...and the two rows do not overlap", "tabs.lua",
     "the column shrinks past its content: the toon row rides on the account row"),

    ("viii gold-tab-drops-the-names", GRAPH,
     DETAIL_NAME,
     '            r.name:SetText("")   -- MUTANT: the details section names nothing',
     "qm014 [5]: QM-038: the GOLD tab is where the purses are drawn", "qm014.lua",
     "the readout was deleted, not moved: the GOLD tab names no purse either"),
]


def run_suite(addon_dir, suite):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", (addon_dir if os.name == "posix" else addon_dir.replace("/", "\\")), "harness.lua", suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    suites = sorted({m[5] for m in MUTANTS})
    base_dir = os.path.join(MUTROOT, "qm038-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    for suite in suites:
        base_pass, base_fail = score(run_suite(base_dir, suite))
        print("baseline %-16s %d PASS / %d FAIL" % (suite, base_pass, len(base_fail)))
        if base_fail or base_pass == 0:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            for line in base_fail[:5]:
                print("   " + line[:160])
            return 2
    if not keep:
        shutil.rmtree(base_dir, ignore_errors=True)

    caught = 0
    missed = []
    invalid = []
    for i, (name, rel, old, new, expect, suite, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm038-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-32s INVALID  (pattern not found in %s)" % (name, rel))
            invalid.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work, suite)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-32s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-32s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:110]))
        elif fails:
            print("%-32s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            if "RUN error" in out_text:
                err = [l for l in out_text.splitlines() if "RUN error" in l][0]
                print("%-32s RUN-ERROR (%d PASS, no named FAIL) -- %s"
                      % (name, passes, err[:140]))
            else:
                print("%-32s SURVIVED (%d PASS) -- %s" % (name, passes, why))
            invalid.append(name)
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, len(missed), len(invalid), len(MUTANTS)))
    if missed:
        print("not caught: " + ", ".join(missed))
    if invalid:
        print("INVALID: " + ", ".join(invalid))
    return 0 if (not missed and not invalid) else 1


if __name__ == "__main__":
    sys.exit(main())
