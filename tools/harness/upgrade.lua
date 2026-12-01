-- upgrade.lua -- QM-054 evidence: a weapon the toon cannot wield is never "an
-- upgrade", an empty off hand is not a free upgrade, and the keep row says what
-- the comparison was.
--
-- The player's report (v0.26.1, /fac debug, Brinwen Stonecursed -- paladin in a
-- two-handed mace) was three rows that made no sense together:
--
--   keep ... Shiny Dirk        [Upgrade for you]     <- a dagger, paladin
--   keep ... Painwalker Buckler[Upgrade for you]     <- a shield with a 2H worn
--   keep ... Heart of Agamaggan[Upgrade for you]     <- a ring, one free slot
--
--   D1  every weapon passed CanWear (weapon skills not modelled), so a dagger
--       was a keep for a paladin.
--   D2  Judge:Upgrade returned true on the first EMPTY slot of the pair, and a
--       two-hander leaves the off hand empty by definition -- so every one-hand
--       weapon, shield and ring read as a free upgrade.
--   D3  "Upgrade for you" carried no number, which is why the player asked
--       "how is this an upgrade for me?".
--
-- Everything here runs the PRODUCTION path: real Scan -> real Judge:Verdicts ->
-- real Prices/Judge rules, against the client's own answer for wearability
-- (C_Item.IsUsableItem(itemID), Blizzard_UIPanels_Game/Camelot/PaperDollFrame.lua:1845).
-- The stub answers PER ITEM, never a constant -- a stub that always said "usable"
-- would certify the very bug this card fixes.
--
-- Run after harness.lua (it replaces RUN, so it runs on its own):
--   cd tools/harness && node run.js <addonDir> harness.lua upgrade.lua
--
-- Blocks:
--   [1] D1 + the positive control: dagger = vendor/"can't use", 2H mace = keep
--       with "iLvl 34 vs 27 worn"
--   [2] D2: one-hand sword and a shield with a 2H worn are NOT upgrades
--   [3] the one genuinely free case: empty main hand + a usable one-hander
--   [4] rings: one filled slot compares, both filled compare, a worse ring loses
--   [5] D1 again where the slot is empty (a permissive CanWear would say keep)
--   [6] the permissive fallback when the client cannot answer, and its counter
--   [7] /fac debug prints the wear tally
--   [8]  QM-077 A1: a hunter's BOW is not refused, and the bare id (false) vs
--        the item link (true) is the shipped bug, in the open
--   [9]  QM-077 A2: the same bow one level floor too high -> "requires level 45"
--   [10] QM-077 A3: paladin + dagger still refused, sentence names both
--   [11] QM-077 A4: hunter + two-hand axe refused, sentence names class + type
--   [12] QM-077 A5: the stub refuses a bare itemID; production passes a link
--   [13] QM-077 A6: /fac debug prints `use:` with minLevel and playerLevel
--   [14] QM-077 A/D: the CONTRADICTION (class trains it, client refuses it) is
--        named in the row and counted in the dump
--   [15] QM-077 A: /fac test prints the same line for the hovered item
--
-- Mutants this suite must kill (tools/harness/mutate-upgrade.py, run against a
-- copy of src/):
--   (a) IsUsableItem asked with a bare id   (b) level refusal as "can't use"
--   (c) paladin + dagger wearable again     (d) hunter + bow refused
--   (e) the use: line without minLevel/playerLevel
--   QM-083 adds the SHAPE mutants: (f) bare id only -- the shipped bug, (g) the
--   first answer wins (id's false over link's true), (h) one false vetoes a true.

unpack = unpack or table.unpack

local out = print
local failures, passes = 0, 0
local function check(name, cond, detail)
    if cond then
        passes = passes + 1
        out("PASS  " .. name)
    else
        failures = failures + 1
        out("FAIL  " .. name .. (detail and ("  :: " .. tostring(detail)) or ""))
    end
end

local function has(text, needle)
    return type(text) == "string" and text:find(needle, 1, true) ~= nil
end

-- ----------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}

local function override(name, value)
    local head, field = name:match("^([^%.]+)%.(.+)$")
    if head then
        local holder = _G[head]
        if type(holder) ~= "table" then holder = {}; _G[head] = holder end
        if originals[name] == nil then originals[name] = { value = holder[field] } end
        holder[field] = value
        return
    end
    if originals[name] == nil then
        originals[name] = { had = rawget(_G, name) ~= nil, value = rawget(_G, name) }
    end
    _G[name] = value
end

