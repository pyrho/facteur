-- disenchant.lua -- QM-092 evidence: the Enchanter role and the `disenchant` verdict.
--
-- The player's rule (2026-12-03): set which character is the Enchanter; using
-- Auctionator's numbers, decide whether an item is worth more sold or
-- disenchanted. A `disenchant` row is mailed to the enchanter (or disenchanted
-- here when the toon playing IS the enchanter).
--
-- Run AFTER harness.lua, it replaces RUN, so it runs alone:
--
--   cd tools/harness && node run.js <addonDir> harness.lua disenchant.lua
--
-- Blocks:
--   [1] the role: Professions.ROLES carries `enchanter` (Alts:Set refuses any
--       key that is not there), saved account wide, Alts:Enchanter/IsEnchanter,
--       SameToon matching for a name with a surname.
--   [2] the estimate's UNIT, measured against Auctionator's own algorithm: a
--       real 31-35 armour probability row, material prices stubbed, the SUM and
--       the answer both computed by this test; the answer is the sum / 100.
--   [2b] the FALLBACK: no Auctionator bracket -> the tooltip probe answers, and
--       the reason names it.
--   [3] bound + not me -> today's vendor row with the DE hint, NEVER a `to`.
--   [4] bound + me -> `disenchant`, to nil.
--   [5] unbound + another toon -> `disenchant` + `to`, reason carries both
--       numbers and the source; Fill would mail it (DeliveryTo).
--   [6] unbound + me -> `disenchant`, to nil.
--   [7] NO enchanter -> the pre-card HEAD tree's verdicts, frozen here verbatim
--       (the same block passes against `git archive HEAD src/Facteur`).
--   [8] precedence: floor, player override, quest item, trade good.
--   [9] DeliveryTo / SetOverride round-trip / no self-mail.
--   [10] /fac debug: the `de:` line names the number, the source and the toon,
--        and building the dump does not move what it prints.
--
-- Every expectation that matters is hand-computed in this file; a fixture that
-- guesses is a fixture that certifies the bug.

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

