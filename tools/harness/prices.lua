-- prices.lua -- QM-041 evidence: Auctionator is a FALLBACK price source.
-- The player's report: rows said "No AH price yet" while Auctionator's tooltip
-- showed a price for the same item. CJ stays the source QM's AH maths trusts;
-- Auctionator answers only when CJ has nothing, on the public v1 API first and
-- the database read it wraps second, both pcall-guarded.
--
-- Run after harness.lua (it replaces RUN, so it runs alone):
--   cd tools/harness && node run.js <addonDir> harness.lua prices.lua
--
-- Blocks:
--   [1] PRIORITY: both sources know the item -> CJ wins, CJ's number, row
--       priceSource == "CJ". The two are never blended.
--   [2] FALLBACK: CJ has nothing, Auctionator has 1234c -> verdict auction,
--       "AH 11s 72c (12s 34c ea)", row priceSource == "Auctionator".
--   [3] ACCESS PATH: the public v1 API is asked first with callerID
--       "Facteur"; the direct Database:GetPrice is the fallback when the
--       API is missing, returns nothing, or THROWS. Both throwing = no price,
--       no error.
--   [4] A price of 0, a string, or nil is NOT a price.
--   [5] STALENESS: an Auctionator price older than 7 days says so; a fresh one
--       does not; an unknown age is silent.
--   [6] NO AUCTIONATOR: identical numbers and record shape to before, and the
--       "look" reason names both sources.
--   [7] /fac debug counts the pass by source (cj/auc/none), says which
--       Auctionator KEY answered each price (via=link/id, QM-107) and whether
--       Auctionator's database is readable at all.
--   [8] QM-107: a random-suffix green is priced off ITS Auctionator row
--       ("gr:9850:4" = "of the Owl"), not the plain item's id row. Link first,
--       the id as the fallback, and the record says which key answered.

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

-- Items. 41001 is priced by BOTH sources; the rest only by Auctionator / by
-- neither. All are trade goods (classID 7) so the no-price branch is the
-- "look" one the player reported.
local CJ_ITEM, AUC_ITEM, NONE_ITEM, ZERO_ITEM, STR_ITEM = 41001, 41002, 41003, 41004, 41005
local ME = "Demetrius Ironvale"
local CJ_UNIT = 200000          -- 20g: the number CJ reports for CJ_ITEM

local INFO = {}
for _, id in ipairs({ CJ_ITEM, AUC_ITEM, NONE_ITEM, ZERO_ITEM, STR_ITEM }) do
    INFO[id] = { name = "Mat " .. id, quality = 1, iLvl = 1, classID = 7,
        subclassID = 0, equipLoc = "", sell = 1, class = "Trade Goods", subclass = "Metal & Stone" }
end

local function link(id)
    local d = INFO[id]
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, d and d.name or "?")
end

-- QM-107: the reported item. A random-suffix green (cloth shoulders), and the
-- key Auctionator files it under on Forever: "gr:<id>:<suffixLabel>", where 4 is
-- "of the Owl" in Auctionator's own Data_Forever/Suffixes.lua table.
-- 2263 = the PLAIN mantle's row (the bug's number); 6599 = the "of the Owl" row
-- the player's tooltip showed (65s 99c). The worn shoulder keeps the item OUT of
-- the upgrade branch so it reaches the sell rule, as it does in game.
local SUFFIX_ITEM, WORN_ITEM = 9850, 41100
local SUFFIX_KEY = "gr:9850:4"
INFO[SUFFIX_ITEM] = { name = "Conjurer's Mantle of the Owl", quality = 2, iLvl = 36,
    classID = 4, subclassID = 1, equipLoc = "INVTYPE_SHOULDER", sell = 2394,
    class = "Armor", subclass = "Cloth" }
INFO[WORN_ITEM] = { name = "Worn Mantle", quality = 2, iLvl = 40,
    classID = 4, subclassID = 1, equipLoc = "INVTYPE_SHOULDER", sell = 5000,
    class = "Armor", subclass = "Cloth" }
local SUFFIX_LINK = link(SUFFIX_ITEM)

