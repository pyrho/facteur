#!/usr/bin/env python3
"""mutate-goldledger.py -- prove tools/harness/goldledger.lua is not vacuous.

-- anchors: Logic/Gold.lua: BucketRow
-- anchors: UI/GoldGraph.lua: GoldGraph.Scale

QM-067 (Facteur owns the purse ledger; no Syndicator in the gold path). Five
mutants, one broken tree each, one `goldledger.lua` run:

  A  the gold path asks Syndicator for a character again (one call site) ->
     must FAIL: the card's grep ("no shipped file calls GetByCharacterFullName")
     and [9]'s "the gold module never names Syndicator's gold readers".
  B  an unreadable purse writes a ZERO entry -> must FAIL: a character the
     client cannot answer for appears at 0c, which is a made-up amount.
  C  Gold.Bucket drops the row's `per` when it builds a bar -> must FAIL: a
     history row written before this card loses its per-character split and the
     old hours draw one neutral band.
  D  the empty state says "error" instead of "no readings yet" -> must FAIL: an
     account with nothing read yet is a state, not a failure.
  E  a stale reading shows no age (the provenance column says a bare word) ->
     must FAIL: the details row implies a 3-day-old purse is current.

Run:  python tools/harness/mutate-goldledger.py
CAUGHT   = the run printed a real `FAIL  ` line.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error -- not a catch.
"""
import os
import shutil
import subprocess
import sys

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = REPO + "/tools/harness"
SRC = REPO + "/src/Facteur"
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

G = "Logic/Gold.lua"
U = "UI/GoldGraph.lua"

# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A-gold-path-asks-syndicator", [
        (G, """    local now = Epoch()
    local me = (ns.PlayerName and ns.PlayerName()) or ""
    local info = Gold.purseInfo""",
            """    local now = Epoch()
    local _synd = rawget(_G, "Syndicator")
    if type(_synd) == "table" and _synd.API and _synd.API.GetByCharacterFullName then
        ns.Silent(_synd.API.GetByCharacterFullName, "x")
    end
    local me = (ns.PlayerName and ns.PlayerName()) or ""
    local info = Gold.purseInfo"""),
    ]),
    ("B-unreadable-purse-writes-zero", [
        (G, """    local copper = tonumber(ns.Call("GetMoney"))
    if not copper then
        -- nothing was read, so nothing may claim to be live any more
        Gold.purseInfo = nil
        return nil
    end""",
            """    local copper = tonumber(ns.Call("GetMoney"))
    if not copper then copper = 0 end
    if not copper then
        Gold.purseInfo = nil
        return nil
    end"""),
    ]),
    ("C-bucket-drops-per", [
        (G, "    return { t = row.t, total = row.total, chars = row.chars, per = row.per,",
            "    return { t = row.t, total = row.total, chars = row.chars, per = nil,"),
    ]),
    ("D-empty-state-is-an-error", [
        (U, 'GoldGraph.NO_READINGS_TEXT = "no readings yet"',
            'GoldGraph.NO_READINGS_TEXT = "error: no gold source"'),
    ]),
    ("E-stale-reading-shows-no-age", [
        (U, "                from = GoldGraph.AgeText(row.at, model.now)",
            '                from = "reading"'),
    ]),
]


def run_node(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/goldledger.lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return proc.stdout + proc.stderr


def fresh_copy(tag):
    dst = MUT + "/qm067ledger-" + tag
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


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-40s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-40s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        if fails:
            caught += 1
            print("CAUGHT   %-40s %d PASS / %d FAIL" % (tag, len(passes), len(fails)))
            for l in fails[:4]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-40s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
