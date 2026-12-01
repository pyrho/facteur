-- upgrade_pawn.lua -- QM-055 evidence: upgrades consult Pawn when it has an
-- opinion, and fall back to raw iLvl only when it does not.
--
-- The player's request (verbatim): "Upgrades should use Pawn when available."
-- Pawn is installed (2.14.10, ## Interface: 16001) and rates an item against the
-- player's own scales, so its answer must outrank a raw iLvl comparison -- but
-- never the client's own "this toon cannot wear it" (QM-054), and never a slot
-- Pawn has no opinion on.
--
-- Order of authority under test, each step its own block:
--   1. Pawn true  -> keep, and the row NAMES Pawn (scale + percent when Pawn's
--      UpgradeInfo carries one). Both directions: a Pawn yes on an item the raw
--      ilvl rule would REJECT is the case that proves Pawn is consulted at all.
--   2. Pawn false while the iLvl is higher -> NOT an upgrade (Pawn wins).
--   3. Pawn nil + higher iLvl -> the old ilvl rule and its reason.
--   4. Pawn nil + equal/lower iLvl -> not an upgrade.
--   5. Pawn absent -> byte-identical old behaviour (regression control).
--   6. Pawn throws (uninitialised) -> no error reaches the player, ilvl decides,
--      the counter records it.
--   7. client says the toon cannot wear it + Pawn true -> still not an upgrade.
--   8. no item link yet (cold cache) -> Pawn skipped and counted, ilvl decides.
--   9. /fac debug prints the upgrade tally.
--
-- Everything runs the PRODUCTION path (real Scan -> real Judge:Verdicts -> real
-- Prices/Judge rules). The Pawn stub answers PER ITEM, never a constant: a stub
-- that said "true" for every link would certify the very thing this card adds.
--
-- Run after harness.lua (it replaces RUN, so it runs on its own):
--   cd tools/harness && node run.js <addonDir> harness.lua upgrade_pawn.lua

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
-- A paladin in a two-handed mace (Brinwen, the player's own toon), so both the
-- usable/not-usable split and the two-hander pair rule are real.
--   sub: 5 = two-hand mace, 4 = plate, 0 = ring, 15 = dagger
local MACE2H, MACE_LOW, CHEST, DIRK = 5101, 5102, 5103, 5107
local RING_HI, RING_LO, RING_EQ = 5104, 5105, 5106
local WORN2H, WORN_CHEST, WORN_RING = 5110, 5111, 5112

local ITEMS = {
    [MACE2H]  = { name = "Massive Battlehammer", classID = 2, sub = 5, ilvl = 34, q = 2,
                  sell = 1000, equip = "INVTYPE_2HWEAPON", usable = true },
    [MACE_LOW] = { name = "Worn Battlehammer",  classID = 2, sub = 5, ilvl = 25, q = 2,
                  sell = 800, equip = "INVTYPE_2HWEAPON", usable = true },
    [CHEST]   = { name = "Gleaming Breastplate", classID = 4, sub = 4, ilvl = 40, q = 3,
                  sell = 900, equip = "INVTYPE_CHEST", usable = true },
    [RING_HI] = { name = "Heart of Agamaggan", classID = 4, sub = 0, ilvl = 30, q = 3,
                  sell = 500, equip = "INVTYPE_FINGER" },
    [RING_LO] = { name = "Cheap Band",         classID = 4, sub = 0, ilvl = 15, q = 1,
                  sell = 100, equip = "INVTYPE_FINGER" },
    [RING_EQ] = { name = "Twin Band",          classID = 4, sub = 0, ilvl = 20, q = 1,
                  sell = 100, equip = "INVTYPE_FINGER" },
    [DIRK]    = { name = "Shiny Dirk",         classID = 2, sub = 15, ilvl = 34, q = 2,
                  sell = 900, equip = "INVTYPE_WEAPON", usable = false },
    [WORN2H]  = { name = "Verigan's Fist",     classID = 2, sub = 5, ilvl = 27, q = 3,
                  sell = 1200, equip = "INVTYPE_2HWEAPON", usable = true },
    [WORN_CHEST] = { name = "Battered Hauberk", classID = 4, sub = 4, ilvl = 20, q = 2,
                  sell = 400, equip = "INVTYPE_CHEST", usable = true },
    [WORN_RING] = { name = "Band of the Keep", classID = 4, sub = 0, ilvl = 20, q = 2,
                  sell = 400, equip = "INVTYPE_FINGER" },
}

local function link(id)
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
end

-- A distinct BODY id per slot NAME, so a filled sibling slot can never read as
-- the slot under test.
local BODY = { HeadSlot = 1, ChestSlot = 5, Finger0Slot = 11, Finger1Slot = 12,
    MainHandSlot = 16, SecondaryHandSlot = 17, RangedSlot = 18 }
local WORN = {}      -- body id -> worn item id
local USABLE = {}    -- item id -> the client's C_Item.IsUsableItem answer
local PAWN = {}      -- item id -> Pawn's definitive answer (absent = no opinion)
local PAWN_INFO = {} -- item id -> the UpgradeInfo entry Pawn would carry
local NO_LINK = {}   -- item id -> GetItemInfo has no link for it yet

-- What the Pawn stub saw, so the suite can prove HOW the addon called it.
local pawnCalls = 0
local pawnCheckLevel = nil
local pawnGotLink = nil

-- QM-077: the client honours `itemInfo` (a link or the ItemInfo table), NOT a
-- bare number -- so a bare id answers FALSE here and a link/table answers the
-- fixture. This is what makes "Judge passed an id" a suite failure instead of
-- a shipped bug (a hunter's bow read "can't use").
local function wearArgID(arg)
    if type(arg) == "number" then return tonumber(arg), "id" end
    if type(arg) == "string" then return tonumber(arg:match("item:(%d+)")), "link" end
    if type(arg) == "table" then return tonumber(arg.itemID), "table" end
    return nil, nil
end

local function wearAnswer(arg)
    local id, shape = wearArgID(arg)
    if not id then return nil end
    if shape == "id" then return false end
    return USABLE[id]
end

--- One world: bag contents, what is worn, and Pawn's answers.
---   opts.pawnAbsent  the Pawn globals do not exist at all
---   opts.pawnThrows  Pawn is installed but not initialised (VgerCore.Fail)
---   opts.noLink      { [itemID] = true } GetItemInfo answers WITHOUT a link
local function world(bags, worn, opts)
    opts = opts or {}
    WORN, USABLE, PAWN, PAWN_INFO, NO_LINK = {}, {}, {}, {}, {}
    pawnCalls, pawnCheckLevel, pawnGotLink = 0, nil, nil
    for slot, id in pairs(worn or {}) do WORN[BODY[slot]] = id end
    for id, it in pairs(ITEMS) do USABLE[id] = it.usable ~= false end
    for id, answer in pairs(opts.pawn or {}) do PAWN[id] = answer end
    for id, info in pairs(opts.evidence or {}) do PAWN_INFO[id] = info end
    for id in pairs(opts.noLink or {}) do NO_LINK[id] = true end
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
    override("UnitClass", function() return "Paladin", "PALADIN" end)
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
    -- The client's 18 returns, in the client's order: the 2nd is the link and
    -- the 9th is equipLoc. A noLink item answers everything but the link, which
    -- is the cold-cache shape Pawn cannot use.
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        local linkNow = link(id)
        if NO_LINK[id] then linkNow = nil end
        return it.name, linkNow, it.q, it.ilvl, 1, "x", "x", 1, it.equip or "",
            "icon", it.sell, it.classID, it.sub or 0, 0, 0, 0, false, "fixture"
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", it.equip or "", "icon", it.classID, it.sub or 0
    end)
    -- PER ITEM: a dagger is false for this paladin, the maces are true. QM-077:
    -- the SHAPE decides first -- a bare id is the shape the client ignores.
    override("C_Item.IsUsableItem", function(itemInfo)
        local answer = wearAnswer(itemInfo)
        if answer == nil then return nil end
        return answer, false
    end)
    override("C_Item.IsEquippableItem", function(itemInfo)
        local answer = wearAnswer(itemInfo)
        if answer == nil then return nil end
        return answer
    end)

    if not opts.pawnAbsent then
        override("PawnIsItemDefinitivelyAnUpgrade", function(itemLink, checkLevel)
            pawnCalls = pawnCalls + 1
            pawnCheckLevel = checkLevel
            pawnGotLink = type(itemLink) == "string"
                and itemLink:find("|Hitem:", 1, true) ~= nil
            if opts.pawnThrows then
                -- Pawn 2.14.10, Pawn.lua:968: exactly what an uninitialised
                -- Pawn does, straight out of its own source.
                error("Can't check to see if items are upgrades until Pawn is initialized")
            end
            local id = tonumber(tostring(itemLink):match("item:(%d+)"))
            if not id then return nil end
            return PAWN[id]
        end)
        override("PawnGetItemData", function(itemLink)
            local id = tonumber(tostring(itemLink):match("item:(%d+)"))
            if not id or not PAWN_INFO[id] then return nil end
            return { ID = id, Link = itemLink }
        end)
        override("PawnIsItemAnUpgrade", function(item, noRescan)
            local info = type(item) == "table" and PAWN_INFO[item.ID]
            if not info then return nil end
            return { { ScaleName = info.scale, LocalizedScaleName = info.scale,
                PercentUpgrade = info.percent } }
        end)
    end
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

local function tally(ns)
    local t = ns.Judge.upgrade
    if type(t) ~= "table" then return "no tally" end
    return ("pawn=%d ilvl=%d none=%d noLink=%d"):format(
        t.pawn or -1, t.ilvl or -1, t.none or -1, t.noLink or -1)
end

local function run(files)

-- ====================================================================== 1
-- Pawn decides, in BOTH directions. The low-iLvl mace (25 vs a worn 27) is the
-- check that matters: only a real Pawn call can make it a keep, so an addon
-- that ignores Pawn cannot pass this block.
do
    reset()
    world({ MACE2H, MACE_LOW }, { MainHandSlot = WORN2H }, {
        pawn = { [MACE2H] = true, [MACE_LOW] = true },
        evidence = { [MACE2H] = { scale = "Protection", percent = 0.15 } },
    })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[1] the Pawn pass runs", rows ~= nil, err)
    rows = rows or {}

    local mace = rowFor(rows, MACE2H)
    check("[1] Pawn yes on a higher-iLvl mace is a keep", mace.verdict == "keep",
        tostring(mace.verdict) .. "/" .. tostring(mace.reason))
    check("[1] ...and the reason names Pawn, its scale and the percent",
        mace.reason == "Upgrade: Pawn Protection +15%", tostring(mace.reason))

    local low = rowFor(rows, MACE_LOW)
    check("[1] Pawn yes on a LOWER-iLvl mace is still a keep (Pawn outranks iLvl)",
        low.verdict == "keep", tostring(low.verdict) .. "/" .. tostring(low.reason))
    check("[1] ...with the bare source marker when Pawn gave no percentage",
        low.reason == "Upgrade: Pawn", tostring(low.reason))

    check("[1] both answers were decided by Pawn", tally(ns) == "pawn=2 ilvl=0 none=0 noLink=0",
        tally(ns))
    check("[1] CheckLevel=true is passed (a too-high-level item must answer nil, not false)",
        pawnCheckLevel == true, tostring(pawnCheckLevel))
    check("[1] Pawn is handed an item LINK, not an id", pawnGotLink == true,
        tostring(pawnGotLink))
end

-- ====================================================================== 2
-- Pawn's NO wins over a much higher iLvl. Armour, so QM-054's two-hander rule
-- cannot be what refused it: the only reason this is not a keep is Pawn.
do
    reset()
    world({ CHEST }, { ChestSlot = WORN_CHEST }, { pawn = { [CHEST] = false } })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[2] the Pawn-no pass runs", rows ~= nil, err)
    local chest = rowFor(rows or {}, CHEST)
    check("[2] Pawn no beats a 40 vs 20 iLvl: the chest is NOT a keep",
        chest.verdict ~= "keep", tostring(chest.verdict) .. "/" .. tostring(chest.reason))
    check("[2] ...and its reason never says Upgrade", not has(chest.reason, "Upgrade"),
        tostring(chest.reason))
    check("[2] ...the decision was Pawn's, and ilvl never ran",
        tally(ns) == "pawn=1 ilvl=0 none=0 noLink=0", tally(ns))
end

-- ====================================================================== 3
-- Pawn has no opinion on a ring, so the ilvl rule decides -- with its own
-- reason, unchanged from QM-054.
do
    reset()
    world({ RING_HI }, { Finger0Slot = WORN_RING }, {})
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[3] the nil pass runs", rows ~= nil, err)
    local ring = rowFor(rows or {}, RING_HI)
    check("[3] Pawn nil + a higher iLvl IS an upgrade", ring.verdict == "keep",
        tostring(ring.verdict) .. "/" .. tostring(ring.reason))
    check("[3] ...the reason is the ilvl form, byte for byte",
        ring.reason == "Upgrade: iLvl 30 vs 20 worn", tostring(ring.reason))
    check("[3] ...counted as an ilvl decision", tally(ns) == "pawn=0 ilvl=1 none=0 noLink=0",
        tally(ns))
end

-- ====================================================================== 4
-- Pawn nil, and the ilvl rule refuses: lower and EQUAL both lose (the rule is
-- "strictly better", never "as good").
do
    reset()
    world({ RING_LO, RING_EQ }, { Finger0Slot = WORN_RING }, {})
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[4] the refusal pass runs", rows ~= nil, err)
    local low = rowFor(rows or {}, RING_LO)
    check("[4] Pawn nil + a lower iLvl is not an upgrade", low.verdict ~= "keep",
        tostring(low.verdict) .. "/" .. tostring(low.reason))
    local equal = rowFor(rows or {}, RING_EQ)
    check("[4] Pawn nil + an equal iLvl is not an upgrade", equal.verdict ~= "keep",
        tostring(equal.verdict) .. "/" .. tostring(equal.reason))
    check("[4] ...both were ilvl decisions", tally(ns) == "pawn=0 ilvl=2 none=0 noLink=0",
        tally(ns))
end

-- ====================================================================== 5
-- REGRESSION CONTROL: with Pawn gone the addon must behave exactly as it did
-- before this card -- same verdicts, same reason strings. Same bags as [1].
do
    reset()
    world({ MACE2H, MACE_LOW }, { MainHandSlot = WORN2H }, { pawnAbsent = true })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[5] the Pawn-absent pass runs", rows ~= nil, err)
    rows = rows or {}
    local mace = rowFor(rows, MACE2H)
    check("[5] Pawn gone: a higher iLvl is a keep", mace.verdict == "keep",
        tostring(mace.verdict) .. "/" .. tostring(mace.reason))
    check("[5] ...with the old ilvl reason, byte for byte",
        mace.reason == "Upgrade: iLvl 34 vs 27 worn", tostring(mace.reason))
    local low = rowFor(rows, MACE_LOW)
    check("[5] Pawn gone: a lower iLvl is not an upgrade", low.verdict ~= "keep",
        tostring(low.verdict) .. "/" .. tostring(low.reason))
    check("[5] ...and Pawn decided nothing", tally(ns) == "pawn=0 ilvl=2 none=0 noLink=0",
        tally(ns))
end

-- ====================================================================== 6
-- Pawn installed but not initialised: every call raises through VgerCore.Fail.
-- That must reach the player as the ilvl verdict, not as an error.
do
    reset()
    world({ MACE2H }, { MainHandSlot = WORN2H }, { pawnThrows = true })
    local ns = loadFresh(files)
    local before = ns.CallStats().errors
    local rows, err = judge(ns)
    check("[6] a throwing Pawn does not break the pass", rows ~= nil, err)
    local mace = rowFor(rows or {}, MACE2H)
    check("[6] ...the ilvl rule decides instead", mace.verdict == "keep",
        tostring(mace.verdict) .. "/" .. tostring(mace.reason))
    check("[6] ...with the ilvl reason", mace.reason == "Upgrade: iLvl 34 vs 27 worn",
        tostring(mace.reason))
    check("[6] ...no error reached the addon's own error counter",
        ns.CallStats().errors == before,
        ("before=%s after=%s"):format(tostring(before), tostring(ns.CallStats().errors)))
    check("[6] ...and the counter shows the fallback", tally(ns) == "pawn=0 ilvl=1 none=0 noLink=0",
        tally(ns))
end

-- ====================================================================== 7
-- QM-054 stays first: the client says a paladin cannot wear the dagger, so it is
-- not an upgrade -- and Pawn is not even asked.
do
    reset()
    world({ DIRK }, {}, { pawn = { [DIRK] = true } })
    local ns = loadFresh(files)
    local rows, err = judge(ns)
    check("[7] the usability pass runs", rows ~= nil, err)
    local dirk = rowFor(rows or {}, DIRK)
    check("[7] a Pawn yes never overrides the client's cannot-use", dirk.verdict ~= "keep",
        tostring(dirk.verdict) .. "/" .. tostring(dirk.reason))
    check("[7] ...the row says the toon cannot use it",
        has(dirk.reason, "a paladin cannot use daggers"),
        tostring(dirk.reason))
    check("[7] ...and never says Upgrade", not has(dirk.reason, "Upgrade"),
        tostring(dirk.reason))
    check("[7] ...Pawn was never consulted", pawnCalls == 0, "calls=" .. tostring(pawnCalls))
    check("[7] ...so no Pawn decision was counted", tally(ns) == "pawn=0 ilvl=0 none=0 noLink=0",
        tally(ns))
end

-- ====================================================================== 8
-- Cold cache: the client answers for the item but has no LINK for it yet. Pawn
-- needs a link, so it is skipped -- and counted, so a Pawn that never runs is
-- visible instead of silent. The ilvl rule still decides.
do
    reset()
    world({ MACE2H }, { MainHandSlot = WORN2H }, {
        pawn = { [MACE2H] = true },
        noLink = { [MACE2H] = true },
    })
    local ns = loadFresh(files)
    -- Fixture self-test: the world really answers without a link for this item,
    -- or the block would prove nothing about the noLink path.
    local _, probeLink = _G.C_Item.GetItemInfo(MACE2H)
    check("[8] the fixture really answers without a link", probeLink == nil, tostring(probeLink))
    local rows, err = judge(ns)
    check("[8] the no-link pass runs", rows ~= nil, err)
    local mace = rowFor(rows or {}, MACE2H)
    check("[8] without a link Pawn is skipped and the ilvl rule decides",
        mace.verdict == "keep", tostring(mace.verdict) .. "/" .. tostring(mace.reason))
    check("[8] ...with the ilvl reason", mace.reason == "Upgrade: iLvl 34 vs 27 worn",
        tostring(mace.reason))
    check("[8] ...Pawn was not called at all", pawnCalls == 0,
        "calls=" .. tostring(pawnCalls))
    check("[8] ...and the noLink counter increments", tally(ns) == "pawn=0 ilvl=1 none=0 noLink=1",
        tally(ns))
end

-- ====================================================================== 9
-- The dump: which authority decided, so an outage is visible in a paste-back.
do
    reset()
    world({ MACE2H, RING_HI }, { MainHandSlot = WORN2H, Finger0Slot = WORN_RING }, {
        pawn = { [MACE2H] = true },
        evidence = { [MACE2H] = { scale = "Protection", percent = 0.15 } },
    })
    local ns = loadFresh(files)
    judge(ns)
    local ok, text = pcall(ns.Debug.Build)
    text = ok and type(text) == "string" and text or ""
    check("[9] /fac debug builds", text ~= "", tostring(ok))
    check("[9] ...and prints the upgrade tally", has(text, "upgrade    : pawn="),
        text:sub(1, 200))
    check("[9] ...with this pass's numbers (one Pawn, one ilvl)",
        has(text, "upgrade    : pawn=1 ilvl=1 none=0 noLink=0"),
        (text:match("upgrade[^\n]*") or ""))
end

out(("== upgrade_pawn.lua :: %d PASS / %d FAIL =="):format(passes, failures))

end

RUN = run
