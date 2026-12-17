#!/usr/bin/env python3
"""mutate-qm199.py -- the account-wide "Everyone needs" floor stays RETIRED.

QM-199 (2026-12-10) removed the player's account-wide floor (`ns.db.minPerToon`)
and every surface it fed: Judge's Minimum/SetMinimum/ClearMinimum, StockPass and
its roster, FloorStatus/FloorRows/ApplyFloors, the SETTINGS section, the row
menu's entry, Main.FloorHint and the LOW STOCK strip. The per-toon STOCK book
(`ns.db.stock[toonKey][itemKey].hold`) and the `keepCounts` cap path stay.

The retirement is a NEGATIVE rule -- nothing throws when the floor comes back --
so each mutant puts one piece back and the suite must FAIL on the check that
says it is gone. A named FAIL, never a load error:

  floorfrommin  a verdict reads the retired table again (a floor forces `keep`
                with "Everyone needs N")
                -> qm020a "[2] an old minPerToon changes NOT ONE row ..."
  floorstatus   /fac debug prints the `minimums` line the pass used to own
                -> qm020a "[5] the dump has no minimums line"
  starseed      O.Migrate seeds the "*" account row from minPerToon again (a
                floor written beside ns.db.stock)
                -> orders "[3] ...and seeds NO account row from the retired floor"
  uioffers      the row menu offers "Everyone needs at least..." again
                -> ux4 "[1] ...and offers NO 'Everyone needs at least...'"
  capdies       the `keepCounts` cap path dies with the floor (cap never read)
                -> mailmoney "[18] before: a cap mails the surplus to the bank alt"
  oldsavethrows a reader indexes the OLD save's `minPerToon` as rows, so an old
                install's dump reads "unreadable" instead of degrading
                -> qm020a "[5] the stock line says none short"
  savenote      the dump stops saying an old save's key is ignored (the
                retirement goes silent)
                -> qm020a "[5] an old save's floor is reported once, as one `save:` note"

Run:  python3 tools/harness/mutate-qm199.py [tag ...]
CAUGHT   = the run printed a real `FAIL  <check name>` line naming the check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Judge.lua: Judge:Verdict, Judge.Demand, Judge:ApplyKeepCounts
-- anchors: Logic/Orders.lua: O.Migrate
-- anchors: Logic/Debug.lua: Stock, RetiredFloorLine
-- anchors: UI/Main.lua: OpenMenu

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
import tempfile
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

JUDGE = "/Logic/Judge.lua"
ORDERS = "/Logic/Orders.lua"
DEBUG = "/Logic/Debug.lua"
MAIN = "/UI/Main.lua"

# 1. a verdict reads the retired account-wide table again
VERDICT_OLD = """function Judge:Verdict(entry)
    local verdict, reason, to, hint = VerdictOf(self, entry)"""

VERDICT_NEW = """function Judge:Verdict(entry)
    local verdict, reason, to, hint = VerdictOf(self, entry)
    local legacy = type(ns.db.minPerToon) == "table"
        and tonumber(ns.db.minPerToon[entry and entry.itemID]) or nil
    if legacy and legacy > 0 then
        return "keep", ("Everyone needs %d"):format(legacy), nil, nil
    end"""

# 2. /fac debug prints the retired `minimums` line
STOCK_OLD = """local function Stock()
    local lines, chat = DemandLine()"""

STOCK_NEW = '''local function Stock()
    local lines, chat = DemandLine()
    local legacy = 0
    if type(ns.db.minPerToon) == "table" then
        for _ in pairs(ns.db.minPerToon) do legacy = legacy + 1 end
    end
    lines[#lines + 1] = "minimums   : " .. legacy .. " set"'''

# 3. the retired migration seed: the "*" row is written from minPerToon
MIGRATE_OLD = """function O.Migrate()
    local db = Db()
    if not db then return 0 end
    if type(Store(true)) ~= "table" then return 0 end
    db.stockVersion = 1
    S.migrates = 0
    return 0
end"""

MIGRATE_NEW = """function O.Migrate()
    local db = Db()
    if not db then return 0 end
    local store = Store(true)
    if type(store) ~= "table" then return 0 end
    db.stockVersion = 1
    S.migrates = 0
    local legacy = type(db.minPerToon) == "table" and db.minPerToon or nil
    if legacy then
        local star = store["*"]
        if type(star) ~= "table" then star = {}; store["*"] = star end
        for id, hold in pairs(legacy) do
            local ik = ItemKey(id)
            if ik and tonumber(hold) and not star[ik] then
                star[ik] = { hold = math.floor(tonumber(hold)) }
                S.migrates = S.migrates + 1
            end
        end
    end
    return S.migrates