local function reset()
    for name, o in pairs(originals) do
        local head, field = name:match("^([^%.]+)%.(.+)$")
        if head then
            if type(_G[head]) == "table" and o.value ~= nil then _G[head][field] = o.value end
        else
            _G[name] = o.had and o.value or nil
        end
    end
    originals = {}
    for k in pairs(_G) do
        if not baseline[k] then _G[k] = nil end
    end
    _G.SlashCmdList = {}
    _G.UISpecialFrames = {}
    _G.FacteurDB = nil
end

-- QM-086: ONE load funnel (harness.lua's LoadFile). It names a file that
-- throws OR that loads and defines no module, and marks the run failed; the
-- fallback keeps the same contract for a suite run without harness.lua.
local LoadFile = _G.LoadFile or function(file, ns)
    local chunk, err = load(file.code, "@" .. file.name)
    if not chunk then error("LOAD error: " .. file.name .. ": SYNTAX " .. tostring(err), 0) end
    local ok, e = pcall(chunk, "Facteur", ns)
    if not ok then error("LOAD error: " .. file.name .. ": " .. tostring(e), 0) end
    return true
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do LoadFile(f, ns) end
    return ns
end

-- ------------------------------------------------------------------ fixtures
-- `usable` is the CLIENT's answer for the logged-in class (C_Item.IsUsableItem):
-- false for a dagger on a paladin, true for a two-handed mace. `sub` is the
-- weapon/armour subclass the client reports (15 dagger, 5 two-hand mace,
-- 7 one-hand sword, 6 shield, 0 ring), `minLevel` the item's own level floor
-- (QM-077: "requires level 45" and "can't use" are different answers).
local DIRK, MACE2H, WORN2H = 5001, 5002, 5003
local SWORD, BUCKLER = 5004, 5005
local RING_GOOD, RING_BAD, WORN_RING0, WORN_RING1 = 5006, 5007, 5008, 5009
local CRACKED = 5010   -- an unusable weapon the vendors refuse (no value)
-- QM-077: the player's report, and the three gates a weapon can hit.
local BOW, BOW_HIGH, AXE2H, BOW_BUG, WORN_BOW = 5011, 5012, 5013, 5014, 5015

local ITEMS = {
    [DIRK]   = { name = "Shiny Dirk",         classID = 2, sub = 15, ilvl = 34, q = 2,
                 sell = 900, equip = "INVTYPE_WEAPON", usable = false, minLevel = 1 },
    [MACE2H] = { name = "Massive Battlehammer", classID = 2, sub = 5, ilvl = 34, q = 2,
                 sell = 1000, equip = "INVTYPE_2HWEAPON", usable = true, minLevel = 1 },
    [WORN2H] = { name = "Verigan's Fist",     classID = 2, sub = 5, ilvl = 27, q = 3,
                 sell = 1200, equip = "INVTYPE_2HWEAPON", usable = true, minLevel = 1 },
    [SWORD]  = { name = "Broadsword",         classID = 2, sub = 7, ilvl = 40, q = 2,
                 sell = 800, equip = "INVTYPE_WEAPON", usable = true, minLevel = 1 },
    [BUCKLER] = { name = "Painwalker Buckler", classID = 4, sub = 6, ilvl = 30, q = 2,
                 sell = 300, equip = "INVTYPE_SHIELD" },
    [RING_GOOD] = { name = "Heart of Agamaggan", classID = 4, sub = 0, ilvl = 30, q = 3,
                 sell = 500, equip = "INVTYPE_FINGER" },
    [RING_BAD]  = { name = "Cheap Band",      classID = 4, sub = 0, ilvl = 15, q = 1,
                 sell = 100, equip = "INVTYPE_FINGER" },
    [WORN_RING0] = { name = "Band of the Keep", classID = 4, sub = 0, ilvl = 20, q = 2,
                 sell = 400, equip = "INVTYPE_FINGER" },
    [WORN_RING1] = { name = "Signet of Flame", classID = 4, sub = 0, ilvl = 25, q = 2,
                 sell = 400, equip = "INVTYPE_FINGER" },
    [CRACKED] = { name = "Cracked Dagger",    classID = 2, sub = 15, ilvl = 10, q = 1,
                 sell = 0, equip = "INVTYPE_WEAPON", usable = false, minLevel = 1 },
    -- QM-077: the hunter's bow from the report (classID 2, subclass 2 = bows,
    -- INVTYPE_RANGED, its own level floor) and the two refusals it must not be
    -- confused with: a level floor above the player, and a type the class never
    -- trains.
    [BOW]      = { name = "Naga Heartpiercer", classID = 2, sub = 2, ilvl = 40, q = 3,
                 sell = 900, equip = "INVTYPE_RANGED", usable = true, minLevel = 40 },
    [BOW_HIGH] = { name = "Naga Heartpiercer", classID = 2, sub = 2, ilvl = 45, q = 3,
                 sell = 900, equip = "INVTYPE_RANGED", usable = false, minLevel = 45 },
    [AXE2H]    = { name = "Grim Blade",       classID = 2, sub = 1, ilvl = 35, q = 2,
                 sell = 500, equip = "INVTYPE_2HWEAPON", usable = false, minLevel = 1 },
    [BOW_BUG]  = { name = "Naga Heartpiercer", classID = 2, sub = 2, ilvl = 40, q = 3,
                 sell = 900, equip = "INVTYPE_RANGED", usable = false, minLevel = 20 },
    [WORN_BOW] = { name = "Old Hunting Bow",  classID = 2, sub = 2, ilvl = 20, q = 2,
                 sell = 300, equip = "INVTYPE_RANGED", usable = true, minLevel = 1 },
}

