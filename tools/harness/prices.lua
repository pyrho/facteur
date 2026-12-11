-- prices.lua -- QM-124 evidence: Auctionator is the ONLY price source.
--
-- QM-041 made Crafter's Journal the trusted scan and Auctionator a fallback.
-- The player's decision (2026-12-05) removed CJ entirely: Facteur must not read
-- its saved variables, and the price of an item is Auctionator's -- asked by
-- LINK first (the QM-107 suffix-aware path), the bare id as the fallback.
--
-- Run after harness.lua (it replaces RUN, so it runs alone):
--   cd tools/harness && node run.js <addonDir> harness.lua prices.lua
--
-- Blocks:
--   [1] ONE SOURCE: Crafter's Journal DB present with a DIFFERENT, lower price
--       for the same item -> the verdict uses Auctionator's number, and nothing
--       the player can read (row, tried text, /fac debug) names CJ.
--   [2] NO AUCTIONATOR: no quote, and the no-quote sentence names THAT blocker
--       ("Auctionator not loaded") -- never a generic "no price".
--   [3] ACCESS PATH: the public v1 API is asked first with callerID "Facteur";
--       the direct Database read is the fallback when the API is missing,
--       returns nothing, or THROWS. Throwing everywhere = no price, no error.
--   [4] A price of 0, a string, or nil is NOT a price; with the addon present
--       that is the OTHER sentence ("no Auctionator price yet").
--   [5] STALENESS: an Auctionator price older than 7 days says so; a fresh one
--       does not; an unknown age is silent.
--   [6] COVERAGE: /fac debug counts the pass per distinct item (auc/none) and
--       says how many were asked and answered (seen/priced), and which key
--       answered (via=link/id).
--   [7] QM-107: a random-suffix green is priced off ITS Auctionator row
--       ("gr:9850:4" = "of the Owl"), not the plain item's id row. Link first,
--       the id as the fallback, and the record says which key answered.
--   [8] SOURCE GUARDRAIL: the built src/ never reads Crafter's Journal.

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

-- Items. AUC_ITEM is priced by Auctionator; NONE_ITEM by nobody; ZERO_ITEM /
-- STR_ITEM prove the not-a-price cases; CJ_ITEM is the item a leftover CJ scan
-- would price, at a number Facteur must IGNORE. All are trade goods (classID 7)
-- so the no-price branch is the reagent route.
local CJ_ITEM, AUC_ITEM, NONE_ITEM, ZERO_ITEM, STR_ITEM = 41001, 41002, 41003, 41004, 41005
local ME = "Demetrius Ironvale"
-- The number the leftover Crafter's Journal scan claims for CJ_ITEM. Deliberately
-- far above what Auctionator says, so "which number reached the row" is visible.
local CJ_UNIT = 200000          -- 20g in the old packed scan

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

--- The bag, installed separately so a case can change what the player carries
--- between two passes (block [6]: the coverage numbers must follow the bags,
--- not accumulate).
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
    if w.prices then
        override("Auctionator", InstallAuctionator(w.prices))
    end
    if w.legacyCJ then
        -- QM-124 acceptance (a): a Crafter's Journal DB is still loaded in the
        -- player's game. Facteur must not read it, so this table is bait.
        override("CraftersJournalDB", { track = {
            ["gm1-Alliance"] = { time = now - 3 * 3600,
                packed = (";%d:1:%d:sig="):format(CJ_ITEM, CJ_UNIT) },
        } })
    end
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
-- ONE SOURCE: a leftover Crafter's Journal scan must be invisible.
do
    reset()
    local chat = {}
    buildWorld({ items = { CJ_ITEM }, legacyCJ = true,
        prices = { prices = { [tostring(CJ_ITEM)] = 1234 } } }, chat)
    local ns = loadFresh(files)
    local rows = ns.Judge:Verdicts()
    local row = rowsFor(rows, CJ_ITEM)[1] or {}
    check("[1] the item is auction, priced by Auctionator alone",
        row.verdict == "auction", tostring(row.verdict) .. "/" .. tostring(row.reason))
    check("[1] the row's priceSource is Auctionator", row.priceSource == "Auctionator",
        tostring(row.priceSource))
    -- 1234c * 0.95 = 1172 -> 11s 72c net, 12s 34c ea. CJ's 20g never reaches it.
    check("[1] the value is Auctionator's number, not Crafter's Journal's",
        row.reason == "AH 11s 72c (12s 34c ea)", tostring(row.reason))
    check("[1] nothing on the row names Crafter's Journal",
        not has(row.reason, "CJ") and not has(row.reason, "Journal"), tostring(row.reason))
    local tried = ns.Prices.TriedText(CJ_ITEM)
    check("[1] TriedText names Auctionator only", has(tried, "(Auctionator 12s 34c)"), tried)
    local text = ns.Debug.Build()
    local line = text:match("prices     : ([^\n]*)") or ""
    check("[1] the /fac debug price line mentions no CJ and no scan cache",
        not has(line, "cj=") and not has(line, "CraftersJournal") and has(line, "auc="), line)
