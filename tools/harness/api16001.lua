-- api16001.lua -- QM-021 evidence: the item cache on this client lives behind
-- C_Item, and there is NO bare GetItemInfo / GetItemInfoInstant
-- (wow_api_diff, flavor forever: both NOT AVAILABLE, "Moved into a namespace:
-- C_Item.GetItemInfo"). This suite builds a world where ONLY the namespaced
-- functions exist -- exactly like the client -- and proves that a scan resolves
-- classID/subclassID/equipLoc/iLvl/sellPrice/quality/bindType from them and that
-- Judge can then produce real verdicts instead of a bare "look".
--
--   node run.js <addonDir> harness.lua api16001.lua
--
-- It also pins the harness stub itself: a stub that invents a bare GetItemInfo
-- is the reason the addon shipped blind on 0.20.0 (checks [1] and [12]).

unpack = unpack or table.unpack

local out = print           -- harness.lua's print; scenarios capture _G.print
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

-- QM-085: every load goes through the funnel in harness.lua, which prints
-- `LOAD error: <file>: <why>` once and marks the run failed. The fallback keeps
-- the same contract for a suite run without harness.lua.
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

-- The fixture items. `uncached` = C_Item.GetItemInfo answers nil (the client
-- has not got the item yet) while GetItemInfoInstant already knows its type.
local ITEMS = {
    [9001] = { name = "Worn Plate Chest", classID = 4, sub = 4, ilvl = 61, q = 2,
        sell = 90, bind = 1, equip = "INVTYPE_CHEST" },          -- bindType 1, bag says unbound
    [9002] = { name = "Runecloth", classID = 7, sub = 5, ilvl = 1, q = 1,
        sell = 1, stack = 6 },                                     -- trade good with an AH price
    [9003] = { name = "Battered Plate Vest", classID = 4, sub = 4, ilvl = 20, q = 1,
        sell = 55, equip = "INVTYPE_CHEST" },                       -- not an upgrade -> vendor
    [9004] = { name = "Worn Chestguard", classID = 4, sub = 4, ilvl = 40, q = 1,
        sell = 10, equip = "INVTYPE_CHEST" },                       -- what the toon wears
    [9005] = { name = "Uncached Herb", classID = 7, sub = 9, ilvl = 1, q = 1,
        sell = 3, uncached = true },                                -- Instant-only item
}

local SLOT_BODY = { ChestSlot = 5, MainHandSlot = 16, SecondaryHandSlot = 17 }

local function link(id)
    local it = ITEMS[id]
    local name = it and it.name or ("item " .. tostring(id))
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, name)
end

--- 18 returns, the client's order (wow_api_search, flavor forever):
--- name, link, quality, iLevel, minLevel, itemType, itemSubType, stackCount,
--- equipLoc, texture, sellPrice, classID, subclassID, bindType, expansionID,
--- setID, isCraftingReagent, itemDescription.
local function itemInfo(id)
    local it = ITEMS[id]
    if not it or it.uncached then return nil end
    return it.name, link(id), it.q, it.ilvl, 1, "x", "x", it.stack or 1,
        it.equip or "", "icon", it.sell, it.classID, it.sub, it.bind or 0, 0, 0, false,
        "fixture"
end

--- itemID, itemType, itemSubType, itemEquipLoc, icon, classID, subClassID
local function itemInfoInstant(id)
    local it = ITEMS[id]
    if not it then return nil end
    return id, "x", "x", it.equip or "", "icon", it.classID, it.sub
end

--- A bag world over `contents`; the item cache is planted on C_Item ONLY.
--- `noItemCache` builds the world without it, the way a client that has no
--- item API at all would answer (the positive control in block [10]).
local function installWorld(contents, noItemCache)
    local reads = { info = 0, instant = 0 }
    override("C_Container", {
        GetContainerNumSlots = function(bag) return #(contents[bag] or {}) end,
        GetContainerItemLink = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            if not id then return nil end
            local it = ITEMS[id]
            -- isBound stays false on purpose: 9001's boundness must come from
            -- C_Item's 14th return (bindType), not from the bag flag.
            return { itemID = id, stackCount = it.stack or 1, quality = it.q,
                isBound = false, hasNoValue = (it.sell == 0),
                questID = (it.classID == 12) and 1 or nil }
        end,
        PickupContainerItem = function() return nil end,
    })
    if not noItemCache then
        override("C_Item.GetItemInfo", function(id)
            reads.info = reads.info + 1
            return itemInfo(id)
        end)
        override("C_Item.GetItemInfoInstant", function(id)
            reads.instant = reads.instant + 1
            return itemInfoInstant(id)
        end)
    end
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("GetInventorySlotInfo", function(name)
        return SLOT_BODY[name], "tex"
    end)
    -- The toon wears 9004 in the chest slot; every other slot is empty.
    override("GetInventoryItemLink", function(_, body)
        if body == 5 then return link(9004) end
        return nil
    end)
    -- This client's own auction house, so Prices reads the CJ record below.
    override("UnitFactionGroup", function() return "Alliance" end)
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 14 end })
    override("CraftersJournalDB", { track = { ["gm14-Alliance"] = {
        v = 3, time = 1795821523, packed = ";9002:6:300000:?=1;" } } })   -- 5g each
    return reads
