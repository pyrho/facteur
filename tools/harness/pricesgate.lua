-- pricesgate.lua -- QM-053 evidence: a row must name the REAL blocker, and a
-- trade good must not be gated by a comparison that cannot apply to it.
--
-- The player's report (v0.26.1, /fac debug, Brinwen in Hillsbrad) was four rows
-- that said "No AH price yet (CJ 1s 95c, Auctionator 1s 95c)" -- refusing on a
-- price it was printing in the same sentence:
--
--   look 1x 20746 Lesser Wizard Oil [No AH price yet (CJ 12s 50c, Auctionator 12s 50c)]
--   look 1x  4338 Mageweave Cloth   [No AH price yet (CJ 4s 79c, Auctionator 4s 79c)]
--   look 4x  2592 Wool Cloth        [No AH price yet (CJ 1s 70c, Auctionator 1s 70c)]
--   look 10x 4306 Silk Cloth        [No AH price yet (CJ 1s 95c, Auctionator 1s 95c)]
--
-- Two defects, one suite:
--   D1  Prices:Compare returns a why-code ("no_quote" | "under_floor" |
--       "thin_margin") and Judge.RefusalText turns it into a sentence that
--       names the gate and the number it saw. A row with a price on it may
--       never say "No AH price yet".
--   D2  Judge never vendors a trade good, so "beat vendoring by 2x" cannot
--       apply to one: a material skips VENDOR_RATIO and keeps MIN_NET.
--       Silk Cloth 10x (18s 52c net) becomes auction; Wool Cloth 4x (6s 46c)
--       still waits, with the floor sentence.
--
-- EVERY copper value below is the one from the player's dump, run through the
-- real chain (fake CraftersJournal packed scan -> Prices.Quote -> Compare ->
-- Judge:Verdict), never a stubbed verdict.
--
-- Run after harness.lua (it replaces RUN, so it runs on its own):
--   cd tools/harness && node run.js <addonDir> harness.lua pricesgate.lua
--
-- Blocks:
--   [1] the four dump rows: verdict AND reason, exactly
--   [2] the non-trade-good control (Ice Cold Milk 19x) still vendors
--   [3] the 2x rule still applies to non-trade-goods (thin -> vendor, fat -> AH)
--   [4] the why-codes and the two sentences are distinct
--   [5] a trade good nothing prices still says it has no price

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

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do
        local chunk, err = load(f.code, "@" .. f.name)
        if not chunk then error("SYNTAX " .. f.name .. ": " .. tostring(err)) end
        local ok, e = pcall(chunk, "Facteur", ns)
        if not ok then error("LOAD FAILED " .. f.name .. ": " .. tostring(e)) end
    end
    return ns
end

-- The items, with the player's numbers. `sell` and the CJ `unit` are copper per
-- PIECE; the stack maths (count, cut, floor, 2x vendor) is done by the addon.
local OIL, SILK, WOOL, MAGEWEAVE = 20746, 4306, 2592, 4338
local MILK, AXE_THIN, AXE_FAT, NOPRICE = 1179, 41003, 41004, 41005
local NOW = 1795821523
local ME, BANK = "Brinwen", "Coppergate"

local ITEMS = {
    -- the four rows from the dump: trade goods, all priced, all refused
    [OIL]       = { name = "Lesser Wizard Oil", classID = 7, sell = 1250, count = 1,  unit = 1250 },
    [SILK]      = { name = "Silk Cloth",        classID = 7, sell = 150,  count = 10, unit = 195 },
    [WOOL]      = { name = "Wool Cloth",        classID = 7, sell = 170,  count = 4,  unit = 170 },
    [MAGEWEAVE] = { name = "Mageweave Cloth",   classID = 7, sell = 479,  count = 1,  unit = 479 },
    -- the non-trade-good controls
    [MILK]      = { name = "Ice Cold Milk",     classID = 0, sell = 6,    count = 19, unit = 18 },
    [AXE_THIN]  = { name = "Rusted Battleaxe",  classID = 2, sell = 700,  count = 1,  unit = 1100 },
    [AXE_FAT]   = { name = "Honed Battleaxe",   classID = 2, sell = 500,  count = 1,  unit = 1100 },
    -- nothing prices it (its own control: the "no price" sentence must survive)
    [NOPRICE]   = { name = "Small Spider Leg",  classID = 7, sell = 1,    count = 1 },
}

