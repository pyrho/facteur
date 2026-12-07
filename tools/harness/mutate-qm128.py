#!/usr/bin/env python3
"""mutate-qm128.py -- prove the market debug block on the item tooltip.

QM-128, UI/Tooltip.lua: up to four numbers under the Facteur block, drawn only
when BOTH ns.db.flags.recorder and ns.db.flags.markettip are on, read through
Logic/Market.lua's public readers only (M.Series, M.Ladder, M.Stats, M.Scans).

  MA  flag-ignored        MarketGate always true: the block is drawn (and the
                          readers called) with markettip OFF
  MB  trend-last-last     the trend's percent compares the last min with itself,
                          so it prints +0% whatever the history
  MC  own-as-competition  the ladder counts the player's own lots as sellers
  MD  no-stale-suffix     a scan older than 24 h loses its "(stale: N h)"
  ME  append-not-rewrite  the in-place rewrite is disabled, so a re-fire appends
                          a second copy of the block
  MF  no-pcall            the reader's throw is no longer caught where it is
                          turned into the one "unreadable" line
  MG  oldest-scan-age     the scan age is measured from the OLDEST scan of the
                          item, not the newest

Run:  python tools/harness/mutate-qm128.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
Exit 0 only when every mutant is CAUGHT (caught == 7, survived == 0, invalid == 0).

-- anchors: UI/Tooltip.lua: MarketGate, BuildMarket, Place, MarketLines
"""
import os
import shutil
import subprocess
import sys


def winpath(p):
    """A native exe cannot open an MSYS /c/... path (the sweep exports QM_MUT
    as one): convert a leading /x/ to X:/ before any node/bash hand-off."""
    p = str(p)
    if len(p) >= 3 and p[0] == "/" and p[2] == "/":
        return p[1].upper() + ":" + p[2:]
    return p


REPO = winpath(os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster"))
HARNESS = winpath(os.environ.get("QM_HARNESS", REPO + "/tools/harness"))
SRC = winpath(os.environ.get("QM_SRC", REPO + "/src/Facteur"))
MUT = winpath(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm128"))
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

TOOLTIP = "UI/Tooltip.lua"
SUITE = "tooltip.lua"

GATE_RETURN = "    return flags.markettip == true and flags.recorder == true\n"
TREND_PCT = "                OneDecimal(((tonumber(last.min) or 0) - fm) / fm * 100, true))\n"
LADDER_MINE = (
    "            if (tonumber(lot[5]) or 0) == 1 then\n"
    "                own = own + 1\n"
    "            else\n"
)
STALE = (
    "    if age > STALE_SECS then\n"
    '        line = line .. (" (stale: %d h)"):format(math.floor(age / 3600))\n'
    "    end\n"
)
PLACE_REWRITE = "    if start then\n        for i, line in ipairs(lines) do\n"
READER_PCALL = "    local ok, content = pcall(BuildMarket, itemID)\n"
SCAN_AGE = "    local age = Now() - (tonumber(last.t) or 0)\n"

MUTANTS = [
    ("MA-flag-ignored", [
        (TOOLTIP, GATE_RETURN, "    return true   -- MUTANT MA: both flags ignored\n"),
    ], [(SUITE, "[9] markettip OFF with three scans stored")]),
    ("MB-trend-last-last", [
        (TOOLTIP, TREND_PCT,
         "                OneDecimal(((tonumber(last.min) or 0) - (tonumber(last.min) or 0))"
         " / fm * 100, true))   -- MUTANT MB: last vs last\n"),
    ], [(SUITE, "[10] line 2: first -> last min")]),
    ("MC-own-as-competition", [
        (TOOLTIP, LADDER_MINE,
         "            if (tonumber(lot[5]) or 0) == 1 then\n"
         "                own = own + 1\n"
         "                local h = tonumber(lot[3]) or 0\n"
         "                if h > 0 and not seen[h] then seen[h] = true; sellers = sellers + 1 end"
         "   -- MUTANT MC\n"
         "            else\n"),
    ], [(SUITE, "[11] line 3: lot count, band price")]),
    ("MD-no-stale-suffix", [
        (TOOLTIP, STALE,
         "    if false then   -- MUTANT MD: the stale suffix is dropped\n"
         '        line = line .. (" (stale: %d h)"):format(math.floor(age / 3600))\n'
         "    end\n"),
    ], [(SUITE, "[13] a scan older than 24 h carries")]),
    ("ME-append-not-rewrite", [
        (TOOLTIP, PLACE_REWRITE,
         "    if start and false then   -- MUTANT ME: never rewrite, always append\n"
         "        for i, line in ipairs(lines) do\n"),
    ], [(SUITE, "[14] a second fire on the same tooltip")]),
    ("MF-no-pcall", [
        (TOOLTIP, READER_PCALL,
         "    local ok, content = true, BuildMarket(itemID)   -- MUTANT MF: no pcall\n"),
    ], [(SUITE, "[14] (h) a throwing reader")]),
    ("MG-oldest-scan-age", [
        (TOOLTIP, SCAN_AGE,
         "    local age = Now() - (tonumber(series[1].t) or 0)   -- MUTANT MG: oldest scan\n"),
    ], [(SUITE, "[10] line 1: min / units")]),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8") as fh:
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
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return proc.stdout + proc.stderr


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, guards in MUTANTS:
        root = fresh_copy(tag)
        applied = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("INVALID  %-34s pattern gone from %s" % (tag, rel))
                applied = False
                break
        if not applied:
            invalid += 1
            continue
        for suite, needle in guards:
            out = run_node(root, suite)
            lines = out.splitlines()
            passes = [l for l in lines if l.startswith("PASS")]
            fails = [l for l in lines if l.startswith("FAIL")]
            run_error = [l for l in lines
                         if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
            named = [l for l in fails if needle in l]
            if not passes and not fails:
                print("INVALID  %-34s %-14s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-34s %-14s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-34s %-14s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