local function link(id)
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
end

-- A distinct BODY id per slot NAME: one body for every name would make the
-- "empty off hand" bug impossible to model (a filled off hand would read as
-- filled main hand).
local BODY = { HeadSlot = 1, ChestSlot = 5, Finger0Slot = 11, Finger1Slot = 12,
    MainHandSlot = 16, SecondaryHandSlot = 17, RangedSlot = 18 }
local WORN = {}      -- body id -> worn item id
local WEAR_OK = {}   -- item id -> the client's usable answer
local PLAYER_LEVEL = 40   -- UnitLevel("player"): read live, never assumed (QM-077)

--- QM-077: the client's real CONTRACT. `itemInfo` is a link or an ItemInfo
--- table; a BARE NUMBER is the shape this client does not honour and answers
--- false for. Production passing an id therefore fails A1 below instead of
--- shipping a "can't use" on a hunter's bow.
local function wearAnswer(arg)
    if type(arg) == "number" then return false end
    local id
    if type(arg) == "string" then id = tonumber(arg:match("item:(%d+)"))
    elseif type(arg) == "table" then id = tonumber(arg.itemID) end
    if not id then return nil end
    return WEAR_OK[id]
end

--- One world: bag contents + what is worn. `opts.noUsable` removes
--- C_Item.IsUsableItem (the client cannot answer), `opts.noEquippable` does the
--- same for the fallback; `opts.cls` / `opts.clsName` set the logged-in class
--- and `opts.level` the player's level.
local function world(bags, worn, opts)
    opts = opts or {}
    WORN, WEAR_OK = {}, {}
    PLAYER_LEVEL = tonumber(opts.level) or 40
    local clsName = opts.clsName or "Paladin"
    local clsFile = opts.cls or "PALADIN"
    for slot, id in pairs(worn or {}) do WORN[BODY[slot]] = id end
    for id, it in pairs(ITEMS) do WEAR_OK[id] = it.usable ~= false end
    local ids = bags or {}

    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and #ids or 0 end,
        GetContainerNumFreeSlots = function() return 0, 0 end,
        GetContainerItemLink = function(b, s) return b == 0 and ids[s] and link(ids[s]) or nil end,
        GetContainerItemInfo = function(b, s)
            local id = b == 0 and ids[s]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = 1, quality = it.q, isBound = false,
                isLocked = false, hasNoValue = (it.sell == 0), hyperlink = link(id) }
        end,
        PickupContainerItem = function() return nil end,
    })
    override("Auctionator", nil)
    override("CraftersJournalDB", nil)
    override("GetTime", function() return 1795821523 end)
    override("time", function() return 1795821523 end)
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    override("IsShiftKeyDown", function() return false end)
    override("print", function() return nil end)
    override("UnitName", function() return "Brinwen", nil end)
    override("UnitFactionGroup", function() return "Alliance", "Alliance" end)
    -- THE player from the report: a paladin in a two-handed mace. QM-077 worlds
    -- set the hunter instead.
    override("UnitClass", function() return clsName, clsFile end)
    -- QM-077: the "requires level N" comparison needs the player's own level.
    override("UnitLevel", function() return PLAYER_LEVEL end)
    override("GetZoneText", function() return "Hillsbrad Foothills" end)
    override("GetRealmName", function() return "Forever-Test" end)
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 1 end })
    override("C_Timer", { After = function(delay, fn) if fn then fn() end end })
    override("GetInventorySlotInfo", function(name) return BODY[name] or 0, "tex" end)
    override("GetInventoryItemLink", function(unit, body)
        local id = WORN[body]
        if not id then return nil end
        return link(id)
    end)
    -- The client's 18 returns, in the client's order: the 2nd is the link, the
    -- 5th is itemMinLevel (QM-077) and the 9th is equipLoc.
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, link(id), it.q, it.ilvl, it.minLevel or 1, "x", "x", 1,
            it.equip or "", "icon", it.sell, it.classID, it.sub or 0, 0, 0, 0, false, "fixture"
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", it.equip or "", "icon", it.classID, it.sub or 0
    end)
    -- QM-077: the client's CONTRACT, per item AND per argument shape. A bare
    -- itemID is the shape it ignores (false); the link and the ItemInfo table
    -- answer the fixture. QM-054's dagger stays false for a paladin.
    override("C_Item.IsUsableItem", (not opts.noUsable) and function(itemInfo)
        local answer = wearAnswer(itemInfo)
        if answer == nil then return nil end
        return answer, false
    end or nil)
    override("C_Item.IsEquippableItem", (not opts.noEquippable) and function(itemInfo)
        return wearAnswer(itemInfo)
    end or nil)