--- Call a method that may not exist yet. This suite must also RUN against the
--- pre-card tree (block 7 freezes that tree's verdicts), so the QM-092 API is
--- probed instead of assumed: a missing function reads as nil, never a crash.
local function safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a = pcall(fn, ...)
    if not ok then return nil end
    return a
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

-- QM-086: ONE load funnel. A file that throws OR defines no module is a hard
-- error here, not a silently missing namespace.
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

local ME, ENCH, BANK = "Demetrius Ironvale", "Brinwen Stonecursed", "Amelia Bankerson"
local WORN_CHEST = 51090

local A_UNBOUND  = 51001   -- unbound armour, 31-35 bracket, DE beats the AH
local A_BOUND    = 51002   -- the same armour, soulbound
local A_PROBE    = 51003   -- no Auctionator bracket: only the probe answers
local A_CHEAP    = 51004   -- the AH beats DE (today's route, control)
local A_TRADE    = 51005   -- trade good: never disenchanted
local A_QUEST    = 51006   -- quest item: never
local A_OVERRIDE = 51007   -- the player's own call

local function link(id)
    return ("|cff1eff00|Hitem:%d::::::::::|h[item %d]|h|r"):format(id, id)
end

local INFO = {
    [A_UNBOUND]  = { name = "Runed Chestguard", quality = 2, iLvl = 31, classID = 4,
                     subclassID = 3, equipLoc = "INVTYPE_CHEST", sell = 5,
                     class = "Armor", subclass = "Mail" },
    [A_BOUND]    = { name = "Bound Chestguard", quality = 2, iLvl = 31, classID = 4,
                     subclassID = 3, equipLoc = "INVTYPE_CHEST", sell = 5,
                     class = "Armor", subclass = "Mail" },
    [A_PROBE]    = { name = "Odd Bracer", quality = 2, iLvl = 20, classID = 4,
                     subclassID = 3, equipLoc = "INVTYPE_CHEST", sell = 5,
                     class = "Armor", subclass = "Mail" },
    [A_CHEAP]    = { name = "Cheap Chestguard", quality = 2, iLvl = 31, classID = 4,
                     subclassID = 3, equipLoc = "INVTYPE_CHEST", sell = 5,
                     class = "Armor", subclass = "Mail" },
    [A_TRADE]    = { name = "Bolt of Mageweave", quality = 2, iLvl = 31, classID = 7,
                     subclassID = 5, equipLoc = "", sell = 4,
                     class = "Trade Goods", subclass = "Cloth" },
    [A_QUEST]    = { name = "Grime-Encrusted Ring", quality = 1, iLvl = 1, classID = 12,
                     subclassID = 0, equipLoc = "", sell = 0,
                     class = "Quest", subclass = "Quest" },
    [A_OVERRIDE] = { name = "Spare Chestguard", quality = 2, iLvl = 31, classID = 4,
                     subclassID = 3, equipLoc = "INVTYPE_CHEST", sell = 5,
                     class = "Armor", subclass = "Mail" },
    [WORN_CHEST] = { name = "Worn Gold Chest", quality = 3, iLvl = 60, classID = 4,
                     subclassID = 3, equipLoc = "INVTYPE_CHEST", sell = 500,
                     class = "Armor", subclass = "Mail" },
}

-- ------------------------------------------------------- Auctionator's maths
--
-- The REAL classic 31-35 armour row, copied from Auctionator's own table
-- (Source_Classic/Enchant/DisenchantingProbabilities.lua:53):
--
--     { 31, 35, 18.75,2,11083, 18.75,3,11083, 18.75,4,11083, 18.75,5,11083,
--               10,1,11134, 10,2,11134, 5,1,11138 }
--
-- low, high, then triplets of (chance, count, material id). The chance column
-- is PERCENT, not a fraction -- that is the fact the /100 in Atr_CalcDisenchantPrice
-- undoes. Material prices are copper, the unit Auctionator's database speaks.
local ROW_31_35 = { 31, 35,
    18.75, 2, 11083, 18.75, 3, 11083, 18.75, 4, 11083, 18.75, 5, 11083,
    10, 1, 11134, 10, 2, 11134, 5, 1, 11138 }

local MAT_PRICE = { [11083] = 100, [11134] = 1000, [11138] = 5000 }

--- The probability-weighted sum, computed HERE, from the same row and the same
--- stubbed prices Auctionator's own loop uses (Atr_CalcDisenchantPrice).
local function rawDisenchantSum()
    local sum = 0
    for x = 3, #ROW_31_35, 3 do
        local price = MAT_PRICE[ROW_31_35[x + 2]]
        sum = sum + ROW_31_35[x] * ROW_31_35[x + 1] * price
    end
    return sum
end

--- The expected answer for ONE item: Auctionator returns floor(sum/100)
--- (Source_Classic/Enchant/Main.lua:74). If the sum were already copper this
--- would be 100x too small -- the unit is exactly what this test measures.
local function expectedOne()
    return math.floor(rawDisenchantSum() / 100)
end

--- Stand-in for Auctionator v357 as installed: the same Enchant entry point,
--- the same probability table shape, the same /100, and the same public price
--- API read it wraps. A fake that answers differently from the shipped code
--- would certify anything.
local function auctionatorStub()
    local function priceOf(itemID)
        return MAT_PRICE[tonumber(itemID) or -1]
    end
    local function calc(classID, rarity, iLvl)
        if not (classID == 4 or classID == 2) then return nil end
        if not (rarity == 2 or rarity == 3 or rarity == 4) then return nil end
        if not (type(iLvl) == "number" and iLvl >= ROW_31_35[1] and iLvl <= ROW_31_35[2]) then
            return nil
        end
        local sum = 0
        for x = 3, #ROW_31_35, 3 do
            local price = priceOf(ROW_31_35[x + 2])
            if price then sum = sum + ROW_31_35[x] * ROW_31_35[x + 1] * price end
        end
        return math.floor(sum / 100)   -- Source_Classic/Enchant/Main.lua:74
    end
    return {
        Enchant = {
            GetDisenchantAuctionPrice = function(itemLink, itemInfo)
                local ilvl = _G.C_Item and _G.C_Item.GetDetailedItemLevelInfo
                    and _G.C_Item.GetDetailedItemLevelInfo(itemLink)
                return calc(itemInfo[12], itemInfo[3], ilvl)
            end,
            DisenchantStatus = function(itemInfo)
                return { isDisenchantable = (itemInfo[12] == 4 or itemInfo[12] == 2)
                    and itemInfo[3] ~= 1, supportedXpac = true }
            end,
        },
        Constants = { DisenchantingProbability = { [4] = { [2] = { ROW_31_35 } } } },
        API = { v1 = {
            GetAuctionPriceByItemID = function(callerID, itemID)
                -- v357's InternalVerifyID only rejects a nil/empty caller.
                if type(callerID) ~= "string" or callerID == "" then
                    error("Auctionator API: no caller id")
                end
                return priceOf(itemID)
            end,
        } },
    }
end

--- The AH price CraftersJournal leaves behind: `prices` is { [id] = unit }.
local function plantAH(prices)
    local parts = {}
    for id, unit in pairs(prices or {}) do
        parts[#parts + 1] = (";%d:1:%d:sig="):format(id, unit)
    end
    override("CraftersJournalDB", { track = {
        ["gm1-Alliance"] = { time = 1000, packed = table.concat(parts) },
    } })
end

--- Disenchant Buddy loaded (its own load-time global) and one bracket primed.
local function plantProbe(ns, quality, classID, iLvl, copper)
    override("DisenchantBuddy_Profile", {})
    ns.DE.Ingest(quality, classID, iLvl, copper)
end

--- One bag world. `opts.slots` is { [slot] = { id, count, bound } }, `opts.worn`
--- the item id equipped in every slot (nil = empty slots; the fixtures wear a
--- better chest so a carried 31 is never an "upgrade").
local function buildWorld(opts)
    opts = opts or {}
    local slots = opts.slots or {}
    local worn = opts.worn
    local size = 12
    override("GetTime", function() return 1000 end)
    override("time", function() return 1000 end)
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    override("IsShiftKeyDown", function() return false end)
    override("print", function() end)
    override("UnitName", function() return opts.me or ME, nil end)
    override("UnitClass", function() return "Paladin", "PALADIN" end)
    override("UnitFactionGroup", function() return "Alliance", "Alliance" end)
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 1 end })
    override("C_Timer", { After = function(delay, fn) if fn then fn() end end })
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function()
        return worn and link(worn) or nil
    end)
    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and size or 0 end,
        GetContainerNumFreeSlots = function(b)
            local free = 0
            if b == 0 then
                for s = 1, size do if not slots[s] then free = free + 1 end end
            end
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
                isBound = st.bound == true, isLocked = false, hyperlink = link(st.id) }
        end,
        PickupContainerItem = function() return nil end,
    })
    override("C_Item.GetItemInfo", function(id)
        local d = INFO[id]
        if not d then return nil end
        return d.name, link(id), d.quality, d.iLvl, d.reqLevel or 1, d.class,
            d.subclass, 20, d.equipLoc or "", "icon", d.sell or 0, d.classID,
            d.subclassID, d.bound and 1 or 0
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local d = INFO[id]
        if not d then return nil end
        return id, d.class, d.subclass, d.equipLoc or "", "icon", d.classID, d.subclassID
    end)
    -- Auctionator's Enchant reads the DETAILED ilvl off the link; the client
    -- answers from the item string, so the stub reads the id out of it.
    override("C_Item.GetDetailedItemLevelInfo", function(itemLink)
        local id = tonumber(tostring(itemLink):match("item:(%d+)"))
        local d = id and INFO[id]
        return d and d.iLvl or nil
    end)