local function link(id)
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
end

local function installBags()
    local ids = { OIL, SILK, WOOL, MAGEWEAVE, MILK, AXE_THIN, AXE_FAT, NOPRICE }
    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and #ids or 0 end,
        GetContainerNumFreeSlots = function() return 0, 0 end,
        GetContainerItemLink = function(b, s)
            return b == 0 and ids[s] and link(ids[s]) or nil
        end,
        GetContainerItemInfo = function(b, s)
            local id = b == 0 and ids[s]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.count, quality = 1,
                isBound = false, isLocked = false, hasNoValue = false, hyperlink = link(id) }
        end,
        PickupContainerItem = function() return nil end,
    })
end

--- One CraftersJournal scan, 3 hours old, holding one listing per priced item;
--- the packed format is CJ's own (;"itemID:count:buyout:sig=") and the addon
--- parses it exactly as it parses an in-game scan.
local function installCJ()
    local parts = {}
    for _, id in ipairs({ OIL, SILK, WOOL, MAGEWEAVE, MILK, AXE_THIN, AXE_FAT }) do
        local it = ITEMS[id]
        parts[#parts + 1] = (";%d:1:%d:sig="):format(id, it.unit)
    end
    override("CraftersJournalDB", { track = {
        ["gm1-Alliance"] = { v = 3, time = NOW - 3 * 3600, packed = table.concat(parts) },
    } })
end

local function buildWorld()
    installBags()
    installCJ()
    override("Auctionator", nil)
    override("GetTime", function() return NOW end)
    override("time", function() return NOW end)
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    override("IsShiftKeyDown", function() return false end)
    override("print", function() return nil end)
    override("UnitName", function() return ME, nil end)
    -- a paladin: no worn armour, so no carried armour reads as an upgrade
    override("UnitClass", function() return "Paladin", "PALADIN" end)
    override("UnitFactionGroup", function() return "Alliance", "Alliance" end)
    override("GetZoneText", function() return "Hillsbrad Foothills" end)
    override("GetRealmName", function() return "Forever-Test" end)
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 1 end })
    override("C_Timer", { After = function(delay, fn) if fn then fn() end end })
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, link(id), 1, 1, 1, "x", "x", 20, "", "icon", it.sell,
            it.classID, 0, 0
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", "", "icon", it.classID, 0
    end)
end

local function rowFor(rows, id)
    for _, r in ipairs(rows or {}) do
        if type(r.entry) == "table" and r.entry.itemID == id then return r end
    end
    return {}
end

--- Prices:Compare's SEVEN values for the entry Judge just judged, under pcall
--- so a mutant that breaks the chain ends in a named FAIL, not "RUN error".
local function compareOf(ns, row)
    local ok, worth, net, vendor, unit, source, ageDays, why =
        pcall(ns.Prices.Compare, ns.Prices, row.entry)
    if not ok then return { error = tostring(worth) } end
    return { worth = worth, net = net, vendor = vendor, unit = unit,
        source = source, ageDays = ageDays, why = why }
end

local function run(files)