end

local function rowFor(rows, id)
    for _, r in ipairs(rows or {}) do
        if type(r.entry) == "table" and r.entry.itemID == id then return r end
    end
    return { verdict = "?", reason = "no row" }
end

--- Every row through the production path, under pcall so a mutant that throws
--- ends in a named FAIL instead of "RUN error".
local function judge(ns)
    local ok, rows = pcall(ns.Judge.Verdicts, ns.Judge)
    if not ok then return nil, tostring(rows) end
    return rows
end

local function run(files)

-- ====================================================================== 1
-- D1 + THE POSITIVE CONTROL, in the player's own world: a paladin in a 2H mace
-- (iLvl 27) with a dagger (34) and a same-class 2H mace (34) in the bags.
do
    reset()
    world({ DIRK, MACE2H }, { MainHandSlot = WORN2H })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[1] the pass runs", rows ~= nil, err)
    rows = rows or {}

    local dirk = rowFor(rows, DIRK)
    check("[1] D1: a dagger is NOT a keep for a paladin",
        dirk.verdict ~= "keep", tostring(dirk.verdict) .. "/" .. tostring(dirk.reason))
    -- QM-077: the note names the gate -- class and weapon type, not "can't use".
    check("[1] ...the reason says a paladin cannot use daggers",
        has(dirk.reason, "a paladin cannot use daggers"), tostring(dirk.reason))
    check("[1] ...and never says Upgrade",
        not has(dirk.reason, "Upgrade"), tostring(dirk.reason))

    local mace = rowFor(rows, MACE2H)
    check("[1] control: a same-class 2H mace with a higher iLvl IS a keep",
        mace.verdict == "keep", tostring(mace.verdict) .. "/" .. tostring(mace.reason))
    check("[1] D3: ...and the reason carries both numbers",
        mace.reason == "Upgrade: iLvl 34 vs 27 worn", tostring(mace.reason))

    -- the counter: one answer per item per pass (the dagger is asked twice)
    local wear = ns.Judge.wear
    check("[1] the client answered per item, and nothing fell back",
        wear and wear.usable == 2 and wear.fallback == 0,
        wear and ("usable=%d equippable=%d fallback=%d"):format(
            wear.usable, wear.equippable, wear.fallback) or "no tally")
end

-- ====================================================================== 2
-- D2, the half the player could not explain: with a 2H worn, a one-hand sword
-- (a paladin CAN wield swords, so D1 keeps it) and a shield are not upgrades.
-- The sword is 40 vs a worn 27: the old code said "Upgrade for you".
do
    reset()
    world({ SWORD, BUCKLER }, { MainHandSlot = WORN2H })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[2] the pass runs", rows ~= nil, err)
    rows = rows or {}

    local sword = rowFor(rows, SWORD)
    check("[2] D2: a one-hand sword is not a keep while a 2H is worn (ilvl alone)",
        sword.verdict ~= "keep", tostring(sword.verdict) .. "/" .. tostring(sword.reason))
    check("[2] ...its reason does not say Upgrade",
        not has(sword.reason, "Upgrade"), tostring(sword.reason))
    check("[2] ...and a wearable non-upgrade is not called unusable",
        not has(sword.reason, "can't use"), tostring(sword.reason))

    local shield = rowFor(rows, BUCKLER)
    check("[2] D2: a shield is not a keep while a 2H fills the main hand",
        shield.verdict ~= "keep", tostring(shield.verdict) .. "/" .. tostring(shield.reason))
    check("[2] ...its reason does not say Upgrade",
        not has(shield.reason, "Upgrade"), tostring(shield.reason))