--- One bag world with the given item ids. CraftersJournal carries ONE listing
--- for CJ_ITEM (20g, scanned 3 hours ago) unless `noCJ` is set.
--- The bag itself is installed separately so a case can change what the player
--- is carrying between two scans (QM-041 block [7]: the per-source counts must
--- follow the bags, not accumulate).
local function installBags(ids)
    local run = ids or {}
    local size = #run
    local slots = {}
    for i, id in ipairs(run) do slots[i] = { id = id, count = 1 } end
    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and size or 0 end,
        GetContainerNumFreeSlots = function(b)
            local free = 0
            if b == 0 then for s = 1, size do if not slots[s] then free = free + 1 end end end
            return free, 0
        end,
        GetContainerItemLink = function(b, s)
            local st = b == 0 and slots[s]
            return st and link(st.id) or nil
        end,
        GetContainerItemInfo = function(b, s)
            local st = b == 0 and slots[s]
            if not st then return nil end
            return { itemID = st.id, stackCount = st.count, quality = 1,
                isBound = false, isLocked = false, hyperlink = link(st.id) }
        end,
        PickupContainerItem = function() return nil end,
    })
end

local function buildWorld(w, chat)
    local now = 1795821523
    installBags(w.items or {})
    override("GetTime", function() return w.now or now end)
    override("time", function() return w.now or now end)
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    override("IsShiftKeyDown", function() return false end)
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end)
    override("UnitName", function() return ME, nil end)
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("UnitFactionGroup", function() return "Alliance", "Alliance" end)
    override("GetZoneText", function() return "Ironforge" end)
    override("GetRealmName", function() return "Forever-Test" end)
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 1 end })
    override("C_Timer", { After = function(delay, fn) if fn then fn() end end })
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
    override("C_Item.GetItemInfo", function(id)
        local d = INFO[id]
        if not d then return nil end
        return d.name, link(id), d.quality, d.iLvl, d.reqLevel or 1, d.class,
            d.subclass, 20, d.equipLoc or "", "icon", d.sell or 0, d.classID,
            d.subclassID, 0
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local d = INFO[id]
        if not d then return nil end
        return id, d.class, d.subclass, d.equipLoc or "", "icon", d.classID, d.subclassID
    end)
    if not w.noCJ then
        override("CraftersJournalDB", { track = {
            ["gm1-Alliance"] = { time = now - 3 * 3600,
                packed = (";%d:1:%d:sig="):format(CJ_ITEM, CJ_UNIT) },
        } })
    end
end