-- ====================================================================== 1
-- THE DASHBOARD FROM THE DUMP. Four trade goods, all priced, judged in one
-- pass. D2 makes the two fat stacks auction; D1 makes the two thin ones say
-- which floor refused them instead of "No AH price yet".
do
    reset()
    buildWorld()
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)
    local rows = ns.Judge:Verdicts()

    local silk = rowFor(rows, SILK)
    check("[1] Silk Cloth 10x @1s 95c, vendor 1s 50c: net 18s 52c -> auction (D2)",
        silk.verdict == "auction", tostring(silk.verdict) .. "/" .. tostring(silk.reason))
    check("[1] ...the value sentence, then where it goes",
        silk.reason == "AH 18s 52c (1s 95c ea, 3h) -> bank alt", tostring(silk.reason))
    check("[1] ...and it is addressed to the bank alt", silk.to == BANK, tostring(silk.to))

    local oil = rowFor(rows, OIL)
    check("[1] Lesser Wizard Oil 1x @12s 50c, vendor 12s 50c: net 11s 87c -> auction (D2)",
        oil.verdict == "auction", tostring(oil.verdict) .. "/" .. tostring(oil.reason))
    check("[1] ...\"AH 11s 87c (12s 50c ea, 3h) -> bank alt\"",
        oil.reason == "AH 11s 87c (12s 50c ea, 3h) -> bank alt", tostring(oil.reason))

    local wool = rowFor(rows, WOOL)
    check("[1] Wool Cloth 4x @1s 70c: net 6s 46c -> look, under the floor (MIN_NET holds)",
        wool.verdict == "look", tostring(wool.verdict) .. "/" .. tostring(wool.reason))
    check("[1] ...the reason names the floor and the number it saw (D1)",
        wool.reason == "AH 6s 46c for this stack - under the 10s floor", tostring(wool.reason))

    local mage = rowFor(rows, MAGEWEAVE)
    check("[1] Mageweave Cloth 1x @4s 79c: net 4s 55c -> look, under the floor",
        mage.verdict == "look" and mage.reason == "AH 4s 55c for this stack - under the 10s floor",
        tostring(mage.verdict) .. "/" .. tostring(mage.reason))

    -- the literal defect: a row that prints a price may not claim there is none
    local lied = {}
    for _, id in ipairs({ OIL, SILK, WOOL, MAGEWEAVE }) do
        local r = rowFor(rows, id)
        if has(r.reason, "No AH price yet") then
            lied[#lied + 1] = ITEMS[id].name .. ": " .. tostring(r.reason)
        end
    end
    check("[1] no priced row says \"No AH price yet\" (the whole bug)",
        #lied == 0, table.concat(lied, " | "))
end

-- ====================================================================== 2
-- THE NON-TRADE-GOOD CONTROL. Ice Cold Milk 19x: vendor 1s 14c, AH 3s 42c ->
-- net 3s 24c is under MIN_NET, so it goes to the vendor -- unchanged.
do
    reset()
    buildWorld()
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)
    local rows = ns.Judge:Verdicts()

    local milk = rowFor(rows, MILK)
    check("[2] Ice Cold Milk 19x (net 3s 24c) still vendors",
        milk.verdict == "vendor", tostring(milk.verdict) .. "/" .. tostring(milk.reason))
    check("[2] ...\"Vendor 1s 14c (AH 3s 24c)\", exactly as before",
        milk.reason == "Vendor 1s 14c (AH 3s 24c)", tostring(milk.reason))
    check("[2] ...and it is never addressed to the bank alt",
        milk.to == nil, tostring(milk.to))
end

-- ====================================================================== 3
-- D2 IS A CLASS RULE, NOT AN EXEMPTION FOR EVERYONE. Two unbound axes, both
-- over the 10s floor; one loses to 2x vendor, one beats it.
do
    reset()
    buildWorld()
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)
    local rows = ns.Judge:Verdicts()

    local thin = rowFor(rows, AXE_THIN)
    check("[3] an axe netting 10s 45c vs a 7s vendor (2x = 14s) -> vendor",
        thin.verdict == "vendor", tostring(thin.verdict) .. "/" .. tostring(thin.reason))
    check("[3] ...reason \"Vendor 7s 0c (AH 10s 45c)\"",
        thin.reason == "Vendor 7s 0c (AH 10s 45c)", tostring(thin.reason))

    local fat = rowFor(rows, AXE_FAT)
    check("[3] an axe netting 10s 45c vs a 5s vendor (2x = 10s) -> auction",
        fat.verdict == "auction", tostring(fat.verdict) .. "/" .. tostring(fat.reason))
    check("[3] ...\"AH 10s 45c (11s 0c ea, 3h) -> bank alt\"",
        fat.reason == "AH 10s 45c (11s 0c ea, 3h) -> bank alt", tostring(fat.reason))
end