end

-- ====================================================================== 3
-- The ONE genuinely free case: nothing worn in either hand.
do
    reset()
    world({ SWORD }, {})
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[3] the pass runs", rows ~= nil, err)
    local sword = rowFor(rows or {}, SWORD)
    check("[3] an empty main hand + a usable one-hander IS an upgrade",
        sword.verdict == "keep", tostring(sword.verdict) .. "/" .. tostring(sword.reason))
    check("[3] ...and the reason says the slot was empty, with the number",
        sword.reason == "Upgrade: iLvl 40 (slot empty)", tostring(sword.reason))
end

-- ====================================================================== 4
-- Rings: the same pair rule, and the worse-ring control.
do
    reset()
    world({ RING_GOOD }, { Finger0Slot = WORN_RING0 })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[4] the one-filled-slot pass runs", rows ~= nil, err)
    local ring = rowFor(rows or {}, RING_GOOD)
    check("[4] Finger0 filled (20) + a better ring (30) IS an upgrade",
        ring.verdict == "keep", tostring(ring.verdict) .. "/" .. tostring(ring.reason))
    check("[4] ...compared against the FILLED slot, not the empty sibling",
        ring.reason == "Upgrade: iLvl 30 vs 20 worn", tostring(ring.reason))

    reset()
    world({ RING_BAD }, { Finger0Slot = WORN_RING0, Finger1Slot = WORN_RING1 })
    local ns2 = loadFresh(files)
    local rows2, err2 = judge(ns2)
    check("[4] the both-filled pass runs", rows2 ~= nil, err2)
    local worse = rowFor(rows2 or {}, RING_BAD)
    check("[4] both slots filled (20/25) + a worse ring (15) is NOT an upgrade",
        worse.verdict ~= "keep", tostring(worse.verdict) .. "/" .. tostring(worse.reason))
    check("[4] ...and its reason does not say Upgrade",
        not has(worse.reason, "Upgrade"), tostring(worse.reason))
end

-- ====================================================================== 5
-- D1 where a permissive CanWear would answer "keep": an empty main hand. This
-- is the check that kills the mutant "weapons return true again".
do
    reset()
    world({ DIRK }, {})
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[5] the pass runs", rows ~= nil, err)
    local dirk = rowFor(rows or {}, DIRK)
    check("[5] a dagger with a free slot is STILL not wearable",
        dirk.verdict ~= "keep", tostring(dirk.verdict) .. "/" .. tostring(dirk.reason))
    check("[5] ...the reason names the paladin and the dagger",
        has(dirk.reason, "a paladin cannot use daggers"), tostring(dirk.reason))
    local wear = ns.Judge.wear
    check("[5] ...and the client's own answer is what refused it",
        wear and wear.usable == 1 and wear.fallback == 0,
        wear and ("usable=%d fallback=%d"):format(wear.usable, wear.fallback) or "no tally")

    -- the same refusal on the route the row really takes: an unusable weapon
    -- the vendors will not buy goes to the bank alt, and still says why.
    reset()
    world({ CRACKED }, {})
    local ns2 = loadFresh(files)
    ns2.Alts:Set("bank", "Coppergate")
    local rows2, err2 = judge(ns2)
    check("[5] the bank-alt pass runs", rows2 ~= nil, err2)
    local cracked = rowFor(rows2 or {}, CRACKED)
    check("[5] an unusable weapon with no vendor value is mailed, not kept",
        cracked.verdict == "mail" and cracked.to == "Coppergate",
        tostring(cracked.verdict) .. "/" .. tostring(cracked.to))
    check("[5] ...and the note rides the mail reason",
        cracked.reason == "bank alt (a paladin cannot use daggers)", tostring(cracked.reason))
end