end"""

# 4. the row menu offers the retired entry again
MENU_OLD = '    add("Keep N here...", function() OpenKeepPrompt(row) end)'

MENU_NEW = ('    add("Keep N here...", function() OpenKeepPrompt(row) end)\n'
            '    add("Everyone needs at least...", function() HideMenu() end)')

# 5. the keep CAP path dies with the floor
CAP_OLD = "        local cap = not blocked and id and caps and tonumber(caps[id]) or nil"

CAP_NEW = "        local cap = nil"

# 6. an old save's keys are indexed as rows, so the dump cannot degrade
DEMAND_OLD = """function Judge.Demand(heldCache, skipName)
    local out = { list = {}, byItem = {}, order = {}, unknown = {} }"""

DEMAND_NEW = """function Judge.Demand(heldCache, skipName)
    local out = { list = {}, byItem = {}, order = {}, unknown = {} }
    if ns.db.minPerToon then local _probe = ns.db.minPerToon[1].hold end"""

# 7. the /fac debug footnote about an old save's key is gone (the retirement
#    becomes silent, so a player who wonders where 4 floors went gets nothing)
SAVENOTE_OLD = """    local retired = RetiredFloorLine()
    if retired then lines[#lines + 1] = retired end"""

SAVENOTE_NEW = """    if false then lines[#lines + 1] = RetiredFloorLine() end"""

# (tag, file, old, new, suite, expected FAIL label)
MUTANTS = [
    ("floorfrommin", JUDGE, VERDICT_OLD, VERDICT_NEW, "qm020a.lua",
     "[2] an old minPerToon changes NOT ONE row"),
    ("floorstatus", DEBUG, STOCK_OLD, STOCK_NEW, "qm020a.lua",
     "[5] the dump has no minimums line"),
    ("starseed", ORDERS, MIGRATE_OLD, MIGRATE_NEW, "orders.lua",
     "[3] ...and seeds NO account row from the retired floor"),
    ("uioffers", MAIN, MENU_OLD, MENU_NEW, "ux4.lua",
     "[1] ...and offers NO 'Everyone needs at least...'"),
    ("capdies", JUDGE, CAP_OLD, CAP_NEW, "mailmoney.lua",
     "[18] before: a cap mails the surplus to the bank alt"),
    ("oldsavethrows", JUDGE, DEMAND_OLD, DEMAND_NEW, "qm020a.lua",
     "[5] the stock line says none short"),
    ("savenote", DEBUG, SAVENOTE_OLD, SAVENOTE_NEW, "qm020a.lua",
     "[5] an old save's floor is reported once"),
]


def run(src, suite):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua",
                        HARNESS + "/" + suite],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    text = mutguard.guard_out(p)
    passes = [x for x in text.splitlines() if x.startswith("PASS")]
    fails = [x for x in text.splitlines() if x.startswith("FAIL")]
    return passes, fails, text


def main():
    wanted = set(sys.argv[1:])
    tmp = tempfile.mkdtemp(prefix="mut-qm199-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        baselines = {}
        caught = survived = invalid = 0
        scored = 0
        for name, target, old, new, suite, needle in MUTANTS:
            if wanted and name not in wanted:
                continue
            scored += 1
            if suite not in baselines:
                ps, fs, out = run(base, suite)
                print("baseline %s: %d PASS / %d FAIL" % (suite, len(ps), len(fs)))
                if not ps or fs or "RUN error" in out:
                    print("BASELINE IS NOT GREEN -- refusing to score mutants")
                    return 2
                baselines[suite] = True
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + target
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result = run(dst, suite)
            hit = next((line for line in fs if needle in line), None)
            if hit:
                print("CAUGHT %s: %s" % (name, hit))
                caught += 1
            elif not ps:
                print("INVALID %s: the suite did not RUN (%s)" % (name, result.strip()[-160:]))
                invalid += 1
            else:
                print("SURVIVED %s: named failure missing (%d PASS / %d FAIL)"
                      % (name, len(ps), len(fs)))
                survived += 1
        print("caught=%d survived=%d invalid=%d of %d"
              % (caught, survived, invalid, scored))
        return 0 if caught == scored and (survived + invalid) == 0 else 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