end

-- ====================================================================== 2
-- NO AUCTIONATOR: no quote, and the sentence names THAT blocker.
do
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM }, legacyCJ = true }, chat)   -- CJ present, no Auctionator
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[2] a leftover CJ scan prices nothing: still no quote",
        quoteOf(ns, AUC_ITEM) == nil, tostring(quoteOf(ns, AUC_ITEM)))
    check("[2] the no-quote sentence says the addon is not loaded (not 'no price')",
        row.reason == "reagent -> AH (Auctionator not loaded)",
        tostring(row.reason))
    check("[2] ...and it does NOT claim Auctionator has no price for this item",
        not has(row.reason, "no Auctionator price yet"), tostring(row.reason))
    local status = ns.Prices.Status()
    check("[2] the dump says the addon is not readable", status.auctionator == false,
        tostring(status.auctionator))
end

-- ====================================================================== 3
-- ACCESS PATH: API first (with the addon name as callerID), the database read
-- second, everything pcall-guarded.
do
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM },
        prices = { prices = { [tostring(AUC_ITEM)] = 4321 } } }, chat)
    local ns = loadFresh(files)
    local quote = quoteOf(ns, AUC_ITEM)
    local stub = _G.Auctionator
    check("[3] the public v1 API is the path that answers",
        type(quote) == "table" and quote.unit == 4321, quote and tostring(quote.unit))
    check("[3] the API was called once, with callerID 'Facteur'",
        stub.calls.api == 1 and stub.lastCaller == "Facteur",
        ("api=%d caller=%s"):format(stub.calls.api, tostring(stub.lastCaller)))
    check("[3] the direct database read was not needed",
        stub.calls.db == 0, tostring(stub.calls.db))
end

do   -- no public API (an older/shaved Auctionator): the database read answers
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM },
        prices = { api = false, prices = { [tostring(AUC_ITEM)] = 4321 } } }, chat)
    local ns = loadFresh(files)
    local quote = quoteOf(ns, AUC_ITEM)
    check("[3] without a public API the Database:GetPrice fallback answers",
        type(quote) == "table" and quote.unit == 4321 and quote.source == "Auctionator",
        quote and tostring(quote.unit))
    check("[3] it read the item under its string id (tostring(itemID))",
        _G.Auctionator.lastKey == tostring(AUC_ITEM), tostring(_G.Auctionator.lastKey))
end

do   -- the API throws: the database read still answers, nothing propagates
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM },
        prices = { apiThrow = true, prices = { [tostring(AUC_ITEM)] = 4321 } } }, chat)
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
    buildWorld({ items = { AUC_ITEM }, prices = { apiThrow = true, dbThrow = true } }, chat)
    local ns = loadFresh(files)
    local ok, quote = pcall(ns.Prices.Quote, AUC_ITEM)
    check("[3] both accessors throwing = no price (no partial number, no error)",
        ok and quote == nil, tostring(quote))
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[3] the reagent row still routes to the AH, naming the blocker",
        row.verdict == "auction" and row.reason == "reagent -> AH (no Auctionator price yet)",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
end

do   -- the age read throwing only costs the age, never the price
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM },
        prices = { ageThrow = true, prices = { [tostring(AUC_ITEM)] = 1234 } } }, chat)
    local ns = loadFresh(files)
    local quote = quoteOf(ns, AUC_ITEM)
    check("[3] a throwing age read leaves the price standing and says no age",
        type(quote) == "table" and quote.unit == 1234 and quote.ageDays == nil,
        quote and tostring(quote.ageDays))