-- ====================================================================== 6
-- The last-resort fallback: the client cannot answer, so the old permissive
-- rule stands -- but the dump now records that it stood.
do
    reset()
    world({ DIRK }, {}, { noUsable = true, noEquippable = true })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[6] the fallback pass runs", rows ~= nil, err)
    local dirk = rowFor(rows or {}, DIRK)
    check("[6] with no client answer the old permissive verdict returns (keep)",
        dirk.verdict == "keep", tostring(dirk.verdict) .. "/" .. tostring(dirk.reason))
    local wear = ns.Judge.wear
    check("[6] ...and the fallback counter records it",
        wear and wear.fallback >= 1 and wear.usable == 0 and wear.equippable == 0,
        wear and ("usable=%d equippable=%d fallback=%d"):format(
            wear.usable, wear.equippable, wear.fallback) or "no tally")

    -- the middle rung: IsUsableItem gone, IsEquippableItem answers
    reset()
    world({ DIRK }, {}, { noUsable = true })
    local ns2 = loadFresh(files)
    local rows2, err2 = judge(ns2)
    check("[6] the equippable-only pass runs", rows2 ~= nil, err2)
    local dirk2 = rowFor(rows2 or {}, DIRK)
    check("[6] C_Item.IsEquippableItem alone still refuses the dagger",
        dirk2.verdict ~= "keep" and has(dirk2.reason, "a paladin cannot use daggers"),
        tostring(dirk2.verdict) .. "/" .. tostring(dirk2.reason))
    local wear2 = ns2.Judge.wear
    check("[6] ...and it is counted as the equippable answer",
        wear2 and wear2.equippable >= 1 and wear2.usable == 0,
        wear2 and ("equippable=%d fallback=%d"):format(
            wear2.equippable, wear2.fallback) or "no tally")
end

-- ====================================================================== 7
-- The dump: a wrong answer must be VISIBLE, not silent.
do
    reset()
    world({ DIRK, MACE2H }, { MainHandSlot = WORN2H })
    local ns = loadFresh(files)
    judge(ns)
    local ok, text = pcall(ns.Debug.Build)
    text = ok and type(text) == "string" and text or ""
    check("[7] /fac debug builds", text ~= "", tostring(ok))
    check("[7] ...and prints the wear tally",
        has(text, "wear       : usable="), text:sub(1, 200))
    check("[7] ...with this pass's numbers",
        has(text, "wear       : usable=2 equippable=0 fallback=0"),
        (text:match("wear[^\n]*") or ""))
end

