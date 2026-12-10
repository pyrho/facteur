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
local shift = false          -- what IsShiftKeyDown() answers (the chip's backwards walk)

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

--- The AH prices the installed Auctionator knows: { [id] = unit copper }.
--- QM-124: the addon is BOTH the price source and the DE estimator here, so the
--- table is module-level and both stubs read it (plantAH below fills it).
local AH_PRICES = {}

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
    local stub = {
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
        API = { v1 = {} },
    }
    -- QM-124: the SAME addon also answers the price readers Prices.Quote asks
    -- (one source, one table). Grafted from the ONE fixture, so the contract
    -- (0 = unscanned, a non-string link errors) is modelled in one place.
    local prices = InstallAuctionator({ prices = AH_PRICES })
    stub.API.v1.GetAuctionPriceByItemID = prices.API.v1.GetAuctionPriceByItemID
    stub.API.v1.GetAuctionPriceByItemLink = prices.API.v1.GetAuctionPriceByItemLink
    stub.Database = prices.Database
    stub.Utilities = prices.Utilities
    return stub
end

--- The AH prices the installed Auctionator knows: `prices` is { [id] = unit }.
--- QM-124: Auctionator is the ONLY price source, but it is ALSO the DE
--- estimator's own addon, so the one fixture serves both faces (see
--- auctionatorStub). Kept module-level so a block can plant twice.
local function plantAH(prices)
    -- Auctionator's database is keyed by STRINGS (tostring(itemID) in every
    -- reader), so the fixture table is converted here -- a numeric key would
    -- silently answer nothing.
    AH_PRICES = {}
    for id, unit in pairs(prices or {}) do AH_PRICES[tostring(id)] = unit end
    -- A block that plants once and then installs auctionatorStub() gets the
    -- prices at install; a block that plants AGAIN inside the same run rebuilds
    -- the installed stub so the second table takes effect.
    local auc = _G.Auctionator
    if type(auc) == "table" and auc.Enchant then
        override("Auctionator", auctionatorStub())
    end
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
    override("IsShiftKeyDown", function() return shift end)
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

-- ------------------------------------------------------- the drawn window
-- QM-093 reads what the WINDOW drew, not what a verdict list says: the section
-- keys are LayoutInfo's (the same shape ux1 pins), and the chip labels come off
-- the pooled widgets the player actually presses.
local DOT = "\194\183"      -- U+00B7, the summary's separator