--- A fake Auctionator. `opts.prices` is keyed like its database keys are: the
--- bare item id ("9850") and, on Forever, the random-suffix key
--- ("gr:9850:4" -- Source/Utilities/DBKeyFromLink.lua's IsForever branch).
--- It answers BOTH public v1 readers exactly like v357 does:
---   GetAuctionPriceByItemID  -> Database:GetPrice(tostring(id))
---   GetAuctionPriceByItemLink -> the dbKeys walk (GetFirstPrice): the FIRST of
---     `opts.linkKeys[link]` (default: the bare id parsed out of the link) whose
---     `prices` entry is non-nil. 0 counts as non-nil there, as it does in
---     Auctionator (`if price then return price end`).
--- Counters prove which path was taken.
---   opts.api = false       no public API table at all
---   opts.noLinkAPI = true  the v1 table without GetAuctionPriceByItemLink
---   opts.apiThrow = true   the id API errors (ComposeError style)
---   opts.linkThrow = true  the link API errors
---   opts.dbThrow = true    Database:GetPrice errors
---   opts.ageThrow = true   Database:GetPriceAge errors
---   opts.utils = false     no Utilities.DBKeyFromLink (no age key for a link)
---   opts.deferKeys = true  DBKeyFromLink answers ASYNCHRONOUSLY (item not cached)
local function fakeAuctionator(opts)
    opts = opts or {}
    local a = { calls = { api = 0, db = 0, age = 0, link = 0 } }
    local prices = opts.prices or {}
    local ages = opts.ages or {}

    --- The dbKeys Auctionator would walk for this link, in its order.
    local function keysFor(itemLink)
        local explicit = opts.linkKeys and opts.linkKeys[itemLink]
        if explicit then return explicit end
        local id = tostring(itemLink):match("Hitem:(%d+)") or tostring(itemLink):match("^item:(%d+)")
        return id and { id } or {}
    end

    a.Database = {
        GetPrice = function(self, key)
            a.calls.db = a.calls.db + 1
            a.lastKey = key
            if opts.dbThrow then error("db boom") end
            return prices[key]
        end,
        GetPriceAge = function(self, key)
            a.calls.age = a.calls.age + 1
            a.lastAgeKey = key
            if opts.ageThrow then error("age boom") end
            return ages[key]
        end,
    }
    if opts.api ~= false then
        a.API = { v1 = {
            GetAuctionPriceByItemID = function(callerID, itemID)
                a.calls.api = a.calls.api + 1
                a.lastCaller = callerID
                if opts.apiThrow then error("api boom") end
                if type(itemID) ~= "number" then
                    error("Contact the maintainer of " .. tostring(callerID))
                end
                return prices[tostring(itemID)]
            end,
        } }
        if not opts.noLinkAPI then
            a.API.v1.GetAuctionPriceByItemLink = function(callerID, itemLink)
                a.calls.link = a.calls.link + 1
                a.lastCaller = callerID
                a.lastLink = itemLink
                if opts.linkThrow then error("link boom") end
                if type(itemLink) ~= "string" then
                    error("Contact the maintainer of " .. tostring(callerID))
                end
                for _, key in ipairs(keysFor(itemLink)) do
                    if prices[key] ~= nil then return prices[key] end
                end
                return nil
            end
        end
    end
    if opts.utils ~= false then
        a.Utilities = { DBKeyFromLink = function(itemLink, callback)
            if opts.deferKeys then return end
            callback(keysFor(itemLink))
        end }
    end
    return a
end

local function rowsFor(rows, id)
    local list = {}
    for _, r in ipairs(rows or {}) do
        if type(r.entry) == "table" and r.entry.itemID == id then list[#list + 1] = r end
    end
    return list
end

--- Quote under pcall: a mutant that drops a guard must end in a named FAIL, not
--- in "RUN error" with no FAIL line at all.
local function quoteOf(ns, id)
    local ok, quote = pcall(ns.Prices.Quote, id)
    if not ok then return nil, tostring(quote) end
    return quote
end

--- The same, WITH the row's own item link: the path every bag row takes
--- (Prices:Compare passes entry.link). QM-107.
local function quoteWith(ns, id, itemLink)
    local ok, quote = pcall(ns.Prices.Quote, id, itemLink)
    if not ok then return nil, tostring(quote) end
    return quote
end

local function run(files)

-- ====================================================================== 1
-- PRIORITY: CJ wins whenever it has the item, and its number is the one used.
do
    reset()
    local chat = {}
    buildWorld({ items = { CJ_ITEM } }, chat)
    local auc = fakeAuctionator({ prices = { [tostring(CJ_ITEM)] = 1234 },
        ages = { [tostring(CJ_ITEM)] = 9 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local rows = ns.Judge:Verdicts()
    local row = rowsFor(rows, CJ_ITEM)[1] or {}
    check("[1] both sources know the item -> the row is auction",
        row.verdict == "auction", tostring(row.verdict))
    check("[1] CJ wins: the row's priceSource is CJ, not Auctionator",
        row.priceSource == "CJ", tostring(row.priceSource))
    -- 20g * 0.95 = 19g net, unit 20g. Auctionator's 1234c is never blended in.
    check("[1] the value is CJ's number (AH 19g 0s, 20g 0s ea), not Auctionator's",
        row.reason == "AH 19g 0s (20g 0s ea, 3h)", tostring(row.reason))
    check("[1] Auctionator was never asked once CJ answered",
        auc.calls.api == 0 and auc.calls.db == 0,
        ("api=%d db=%d"):format(auc.calls.api, auc.calls.db))
    check("[1] Prices.Unit still reads CJ's unit price",
        ns.Prices.Unit(CJ_ITEM) == CJ_UNIT, tostring(ns.Prices.Unit(CJ_ITEM)))
end

-- ====================================================================== 2
-- FALLBACK: CJ has nothing, Auctionator answers, row says where it came from.
do
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM } }, chat)   -- CJ scan has only CJ_ITEM
    local auc = fakeAuctionator({ prices = { [tostring(AUC_ITEM)] = 1234 },
        ages = { [tostring(AUC_ITEM)] = 3 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local rows = ns.Judge:Verdicts()
    local row = rowsFor(rows, AUC_ITEM)[1] or {}
    -- floor(1234 * 1 * 0.95) = 1172 -> 11s 72c net; the unit is shown beside it.
    check("[2] a CJ-less item Auctionator prices becomes auction",
        row.verdict == "auction", tostring(row.verdict) .. "/" .. tostring(row.reason))
    check("[2] its row carries priceSource == Auctionator",
        row.priceSource == "Auctionator", tostring(row.priceSource))
    check("[2] reason: net first, then the unit buyout -- 'AH 11s 72c (12s 34c ea)'",
        row.reason == "AH 11s 72c (12s 34c ea)", tostring(row.reason))
    check("[2] the unit is exactly the number Auctionator returned",
        ns.Prices.Unit(AUC_ITEM) == 1234, tostring(ns.Prices.Unit(AUC_ITEM)))
    local quote = quoteOf(ns, AUC_ITEM)
    check("[2] the price record names its source and carries the age in days",
        type(quote) == "table" and quote.unit == 1234 and quote.source == "Auctionator"
        and quote.ageDays == 3,
        quote and (tostring(quote.unit) .. "/" .. tostring(quote.source) .. "/" .. tostring(quote.ageDays)))
end

-- ====================================================================== 3
-- ACCESS PATH: API first (with the addon name as callerID), the database read
-- second, everything pcall-guarded.
do
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM } }, chat)
    local auc = fakeAuctionator({ prices = { [tostring(AUC_ITEM)] = 4321 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local quote = quoteOf(ns, AUC_ITEM)
    check("[3] the public v1 API is the path that answers",
        type(quote) == "table" and quote.unit == 4321, quote and tostring(quote.unit))
    check("[3] the API was called once, with callerID 'Facteur'",
        auc.calls.api == 1 and auc.lastCaller == "Facteur",
        ("api=%d caller=%s"):format(auc.calls.api, tostring(auc.lastCaller)))
    check("[3] the direct database read was not needed",
        auc.calls.db == 0, tostring(auc.calls.db))
end

do   -- no public API (an older/shaved Auctionator): the database read answers
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM } }, chat)
    local auc = fakeAuctionator({ api = false, prices = { [tostring(AUC_ITEM)] = 4321 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local quote = quoteOf(ns, AUC_ITEM)
    check("[3] without a public API the Database:GetPrice fallback answers",
        type(quote) == "table" and quote.unit == 4321 and quote.source == "Auctionator",
        quote and tostring(quote.unit))
    check("[3] it read the item under its string id (tostring(itemID))",
        auc.lastKey == tostring(AUC_ITEM), tostring(auc.lastKey))
end

do   -- the API throws: the database read still answers, nothing propagates
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM } }, chat)
    local auc = fakeAuctionator({ apiThrow = true, prices = { [tostring(AUC_ITEM)] = 4321 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local ok, quote = pcall(ns.Prices.Quote, AUC_ITEM)
    check("[3] a public API that throws is swallowed and the database answers",
        ok and type(quote) == "table" and quote.unit == 4321, tostring(quote))
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[3] a throwing accessor never errors the judge (the row is still auction)",
        row.verdict == "auction", tostring(row.verdict))
end

do   -- BOTH accessors throw: silently "no price", no partial number
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM } }, chat)
    local auc = fakeAuctionator({ apiThrow = true, dbThrow = true })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local ok, quote = pcall(ns.Prices.Quote, AUC_ITEM)
    check("[3] both accessors throwing = no price (no partial number, no error)",
        ok and quote == nil, tostring(quote))
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[3] the reagent row still routes to the AH, saying it has no price",
        row.verdict == "auction" and row.reason == "reagent -> AH (no price yet)",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
end

do   -- the age read throwing only costs the age, never the price
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM } }, chat)
    local auc = fakeAuctionator({ ageThrow = true,
        prices = { [tostring(AUC_ITEM)] = 1234 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local quote = quoteOf(ns, AUC_ITEM)
    check("[3] a throwing age read leaves the price standing and says no age",
        type(quote) == "table" and quote.unit == 1234 and quote.ageDays == nil,
        quote and tostring(quote.ageDays))
end

-- ====================================================================== 4
-- 0 / "1234" / nil are not prices.
do
    reset()
    local chat = {}
    buildWorld({ items = { ZERO_ITEM, STR_ITEM, NONE_ITEM } }, chat)
    local auc = fakeAuctionator({ prices = {
        [tostring(ZERO_ITEM)] = 0,
        [tostring(STR_ITEM)] = "1234",
        -- NONE_ITEM: absent from both tables
    } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    for _, case in ipairs({ { ZERO_ITEM, "0" }, { STR_ITEM, '"1234"' }, { NONE_ITEM, "nil" } }) do
        local id, label = case[1], case[2]
        local ok, quote = pcall(ns.Prices.Quote, id)
        check(("[4] GetPrice returning %s is not a price"):format(label),
            ok and quote == nil, tostring(quote))
        local row = rowsFor(ns.Judge:Verdicts(), id)[1] or {}
        check(("[4]   ... the %s item is an AH row with no AH number"):format(label),
            row.verdict == "auction" and row.reason == "reagent -> AH (no price yet)",
            tostring(row.verdict) .. "/" .. tostring(row.reason))
    end
end

-- ====================================================================== 5
-- STALENESS: an Auctionator price older than 7 days says its age.
do
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM } }, chat)
    local auc = fakeAuctionator({ prices = { [tostring(AUC_ITEM)] = 1234 },
        ages = { [tostring(AUC_ITEM)] = 9 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[5] a 9-day-old Auctionator price shows its age",
        row.reason == "AH 11s 72c (12s 34c ea, 9d old)", tostring(row.reason))
end

do   -- fresh: inside a week, the reason is unchanged
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM } }, chat)
    local auc = fakeAuctionator({ prices = { [tostring(AUC_ITEM)] = 1234 },
        ages = { [tostring(AUC_ITEM)] = 3 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[5] a 3-day-old price reads exactly like a fresh one (no age tail)",
        row.reason == "AH 11s 72c (12s 34c ea)" and not has(row.reason, "old"),
        tostring(row.reason))
end

do   -- exactly 7 days: still inside the week (only OLDER says its age)
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM } }, chat)
    local auc = fakeAuctionator({ prices = { [tostring(AUC_ITEM)] = 1234 },
        ages = { [tostring(AUC_ITEM)] = 7 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[5] exactly 7 days is not yet 'old'",
        row.reason == "AH 11s 72c (12s 34c ea)", tostring(row.reason))
end

do   -- unknown age: no tail, no error
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM } }, chat)
    local auc = fakeAuctionator({ prices = { [tostring(AUC_ITEM)] = 1234 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[5] an unknown age adds nothing and does not throw",
        row.reason == "AH 11s 72c (12s 34c ea)", tostring(row.reason))
end

-- ====================================================================== 6
-- NO AUCTIONATOR: byte-identical to the pre-QM-041 behaviour.
do
    reset()
    local chat = {}
    buildWorld({ items = { CJ_ITEM, AUC_ITEM } }, chat)
    override("Auctionator", nil)
    local ns = loadFresh(files)
    local rows = ns.Judge:Verdicts()
    local cjRow = rowsFor(rows, CJ_ITEM)[1] or {}
    check("[6] no Auctionator: the CJ row keeps its number and its source",
        cjRow.verdict == "auction" and cjRow.reason == "AH 19g 0s (20g 0s ea, 3h)"
        and cjRow.priceSource == "CJ",
        tostring(cjRow.verdict) .. "/" .. tostring(cjRow.reason) .. "/" .. tostring(cjRow.priceSource))
    local noneRow = rowsFor(rows, AUC_ITEM)[1] or {}
    check("[6] no Auctionator: an unpriced reagent is AH, and the reason says no price yet",
        noneRow.verdict == "auction" and noneRow.reason == "reagent -> AH (no price yet)"
        and noneRow.to == nil,
        tostring(noneRow.verdict) .. "/" .. tostring(noneRow.reason))
    check("[6] no Auctionator: no price record at all",
        quoteOf(ns, AUC_ITEM) == nil, tostring(quoteOf(ns, AUC_ITEM)))
    local status = ns.Prices.Status()
    check("[6] no Auctionator: the dump says it is not readable",
        status.auctionator == false, tostring(status.auctionator))
end

-- ====================================================================== 7
-- /fac debug: per-source counts over the last judged pass.
do
    reset()
    local chat = {}
    buildWorld({ items = { CJ_ITEM, AUC_ITEM, NONE_ITEM } }, chat)
    local auc = fakeAuctionator({ prices = { [tostring(AUC_ITEM)] = 1234 },
        ages = { [tostring(AUC_ITEM)] = 3 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    ns.Judge:Verdicts()
    local status = ns.Prices.Status()
    check("[7] Status counts the pass by source: cj=1 auc=1 none=1",
        status.cj == 1 and status.auc == 1 and status.none == 1,
        ("cj=%s auc=%s none=%s"):format(tostring(status.cj), tostring(status.auc), tostring(status.none)))
    check("[7] the one Auctionator price answered through the LINK key",
        status.viaLink == 1 and status.viaID == 0,
        ("via=link:%s id:%s"):format(tostring(status.viaLink), tostring(status.viaID)))
    check("[7] Status reports Auctionator as readable", status.auctionator == true,
        tostring(status.auctionator))
    local ok, text = pcall(ns.Debug.Build)
    check("[7] the debug prices line carries the counts, the key split and the auctionator flag",
        ok and has(text, "prices     : source=CraftersJournal entries=1 cj=1 auc=1 none=1 via=link:1 id:0 auctionator=yes"),
        ok and tostring(text:match("prices     : ([^\n]*)")) or tostring(text))
    -- A second pass counts the bags AS THEY ARE NOW: the tally is per pass, not a
    -- running total, so an item that left the bag stops being counted.
    installBags({ CJ_ITEM })
    ns.Judge:Verdicts()
    local again = ns.Prices.Status()
    check("[7] a second pass counts the new bags only (the one item left is CJ)",
        again.cj == 1 and again.auc == 0 and again.none == 0,
        ("cj=%s auc=%s none=%s"):format(tostring(again.cj), tostring(again.auc), tostring(again.none)))
    check("[7] ...and the via split resets with it (no Auctionator answer left)",
        again.viaLink == 0 and again.viaID == 0,
        ("via=link:%s id:%s"):format(tostring(again.viaLink), tostring(again.viaID)))
end

-- ====================================================================== 8
-- QM-107: a random-suffix green is priced off ITS Auctionator row.
-- A world a priest can actually sell from: cloth shoulders in the bag, a better
-- shoulder worn, so the item is not an upgrade and reaches the sell rule.
local function suffixWorld()
    local chat = {}
    buildWorld({ items = { SUFFIX_ITEM } }, chat)
    override("UnitClass", function() return "Priest", "PRIEST" end)
    override("GetInventoryItemLink", function() return link(WORN_ITEM) end)
    return chat
end

do   -- the row has its link: the suffix row answers (65s 99c), and it is an AH row
    reset()
    suffixWorld()
    local auc = fakeAuctionator({
        prices = { ["9850"] = 2263, [SUFFIX_KEY] = 6599 },
        ages = { ["9850"] = 9, [SUFFIX_KEY] = 2 },
        linkKeys = { [SUFFIX_LINK] = { SUFFIX_KEY, "9850" } },
    })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local rows = ns.Judge:Verdicts()
    local row = rowsFor(rows, SUFFIX_ITEM)[1] or {}
    check("[8] the suffix green is auction, not vendor", row.verdict == "auction",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
    -- floor(6599 * 0.95) = 6269 -> 62s 69c net, 65s 99c ea. The exact string also
    -- proves the AGE came off the suffix row (2d, silent) and not the plain one
    -- (9d, which would print ", 9d old").
    check("[8] the reason names the SUFFIX net 62s 69c and the suffix unit 65s 99c ea",
        row.reason == "AH 62s 69c (65s 99c ea)", tostring(row.reason))
    check("[8] the row still says priceSource Auctionator", row.priceSource == "Auctionator",
        tostring(row.priceSource))
    check("[8] the link reader is the one that was asked, with callerID 'Facteur'",
        auc.calls.link >= 1 and auc.lastCaller == "Facteur",
        ("link=%d caller=%s"):format(auc.calls.link, tostring(auc.lastCaller)))
    local quote = quoteWith(ns, SUFFIX_ITEM, SUFFIX_LINK)
    check("[8] the price record says the LINK key answered: 65s 99c, age off the suffix row",
        type(quote) == "table" and quote.unit == 6599 and quote.via == "link"
        and quote.source == "Auctionator" and quote.ageDays == 2,
        quote and ("%s/%s/age=%s"):format(tostring(quote.unit), tostring(quote.via), tostring(quote.ageDays)))
    local tried = ns.Prices.TriedText(SUFFIX_ITEM, SUFFIX_LINK)
    check("[8] TriedText quotes the number the verdict used, not the plain item's",
        has(tried, "Auctionator 65s 99c") and not has(tried, "22s 63c"), tried)
end

do   -- no link at all: the bare id row still prices it (the fallback never dies)
    reset()
    buildWorld({ items = {} }, {})
    local auc = fakeAuctionator({
        prices = { ["9850"] = 2263, [SUFFIX_KEY] = 6599 },
        linkKeys = { [SUFFIX_LINK] = { SUFFIX_KEY, "9850" } },
    })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local quote = quoteOf(ns, SUFFIX_ITEM)                 -- no link passed: the id path
    check("[8] without a link the bare id row still prices it (22s 63c)",
        type(quote) == "table" and quote.unit == 2263 and quote.source == "Auctionator",
        type(quote) == "table" and tostring(quote.unit) or tostring(quote))
    check("[8] ...and the record says the ID key answered", type(quote) == "table" and quote.via == "id",
        type(quote) == "table" and tostring(quote.via) or tostring(quote))
    local tried = ns.Prices.TriedText(SUFFIX_ITEM)
    check("[8] no crash on the no-link path: TriedText answers with the same number",
        has(tried, "Auctionator 22s 63c"), tried)
end

do   -- an Auctionator with no v1 link reader: the id path, i.e. the report's vendor row
    reset()
    suffixWorld()
    local auc = fakeAuctionator({ noLinkAPI = true,
        prices = { ["9850"] = 2263, [SUFFIX_KEY] = 6599 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), SUFFIX_ITEM)[1] or {}
    -- 2263 * 0.95 = 2149 net < 2 x 2394 vendor: the thin margin the player saw.
    check("[8] no link reader -> the id row, and the report's vendor sentence is unchanged",
        row.verdict == "vendor" and row.reason == "Vendor 23s 94c (AH 21s 49c)",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
    local status = ns.Prices.Status()
    check("[8] the dump counts that answer as the ID key (via=link:0 id:1)",
        status.viaLink == 0 and status.viaID == 1,
        ("via=link:%s id:%s"):format(tostring(status.viaLink), tostring(status.viaID)))
end

do   -- unsuffixed item: its link walk returns the bare key, so nothing moves
    reset()
    buildWorld({ items = { AUC_ITEM } }, {})
    local auc = fakeAuctionator({ prices = { [tostring(AUC_ITEM)] = 1234 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local byLink = quoteWith(ns, AUC_ITEM, link(AUC_ITEM))
    local byID = quoteOf(ns, AUC_ITEM)
    check("[8] an unsuffixed item prices identically through the link (bare key) and the id",
        type(byLink) == "table" and type(byID) == "table"
        and byLink.unit == byID.unit and byLink.unit == 1234,
        tostring(byLink and byLink.unit) .. "/" .. tostring(byID and byID.unit))
    check("[8] ...the link record says via=link, the id record says via=id",
        type(byLink) == "table" and type(byID) == "table"
        and byLink.via == "link" and byID.via == "id",
        tostring(byLink and byLink.via) .. "/" .. tostring(byID and byID.via))
end

do   -- a link reader that throws: the id path still answers, nothing propagates
    reset()
    buildWorld({ items = {} }, {})
    local auc = fakeAuctionator({ linkThrow = true, prices = { ["9850"] = 2263 } })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local quote = quoteWith(ns, SUFFIX_ITEM, SUFFIX_LINK)
    check("[8] a link reader that throws falls through to the id (22s 63c, via=id)",
        type(quote) == "table" and quote.unit == 2263 and quote.via == "id",
        type(quote) == "table" and (tostring(quote.unit) .. "/" .. tostring(quote.via)) or tostring(quote))
end

do   -- the suffix row is seeded but unscanned (0): no price, and NOT the plain row's
    reset()
    buildWorld({ items = {} }, {})
    local auc = fakeAuctionator({
        prices = { ["9850"] = 2263, [SUFFIX_KEY] = 0 },
        linkKeys = { [SUFFIX_LINK] = { SUFFIX_KEY, "9850" } },
    })
    override("Auctionator", auc)
    local ns = loadFresh(files)
    local quote = quoteWith(ns, SUFFIX_ITEM, SUFFIX_LINK)
    check("[8] a seeded 0 on the suffix row is 'no price', never the plain item's 22s 63c",
        quote == nil, tostring(quote and quote.unit))
end

out(("\n%d passed, %d failure(s)"):format(passes, failures))

end

RUN = run