-- ====================================================================== 8
-- QM-077 A1 (the player's report): a hunter, level 40, with the bow. It must not
-- be refused -- and the proof that the CALL SHAPE was the bug is the probe: the
-- client answered the bare id FALSE and the item LINK true. That is what the
-- suite could not see while its stub accepted numbers.
do
    reset()
    world({ BOW }, {}, { cls = "HUNTER", clsName = "Hunter", level = 40 })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[8] the hunter pass runs", rows ~= nil, err)
    local bow = rowFor(rows or {}, BOW)
    check("[8] A1: a hunter's bow at a sufficient level is NOT refused",
        not has(bow.reason, "can't use") and not has(bow.reason, "cannot use")
        and not has(bow.reason, "requires level"),
        tostring(bow.verdict) .. "/" .. tostring(bow.reason))
    check("[8] A1: ...it reads as an upgrade with its numbers, like any weapon",
        bow.verdict == "keep" and bow.reason == "Upgrade: iLvl 40 (slot empty)",
        tostring(bow.verdict) .. "/" .. tostring(bow.reason))
    -- The shape, in the open: the strict stub refuses the bare id, honours the
    -- link. A production call passing an id lands on the first half only.
    local probe = ns.Judge.WearProbe({ itemID = BOW, link = link(BOW) }, true)
    check("[8] A1: the bare id answered FALSE and the link answered TRUE",
        probe.byID == false and probe.byLink == true,
        ("id=%s link=%s table=%s"):format(tostring(probe.byID),
            tostring(probe.byLink), tostring(probe.byTable)))
    check("[8] A1: the standing answer came from the LINK, not the raw id",
        probe.shape == "link" and probe.usable == true, tostring(probe.shape))

    -- And INVTYPE_RANGED is a real slot: a worn bow is the comparison.
    reset()
    world({ BOW }, { RangedSlot = WORN_BOW }, { cls = "HUNTER", clsName = "Hunter", level = 40 })
    local ns2 = loadFresh(files)
    local rows2, err2 = judge(ns2)
    check("[8] the worn-bow pass runs", rows2 ~= nil, err2)
    local bow2 = rowFor(rows2 or {}, BOW)
    check("[8] A1: a bow is compared against the worn RANGED slot",
        bow2.verdict == "keep" and bow2.reason == "Upgrade: iLvl 40 vs 20 worn",
        tostring(bow2.verdict) .. "/" .. tostring(bow2.reason))
    check("[8] ...and nothing calls it unusable", not has(bow2.reason, "cannot use"),
        tostring(bow2.reason))
end

-- ====================================================================== 9
-- QM-077 A2: the same bow whose own level floor is above the player. The
-- sentence names the LEVEL -- never "can't use", which is the answer the player
-- could not tell apart from the class gate.
do
    reset()
    world({ BOW_HIGH }, {}, { cls = "HUNTER", clsName = "Hunter", level = 40 })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[9] the too-high-level pass runs", rows ~= nil, err)
    local bow = rowFor(rows or {}, BOW_HIGH)
    check("[9] A2: a level-45 bow on a level-40 hunter is refused",
        bow.verdict ~= "keep", tostring(bow.verdict) .. "/" .. tostring(bow.reason))
    check("[9] A2: ...with \"(requires level 45)\" in the sentence",
        has(bow.reason, "(requires level 45)"), tostring(bow.reason))
    check("[9] A2: ...and NOT with the class sentence",
        not has(bow.reason, "cannot use") and not has(bow.reason, "can't use"),
        tostring(bow.reason))
end

-- ====================================================================== 10
-- QM-077 A3 (QM-054's regression guard): a paladin still cannot wear a dagger --
-- and the row now says WHICH class and WHICH type instead of "can't use".
do
    reset()
    world({ DIRK }, { MainHandSlot = WORN2H })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[10] the paladin pass runs", rows ~= nil, err)
    local dirk = rowFor(rows or {}, DIRK)
    check("[10] A3: paladin + dagger is still refused",
        dirk.verdict ~= "keep", tostring(dirk.verdict) .. "/" .. tostring(dirk.reason))
    check("[10] A3: ...the sentence names the class and the type",
        has(dirk.reason, "(a paladin cannot use daggers)"), tostring(dirk.reason))
    check("[10] A3: ...and it is never an Upgrade",
        not has(dirk.reason, "Upgrade"), tostring(dirk.reason))
end

-- ====================================================================== 11
-- QM-077 A4: a two-hand axe on a hunter. A hunter CAN train them in Classic, so
-- the client refusing one is the CONTRADICTION sentence -- and it still has to
-- name the class and the weapon type, never a generic string.
do
    reset()
    world({ AXE2H }, {}, { cls = "HUNTER", clsName = "Hunter", level = 40 })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[11] the two-hand-axe pass runs", rows ~= nil, err)
    local axe = rowFor(rows or {}, AXE2H)
    check("[11] A4: hunter + two-hand axe is refused",
        axe.verdict ~= "keep", tostring(axe.verdict) .. "/" .. tostring(axe.reason))
    check("[11] A4: ...the sentence names the class and the weapon type",
        has(axe.reason, "(the client says Hunter cannot use two-hand axes)"),
        tostring(axe.reason))
    check("[11] A4: ...not a generic string",
        not has(axe.reason, "(can't use)"), tostring(axe.reason))
end

-- ====================================================================== 12
-- QM-077 A5: the STUB models the contract, and production obeys it. A bare
-- itemID answers false here; only a link or an ItemInfo table answers the
-- fixture -- so "Judge passed an id" fails block 8 instead of shipping.
do
    reset()
    world({ BOW }, {}, { cls = "HUNTER", clsName = "Hunter", level = 40 })
    local ns = loadFresh(files)
    judge(ns)   -- the production pass, against the strict stub
    check("[12] A5: the stub refuses a bare itemID",
        (select(1, _G.C_Item.IsUsableItem(BOW))) == false,
        tostring((select(1, _G.C_Item.IsUsableItem(BOW)))))
    check("[12] A5: ...and answers the item LINK",
        (select(1, _G.C_Item.IsUsableItem(link(BOW)))) == true,
        tostring((select(1, _G.C_Item.IsUsableItem(link(BOW))))))
    check("[12] A5: ...and the ItemInfo table",
        (select(1, _G.C_Item.IsUsableItem({ itemID = BOW }))) == true,
        tostring((select(1, _G.C_Item.IsUsableItem({ itemID = BOW })))))
    local probe = ns.Judge.WearProbe({ itemID = BOW, link = link(BOW),
        classID = 2, subclassID = 2, equipLoc = "INVTYPE_RANGED", reqLevel = 40 }, true)
    check("[12] A5: production passes a link or a table, never the bare id",
        probe.shape ~= nil and probe.shape ~= "id", tostring(probe.shape))
end

-- ====================================================================== 13
-- QM-077 A6: /fac debug prints the `use:` line for the SELECTED row, with the
-- client's real numbers -- including minLevel and the player's own level, which
-- is what "requires level N" is computed from.
do
    reset()
    world({ BOW, DIRK }, { RangedSlot = WORN_BOW }, { cls = "HUNTER", clsName = "Hunter", level = 40 })
    local ns = loadFresh(files)
    judge(ns)
    -- the window's selection (Main owns it; the dump reads it, never sets it)
    ns.Main.SelectedIDs = function() return { BOW } end
    local ok, text = pcall(ns.Debug.Build)
    text = ok and type(text) == "string" and text or ""
    local line = text:match("use: [^\n]*") or ""
    check("[13] A6: /fac debug prints a use: line", line ~= "", text:sub(1, 300))
    local want = ("use: id=%d usable=true equippable=true minLevel=40 playerLevel=40"
        .. " classID=2 subclassID=2 loc=INVTYPE_RANGED"):format(BOW)
    check("[13] A6: ...for the SELECTED row, with the client's real values",
        has(line, want), line)
    check("[13] A6: ...and which argument shape answered",
        has(line, "shapes id=false link=true"), line)
    -- QM-083: ALL THREE answers on the line, not just the winner -- the next
    -- "why is this refused" question is answered from this line, and a bare
    -- `usable=false` repeats the confusion the card was opened about.
    check("[13] A6: ...with all THREE shapes, not just the winner",
        has(line, "shapes id=false link=true table=true"), line)
    check("[13] A6: ...and the shape line on a GEAR row names id, link and table",
        has(line, "shapes id=") and has(line, " link=") and has(line, " table="), line)
end

-- ====================================================================== 14
-- QM-077 A/D: the CONTRADICTION. A bow whose minLevel the hunter passes and
-- whose type the class trains, and the client still says no: the row says so in
-- words and the dump counts it, instead of a silent "can't use".
do
    reset()
    world({ BOW_BUG }, {}, { cls = "HUNTER", clsName = "Hunter", level = 40 })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[14] the contradiction pass runs", rows ~= nil, err)
    local bow = rowFor(rows or {}, BOW_BUG)
    check("[14] A/D: a hunter's bow the CLIENT refuses is refused, and says so",
        bow.verdict ~= "keep" and has(bow.reason, "(the client says Hunter cannot use bows)"),
        tostring(bow.verdict) .. "/" .. tostring(bow.reason))
    check("[14] A/D: ...not as a level gate (minLevel 20 <= level 40)",
        not has(bow.reason, "requires level"), tostring(bow.reason))
    check("[14] A/D: ...counted once for /fac debug",
        ns.Judge.wear.contradiction == 1, tostring(ns.Judge.wear.contradiction))
    local ok, text = pcall(ns.Debug.Build)
    text = ok and type(text) == "string" and text or ""
    check("[14] A/D: ...and the dump's wear line carries the count",
        has(text, "contradiction=1"), (text:match("wear[^\n]*") or ""))
    check("[14] ...the use: line names the gate",
        has(text, "gate=client_class"), (text:match("use: [^\n]*") or ""))
    -- QM-083: a REFUSED gear row carries all three answers as well -- that is
    -- the line the player is told to paste when a row says "can't use".
    check("[14] ...and a refused gear row prints all three shapes too",
        has(text, "shapes id=false link=false table=false"),
        (text:match("use: [^\n]*") or ""))
end

-- ====================================================================== 15
-- QM-077 A: the SAME line for the item under the mouse, through /fac test --
-- "hover the item, run /fac test, paste the use: line" is the instruction the
-- player gets, so the path has to work, not just the dump.
do
    reset()
    world({ BOW }, {}, { cls = "HUNTER", clsName = "Hunter", level = 40 })
    local ns = loadFresh(files)
    judge(ns)
    -- the cursor is on the bow: the game tooltip answers its link
    override("GameTooltip", { GetItem = function() return "Naga Heartpiercer", link(BOW) end })
    local said = {}
    local realPrint = ns.Print
    ns.Print = function(t) said[#said + 1] = tostring(t) end
    local ok, err = pcall(function() _G.SlashCmdList.FACTEUR("test") end)
    ns.Print = realPrint
    check("[15] /fac test runs with an item hovered", ok, err)
    local text = table.concat(said, "\n")
    check("[15] ...and prints the use: line for it",
        has(text, ("use: id=%d usable=true equippable=true minLevel=40 playerLevel=40"):format(BOW)),
        text:sub(1, 400))
    check("[15] ...with the argument shapes too",
        has(text, "shapes id=false link=true table=true"), text:sub(1, 400))
end

out(("== upgrade.lua :: %d PASS / %d FAIL =="):format(passes, failures))

end

RUN = run