end

local BAGS = { [0] = { 9001, 9002, 9003, 9005 } }

--- Any missingNames key that names an item-info call (that is the counter the
--- player's /fac debug printed as `missing: GetItemInfo(100x)`).
local function itemInfoMisses(ns)
    local stats = ns.CallStats()
    local hits = {}
    for name, n in pairs(stats.missingNames or {}) do
        if tostring(name):find("GetItemInfo", 1, true) then hits[#hits + 1] = name .. "(" .. n .. "x)" end
    end
    table.sort(hits)
    return hits
end

local function run(files)
    -- ================================================================== 1
    -- The stub must mirror the client: the cache is on C_Item, not on a global.
    reset()
    do
        check("[1] the harness item cache is on C_Item, like the client",
            type(_G.C_Item) == "table" and type(_G.C_Item.GetItemInfo) == "function"
            and type(_G.C_Item.GetItemInfoInstant) == "function")
        check("[1] the harness has no bare GetItemInfo / GetItemInfoInstant global",
            rawget(_G, "GetItemInfo") == nil and rawget(_G, "GetItemInfoInstant") == nil,
            tostring(rawget(_G, "GetItemInfo")) .. "/" .. tostring(rawget(_G, "GetItemInfoInstant")))
    end

    -- ================================================================== 2
    -- A scan through C_Item resolves every type field Judge needs.
    reset()
    do
        local reads = installWorld(BAGS)
        local ns = loadFresh(files)
        local slots = ns.Scan:All()
        local byID = {}
        for _, e in ipairs(slots) do byID[e.itemID] = e end
        local plate = byID[9001] or {}
        check("[2] the scan reads classID/subclassID/equipLoc/iLvl from C_Item.GetItemInfo",
            plate.classID == 4 and plate.subclassID == 4
            and plate.equipLoc == "INVTYPE_CHEST" and plate.iLvl == 61,
            tostring(plate.classID) .. "/" .. tostring(plate.subclassID) .. "/"
            .. tostring(plate.equipLoc) .. "/" .. tostring(plate.iLvl))
        check("[2] ...and quality/sellPrice from the 3rd and 11th returns",
            plate.quality == 2 and plate.sellPrice == 90,
            tostring(plate.quality) .. "/" .. tostring(plate.sellPrice))
        check("[2] ...and freshness from the 1st return (infoCached)", plate.infoCached == true,
            tostring(plate.infoCached))
        -- bindType is the 14th return; the bag's own isBound flag is false here.
        check("[3] bindType rides position 14: the plate reads bound although the bag says unbound",
            plate.bound == true, tostring(plate.bound))
        -- An item C_Item.GetItemInfo does not know yet still gets its type from
        -- the instant call -- itemID, type, subType, equipLoc, icon, classID, sub.
        local herb = byID[9005] or {}
        check("[4] an uncached item still resolves through C_Item.GetItemInfoInstant",
            herb.classID == 7 and herb.subclassID == 9 and herb.infoCached == false,
            tostring(herb.classID) .. "/" .. tostring(herb.subclassID) .. "/" .. tostring(herb.infoCached))
        check("[4] ...and the scan calls C_Item.GetItemInfo for every bag item",
            reads.info == #BAGS[0], tostring(reads.info))
        local rows = ns.Judge:Verdicts()
        local byRow = {}
        for _, row in ipairs(rows) do
            if row.entry then byRow[row.entry.itemID] = row end
        end
        check("[5] no item-info call went missing on this client: missingNames is clean",
            #itemInfoMisses(ns) == 0, table.concat(itemInfoMisses(ns), ", "))
        check("[5] ...and no other API was missing either", ns.CallStats().missing == 0,
            tostring(ns.CallStats().missing))
        check("[5] ...with verdicts for all " .. #BAGS[0] .. " items", #rows == #BAGS[0], #rows)

        -- ============================================================== 6-8
        local keep = byRow[9001] or {}
        -- QM-054 D3: the keep reason names the comparison (plate 61 over the
        -- worn 40), so the row is not an opinion without evidence.
        check("[6] the plate is a real keep (upgrade + its numbers), not look/override",
            keep.verdict == "keep" and keep.reason == "Upgrade: iLvl 61 vs 40 worn",
            tostring(keep.verdict) .. "/" .. tostring(keep.reason))
        local mat = byRow[9002] or {}
        check("[7] the priced trade good gets an AH verdict, not look",
            mat.verdict == "auction" and has(mat.reason, "AH "),
            tostring(mat.verdict) .. "/" .. tostring(mat.reason))
        local vest = byRow[9003] or {}
        check("[8] the non-upgrade wearable is vendored with the price C_Item reported",
            vest.verdict == "vendor" and has(vest.reason, "55c"),
            tostring(vest.verdict) .. "/" .. tostring(vest.reason))

        -- ================================================================= 9
        -- /fac debug reads the same state: the scan line counts nothing unknown
        -- but the one item C_Item.GetItemInfo does not have yet.
        local ok, text, chat = pcall(ns.Debug.Build)
        check("[9] /fac debug builds over the scanned rows", ok, text)
        text = ok and text or ""
        check("[9] its scan line says unclassified=0 unknownItemInfo=1",
            has(text, "unclassified=0 unknownItemInfo=1"),
            text:match("scan%s*: ([^\n]*)") or "no scan line")
        check("[9] its verdicts line names the real verdicts",
            has(text, "auction 6x 9002") and has(text, "vendor 1x 9003")
            and has(text, "keep 1x 9001"),
            text:match("verdicts%s*: ([^\n]*)") or "no verdicts line")
        -- The `missing:` line keeps working (it reads ns.CallStats()).
        ns.Call({ "Definitely_Not_An_API" })
        local ok2, text2 = pcall(ns.Debug.Build)
        check("[9] the missing: line still prints what was missing",
            ok2 and has(text2, "missing: Definitely_Not_An_API(1x)"),
            ok2 and (text2:match("missing: ([^\n]*)") or "no missing line") or text2)
    end

    -- ================================================================= 11
    -- Positive control: with no item API at all, the SAME scan records the miss
    -- and leaves every row unclassified. This is the state the player's 0.20.0
    -- /fac debug printed, and check [5] above is only meaningful next to it.
    reset()
    do
        override("C_Item", {})          -- namespaced gone; no bare global either
        installWorld(BAGS, true)
        local ns = loadFresh(files)
        local rows = ns.Judge:Verdicts()
        local misses = itemInfoMisses(ns)
        check("[10] with no item API the miss is counted and named",
            #misses == 2 and misses[1]:find("C_Item.GetItemInfo/GetItemInfo", 1, true) ~= nil,
            table.concat(misses, ", "))
        local unclassified = 0
        for _, e in ipairs(ns.Scan:All()) do if e.classID == nil then unclassified = unclassified + 1 end end
        check("[10] ...and every bag item reads unclassified", unclassified == #BAGS[0],
            unclassified .. "/" .. #BAGS[0])
        local _, debugText = pcall(ns.Debug.Build)
        check("[10] ...and /fac debug's missing: line shows it",
            type(debugText) == "string" and has(debugText, "GetItemInfo"),
            tostring(debugText))
    end

    -- ================================================================= 12
    -- The stock harness world (no fixture of this suite) resolves through
    -- C_Item alone: this is what pins harness.lua's stub, so a stub that
    -- invents a bare GetItemInfo again goes red here.
    reset()
    do
        local ns = loadFresh(files)
        local slots = ns.Scan:All()
        local leather
        for _, e in ipairs(slots) do if e.itemID == 2318 then leather = e end end
        check("[11] the stock harness bags read through C_Item: 10 items, leather classified",
            #slots == 10 and leather ~= nil and leather.classID == 7 and leather.subclassID == 6,
            #slots .. "/" .. tostring(leather and leather.classID))
        check("[11] ...with no item-info miss", #itemInfoMisses(ns) == 0,
            table.concat(itemInfoMisses(ns), ", "))
        -- The card's scan-line requirement: a world where every item resolves
        -- has nothing unknown, so /fac debug reports zero in both columns.
        ns.Judge:Verdicts()
        local okD, textD = pcall(ns.Debug.Build)
        check("[11] its scan line says unclassified=0 unknownItemInfo=0 in a fully cached world",
            okD and has(textD, "unclassified=0 unknownItemInfo=0"),
            okD and (textD:match("scan%s*: ([^\n]*)") or "no scan line") or textD)
    end

    -- ================================================================= 13
    -- Both names present: the modern one must win, the legacy one never runs.
    reset()
    do
        local reads = installWorld(BAGS)
        local modern, legacy = reads.info, 0
        override("C_Item.GetItemInfo", function(id)
            modern = modern + 1
            local it = ITEMS[id]
            if not it then return nil end
            return it.name, link(id), it.q, it.ilvl, 1, "x", "x", 1, it.equip or "",
                "icon", 777, it.classID, it.sub, it.bind or 0, 0, 0, false, "modern"
        end)
        override("GetItemInfo", function(id)
            legacy = legacy + 1
            return "LEGACY " .. tostring(id), nil, 9, 999, 1, "x", "x", 1, "",
                "icon", 999, 99, 99, 0, 0, 0, false, "legacy"
        end)
        local ns = loadFresh(files)
        local plate = (function()
            for _, e in ipairs(ns.Scan:All()) do
                if e.itemID == 9001 then return e end
            end
            return {}
        end)()
        check("[12] with both APIs present the namespaced one is used (spy)",
            modern > 0 and legacy == 0, "modern=" .. modern .. " legacy=" .. legacy)
        check("[12] ...and its values are what the row carries",
            plate.sellPrice == 777 and plate.classID == 4 and plate.name == "Worn Plate Chest",
            tostring(plate.sellPrice) .. "/" .. tostring(plate.classID) .. "/" .. tostring(plate.name))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("api16001 failures: " .. failures) end
end

_G.RUN = run