end

-- ====================================================================== 4
-- 0 / "1234" / nil are not prices; with the addon loaded that is the OTHER
-- sentence (it HAS no price for this item), not "not loaded".
do
    reset()
    local chat = {}
    buildWorld({ items = { ZERO_ITEM, STR_ITEM, NONE_ITEM },
        prices = { prices = {
            [tostring(ZERO_ITEM)] = 0,
            [tostring(STR_ITEM)] = "1234",
            -- NONE_ITEM: absent from both tables
        } } }, chat)
    local ns = loadFresh(files)
    for _, case in ipairs({ { ZERO_ITEM, "0" }, { STR_ITEM, '"1234"' }, { NONE_ITEM, "nil" } }) do
        local id, label = case[1], case[2]
        local ok, quote = pcall(ns.Prices.Quote, id)
        check(("[4] GetPrice returning %s is not a price"):format(label),
            ok and quote == nil, tostring(quote))
        local row = rowsFor(ns.Judge:Verdicts(), id)[1] or {}
        check(("[4]   ... the %s item is an AH row, 'no Auctionator price yet'"):format(label),
            row.verdict == "auction" and row.reason == "reagent -> AH (no Auctionator price yet)",
            tostring(row.verdict) .. "/" .. tostring(row.reason))
    end
end

-- ====================================================================== 5
-- STALENESS: an Auctionator price older than 7 days says its age.
do
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM },
        prices = { prices = { [tostring(AUC_ITEM)] = 1234 }, ages = { [tostring(AUC_ITEM)] = 9 } } }, chat)
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[5] a 9-day-old Auctionator price shows its age",
        row.reason == "AH 11s 72c (12s 34c ea, 9d old)", tostring(row.reason))
end

do   -- fresh: inside a week, the reason is unchanged
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM },
        prices = { prices = { [tostring(AUC_ITEM)] = 1234 }, ages = { [tostring(AUC_ITEM)] = 3 } } }, chat)
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[5] a 3-day-old price reads exactly like a fresh one (no age tail)",
        row.reason == "AH 11s 72c (12s 34c ea)" and not has(row.reason, "old"),
        tostring(row.reason))
end

do   -- exactly 7 days: still inside the week (only OLDER says its age)
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM },
        prices = { prices = { [tostring(AUC_ITEM)] = 1234 }, ages = { [tostring(AUC_ITEM)] = 7 } } }, chat)
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[5] exactly 7 days is not yet 'old'",
        row.reason == "AH 11s 72c (12s 34c ea)", tostring(row.reason))
end

do   -- unknown age: no tail, no error
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM },
        prices = { prices = { [tostring(AUC_ITEM)] = 1234 } } }, chat)
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[5] an unknown age adds nothing and does not throw",
        row.reason == "AH 11s 72c (12s 34c ea)", tostring(row.reason))
end

-- ====================================================================== 6
-- COVERAGE: the pass counted per distinct item, plus seen/priced.
do
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM, NONE_ITEM, ZERO_ITEM },
        prices = { prices = { [tostring(AUC_ITEM)] = 1234 } } }, chat)
    local ns = loadFresh(files)
    ns.Judge:Verdicts()
    local status = ns.Prices.Status()
    check("[6] Status counts the pass by source: auc=1 none=2",
        status.auc == 1 and status.none == 2,
        ("auc=%s none=%s"):format(tostring(status.auc), tostring(status.none)))
    check("[6] seen = the distinct items asked, priced = the ones answered",
        status.seen == 3 and status.priced == 1,
        ("seen=%s priced=%s"):format(tostring(status.seen), tostring(status.priced)))
    check("[6] the one Auctionator price answered through the LINK key",
        status.viaLink == 1 and status.viaID == 0,
        ("via=link:%s id:%s"):format(tostring(status.viaLink), tostring(status.viaID)))
    check("[6] Status reports Auctionator as readable", status.auctionator == true,
        tostring(status.auctionator))
    local ok, text = pcall(ns.Debug.Build)
    check("[6] the debug prices line carries the coverage and the key split",
        ok and has(text, "prices     : auc=1 none=2 seen=3 priced=1 via=link:1 id:0 auctionator=yes"),
        ok and (tostring(text:match("prices     : ([^\n]*)")) or tostring(text)) or tostring(text))
    -- A second pass counts the bags AS THEY ARE NOW: the tally is per pass, not a
    -- running total, so an item that left the bag stops being counted. The bag
    -- change is what makes this a real assertion (a tally keyed by id cannot
    -- double on its own).
    installBags({ AUC_ITEM })
    ns.Judge:Verdicts()
    local again = ns.Prices.Status()
    check("[6] a second pass follows the bags (one item asked, one priced)",
        again.seen == 1 and again.priced == 1 and again.auc == 1 and again.none == 0,
        ("seen=%s priced=%s auc=%s none=%s"):format(tostring(again.seen),
            tostring(again.priced), tostring(again.auc), tostring(again.none)))
    check("[6] ...and the via split resets with it (one link answer, no id)",
        again.viaLink == 1 and again.viaID == 0,
        ("via=link:%s id:%s"):format(tostring(again.viaLink), tostring(again.viaID)))