end

local function rowFor(rows, id)
    for _, r in ipairs(rows or {}) do
        if type(r.entry) == "table" and r.entry.itemID == id then return r end
    end
end

local function rowsOf(rows, id)
    local list = {}
    for _, r in ipairs(rows or {}) do
        if type(r.entry) == "table" and r.entry.itemID == id then list[#list + 1] = r end
    end
    return list
end

-- -------------------------------------------------------------------- cases

local function run(files)
    local RAW = rawDisenchantSum()          -- 81250
    local ONE = expectedOne()               -- 812

    -- =================================================================== 1
    -- The role.
    reset()
    do
        buildWorld({})
        local ns = loadFresh(files)
        check("[1] a fresh install has no enchanter",
            safe(ns.Alts.Enchanter, ns.Alts) == nil
            and safe(ns.Alts.IsEnchanter, ns.Alts) == false,
            tostring(safe(ns.Alts.Enchanter, ns.Alts)))
        local role = ns.Professions and ns.Professions.ROLE_BY_PROF
            and ns.Professions.ROLE_BY_PROF.enchanter
        check("[1] the role is declared in Professions.ROLES (Alts:Set's whitelist)",
            type(role) == "table" and role.label == "Enchanter"
            and role.article == "the enchanter", role and role.label)
        local ok = ns.Alts:Set("enchanter", ENCH)
        check("[1] Alts:Set accepts the enchanter key", ok == true, tostring(ok))
        check("[1] ...and it lands in the ACCOUNT-WIDE save (ns.db.roles.enchanter)",
            type(ns.db.roles) == "table" and ns.db.roles.enchanter == ENCH,
            ns.db and ns.db.roles and tostring(ns.db.roles.enchanter))
        check("[1] Alts:Enchanter answers the stored name",
            safe(ns.Alts.Enchanter, ns.Alts) == ENCH,
            tostring(safe(ns.Alts.Enchanter, ns.Alts)))
        check("[1] ...and IsEnchanter is false on another toon",
            safe(ns.Alts.IsEnchanter, ns.Alts) == false)

        -- A second load over the same save: one name for every character.
        local ns2 = loadFresh(files)
        check("[1] the setting survives a reload (one name for the whole install)",
            safe(ns2.Alts.Enchanter, ns2.Alts) == ENCH,
            tostring(safe(ns2.Alts.Enchanter, ns2.Alts)))

        -- SameToon, not ==: the surname must not break the match.
        ns2.Alts:Set("enchanter", "Demetrius")
        check("[1] the toon playing is the enchanter through SameToon (short vs full name)",
            safe(ns2.Alts.IsEnchanter, ns2.Alts) == true,
            tostring(safe(ns2.Alts.Enchanter, ns2.Alts)))
        check("[1] a role key that is not declared is still refused",
            ns2.Alts:Set("tailor", "Brinwen") == false)
    end

    -- =================================================================== 2
    -- The estimate's unit.
    reset()
    do
        plantAH({ [A_UNBOUND] = 500 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_UNBOUND, count = 1 } }, worn = WORN_CHEST })
        local ns = loadFresh(files)

        check("[2] the fixture's own sum is 81250 copper-percent (hand-computed)",
            RAW == 81250, RAW)
        check("[2] the expected answer is sum/100 = 812 copper for one item",
            ONE == 812, ONE)

        local entry = { itemID = A_UNBOUND, classID = 4, quality = 2, iLvl = 31,
            equipLoc = "INVTYPE_CHEST", count = 1, sellPrice = 5, link = link(A_UNBOUND) }
        local got = safe(ns.DE.AuctionatorValue, entry)
        check("[2] Auctionator's entry point answers for the 31-35 armour bracket",
            got ~= nil, tostring(got))
        check("[2] the adapter returns the answer in COPPER, unscaled (sum/100)",
            got == ONE, ("got=%s expected=%s raw=%s"):format(tostring(got), ONE, RAW))
        check("[2] ...which is the /100 and the floor, not a second x100 (ratio reported: raw/answer ~ 100)",
            math.floor(RAW / 100) == got and (got * 100) <= RAW and RAW < (got + 1) * 100,
            ("raw=%s got=%s"):format(RAW, tostring(got)))

        local stack = safe(ns.DE.AuctionatorValue, { itemID = A_UNBOUND, classID = 4,
            quality = 2, iLvl = 31, count = 3, sellPrice = 5, link = link(A_UNBOUND) })
        check("[2] a stack scales per item: 3 x 812 = 2436 copper", stack == ONE * 3,
            tostring(stack))

        check("[2] a trade good gets no disenchant number",
            safe(ns.DE.AuctionatorValue, { itemID = A_TRADE, classID = 7, quality = 2,
                iLvl = 31, count = 1, link = link(A_TRADE) }) == nil)
        check("[2] an item outside every bracket gets no number",
            safe(ns.DE.AuctionatorValue, { itemID = A_PROBE, classID = 4, quality = 2,
                iLvl = 99, count = 1, link = link(A_PROBE) }) == nil)
        check("[2] with Auctionator absent the reader answers nil, it does not throw",
            (function()
                override("Auctionator", nil)
                local ok, value = pcall(ns.DE.AuctionatorValue, { itemID = A_UNBOUND,
                    classID = 4, quality = 2, iLvl = 31, count = 1 })
                return ok and value == nil
            end)())
    end

    -- =================================================================== 2b
    -- The FALLBACK: no Auctionator bracket, the tooltip probe answers.
    reset()
    do
        plantAH({ [A_PROBE] = 500 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_PROBE, count = 1 } }, worn = WORN_CHEST })
        local ns = loadFresh(files)
        plantProbe(ns, 2, 4, 20, 4321)
        ns.Alts:Set("enchanter", ENCH)
        local rows = ns.Judge:Verdicts()
        local row = rowFor(rows, A_PROBE)
        check("[2b] the probe's answer becomes the route when Auctionator has no bracket",
            row and row.verdict == "disenchant" and row.to == ENCH,
            row and (tostring(row.verdict) .. "/" .. tostring(row.to)))
        check("[2b] ...and the reason NAMES the probe as the source",
            row and type(row.reason) == "string"
            and has(row.reason, "DE 43s 21c (disenchant probe) > AH 4s 75c"),
            row and row.reason)
    end

    -- =================================================================== 3
    -- Bound item, and I am NOT the enchanter: the mailbox refuses it.
    reset()
    do
        plantAH({})
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_BOUND, count = 1, bound = true } },
            worn = WORN_CHEST })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ENCH)
        local rows = ns.Judge:Verdicts()
        local row = rowFor(rows, A_BOUND)
        check("[3] a soulbound item on another toon keeps today's vendor verdict",
            row and row.verdict == "vendor", row and tostring(row.verdict))
        check("[3] ...NEVER a `to` (the mailbox would refuse it -- a silent loss)",
            row and row.to == nil, row and tostring(row.to))
        check("[3] ...and the DE number rides the row as the QM-016 hint",
            row and row.deHint == "DE ~8s 12c", row and tostring(row.deHint))
        check("[3] ...DeliveryTo refuses the bound row as well",
            row and ns.Judge.DeliveryTo(row) == nil,
            row and tostring(ns.Judge.DeliveryTo(row)))
        local _, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[3] ...so Fill has nothing to send for it", items == nil, items and #items)
    end

    -- =================================================================== 4
    -- Bound item, and I AM the enchanter: disenchant here.
    reset()
    do
        plantAH({})
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_BOUND, count = 1, bound = true } },
            worn = WORN_CHEST, me = ME })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ME)
        local rows = ns.Judge:Verdicts()
        local row = rowFor(rows, A_BOUND)
        check("[4] a soulbound item on the enchanter is disenchanted", 
            row and row.verdict == "disenchant", row and tostring(row.verdict))
        check("[4] ...with no destination (it never leaves this toon)",
            row and row.to == nil, row and tostring(row.to))
        check("[4] ...and a reason that says so, with both numbers",
            row and row.reason == "Disenchant here: DE 8s 12c (Auctionator) > vendor 5c",
            row and row.reason)
        check("[4] ...and DeliveryTo sends nothing", row and ns.Judge.DeliveryTo(row) == nil)
    end

    -- =================================================================== 5
    -- Unbound item, the enchanter is another toon: mail it there.
    reset()
    do
        plantAH({ [A_UNBOUND] = 500 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_UNBOUND, count = 1 } }, worn = WORN_CHEST })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ENCH)
        local rows = ns.Judge:Verdicts()
        local row = rowFor(rows, A_UNBOUND)
        check("[5] DE above the AH nets a `disenchant` row", row and row.verdict == "disenchant",
            row and tostring(row.verdict))
        check("[5] ...mailed to the enchanter", row and row.to == ENCH,
            row and tostring(row.to))
        check("[5] ...right through the comparison: DE > AH net",
            row and row.reason == "DE 8s 12c (Auctionator) > AH 4s 75c",
            row and row.reason)
        check("[5] ...carrying the whole stack like a mail row",
            row and row.sendCount == 1 and row.keepCount == nil,
            row and (tostring(row.sendCount) .. "/" .. tostring(row.keepCount)))
        check("[5] DeliveryTo names the enchanter", row and ns.Judge.DeliveryTo(row) == ENCH,
            row and tostring(ns.Judge.DeliveryTo(row)))
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[5] ...and Fill would mail that stack there",
            to == ENCH and items and #items == 1 and items[1].itemID == A_UNBOUND,
            tostring(to) .. "/" .. (items and #items or "nil"))

        -- Control: DE below the AH net keeps today's route.
        plantAH({ [A_CHEAP] = 5000 })
        buildWorld({ slots = { [1] = { id = A_CHEAP, count = 1 } }, worn = WORN_CHEST })
        local ns2 = loadFresh(files)
        ns2.Alts:Set("enchanter", ENCH)
        local cheap = rowFor(ns2.Judge:Verdicts(), A_CHEAP)
        check("[5] DE below the AH net leaves the AH verdict alone",
            cheap and cheap.verdict == "auction" and cheap.to == nil
            and not has(tostring(cheap.deHint), "DE ~"),
            cheap and (tostring(cheap.verdict) .. "/" .. tostring(cheap.to)
                .. "/" .. tostring(cheap.deHint)))
    end

    -- =================================================================== 6
    -- Unbound item, and I AM the enchanter: disenchant here.
    reset()
    do
        plantAH({ [A_UNBOUND] = 500 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_UNBOUND, count = 1 } }, worn = WORN_CHEST })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ME)
        local row = rowFor(ns.Judge:Verdicts(), A_UNBOUND)
        check("[6] the enchanter's own unbound item is disenchanted here",
            row and row.verdict == "disenchant", row and tostring(row.verdict))
        check("[6] ...with no destination (no self-mail)", row and row.to == nil,
            row and tostring(row.to))
        check("[6] ...and the same numbers in the reason",
            row and row.reason == "Disenchant here: DE 8s 12c (Auctionator) > AH 4s 75c",
            row and row.reason)
    end

    -- =================================================================== 7
    -- NO enchanter: the pre-card (HEAD) tree's rows, frozen verbatim. These
    -- strings were READ OFF `git archive HEAD src/Facteur` with this same block,
    -- not guessed -- the block passes against both trees.
    reset()
    do
        plantAH({ [A_UNBOUND] = 500, [A_TRADE] = 200000 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = {
            [1] = { id = A_UNBOUND, count = 1 },
            [2] = { id = A_BOUND, count = 1, bound = true },
            [3] = { id = A_TRADE, count = 2 },
            [4] = { id = A_QUEST, count = 1 },
        }, worn = WORN_CHEST })
        local ns = loadFresh(files)
        -- The probe answers the armour bracket too, so the DE hint exists on
        -- BOTH trees and the rows are comparable field by field. (The trade
        -- good's bracket is refused by both readers -- see block 8.)
        plantProbe(ns, 2, 4, 31, 812)
        local rows = ns.Judge:Verdicts()
        local HEAD_EXPECT = {
            [A_UNBOUND] = { "vendor", "Vendor 5c (AH 4s 75c)", "DE ~8s 12c" },
            [A_BOUND]   = { "vendor", "Vendor 5c", "DE ~8s 12c" },
            [A_TRADE]   = { "auction", "AH 38g 0s (20g 0s ea, 0h)",
                            "no bank alt set - AH items stay here" },
            [A_QUEST]   = { "keep", "Quest item", nil },
        }
        for _, id in ipairs({ A_UNBOUND, A_BOUND, A_TRADE, A_QUEST }) do
            local row = rowFor(rows, id)
            local want = HEAD_EXPECT[id]
            local got = row and table.concat({ tostring(row.verdict), tostring(row.reason),
                tostring(row.deHint) }, " | ") or "no row"
            local ok = row and row.verdict == want[1] and row.reason == want[2]
                and row.deHint == want[3] and row.to == nil
            check(("[7] no enchanter: item %d is the pre-card row (verdict|reason|hint)"):format(id),
                ok, got .. "   want: " .. table.concat({ want[1], want[2], tostring(want[3]) }, " | "))
        end

        -- The ONE intended difference on a fresh install: Auctionator answers a
        -- bracket the tooltip probe never saw, so the row gains its QM-016 hint
        -- -- and still no route (the enchanter is what opens the route).
        reset()
        plantAH({ [A_UNBOUND] = 500 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_UNBOUND, count = 1 } }, worn = WORN_CHEST })
        local plain = loadFresh(files)
        local bare = rowFor(plain.Judge:Verdicts(), A_UNBOUND)
        check("[7b] no enchanter + Auctionator only: still the vendor row, still no route",
            bare and bare.verdict == "vendor" and bare.to == nil
            and bare.reason == "Vendor 5c (AH 4s 75c)",
            bare and (tostring(bare.verdict) .. "/" .. tostring(bare.to)
                .. "/" .. tostring(bare.reason)))
        check("[7b] ...the estimate just fills the hint slot the probe could not",
            bare and bare.deHint == "DE ~8s 12c", bare and tostring(bare.deHint))
    end

    -- =================================================================== 8
    -- Precedence: floor, override, quest, trade good.
    reset()
    do
        plantAH({ [A_UNBOUND] = 500, [A_TRADE] = 200000 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = {
            [1] = { id = A_UNBOUND, count = 3 },
            [2] = { id = A_TRADE, count = 2 },
            [3] = { id = A_QUEST, count = 1 },
            [4] = { id = A_OVERRIDE, count = 1 },
        }, worn = WORN_CHEST })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ENCH)
        plantProbe(ns, 2, 7, 31, 999999)     -- a DE number a trade good must ignore
        plantProbe(ns, 1, 12, 1, 999999)     -- ...and a quest item
        ns.Judge:SetMinimum(A_UNBOUND, 5)

        local rows = ns.Judge:Verdicts()
        local floored = rowFor(rows, A_UNBOUND)
        check("[8] the FLOOR wins over the disenchant route",
            floored and floored.verdict == "keep" and floored.reason == "Everyone needs 5",
            floored and (tostring(floored.verdict) .. "/" .. tostring(floored.reason)))
        check("[8] ...and carries no destination", floored and floored.to == nil)

        local trade = rowFor(rows, A_TRADE)
        check("[8] a trade good is never disenchanted, even with a DE number",
            trade and trade.verdict ~= "disenchant" and trade.to ~= ENCH,
            trade and (tostring(trade.verdict) .. "/" .. tostring(trade.to)))
        -- Both readers refuse a non-gear class outright (Auctionator's own
        -- IsDisenchantableItemType, the probe's bracket Key), so no DE number
        -- can exist for it -- the class gate is belt AND braces.
        check("[8] ...and no DE number is invented for it",
            trade and not has(tostring(trade.deHint), "DE ~"),
            trade and tostring(trade.deHint))

        local quest = rowFor(rows, A_QUEST)
        check("[8] a quest item stays, whatever DE says",
            quest and quest.verdict == "keep" and quest.reason == "Quest item",
            quest and tostring(quest.verdict) .. "/" .. tostring(quest and quest.reason))

        -- The player's own call beats the automatic route.
        local okSet = ns.Judge:SetOverride(A_OVERRIDE, "disenchant", ENCH)
        check("[8] an override TO disenchant is accepted", okSet == true, tostring(okSet))
        local ovRow = rowFor(ns.Judge:Verdicts(), A_OVERRIDE)
        check("[8] ...and the row follows it, naming the player's call",
            ovRow and ovRow.verdict == "disenchant" and ovRow.reason == "You set this"
            and ovRow.to == ENCH,
            ovRow and (tostring(ovRow.verdict) .. "/" .. tostring(ovRow.reason)
                .. "/" .. tostring(ovRow.to)))
    end

    -- =================================================================== 9
    -- DeliveryTo, SetOverride round-trip, no self-mail.
    reset()
    do
        plantAH({})
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = {}, worn = WORN_CHEST })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ENCH)
        local unbound = { itemID = A_UNBOUND, classID = 4, quality = 2, iLvl = 31,
            equipLoc = "INVTYPE_CHEST", count = 1, sellPrice = 5 }
        local bound = { itemID = A_BOUND, classID = 4, quality = 2, iLvl = 31,
            equipLoc = "INVTYPE_CHEST", count = 1, sellPrice = 5, bound = true }
        check("[9] DeliveryTo mails a disenchant row to the enchanter",
            ns.Judge.DeliveryTo({ verdict = "disenchant", to = ENCH, entry = unbound }) == ENCH)
        check("[9] ...and refuses a BOUND one (the mailbox would)",
            ns.Judge.DeliveryTo({ verdict = "disenchant", to = ENCH, entry = bound }) == nil)
        check("[9] ...and refuses the toon playing (no self-mail)",
            ns.Judge.DeliveryTo({ verdict = "disenchant", to = ME, entry = unbound }) == nil)

        check("[9] SetOverride accepts disenchant with a toon",
            ns.Judge:SetOverride(A_UNBOUND, "disenchant", ENCH) == true)
        local ov = ns.Judge:Verdict(unbound)
        check("[9] ...and the verdict reads back with that destination",
            ov == "disenchant" and ns.db.overrides[A_UNBOUND]
            and ns.db.overrides[A_UNBOUND].to == ENCH)
        check("[9] SetOverride accepts disenchant with NO destination (here)",
            ns.Judge:SetOverride(A_UNBOUND, "disenchant") == true
            and ns.db.overrides[A_UNBOUND].to == nil)
        local okSelf, whySelf = ns.Judge:SetOverride(A_UNBOUND, "disenchant", ME)
        check("[9] ...but refuses the toon playing as a destination",
            okSelf == false and whySelf == "that's you", tostring(okSelf) .. "/" .. tostring(whySelf))
        ns.Judge:ClearOverride(A_UNBOUND)
    end

    -- =================================================================== 10
    -- /fac debug: the `de:` line.
    reset()
    do
        plantAH({ [A_UNBOUND] = 500 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_UNBOUND, count = 1 } }, worn = WORN_CHEST })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ENCH)
        ns.Judge:Verdicts()
        local record = type(ns.Judge.deInfo) == "table" and ns.Judge.deInfo or {}
        local before = record[A_UNBOUND] and record[A_UNBOUND].copper
        local text = ns.Debug.Build()
        check("[10] the dump carries the de line's source token", has(text, "de_src=Auctionator"),
            text:match("de_src=%S+") or "none")
        check("[10] ...the copper it measured", has(text, "de         : 812 de_src=Auctionator"),
            text:match("de +: %d+ de_src") or "none")
        check("[10] ...the item's AH net and vendor price",
            has(text, "ah=475") and has(text, "vendor=5"),
            text:match("ah=%S+") or "none")
        check("[10] ...and who disenchants, by name",
            has(text, "enchanter=" .. ENCH), text:match("enchanter=%S+") or "none")
        local again = ns.Debug.Build()
        local after = record[A_UNBOUND] and record[A_UNBOUND].copper
        check("[10] building the dump does not move the numbers it prints",
            before ~= nil and before == after and again == text,
            tostring(before) .. " -> " .. tostring(after))
    end

    out("")
    out(("disenchant: %d checks, %d failed"):format(passes + failures, failures))
    if failures > 0 then
        error("%d check(s) failed"):format(failures)
    end
end

RUN = run