-- ====================================================================== 4
-- THE WHY-CODES. Compare names the gate; the two refusal sentences are
-- different sentences, and each reads the numbers the gate used.
do
    reset()
    buildWorld()
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)
    local rows = ns.Judge:Verdicts()

    local silk = compareOf(ns, rowFor(rows, SILK))
    check("[4] a trade good over the floor: worth=true, why=ok",
        silk.worth == true and silk.why == "ok",
        tostring(silk.worth) .. "/" .. tostring(silk.why))
    check("[4] ...and the 2x vendor rule was NOT applied to it (net 18s 52c < 30s)",
        silk.net == 1852 and silk.vendor == 1500,
        tostring(silk.net) .. "/" .. tostring(silk.vendor))

    local wool = compareOf(ns, rowFor(rows, WOOL))
    check("[4] a trade good under the floor: why=under_floor, net 6s 46c",
        wool.worth == false and wool.why == "under_floor" and wool.net == 646,
        tostring(wool.why) .. "/" .. tostring(wool.net))

    local thin = compareOf(ns, rowFor(rows, AXE_THIN))
    check("[4] a non-trade-good under 2x vendor: why=thin_margin, net 10s 45c",
        thin.worth == false and thin.why == "thin_margin" and thin.net == 1045,
        tostring(thin.why) .. "/" .. tostring(thin.net))

    local none = compareOf(ns, rowFor(rows, NOPRICE))
    check("[4] nothing priced it: why=no_quote",
        none.worth == false and none.why == "no_quote", tostring(none.why))

    check("[4] RefusalText(under_floor) = \"AH 6s 46c for this stack - under the 10s floor\"",
        ns.Judge.RefusalText("under_floor", 646, 680)
            == "AH 6s 46c for this stack - under the 10s floor",
        tostring(ns.Judge.RefusalText("under_floor", 646, 680)))
    check("[4] RefusalText(thin_margin) = \"AH nets 18s 52c - under 2x vendor (30s)\"",
        ns.Judge.RefusalText("thin_margin", 1852, 1500)
            == "AH nets 18s 52c - under 2x vendor (30s)",
        tostring(ns.Judge.RefusalText("thin_margin", 1852, 1500)))
    check("[4] the two sentences are NOT the same sentence",
        ns.Judge.RefusalText("under_floor", 646, 680)
            ~= ns.Judge.RefusalText("thin_margin", 646, 680),
        tostring(ns.Judge.RefusalText("thin_margin", 646, 680)))
    check("[4] no_quote has no sentence (the caller says which sources it asked)",
        ns.Judge.RefusalText("no_quote", nil, 0) == nil,
        tostring(ns.Judge.RefusalText("no_quote", nil, 0)))
end

-- ====================================================================== 5
-- THE SENTENCE THAT IS STILL TRUE. A trade good no source prices keeps the
-- "no price yet" line -- the fix must not make every refusal a floor sentence.
do
    reset()
    buildWorld()
    local ns = loadFresh(files)
    local rows = ns.Judge:Verdicts()
    local none = rowFor(rows, NOPRICE)
    check("[5] an unpriced trade good -> look, \"No AH price yet (CJ -, Auctionator -)\"",
        none.verdict == "look"
            and none.reason == "No AH price yet (CJ -, Auctionator -)",
        tostring(none.verdict) .. "/" .. tostring(none.reason))
    check("[5] ...and it is not parked on the bank alt", none.to == nil, tostring(none.to))
end

-- ====================================================================== 6
-- THE SURFACE THE PLAYER REPORTED ON. /fac debug prints each row's reason, so
-- the sentence on that screen is the sentence under test -- not a second copy.
do
    reset()
    buildWorld()
    local ns = loadFresh(files)
    local rows = ns.Judge:Verdicts()
    check("[6] the pass judged every carried item", #rows == 8, tostring(#rows))
    local ok, text = pcall(ns.Debug.Build)
    text = ok and type(text) == "string" and text or ""
    check("[6] /fac debug's verdicts section carries the floor sentence for Wool Cloth",
        has(text, "AH 6s 46c for this stack - under the 10s floor"),
        text:match("verdicts[^\\n]*\n[^\n]*") or text:sub(1, 200))
    check("[6] ...Mageweave's 4s 55c too",
        has(text, "AH 4s 55c for this stack - under the 10s floor"))
    check("[6] ...and Silk Cloth is drawn as an AH row, not a no-price row",
        has(text, "Silk Cloth") and has(text, "AH 18s 52c"), text:sub(1, 200))
end

out(("== pricesgate.lua :: %d PASS / %d FAIL =="):format(passes, failures))

end

RUN = run