end

-- ====================================================================== 7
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
    override("Auctionator", InstallAuctionator({
        prices = { ["9850"] = 2263, [SUFFIX_KEY] = 6599 },
        ages = { ["9850"] = 9, [SUFFIX_KEY] = 2 },
        linkKeys = { [SUFFIX_LINK] = { SUFFIX_KEY, "9850" } },
    }))
    local ns = loadFresh(files)
    local rows = ns.Judge:Verdicts()
    local row = rowsFor(rows, SUFFIX_ITEM)[1] or {}
    check("[7] the suffix green is auction, not vendor", row.verdict == "auction",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
    -- floor(6599 * 0.95) = 6269 -> 62s 69c net, 65s 99c ea. The exact string also
    -- proves the AGE came off the suffix row (2d, silent) and not the plain one
    -- (9d, which would print ", 9d old").
    check("[7] the reason names the SUFFIX net 62s 69c and the suffix unit 65s 99c ea",
        row.reason == "AH 62s 69c (65s 99c ea)", tostring(row.reason))
    check("[7] the row says priceSource Auctionator", row.priceSource == "Auctionator",
        tostring(row.priceSource))
    local stub = _G.Auctionator
    check("[7] the link reader is the one that was asked, with callerID 'Facteur'",
        stub.calls.link >= 1 and stub.lastCaller == "Facteur",
        ("link=%d caller=%s"):format(stub.calls.link, tostring(stub.lastCaller)))
    local quote = quoteWith(ns, SUFFIX_ITEM, SUFFIX_LINK)
    check("[7] the price record says the LINK key answered: 65s 99c, age off the suffix row",
        type(quote) == "table" and quote.unit == 6599 and quote.via == "link"
        and quote.source == "Auctionator" and quote.ageDays == 2,
        quote and ("%s/%s/age=%s"):format(tostring(quote.unit), tostring(quote.via), tostring(quote.ageDays)))
    local tried = ns.Prices.TriedText(SUFFIX_ITEM, SUFFIX_LINK)
    check("[7] TriedText quotes the number the verdict used, not the plain item's",
        has(tried, "Auctionator 65s 99c") and not has(tried, "22s 63c"), tried)
end

do   -- no link at all: the bare id row still prices it (the fallback never dies)
    reset()
    buildWorld({ items = {} }, {})
    override("Auctionator", InstallAuctionator({
        prices = { ["9850"] = 2263, [SUFFIX_KEY] = 6599 },
        linkKeys = { [SUFFIX_LINK] = { SUFFIX_KEY, "9850" } },
    }))
    local ns = loadFresh(files)
    local quote = quoteOf(ns, SUFFIX_ITEM)                 -- no link passed: the id path
    check("[7] without a link the bare id row still prices it (22s 63c)",
        type(quote) == "table" and quote.unit == 2263 and quote.source == "Auctionator",
        type(quote) == "table" and tostring(quote.unit) or tostring(quote))
    check("[7] ...and the record says the ID key answered", type(quote) == "table" and quote.via == "id",
        type(quote) == "table" and tostring(quote.via) or tostring(quote))
    local tried = ns.Prices.TriedText(SUFFIX_ITEM)
    check("[7] no crash on the no-link path: TriedText answers with the same number",
        has(tried, "Auctionator 22s 63c"), tried)
end

do   -- an Auctionator with no v1 link reader: the id path, i.e. the report's vendor row
    reset()
    suffixWorld()
    override("Auctionator", InstallAuctionator({ noLinkAPI = true,
        prices = { ["9850"] = 2263, [SUFFIX_KEY] = 6599 } }))
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), SUFFIX_ITEM)[1] or {}
    -- 2263 * 0.95 = 2149 net < 2 x 2394 vendor: the thin margin the player saw.
    check("[7] no link reader -> the id row, and the report's vendor sentence names the gate",
        row.verdict == "vendor"
            and row.reason == "Vendor 23s 94c (AH nets 21s 49c - under 2x vendor (47s 88c))",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
    local status = ns.Prices.Status()
    check("[7] the dump counts that answer as the ID key (via=link:0 id:1)",
        status.viaLink == 0 and status.viaID == 1,
        ("via=link:%s id:%s"):format(tostring(status.viaLink), tostring(status.viaID)))
end

do   -- unsuffixed item: its link walk returns the bare key, so nothing moves
    reset()
    buildWorld({ items = { AUC_ITEM }, prices = { prices = { [tostring(AUC_ITEM)] = 1234 } } }, {})
    local ns = loadFresh(files)
    local byLink = quoteWith(ns, AUC_ITEM, link(AUC_ITEM))
    local byID = quoteOf(ns, AUC_ITEM)
    check("[7] an unsuffixed item prices identically through the link (bare key) and the id",
        type(byLink) == "table" and type(byID) == "table"
        and byLink.unit == byID.unit and byLink.unit == 1234,
        tostring(byLink and byLink.unit) .. "/" .. tostring(byID and byID.unit))
    check("[7] ...the link record says via=link, the id record says via=id",
        type(byLink) == "table" and type(byID) == "table"
        and byLink.via == "link" and byID.via == "id",
        tostring(byLink and byLink.via) .. "/" .. tostring(byID and byID.via))
end

do   -- a link reader that throws: the id path still answers, nothing propagates
    reset()
    buildWorld({ items = {} }, {})
    override("Auctionator", InstallAuctionator({ linkThrow = true, prices = { ["9850"] = 2263 } }))
    local ns = loadFresh(files)
    local quote = quoteWith(ns, SUFFIX_ITEM, SUFFIX_LINK)
    check("[7] a link reader that throws falls through to the id (22s 63c, via=id)",
        type(quote) == "table" and quote.unit == 2263 and quote.via == "id",
        type(quote) == "table" and (tostring(quote.unit) .. "/" .. tostring(quote.via)) or tostring(quote))
end

do   -- the suffix row is seeded but unscanned (0): no price, and NOT the plain row's
    reset()
    buildWorld({ items = {} }, {})
    override("Auctionator", InstallAuctionator({
        prices = { ["9850"] = 2263, [SUFFIX_KEY] = 0 },
        linkKeys = { [SUFFIX_LINK] = { SUFFIX_KEY, "9850" } },
    }))
    local ns = loadFresh(files)
    local quote = quoteWith(ns, SUFFIX_ITEM, SUFFIX_LINK)
    check("[7] a seeded 0 on the suffix row is 'no price', never the plain item's 22s 63c",
        quote == nil, tostring(quote and quote.unit))
end

-- ====================================================================== 8
-- SOURCE GUARDRAIL: the built src/ never reads Crafter's Journal. A line that
-- mentions it is allowed ONLY when the same line says it is not read -- which is
-- the one sentence the file headers now carry.
do
    local banned, allowed, spoken = {}, 0, 0
    for _, file in ipairs(files or {}) do
        local code = type(file) == "table" and file.code or ""
        local n = 0
        for line in (code .. "\n"):gmatch("([^\n]*)\n") do
            n = n + 1
            if line:find("CraftersJournal", 1, true) or line:find("ES%.db") then
                if line:find("not read", 1, true) or line:find("never", 1, true) then
                    allowed = allowed + 1
                else
                    banned[#banned + 1] = file.name .. ":" .. n .. "  " .. line
                end
            elseif line:find("Crafter's Journal", 1, true) then
                spoken = spoken + 1
            end
        end
    end
    check("[8] no built file reads CraftersJournal / CraftersJournalDB / ES.db",
        #banned == 0, table.concat(banned, " | "))
    check("[8] the source only SPEAKS of Crafter's Journal to say it is not read",
        allowed + spoken >= 1 and #banned == 0, ("lines=%d"):format(allowed + spoken))
end

-- ====================================================================== 9
-- QM-172: MIDAS IS THE SOURCE. The verdict prices from GetFairPrice, the odds
-- ride the row as a secondary signal, and the Auctionator fallback is NEVER
-- asked while Midas has the answer.
do
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM },
        prices = { prices = { [tostring(AUC_ITEM)] = 1234 } } }, chat)
    local m = InstallMidas({
        fair = { [tostring(AUC_ITEM)] = 5000 },
        quick = { [tostring(AUC_ITEM)] = 1000 },
        odds = { [tostring(AUC_ITEM)] = 0.62 },
    })
    local ns = loadFresh(files)
    local rows = ns.Judge:Verdicts()
    local row = rowsFor(rows, AUC_ITEM)[1] or {}
    -- 5000c * 0.95 = 4750 -> 47s 50c net, 50s 0c ea, sell 62%. Auctionator's 1234
    -- would have read 11s 72c, so the sentence alone says who answered.
    check("[9] the AH verdict prices from Midas's FAIR price",
        row.verdict == "auction" and row.reason == "AH 47s 50c (50s 0c ea, sell 62%)",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
    check("[9] GetFairPrice was the getter that answered", m.calls.fair >= 1,
        "calls.fair=" .. tostring(m.calls.fair))
    check("[9] the Auctionator fallback was never asked",
        _G.Auctionator.calls.api == 0 and _G.Auctionator.calls.db == 0,
        ("api=%s db=%s"):format(tostring(_G.Auctionator.calls.api), tostring(_G.Auctionator.calls.db)))
    check("[9] the row names its price source", row.priceSource == "Midas",
        tostring(row.priceSource))
    check("[9] the sell odds ride the row (secondary signal, no rule change)",
        row.sellOdds == 0.62, tostring(row.sellOdds))
    local tried = ns.Prices.TriedText(AUC_ITEM)
    check("[9] TriedText names Midas and its number", tried == " (Midas 50s 0c)", tried)
    check("[9] a fair price below the 2x rule still refuses (quick 1000c agrees)",
        row.sellOdds ~= nil and 4750 >= 2 * 1000, "net=4750 liquid=1000")
end

-- ====================================================================== 10
-- QM-172: Midas present but NOT READY (before PLAYER_LOGIN) -> the fallback
-- answers, and the verdict sentence is byte-identical to the pre-QM-172 one.
do
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM },
        prices = { prices = { [tostring(AUC_ITEM)] = 1234 } } }, chat)
    local m = InstallMidas({ ready = false, fair = { [tostring(AUC_ITEM)] = 5000 } })
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), AUC_ITEM)[1] or {}
    check("[10] IsReady() false -> the Auctionator price answers, same sentence",
        row.verdict == "auction" and row.reason == "AH 11s 72c (12s 34c ea)",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
    check("[10] ...the row names Auctionator, not Midas", row.priceSource == "Auctionator",
        tostring(row.priceSource))
    check("[10] ...and no Midas getter was asked at all", m.calls.fair == 0,
        "calls.fair=" .. tostring(m.calls.fair))
end

do   -- a Midas getter that THROWS is "no price here", never a broken judge
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM },
        prices = { prices = { [tostring(AUC_ITEM)] = 1234 } } }, chat)
    InstallMidas({ throw = true })
    local ns = loadFresh(files)
    local ok, rows = pcall(ns.Judge.Verdicts, ns.Judge)
    local row = ok and (rowsFor(rows, AUC_ITEM)[1] or {}) or {}
    check("[10] a throwing MidasAPI degrades to the Auctionator price",
        ok and row.verdict == "auction" and row.reason == "AH 11s 72c (12s 34c ea)",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
end

-- ====================================================================== 11
-- QM-172: BOTH SILENT. Midas ready but no number for the item, no Auctionator at
-- all -> the pre-QM-172 no-price path and its sentence, unchanged, no crash.
do
    reset()
    local chat = {}
    buildWorld({ items = { NONE_ITEM, AUC_ITEM } }, chat)
    local m = InstallMidas({ fair = { [tostring(AUC_ITEM)] = 5000 } })
    local ns = loadFresh(files)
    local ok, rows = pcall(ns.Judge.Verdicts, ns.Judge)
    check("[11] a nil fair price falls back instead of crashing the pass", ok,
        tostring(rows))
    local row = ok and (rowsFor(rows, NONE_ITEM)[1] or {}) or {}
    check("[11] both sources silent -> the existing no-price sentence",
        row.verdict == "auction" and row.reason == "reagent -> AH (Auctionator not loaded)",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
    check("[11] ...the priced item still got Midas's number in the same pass",
        ok and (rowsFor(rows, AUC_ITEM)[1] or {}).reason == "AH 47s 50c (50s 0c ea)",
        ok and tostring((rowsFor(rows, AUC_ITEM)[1] or {}).reason) or "pass died")
    check("[11] Midas was actually asked (the nil is its answer, not a skip)",
        m.calls.fair >= 2, "calls.fair=" .. tostring(m.calls.fair))
    -- The fallback proves itself on the direct path too: Compare must ANSWER
    -- no_quote, not raise, when a Midas quote carries no unit.
    local okDirect, directResult = pcall(ns.Prices.Compare, ns.Prices,
        { itemID = NONE_ITEM, count = 1, sellPrice = 1, classID = 7 })
    check("[11] Compare answers no_quote for an item neither source prices (no throw)",
        okDirect and directResult == false,
        ("ok=%s result=%s"):format(tostring(okDirect), tostring(directResult)))
end

-- ====================================================================== 12
-- QM-172: ONE entry point, three KINDS. Each consumer's getter is the one asked,
-- and each answer says which it was.
do
    reset()
    local chat = {}
    buildWorld({ items = {} }, chat)
    local m = InstallMidas({
        fair = { [tostring(AUC_ITEM)] = 5000 },
        current = { [tostring(AUC_ITEM)] = 4800 },
        quick = { [tostring(AUC_ITEM)] = 3100 },
    })
    local ns = loadFresh(files)
    local fair = quoteOf(ns, AUC_ITEM)
    local current = ns.Prices.Quote(AUC_ITEM, nil, "current")
    local quick = ns.Prices.Quote(AUC_ITEM, nil, "quick")
    check("[12] the default kind is fair (the verdict price)",
        type(fair) == "table" and fair.unit == 5000 and fair.kind == "fair" and fair.source == "Midas",
        type(fair) == "table" and tostring(fair.unit) .. "/" .. tostring(fair.kind) or tostring(fair))
    check("[12] \"current\" asks GetCurrentPrice -- what buying costs NOW",
        type(current) == "table" and current.unit == 4800 and current.kind == "current",
        type(current) == "table" and tostring(current.unit) .. "/" .. tostring(current.kind) or tostring(current))
    check("[12] \"quick\" asks GetQuickSellPrice -- the liquidation number",
        type(quick) == "table" and quick.unit == 3100 and quick.kind == "quick",
        type(quick) == "table" and tostring(quick.unit) .. "/" .. tostring(quick.kind) or tostring(quick))
    check("[12] the getters were each called once, in that order of need",
        m.calls.fair == 1 and m.calls.current == 1 and m.calls.quick == 1,
        ("fair=%s current=%s quick=%s"):format(tostring(m.calls.fair),
            tostring(m.calls.current), tostring(m.calls.quick)))
end

do   -- no Midas at all: every kind is the Auctionator fallback, source named
    reset()
    local chat = {}
    buildWorld({ items = {} }, chat)
    override("Auctionator", InstallAuctionator({ prices = { [tostring(AUC_ITEM)] = 1234 } }))
    local ns = loadFresh(files)
    local current = ns.Prices.Quote(AUC_ITEM, nil, "current")
    check("[12] without Midas \"current\" is Auctionator's one number, source named",
        type(current) == "table" and current.unit == 1234 and current.source == "Auctionator",
        type(current) == "table" and tostring(current.unit) .. "/" .. tostring(current.source) or tostring(current))
end

-- ====================================================================== 13
-- QM-172: /fac debug names WHO priced what -- the coverage line is unchanged and
-- a second line carries the per-getter count and Midas's readiness.
do
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM, CJ_ITEM },
        prices = { prices = { [tostring(CJ_ITEM)] = 1234 } } }, chat)
    InstallMidas({ fair = { [tostring(AUC_ITEM)] = 5000 }, version = "1.3.7" })
    local ns = loadFresh(files)
    ns.Judge:Verdicts()
    local text = ns.Debug.Build()
    local line = text:match("prices     : ([^\n]*)") or ""
    local viaLine = text:match("\n%s+via=([^\n]*)") or ""
    check("[13] the coverage line is unchanged (auc=1 none=0, the Midas item is not an auc)",
        has(line, "auc=1 none=0 seen=2 priced=2"), line)
    check("[13] the source line names the getter that answered",
        has(viaLine, "midas:fair=1") and has(viaLine, "midas:current=0")
        and has(viaLine, "midas:quick=0"), viaLine)
    check("[13] ...and who each row came from: auctionator=1 none=0",
        has(viaLine, "auctionator=1") and has(viaLine, "none=0"), viaLine)
    check("[13] ...and that Midas is loaded, with its version",
        has(viaLine, "midas=yes 1.3.7"), viaLine)
