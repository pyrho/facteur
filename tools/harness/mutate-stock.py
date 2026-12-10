#!/usr/bin/env python3
"""mutate-stock.py -- STOCKS is per-character only, and removal is HIS scope.

The page (UI/Stock.lua) draws one row per item the selected toon keeps a floor
of his own. Three defects would put the account-wide "Everyone needs" floor back
into STOCKS, and each has a named check below:

  fallback  `UI.FlooredIDs` unions `ns.db.minPerToon` again, so an
            everyone-floor creates a row and a removed row comes back
            -> "[3] an everyone-floor alone is NOT a row"            (stockux.lua)
  scope     REMOVE clears the everyone-floor instead of HIS hold, so his row
            stays and everybody's rule is edited by a per-toon action
            -> "[4b] ...the row is gone even though everyone needs 20"
                                                                     (stockux.lua)
  preserve  REMOVE deletes the whole saved row instead of clearing `hold`, and
            the order/recipe fields go with it
            -> "[4b] ...his personal hold is gone, the order and recipe fields
            survive"                                                 (stockux.lua)

Run:  python3 tools/harness/mutate-stock.py
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = a pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: UI/Stock.lua: FlooredIDs, RemoveFloor, ClearFloor
-- suite:   stockux.lua
"""
import os, shutil, subprocess, tempfile

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

STOCK = "/UI/Stock.lua"

FALLBACK_OLD = """    table.sort(ids)
    return ids
end"""
FALLBACK_NEW = """    local floors = type(db.minPerToon) == "table" and db.minPerToon or {}
    local j = ns.Judge
    for key in pairs(floors) do
        local id = tonumber(key)
        if id and type(j) == "table" and type(j.Minimum) == "function" then
            local okJ, n = pcall(j.Minimum, j, id)
            if okJ and Num(n) and n > 0 then ids[#ids + 1] = id end
        end
    end
    table.sort(ids)
    return ids
end"""

SCOPE_OLD = """function UI.RemoveFloor(toon, itemID)
    local ok, err = UI.ClearFloor(toon, itemID)"""
SCOPE_NEW = """function UI.RemoveFloor(toon, itemID)
    if type(ns.db.minPerToon) == "table" then ns.db.minPerToon[tonumber(itemID)] = nil end
    local ok, err = true, nil"""

PRESERVE_OLD = """function UI.RemoveFloor(toon, itemID)
    local ok, err = UI.ClearFloor(toon, itemID)"""
PRESERVE_NEW = """function UI.RemoveFloor(toon, itemID)
    local o = Orders()
    local key = o and o.Key(toon) or nil
    if key and type(ns.db.stock) == "table" and type(ns.db.stock[key]) == "table" then
        ns.db.stock[key][tostring(math.floor(tonumber(itemID) or 0))] = nil
    end
    UI.Draw()
    local ok, err = true, nil"""

MUTANTS = [
    ("fallback", FALLBACK_OLD, FALLBACK_NEW,
     "[3] an everyone-floor alone is NOT a row"),
    ("scope", SCOPE_OLD, SCOPE_NEW,
     "[4b] ...the row is gone even though everyone needs 20"),
    ("preserve", PRESERVE_OLD, PRESERVE_NEW,
     "[4b] ...his personal hold is gone, the order and recipe fields survive"),
]


def run(src):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua", HARNESS + "/stockux.lua"],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=300)
    out = p.stdout + p.stderr
    return ([x for x in out.splitlines() if x.startswith("PASS")],
            [x for x in out.splitlines() if x.startswith("FAIL")], out)


def main():
    tmp = tempfile.mkdtemp(prefix="mut-stock-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        passes, fails, out = run(base)
        print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
        if not passes or fails or "RUN error" in out:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            return 2
        caught = invalid = 0
        for name, old, new, needle in MUTANTS:
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + STOCK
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
            else:
                print("SURVIVED %s: named failure missing (%d PASS / %d FAIL)"
                      % (name, len(ps), len(fs)))
                invalid += 1
        print("caught=%d survived=%d invalid=%d of %d"
              % (caught, 3 - caught - invalid, invalid, 3))
        return 0 if caught == 3 and invalid == 0 else 1
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    raise SystemExit(main())