local function keysOf(info)
    local parts = {}
    for _, s in ipairs((info and info.sections) or {}) do
        parts[#parts + 1] = s.key .. "=" .. s.count
    end
    return table.concat(parts, " ")
end

local function drawn(pred)
    local list = {}
    for _, kid in ipairs(rawget(_G.FacteurScrollContent or {}, "__children") or {}) do
        if rawget(kid, "__shown") and pred(kid) then list[#list + 1] = kid end
    end
    return list
end

local function chipText(widget)
    local chip = type(widget) == "table" and widget.chip or nil
    local label = type(chip) == "table" and chip.label or nil
    return label and label.GetText and label:GetText() or nil
end

--- The drawn HEADER widget for a section key (nil when it is not on screen).
local function headerOf(key)
    for _, h in ipairs(drawn(function(k) return rawget(k, "__key") == key end)) do
        return h
    end
    return nil
end

--- The label of the drawn HEADER whose section key is `key`.
local function headerChip(key)
    return chipText(headerOf(key))
end

local function rowOf(id)
    for _, r in ipairs(drawn(function(k) return rawget(k, "__entry") ~= nil end)) do
        local e = rawget(r, "__entry")
        if type(e) == "table" and e.itemID == id then return r end
    end
    return nil
end

--- One chip click on that item's drawn row: the widget's own OnClick, the way
--- the player's mouse delivers it (Main.ClickChip is not called directly).
local function clickRowChip(id)
    local w = rowOf(id)
    if not (w and w.chip and w.chip.__scripts and w.chip.__scripts.OnClick) then return false end
    w.chip.__scripts.OnClick(w.chip, "LeftButton")
    return true
end

--- A tooltip the post-call can draw into: GetName/GetItem/NumLines/AddLine and
--- the TextLeft<n> fontstrings Place() looks for on a re-fire.
local function fakeTip(name, itemID)
    local tip = { lines = {}, item = itemID, link = link(itemID) }
    function tip:GetName() return name end
    function tip:GetItem() return self.item, self.link end
    function tip:NumLines() return #self.lines end
    function tip:AddLine(text)
        local n = #self.lines + 1
        self.lines[n] = text
        local fs = { __text = text }
        function fs:GetText() return self.__text end
        function fs:SetText(t) self.__text = t end
        function fs:SetTextColor() end
        function fs:Show() end
        function fs:Hide() end
        _G[name .. "TextLeft" .. n] = fs
        return fs
    end
    return tip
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
    -- not guessed -- the block passes against both trees. QM-145 moved exactly
    -- one of them: the unbound row's parenthetical now names the refusal gate
    -- ("... for this stack - under the 10s floor"), which is the shipped reason.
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
            [A_UNBOUND] = { "vendor", "Vendor 5c (AH 4s 75c for this stack - under the 10s floor)", "DE ~8s 12c" },
            [A_BOUND]   = { "vendor", "Vendor 5c", "DE ~8s 12c" },
            [A_TRADE]   = { "auction", "AH 38g 0s (20g 0s ea)",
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
            and bare.reason == "Vendor 5c (AH 4s 75c for this stack - under the 10s floor)",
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
        -- QM-199: the account-wide floor is retired; an old save's key must
        -- not outrank the disenchant route any more.
        ns.db.minPerToon = { [A_UNBOUND] = 5 }

        local rows = ns.Judge:Verdicts()
        local floored = rowFor(rows, A_UNBOUND)
        check("[8] an old floor no longer outranks the disenchant route",
            floored and not has(tostring(floored.reason), "Everyone needs"),
            floored and (tostring(floored.verdict) .. "/" .. tostring(floored.reason)))
        check("[8] ...and no floor field rides the row", floored and floored.floor == nil)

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

    -- =================================================================== 11
    -- QM-093: the CATEGORY on screen. A regular toon mails a DE row to the
    -- enchanter: ONE Mail section (the action), the header chip MAIL, the row's
    -- own chip DE, and the summary naming both piles.
    reset()
    do
        plantAH({ [A_UNBOUND] = 500 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_UNBOUND, count = 1 } }, worn = WORN_CHEST })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ENCH)
        ns.Main:Toggle()
        OpenEverySection(ns)
        local info = ns.Main.LayoutInfo() or { sections = {} }
        check("[11] the DE row is drawn as one section", #info.sections == 1, keysOf(info))
        check("[11] ...under mail:<enchanter>, with NO disenchant key",
            keysOf(info) == "mail:" .. ENCH .. "=1", keysOf(info))
        check("[11] ...labelled Mail to <enchanter>",
            info.sections[1] and info.sections[1].label == "Mail to " .. ENCH,
            info.sections[1] and info.sections[1].label)
        check("[11] ...the header's chip reads MAIL (the action, not the verdict)",
            has(tostring(headerChip("mail:" .. ENCH)), "MAIL"), tostring(headerChip("mail:" .. ENCH)))
        local dropV, dropTo = ns.Main.DropVerdict(headerOf("mail:" .. ENCH))
        check("[11] ...and a drop on it writes a MAIL to the enchanter",
            dropV == "mail" and dropTo == ENCH, tostring(dropV) .. "/" .. tostring(dropTo))
        check("[11] ...and the row's own chip reads DE",
            has(tostring(chipText(rowOf(A_UNBOUND))), "DE"), tostring(chipText(rowOf(A_UNBOUND))))
        local want = "1 item " .. DOT .. " keep 0 " .. DOT .. " mail 1 (" .. ENCH .. " 1)"
            .. " " .. DOT .. " AH 0 " .. DOT .. " DE 1 " .. DOT .. " vendor 0 " .. DOT .. " look 0"
        check("[11] the summary reads the mail pile AND DE 1 (one row, two numbers)",
            info.summary == want, info.summary)
        check("[11] /fac debug still prints 092's de: line after the UI pass",
            has(ns.Debug.Build(), "de         : 812 de_src=Auctionator"))
    end

    -- =================================================================== 12
    -- ...and the toon who IS the enchanter gets the local pile.
    reset()
    do
        plantAH({ [A_UNBOUND] = 500 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_UNBOUND, count = 1 } }, worn = WORN_CHEST, me = ENCH })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ENCH)
        ns.Main:Toggle()
        OpenEverySection(ns)
        local info = ns.Main.LayoutInfo() or { sections = {} }
        check("[12] the enchanter's own window has the disenchant section",
            keysOf(info) == "disenchant=1", keysOf(info))
        check("[12] ...labelled Disenchant",
            info.sections[1] and info.sections[1].label == "Disenchant",
            info.sections[1] and info.sections[1].label)
        check("[12] ...its header chip reads DE", has(tostring(headerChip("disenchant")), "DE"),
            tostring(headerChip("disenchant")))
        check("[12] ...and it is a DROP target for disenchant (the DEST_WORD wiring)",
            ns.Main.DropVerdict(headerOf("disenchant")) == "disenchant",
            tostring(ns.Main.DropVerdict(headerOf("disenchant"))))
        check("[12] ...and it carries a count", info.sections[1] and info.sections[1].count == 1)
        local want = "1 item " .. DOT .. " keep 0 " .. DOT .. " mail 0 " .. DOT .. " AH 0 " .. DOT
            .. " DE 1 " .. DOT .. " vendor 0 " .. DOT .. " look 0"
        check("[12] the summary carries DE 1 and no mail pile", info.summary == want, info.summary)
    end

    -- =================================================================== 13
    -- A bound item can never be mailed, so it never reaches a Mail section and
    -- never carries a destination -- on a regular toon it stays today's vendor.
    reset()
    do
        plantAH({})
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_BOUND, count = 1, bound = true } }, worn = WORN_CHEST })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ENCH)
        ns.Main:Toggle()
        OpenEverySection(ns)
        local info = ns.Main.LayoutInfo() or { sections = {} }
        check("[13] a bound item never appears under Mail", keysOf(info) == "vendor=1", keysOf(info))
        check("[13] ...and the drawn row carries no destination",
            rowOf(A_BOUND) and rowOf(A_BOUND).__to == nil,
            rowOf(A_BOUND) and tostring(rowOf(A_BOUND).__to))
        check("[13] ...so Fill has nothing to send for it", ns.Judge.DeliveryTo({
            verdict = "disenchant", to = ENCH,
            entry = { itemID = A_BOUND, bound = true } }) == nil)
    end

    -- =================================================================== 14
    -- The chip walk, driven through the widget the player presses: AH ->
    -- DISENCHANT -> VENDOR forward, and shift back.
    reset()
    do
        plantAH({ [A_UNBOUND] = 500 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_UNBOUND, count = 1 } }, worn = WORN_CHEST })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ENCH)
        ns.Judge:SetOverride(A_UNBOUND, "auction")     -- park it on the AH first
        ns.Main:Toggle()
        OpenEverySection(ns)
        local function ov() return ns.db.overrides[A_UNBOUND] or {} end
        check("[14] the fixture starts on the AH", ov().verdict == "auction", tostring(ov().verdict))
        check("[14] the row's chip is on screen to click", rowOf(A_UNBOUND) ~= nil)
        clickRowChip(A_UNBOUND)
        check("[14] a chip click on AH walks to DISENCHANT", ov().verdict == "disenchant",
            tostring(ov().verdict))
        check("[14] ...naming the enchanter, so it can be mailed",
            ov().to == ENCH, tostring(ov().to))
        clickRowChip(A_UNBOUND)
        check("[14] ...and on to VENDOR", ov().verdict == "vendor", tostring(ov().verdict))
        shift = true
        clickRowChip(A_UNBOUND)
        shift = false
        check("[14] shift-click walks it back to DISENCHANT", ov().verdict == "disenchant",
            tostring(ov().verdict))
    end

    -- =================================================================== 15
    -- The settings box: set the enchanter by pressing Enter in the real box,
    -- then empty it -- the window follows without a reload.
    reset()
    do
        plantAH({ [A_UNBOUND] = 500 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_UNBOUND, count = 1 } }, worn = WORN_CHEST })
        local ns = loadFresh(files)
        ns.Main:Toggle()
        ns.Settings:Open()
        local box = _G.FacteurRole_enchanter
        check("[15] the settings page carries the Enchanter box beside the bank alt",
            box ~= nil and _G.FacteurRole_bank ~= nil,
            tostring(box) .. "/" .. tostring(_G.FacteurRole_bank))
        check("[15] ...and the box says what the setting is for",
            box and box.__hint and box.__hint:GetText() == "who turns your greens into dust",
            box and box.__hint and box.__hint.GetText and box.__hint:GetText())
        if box then
            box:SetText(ENCH)
            box.__scripts.OnEnterPressed(box)
            check("[15] Enter saves roles.enchanter (account wide)",
                ns.db.roles and ns.db.roles.enchanter == ENCH,
                ns.db.roles and tostring(ns.db.roles.enchanter))
            check("[15] ...and the window re-drew with the category, no reload",
                keysOf(ns.Main.LayoutInfo()) == "mail:" .. ENCH .. "=1",
                keysOf(ns.Main.LayoutInfo()))
            box:SetText("")
            box.__scripts.OnEnterPressed(box)
            check("[15] emptying the box clears the role",
                ns.db.roles.enchanter == nil and ns.Alts:Enchanter() == nil,
                ns.db.roles and tostring(ns.db.roles.enchanter))
            check("[15] ...the hint comes back on the empty box",
                box.__hint ~= nil and box.__hint:IsShown() == true,
                box.__hint and tostring(box.__hint:IsShown()))
            check("[15] ...and the next pass drops the category (no reload)",
                keysOf(ns.Main.LayoutInfo()) == "vendor=1", keysOf(ns.Main.LayoutInfo()))
        end
    end

    -- =================================================================== 16
    -- The tooltip: the block says Disenchant, and Mail to <enchanter> when the
    -- row is outgoing.
    reset()
    do
        plantAH({ [A_UNBOUND] = 500 })
        override("Auctionator", auctionatorStub())
        buildWorld({ slots = { [1] = { id = A_UNBOUND, count = 1 } }, worn = WORN_CHEST })
        local ns = loadFresh(files)
        ns.Alts:Set("enchanter", ENCH)
        ns.Judge:Verdicts()
        local tip = fakeTip("QMTipQM093a", A_UNBOUND)
        ns.Tooltip.OnItemTooltip(tip)
        local joined = table.concat(tip.lines, " | ")
        check("[16] the outgoing tooltip reads Disenchant (the long word, not DE)",
            has(joined, "Disenchant - DE 8s 12c (Auctionator) > AH 4s 75c"), joined)
        check("[16] ...and names the action and the toon it goes to",
            has(joined, "-> Mail to Brinwen"), joined)

        -- The same item on the enchanter: done here, no destination line.
        buildWorld({ slots = { [1] = { id = A_UNBOUND, count = 1 } }, worn = WORN_CHEST, me = ENCH })
        local ns2 = loadFresh(files)
        ns2.Alts:Set("enchanter", ENCH)
        ns2.Judge:Verdicts()
        local tip2 = fakeTip("QMTipQM093b", A_UNBOUND)
        ns2.Tooltip.OnItemTooltip(tip2)
        local joined2 = table.concat(tip2.lines, " | ")
        check("[16] disenchanting here still reads Disenchant, with the reason",
            has(joined2, "Disenchant - Disenchant here: DE 8s 12c (Auctionator) > AH 4s 75c"),
            joined2)
        check("[16] ...and no Mail line (nothing leaves this toon)", not has(joined2, "Mail to"),
            joined2)
    end

    out("")
    out(("disenchant: %d checks, %d failed"):format(passes + failures, failures))
    if failures > 0 then
        error("%d check(s) failed"):format(failures)
    end
end

RUN = run