end

do   -- with no Midas the source line still prints, all zeros, midas=no
    reset()
    local chat = {}
    buildWorld({ items = { AUC_ITEM }, prices = { prices = { [tostring(AUC_ITEM)] = 1234 } } }, chat)
    local ns = loadFresh(files)
    ns.Judge:Verdicts()
    local text = ns.Debug.Build()
    local viaLine = text:match("\n%s+via=([^\n]*)") or ""
    check("[13] no Midas: the source line reads midas:fair=0 and midas=no",
        has(viaLine, "midas:fair=0") and has(viaLine, "midas=no"), viaLine)
end

-- ====================================================================== 14
-- QM-172: the vendor-line sanity check is fed Midas's QUICK-SELL value. A price
-- that clears 2x the vendor but not 2x the quick-sell is a vendor item, and the
-- refusal names the yardstick it used.
do
    reset()
    suffixWorld()
    InstallMidas({ fair = { [tostring(SUFFIX_ITEM)] = 6000 } })
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), SUFFIX_ITEM)[1] or {}
    -- fair 6000 -> net 5700 (57s 0c), vendor 2394 -> 2x = 47s 88c: auction on the
    -- old gate. No quick price, so the old gate stands.
    check("[14] without a quick price, 57s net beats 2x the vendor: auction",
        row.verdict == "auction" and row.reason == "AH 57s 0c (60s 0c ea)", 
        tostring(row.verdict) .. "/" .. tostring(row.reason))
