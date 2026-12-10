#!/usr/bin/env python3
"""mutate-qm187.py -- prove the LOW STOCK hover cannot drift from its sentence.

QM-187: the ITEMS tab's "LOW STOCK" notice answers a hover with the per-item
detail behind its sentence, built from the SAME stock pass the sentence was.
Three defects would each break one promise, and each has a NAMED check in
ux4.lua [13] 6:

  second    the hover asks Judge.StockPass() again instead of reading the pass
            the SENTENCE was built from -- so a floor edited without a redraw
            makes the tooltip quote numbers the strip does not show
            -> "[13] 6: the hover reads the pass the sentence used, never a
               second Judge pass"                                       (ux4.lua)
  barename  the name read falls back to the bare legacy GetItemInfo, which does
            NOT exist on 16001 (it is C_Item.GetItemInfo), so every detail line
            reads "item <id>" instead of the item
            -> "[13] 6: ...then the item's floor, on hand, routable and missing"
  click     the strip gains an OnClick, turning a notice into a control
            -> "[13] 6: ...exactly OnEnter/OnLeave on the strip, no OnClick,
               nothing on the text"

Run:  python3 tools/harness/mutate-qm187.py
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = a pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: UI/Main.lua: BuildLowStrip, LowStockLines, LowTipName, Main.lowPass
-- suite:   ux4.lua
"""
import os, shutil, subprocess, tempfile

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

MAIN = "/UI/Main.lua"

SECOND_OLD = "local lines = Main.LowStockLines(Main.lowPass)"
SECOND_NEW = ("local okNow, again = pcall(ns.Judge.StockPass)\n"
              "        local lines = okNow and Main.LowStockLines(again) or nil")

BARE_OLD = ('local function LowTipName(id)\n'
            '    local name = ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, id)')
BARE_NEW = ('local function LowTipName(id)\n'
            '    local name = ns.Call({ "GetItemInfo" }, id)')

CLICK_OLD = ('    strip:SetScript("OnLeave", function()\n'
             '        if GameTooltip then GameTooltip:Hide() end\n'
             '    end)')
CLICK_NEW = CLICK_OLD + '\n    strip:SetScript("OnClick", function() end)'

MUTANTS = [
    ("second", SECOND_OLD, SECOND_NEW,
     "[13] 6: the hover reads the pass the sentence used"),
    ("barename", BARE_OLD, BARE_NEW,
     "[13] 6: ...then the item's floor, on hand, routable and missing"),
    ("click", CLICK_OLD, CLICK_NEW,
     "[13] 6: ...exactly OnEnter/OnLeave on the strip, no OnClick"),
]


def run(src):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua",
                        HARNESS + "/ux4.lua"],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=300)
    out = p.stdout + p.stderr
    return ([x for x in out.splitlines() if x.startswith("PASS")],
            [x for x in out.splitlines() if x.startswith("FAIL")], out)


def main():
    tmp = tempfile.mkdtemp(prefix="qm187-mut-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        passes, fails, out = run(base)
        print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
        if not passes or fails or "RUN error" in out:
            print("BASELINE RED; refusing to score mutants")
            return 2
        caught = survived = invalid = 0
        for name, old, new, needle in MUTANTS:
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + MAIN
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result = run(dst)
            if any(needle in line for line in fs):
                print("CAUGHT %s: %s" % (name, next(line for line in fs if needle in line)))
                caught += 1
            elif "RUN error" in result or not ps:
                print("INVALID %s: the suite did not run (%d PASS / %d FAIL)" % (name, len(ps), len(fs)))
                invalid += 1
            else:
                print("SURVIVED %s: named failure missing (%d PASS / %d FAIL)"
                      % (name, len(ps), len(fs)))
                survived += 1
        print("caught=%d survived=%d invalid=%d of %d"
              % (caught, survived, invalid, len(MUTANTS)))
        return 0 if caught == len(MUTANTS) and survived == 0 and invalid == 0 else 1
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    raise SystemExit(main())