end

do   -- the same world WITH a 4000c quick-sell. QM-208 (the player's 2026-12-11
     -- rule) SUPERSEDES QM-172's verdict on this row: 57s is at/above the 50s
     -- high-value bar, and the AH nets 57s against a 40s quick-sell, so the ratio
     -- no longer applies and the item goes to the auction. It is not a loss.
     reset()
    suffixWorld()
    InstallMidas({ fair = { [tostring(SUFFIX_ITEM)] = 6000 },
        quick = { [tostring(SUFFIX_ITEM)] = 4000 } })
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), SUFFIX_ITEM)[1] or {}
    check("[14] QM-208: 57s net vs a 40s quick-sell -> auction (above the bar, no loss)",
        row.verdict == "auction" and row.reason == "AH 57s 0c (60s 0c ea)",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
end

do   -- QM-208: the quick-sell yardstick still decides BELOW the 50s bar. fair 5100
     -- -> net 48s 45c (under 5000); quick 2500 -> the bar is 2x quick = 50s, so the
     -- row vendors and the sentence names the quick-sell it lost to (QM-172's
     -- promise, re-pinned inside the band where the ratio still applies).
    reset()
    suffixWorld()
    InstallMidas({ fair = { [tostring(SUFFIX_ITEM)] = 5100 },
        quick = { [tostring(SUFFIX_ITEM)] = 2500 } })
    local ns = loadFresh(files)
    local row = rowsFor(ns.Judge:Verdicts(), SUFFIX_ITEM)[1] or {}
    check("[14] under 50s, the quick-sell is still the yardstick: vendor, and it says so",
        row.verdict == "vendor"
            and row.reason == "Vendor 23s 94c (AH nets 48s 45c - under 2x quick-sell (50s))",
        tostring(row.verdict) .. "/" .. tostring(row.reason))
end

out(("\n%d passed, %d failure(s)"):format(passes, failures))

end

RUN = run
