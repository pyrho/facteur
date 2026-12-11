-- pricesgate.lua -- QM-053 evidence (a row must name the REAL blocker, and a
-- trade good must not be gated by a comparison that cannot apply to it) plus
-- QM-079's route rule: a reagent ALWAYS goes to the auction house.
--
-- The player's original report (v0.26.1, /fac debug, Brinwen in Hillsbrad) was
-- four rows that said "No AH price yet (CJ 1s 95c, Auctionator 1s 95c)" --
-- refusing on a price it was printing in the same sentence:
--
--   look 1x 20746 Lesser Wizard Oil [No AH price yet (CJ 12s 50c, Auctionator 12s 50c)]
--   look 1x  4338 Mageweave Cloth   [No AH price yet (CJ 4s 79c, Auctionator 4s 79c)]
--   look 4x  2592 Wool Cloth        [No AH price yet (CJ 1s 70c, Auctionator 1s 70c)]
--   look 10x 4306 Silk Cloth        [No AH price yet (CJ 1s 95c, Auctionator 1s 95c)]
--
-- QM-053's two defects, one suite:
--   D1  Prices:Compare returns a why-code ("no_quote" | "under_floor" |
--       "thin_margin") and Judge.RefusalText turns it into a sentence that
--       names the gate and the number it saw. A row with a price on it may
--       never say "No AH price yet".
--   D2  Judge never vendors a trade good, so "beat vendoring by 2x" cannot
--       apply to one: a material skips VENDOR_RATIO and keeps MIN_NET.
--
-- QM-079 then removed the pile those two left behind. The player's rule is
-- "always send regents to the AH": a trade good ALWAYS routes to the auction
-- house. A price gate may WARN on a reagent (the reason keeps the gate's own
-- sentence and the number) but it can never turn the row into `look`, and the
-- vendor branch can never take it. Everything above the sell stage keeps its
-- precedence: player override, keep floors, bound/quest, upgrade -- a reagent
-- with a keep minimum is still KEPT (the floor runs after the route).
--
-- EVERY copper value below is the one from the player's dump, run through the
-- real chain (fake CraftersJournal packed scan -> Prices.Quote -> Compare ->
-- Judge:Verdict), never a stubbed verdict.
--
-- Run after harness.lua (it replaces RUN, so it runs on its own):
--   cd tools/harness && node run.js <addonDir> harness.lua pricesgate.lua
--
-- Blocks:
--   [1] the dump rows: verdict AND reason, exactly
--   [2] the non-trade-good control (Ice Cold Milk 19x) still vendors
--   [3] the 2x rule still applies to non-trade-goods (thin -> vendor, fat -> AH)
--   [4] the why-codes and the two sentences are distinct
--   [5] a trade good nothing prices is an AH row (QM-079), with no bank suffix
--   [6] the surface the player reported on: /fac debug carries the same rows
--   [7] a consumable with a refused quote is NOT swept into the rule
--   [8] a reagent with a keep minimum is KEPT (the floor outranks the route)
--   [9] a player override to vendor still wins on a reagent
--  [10] thin_margin on a reagent says "posting anyway", number intact
--  [11] on the bank alt itself the reagent row does not say "-> bank alt"
--  [12] QM-145: a REFUSED quote's sentence rides the VENDOR row too (the
--       player's 1c-vs-3s-7c row named its floor); no quote -> no parenthetical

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

-- The items, with the player's numbers. `sell` and the CJ `unit` are copper per
-- PIECE; the stack maths (count, cut, floor, 2x vendor) is done by the addon.
local OIL, SILK, WOOL, MAGEWEAVE = 20746, 4306, 2592, 4338
local MILK, AXE_THIN, AXE_FAT, NOPRICE = 1179, 41003, 41004, 41005
-- QM-079's own fixtures: a consumable (classID 0, NOT a reagent) and a reagent
-- that carries a keep minimum.
local HEALING, KIT = 41006, 41007
-- QM-145: the player's under-floor row and the no-quote control.
local MRRGGL, PLAIN = 249873, 41008
local NOW = 1795821523
local ME, BANK = "Brinwen", "Coppergate"

local ITEMS = {
    -- the four rows from the dump: trade goods
    [OIL]       = { name = "Lesser Wizard Oil", classID = 7, sell = 1250, count = 1,  unit = 1250 },
    [SILK]      = { name = "Silk Cloth",        classID = 7, sell = 150,  count = 10, unit = 195 },
    [WOOL]      = { name = "Wool Cloth",        classID = 7, sell = 170,  count = 4,  unit = 170 },
    -- QM-079: no source prices it in this world (CJ has no listing for it and
    -- Auctionator is absent) -- the card's "Mageweave Cloth 1x, no quote" row.
    [MAGEWEAVE] = { name = "Mageweave Cloth",   classID = 7, sell = 479,  count = 1 },
    -- the non-trade-good controls
    [MILK]      = { name = "Ice Cold Milk",     classID = 0, sell = 6,    count = 19, unit = 18 },
    [AXE_THIN]  = { name = "Rusted Battleaxe",  classID = 2, sell = 700,  count = 1,  unit = 1100 },
    [AXE_FAT]   = { name = "Honed Battleaxe",   classID = 2, sell = 500,  count = 1,  unit = 1100 },
    -- nothing prices it (its own control: the "no price" sentence must survive)
    [NOPRICE]   = { name = "Small Spider Leg",  classID = 7, sell = 1,    count = 1 },
    -- QM-079: a consumable whose quote the floor refused (net 1s 90c < 10s).
    -- NOT a reagent, so it keeps today's route: the vendor branch.
    [HEALING]   = { name = "Healing Potion",    classID = 0, sell = 25,   count = 1, unit = 200 },
    -- QM-079: a trade good with a keep minimum set in block [8]. 20 carried,
    -- exactly the floor, so nothing is surplus and the reason stays short.
    [KIT]       = { name = "Basic Campfire Kit", classID = 7, sell = 2,   count = 20 },
    -- QM-145: the player's own row (2026-12-07, Brinwen): Mrrggl Smrrthle 1x,
    -- vendor 1c, AH unit 3s 24c -> net 3s 7c, refused by the 10s floor. And a
    -- consumable with a vendor price and NO quote at all (the no-parenthetical
    -- control).
    [MRRGGL]    = { name = "Mrrggl Smrrthle",   classID = 0, sell = 1,    count = 1, unit = 324 },
    [PLAIN]     = { name = "Refreshing Spring Water", classID = 0, sell = 25, count = 1 },
}

local function link(id)
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
end

-- The bag every block starts from. A block that needs more carries `extra`.
local BAG_IDS = { OIL, SILK, WOOL, MAGEWEAVE, MILK, AXE_THIN, AXE_FAT, NOPRICE }

local function installBags(ids)
    local run = ids or BAG_IDS
    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and #run or 0 end,
        GetContainerNumFreeSlots = function() return 0, 0 end,
        GetContainerItemLink = function(b, s)
            return b == 0 and run[s] and link(run[s]) or nil
        end,
        GetContainerItemInfo = function(b, s)
            local id = b == 0 and run[s]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.count, quality = 1,
                isBound = false, isLocked = false, hasNoValue = false, hyperlink = link(id) }
        end,
        PickupContainerItem = function() return nil end,
    })
end

--- The price table, one entry per priced item. QM-124: Auctionator is the only
--- source (the ONE fixture); QM-079 removed Mageweave from this list on purpose:
--- it is the no-quote reagent now.
local function installPrices(extra)
    local prices = {}
    for _, id in ipairs({ OIL, SILK, WOOL, MILK, AXE_THIN, AXE_FAT, HEALING }) do
        prices[tostring(id)] = ITEMS[id].unit
    end
    -- QM-145: a block may price extra ids without losing the default set.
    for _, id in ipairs(extra or {}) do prices[tostring(id)] = ITEMS[id].unit end
    override("Auctionator", InstallAuctionator({ prices = prices }))
end

--- `extra` appends item ids to the default bag (QM-079's potion and campfire kit);
--- `priced` appends ids to the price table (QM-145: one priced, one not).
local function buildWorld(extra, priced)
    local ids = {}
    for _, id in ipairs(BAG_IDS) do ids[#ids + 1] = id end
    for _, id in ipairs(extra or {}) do ids[#ids + 1] = id end
    installBags(ids)
    installPrices(priced)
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
-- THE DASHBOARD FROM THE DUMP. Four trade goods, judged in one pass. D2 makes
-- the fat stack auction; QM-079 makes EVERY one of them an AH row, with the
-- refused quote named and overridden rather than parked in Look.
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
        silk.reason == "AH 18s 52c (1s 95c ea) -> bank alt", tostring(silk.reason))
    check("[1] ...and it is addressed to the bank alt", silk.to == BANK, tostring(silk.to))

    local oil = rowFor(rows, OIL)
    check("[1] Lesser Wizard Oil 1x @12s 50c, vendor 12s 50c: net 11s 87c -> auction (D2)",
        oil.verdict == "auction", tostring(oil.verdict) .. "/" .. tostring(oil.reason))
    check("[1] ...\"AH 11s 87c (12s 50c ea) -> bank alt\"",
        oil.reason == "AH 11s 87c (12s 50c ea) -> bank alt", tostring(oil.reason))

    -- QM-079 row 2: was `look`, now an auction row that keeps the gate's number
    -- AND names the override.
    local wool = rowFor(rows, WOOL)
    check("[1] Wool Cloth 4x @1s 70c: net 6s 46c under the floor -> STILL auction",
        wool.verdict == "auction", tostring(wool.verdict) .. "/" .. tostring(wool.reason))
    check("[1] ...the reason names the floor, the number AND the override",
        wool.reason == "AH 6s 46c for this stack - under the 10s floor; reagent, posting anyway -> bank alt",
        tostring(wool.reason))
    check("[1] ...and it rides the mail to the bank alt", wool.to == BANK, tostring(wool.to))

    -- QM-079 row 3: no quote at all. The route is the answer, not "look".
    local mage = rowFor(rows, MAGEWEAVE)
    check("[1] Mageweave Cloth 1x, no quote -> auction, \"reagent -> AH (no Auctionator price yet)\"",
        mage.verdict == "auction"
            and mage.reason == "reagent -> AH (no Auctionator price yet) -> bank alt",
        tostring(mage.verdict) .. "/" .. tostring(mage.reason))
    check("[1] ...addressed to the bank alt like any other AH row", mage.to == BANK, tostring(mage.to))

    -- the literal defect: a row that prints a price may not claim there is none
    local lied = {}
    for _, r in ipairs(rows) do
        if has(r.reason, "No AH price yet") then
            lied[#lied + 1] = tostring(r.entry and r.entry.name) .. ": " .. tostring(r.reason)
        end
    end
    check("[1] no row says \"No AH price yet\" any more (the whole QM-053 bug)",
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
    check("[2] ...\"Vendor 1s 14c (AH 3s 24c for this stack - under the 10s floor)\"",
        milk.reason == "Vendor 1s 14c (AH 3s 24c for this stack - under the 10s floor)",
        tostring(milk.reason))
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
    check("[3] ...reason \"Vendor 7s 0c (AH nets 10s 45c - under 2x vendor (14s))\"",
        thin.reason == "Vendor 7s 0c (AH nets 10s 45c - under 2x vendor (14s))",
        tostring(thin.reason))

    local fat = rowFor(rows, AXE_FAT)
    check("[3] an axe netting 10s 45c vs a 5s vendor (2x = 10s) -> auction",
        fat.verdict == "auction", tostring(fat.verdict) .. "/" .. tostring(fat.reason))
    check("[3] ...\"AH 10s 45c (11s 0c ea) -> bank alt\"",
        fat.reason == "AH 10s 45c (11s 0c ea) -> bank alt", tostring(fat.reason))
end

-- ====================================================================== 4
-- THE WHY-CODES. Compare names the gate; the two refusal sentences are
-- different sentences, and each reads the numbers the gate used. This is the
-- sentence builder the GEAR/JUNK path keeps -- QM-079 only appends the reagent
-- clause, it never rewrites these.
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
-- A TRADE GOOD NOBODY PRICES IS STILL AN AH ROW (QM-079). No bank alt set in
-- this block, so the row carries no destination -- and still says "reagent".
do
    reset()
    buildWorld()
    local ns = loadFresh(files)
    local rows = ns.Judge:Verdicts()
    local none = rowFor(rows, NOPRICE)
    check("[5] an unpriced trade good -> auction, \"reagent -> AH (no Auctionator price yet)\"",
        none.verdict == "auction"
            and none.reason == "reagent -> AH (no Auctionator price yet)",
        tostring(none.verdict) .. "/" .. tostring(none.reason))
    check("[5] ...and with no bank alt set it stays local, saying so",
        none.to == nil and has(none.deHint, "no bank alt set"),
        tostring(none.to) .. "/" .. tostring(none.deHint))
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
    check("[6] /fac debug's verdicts section carries the overridden floor sentence",
        has(text, "AH 6s 46c for this stack - under the 10s floor; reagent, posting anyway"),
        text:match("verdicts[^\\n]*\\n[^\\n]*") or text:sub(1, 200))
    check("[6] ...the no-quote reagent line too",
        has(text, "reagent -> AH (no Auctionator price yet)"),
        text:sub(1, 200))
    check("[6] ...and Silk Cloth is still drawn with its AH number",
        has(text, "Silk Cloth") and has(text, "AH 18s 52c"), text:sub(1, 200))
end

-- ====================================================================== 7
-- QM-079 IS ABOUT REAGENTS, NOT "EVERYTHING THE AH REFUSED". A healing potion
-- is a consumable (classID 0): its refused quote still ends at the vendor,
-- exactly as today. This is mutant (f)'s trip wire.
do
    reset()
    buildWorld({ HEALING })
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)
    local rows = ns.Judge:Verdicts()
    local potion = rowFor(rows, HEALING)
    check("[7] Healing Potion, quote refused by the floor -> vendor, not auction",
        potion.verdict == "vendor", tostring(potion.verdict) .. "/" .. tostring(potion.reason))
    check("[7] ...\"Vendor 25c (AH 1s 90c for this stack - under the 10s floor)\" -- the gate it lost on",
        potion.reason == "Vendor 25c (AH 1s 90c for this stack - under the 10s floor)",
        tostring(potion.reason))
end

-- ====================================================================== 8
-- QM-199: THE RETIRED FLOOR NO LONGER OUTRANKS THE ROUTE. This block used to
-- prove a keep minimum beat the reagent route ("Everyone needs 20" won). The
-- account-wide floor is retired, so an OLD save that still carries the key must
-- change nothing: every reagent goes to the AH exactly as the card says.
do
    reset()
    buildWorld({ KIT })
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)
    ns.db.minPerToon = { [KIT] = 20 }
    local rows = ns.Judge:Verdicts()
    local kit = rowFor(rows, KIT)
    check("[8] an old floor leaves the reagent on the AH route",
        kit.verdict == "auction", tostring(kit.verdict) .. "/" .. tostring(kit.reason))
    check("[8] ...and no reason says \"Everyone needs\"",
        not has(tostring(kit.reason), "Everyone needs"), tostring(kit.reason))
    check("[8] ...and no FLOOR is read for it",
        kit.keepCount == nil and kit.floor == nil,
        tostring(kit.keepCount) .. "/" .. tostring(kit.floor))
    ns.db.minPerToon = nil
end

-- ====================================================================== 9
-- THE PLAYER'S OWN CALL BEATS EVERYTHING, reagents included: an override to
-- vendor keeps the item off the AH and the row says who set it.
do
    reset()
    buildWorld()
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)
    ns.Judge:SetOverride(SILK, "vendor")
    local rows = ns.Judge:Verdicts()
    local silk = rowFor(rows, SILK)
    check("[9] an override to vendor on a reagent -> vendor, the override wins",
        silk.verdict == "vendor", tostring(silk.verdict) .. "/" .. tostring(silk.reason))
    check("[9] ...reason \"You set this\"",
        silk.reason == "You set this", tostring(silk.reason))
    check("[9] ...and no destination: it never rides the mail",
        silk.to == nil, tostring(silk.to))
    ns.Judge:SetOverride(SILK, nil)
end

-- ====================================================================== 10
-- THIN MARGIN ON A REAGENT. Production cannot reach this (Prices:Compare skips
-- VENDOR_RATIO for a trade good), so the price layer is wrapped: the branch
-- still has to say "posting anyway" and keep BOTH numbers, because a future
-- Compare change must not be able to park a reagent in Look again.
do
    reset()
    buildWorld()
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)
    local real = ns.Prices.Compare
    ns.Prices.Compare = function(self, entry)
        if entry.itemID == WOOL then
            return false, 1852, 1500, 195, "CJ", 0.125, "thin_margin"
        end
        return real(self, entry)
    end
    local rows = ns.Judge:Verdicts()
    local wool = rowFor(rows, WOOL)
    check("[10] a refused thin margin on a reagent -> auction",
        wool.verdict == "auction", tostring(wool.verdict) .. "/" .. tostring(wool.reason))
    check("[10] ...\"AH nets 18s 52c - under 2x vendor (30s); reagent, posting anyway\"",
        wool.reason == "AH nets 18s 52c - under 2x vendor (30s); reagent, posting anyway -> bank alt",
        tostring(wool.reason))
end

-- ====================================================================== 11
-- THE BANK ALT ITSELF. Same rule, no self-mail: the row is auction, and the
-- "-> bank alt" suffix is a destination fact that must NOT appear on the toon
-- the item already lives on (QM-029's rule, unchanged by QM-079).
do
    reset()
    buildWorld()
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)
    override("UnitName", function() return BANK, nil end)
    local rows = ns.Judge:Verdicts()
    local wool = rowFor(rows, WOOL)
    check("[11] on the bank alt the refused reagent is still an auction row",
        wool.verdict == "auction", tostring(wool.verdict) .. "/" .. tostring(wool.reason))
    check("[11] ...with no \"-> bank alt\" suffix and no destination",
        wool.reason == "AH 6s 46c for this stack - under the 10s floor; reagent, posting anyway"
            and wool.to == nil,
        tostring(wool.reason) .. "/" .. tostring(wool.to))
    local mage = rowFor(rows, MAGEWEAVE)
    check("[11] ...and the no-quote reagent reads the same way",
        mage.verdict == "auction" and mage.reason == "reagent -> AH (no Auctionator price yet)"
            and mage.to == nil,
        tostring(mage.verdict) .. "/" .. tostring(mage.reason) .. "/" .. tostring(mage.to))
end

-- ====================================================================== 12
-- QM-145: THE REFUSED GATE RIDES THE VENDOR ROW TOO. The player's own row
-- (2026-12-07, Brinwen): Mrrggl Smrrthle 1x, vendor 1c, AH unit 3s 24c -> net
-- 3s 7c, refused by the 10s floor, so the row vendors -- and "Vendor 1c (AH 3s
-- 7c)" read as "the vendor beat the AH" on a 307x gap. QM-053's rule ("a row
-- with a price on it names the gate that refused it") was only wired into the
-- reagent and AH branches; the vendor fallback ignored the why-code it held.
-- The DECISION stands (the player's verdict): only the parenthetical moves.
-- A row with NO quote at all keeps exactly "Vendor <money>" -- no invented
-- sentence, no empty parentheses.
do
    reset()
    buildWorld({ MRRGGL, PLAIN }, { MRRGGL })
    local ns = loadFresh(files)
    ns.Alts:Set("bank", BANK)
    local rows = ns.Judge:Verdicts()
    local mrrggl = rowFor(rows, MRRGGL)
    check("[12] vendor 1c vs an AH stack netting 3s 7c -> vendor (the decision stands)",
        mrrggl.verdict == "vendor", tostring(mrrggl.verdict) .. "/" .. tostring(mrrggl.reason))
    check("[12] ...and the reason names the 10s floor, not a vendor win",
        mrrggl.reason == "Vendor 1c (AH 3s 7c for this stack - under the 10s floor)",
        tostring(mrrggl.reason))
    local plain = rowFor(rows, PLAIN)
    check("[12] a vendor row with NO quote says exactly \"Vendor 25c\"",
        plain.verdict == "vendor" and plain.reason == "Vendor 25c",
        tostring(plain.verdict) .. "/" .. tostring(plain.reason))
end

-- ====================================================================== 13
-- QM-208 (player rule, 2026-12-11): "any gain above 50s should go to AH instead
-- of vendor". A HIGH-VALUE stack (AH net >= HIGH_VALUE_NET = 5000) no longer has
-- to clear 2x the vendor -- it only has to not LOSE to it. Below the bar the 2x
-- ratio still decides, and no stack is ever listed under the vendor's copper.
-- Every row below runs the real chain (bag -> Prices:Quote -> Compare ->
-- Judge:Verdict); the wait/unequipped world is the same one the other blocks use.
do
    reset()
    local HV_LOW, HV_CLAYMORE, HV_LOSS, HV_FAT = 41010, 41011, 41012, 41013
    local HV_FLOOR, HV_MAT, HV_BOUND, HV_QUICK = 41014, 41015, 41016, 41017
    local HV_BAR, HV_MATCH = 41018, 41019
    -- unit = the GROSS per-piece buyout; net = floor(unit * count * 0.95).
    ITEMS[HV_LOW]      = { name = "Broadsword of the Bear", classID = 2, sell = 4000,  count = 1, unit = 5369 }
    ITEMS[HV_CLAYMORE] = { name = "Whetted Claymore",       classID = 2, sell = 6372,  count = 1, unit = 6304 }
    ITEMS[HV_LOSS]     = { name = "Weighted Axe",           classID = 2, sell = 9000,  count = 1, unit = 8422 }
    ITEMS[HV_FAT]      = { name = "Pristine Blade",         classID = 2, sell = 100,   count = 1, unit = 6316 }
    ITEMS[HV_FLOOR]    = { name = "Dull Dagger",            classID = 2, sell = 6000,  count = 1, unit = 948 }
    ITEMS[HV_MAT]      = { name = "Heavy Hide",             classID = 7, sell = 2000,  count = 1, unit = 527 }
    ITEMS[HV_BOUND]    = { name = "Bound Warband Mace",     classID = 2, sell = 9000,  count = 1, unit = 100000 }
    -- QM-208 review fix: same numbers as pin 1, but Midas also has a 52s
    -- QUICK-SELL -- a liquidation estimate ABOVE the 40s vendor. Quick-sell is
    -- not a price the player can bank, so it must not turn a 51s net into a
    -- vendor row: the high-value gate compares the VENDOR, not `liquid`.
    ITEMS[HV_QUICK]    = { name = "Gleaming Shortsword",    classID = 2, sell = 4000,  count = 1, unit = 5369 }
    -- QM-208 review round 2: the two BOUNDARIES. Both numbers are exact through
    -- the chain (net = floor(unit * count * 0.95)):
    --   HV_BAR  5264 * 0.95 = 5000.8 -> net 5000 (EXACTLY the bar; ">= 50s")
    --   HV_MATCH 6316 * 0.95 = 6000.2 -> net 6000 (EXACTLY the 60s vendor; a
    --           stack that matches the vendor is not a loss)
    ITEMS[HV_BAR]      = { name = "Runed Longsword",        classID = 2, sell = 4000,  count = 1, unit = 5264 }
    ITEMS[HV_MATCH]    = { name = "Tempered Falchion",      classID = 2, sell = 6000,  count = 1, unit = 6316 }
    buildWorld()
    local ids = { HV_LOW, HV_CLAYMORE, HV_LOSS, HV_FAT, HV_FLOOR, HV_MAT, HV_BOUND, HV_QUICK,
        HV_BAR, HV_MATCH }
    local bound = { [HV_BOUND] = true }
    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and #ids or 0 end,
        GetContainerNumFreeSlots = function() return 0, 0 end,
        GetContainerItemLink = function(b, s) return b == 0 and ids[s] and link(ids[s]) or nil end,
        GetContainerItemInfo = function(b, s)
            local id = b == 0 and ids[s]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.count, quality = 1,
                isBound = bound[id] or false, isLocked = false, hasNoValue = false,
                hyperlink = link(id) }
        end,
        PickupContainerItem = function() return nil end,
    })
    override("Auctionator", InstallAuctionator({ prices = {
        [tostring(HV_LOW)] = 5369, [tostring(HV_CLAYMORE)] = 6304, [tostring(HV_LOSS)] = 8422,
        [tostring(HV_FAT)] = 6316, [tostring(HV_FLOOR)] = 948, [tostring(HV_MAT)] = 527,
        [tostring(HV_BOUND)] = 100000, [tostring(HV_QUICK)] = 5369,
        [tostring(HV_BAR)] = 5264, [tostring(HV_MATCH)] = 6316 } }))
    -- QM-208 review fix: Midas carries the same 51s fair price AND a 52s quick
    -- for HV_QUICK, so `liquid` becomes 5200 while the vendor stays 4000. Only
    -- that row gets a quick value; every other high-value pin keeps liquid ==
    -- vendor, so pin 1 and pin 3 still fail for their own reason.
    InstallMidas({ fair = { [tostring(HV_QUICK)] = 5369 },
        quick = { [tostring(HV_QUICK)] = 5200 } })

    local ns = loadFresh(files)
    -- pin 7 counts the asks: a bound row must never reach the price rule at all.
    local real = ns.Prices.Compare
    local boundAsked = 0
    ns.Prices.Compare = function(self, entry)
        if entry.itemID == HV_BOUND then boundAsked = boundAsked + 1 end
        return real(self, entry)
    end
    local rows = ns.Judge:Verdicts()

    check("[13] QM-208 the constant is exported on the price module",
        ns.Prices.HIGH_VALUE_NET == 5000 and ns.Prices.MIN_NET == 1000
            and ns.Prices.VENDOR_RATIO == 2,
        tostring(ns.Prices.HIGH_VALUE_NET) .. "/" .. tostring(ns.Prices.MIN_NET)
            .. "/" .. tostring(ns.Prices.VENDOR_RATIO))

    -- pin 1: the rule change itself. 51s clears the 50s bar and the 40s vendor;
    -- the old gate refused it (40s * 2 = 80s).
    local low = rowFor(rows, HV_LOW)
    check("[13] QM-208 pin 1: vendor 40s, net 51s -> auction (the rule change)",
        low.verdict == "auction" and low.reason == "AH 51s 0c (53s 69c ea)",
        tostring(low.verdict) .. "/" .. tostring(low.reason))

    -- pin 1b (review fix): the SAME numbers with a 52s Midas quick-sell. The old
    -- guard compared `liquid` (= quick 5200) and vendored the stack; the rule
    -- compares the 40s vendor, so 51s auctions. This is the pin that catches a
    -- guard that reads `liquid` instead of `vendor`.
    local quickRow = rowFor(rows, HV_QUICK)
    local quickQuote = ns.Prices.Quote(HV_QUICK, nil, "fair")
    check("[13] QM-208 pin 1b: quick-sell 52s above the 40s vendor, net 51s -> auction (vendor is the yardstick)",
        quickRow.verdict == "auction" and quickRow.reason == "AH 51s 0c (53s 69c ea)"
            and type(quickQuote) == "table" and quickQuote.quick == 5200,
        tostring(quickRow.verdict) .. "/" .. tostring(quickRow.reason)
            .. "/quick=" .. tostring(type(quickQuote) == "table" and quickQuote.quick or nil))

    -- pin 1c (review round 2): net EXACTLY 50s 00c is AT the bar, not under it.
    -- The bar is ">= 50s"; with `>` this row falls onto the 2x arm and vendors
    -- (40s * 2 = 80s > 50s).
    local barRow = rowFor(rows, HV_BAR)
    check("[13] QM-208 pin 1c: vendor 40s, net exactly 50s 00c -> auction (the bar is >= 50s)",
        barRow.verdict == "auction" and barRow.reason == "AH 50s 0c (52s 64c ea)",
        tostring(barRow.verdict) .. "/" .. tostring(barRow.reason))

    -- pin 1d (review round 2): net EXACTLY equals the 60s vendor. Matching the
    -- vendor is not a loss, so the stack auctions; with `<=` it would be refused
    -- with the self-contradicting "AH nets 60s 0c - under vendor 60s 0c".
    local matchRow = rowFor(rows, HV_MATCH)
    check("[13] QM-208 pin 1d: net exactly equals the 60s vendor -> auction (matching is not a loss)",
        matchRow.verdict == "auction" and matchRow.reason == "AH 60s 0c (63s 16c ea)",
        tostring(matchRow.verdict) .. "/" .. tostring(matchRow.reason))

    -- pin 2: the player's own Whetted Claymore. 59s 88c against a 63s 72c vendor:
    -- high value, but listing it loses 3s 84c, so it vendors -- and says both.
    local clay = rowFor(rows, HV_CLAYMORE)
    check("[13] QM-208 pin 2: Whetted Claymore, vendor 63s 72c, net 59s 88c -> vendor, both numbers",
        clay.verdict == "vendor"
            and clay.reason == "Vendor 63s 72c (AH nets 59s 88c - under vendor 63s 72c)",
        tostring(clay.verdict) .. "/" .. tostring(clay.reason))

    -- pin 3: never list at a loss, even above 50s.
    local loss = rowFor(rows, HV_LOSS)
    check("[13] QM-208 pin 3: vendor 90s, net 80s -> vendor (never list at a loss)",
        loss.verdict == "vendor"
            and loss.reason == "Vendor 90s 0c (AH nets 80s 0c - under vendor 90s 0c)",
        tostring(loss.verdict) .. "/" .. tostring(loss.reason))

    -- pin 4: a cheap vendor item that already cleared 2x is unchanged.
    local fat = rowFor(rows, HV_FAT)
    check("[13] QM-208 pin 4: vendor 1s, net 60s -> auction (already passed 2x, unchanged)",
        fat.verdict == "auction" and fat.reason == "AH 60s 0c (63s 16c ea)",
        tostring(fat.verdict) .. "/" .. tostring(fat.reason))

    -- pin 5: the 10s floor outranks everything; its sentence is unchanged.
    local floorRow = rowFor(rows, HV_FLOOR)
    local floorQuote = compareOf(ns, floorRow)
    check("[13] QM-208 pin 5: net 9s under the floor, high vendor -> under_floor, sentence unchanged",
        floorRow.verdict == "vendor" and floorQuote.why == "under_floor"
            and floorRow.reason == "Vendor 60s 0c (AH 9s 0c for this stack - under the 10s floor)",
        tostring(floorRow.verdict) .. "/" .. tostring(floorQuote.why)
            .. "/" .. tostring(floorRow.reason))

    -- pin 6: a trade good never takes the vendor route, whatever the numbers.
    local mat = rowFor(rows, HV_MAT)
    check("[13] QM-208 pin 6: trade good, net 5s vs a 20s vendor -> still auction",
        mat.verdict == "auction" and has(mat.reason, "reagent, posting anyway"),
        tostring(mat.verdict) .. "/" .. tostring(mat.reason))

    -- pin 7: a bound row is answered before the price rule is ever asked. The
    -- ladder keeps it (the bind word is the client's), and Compare is never called.
    local boundRow = rowFor(rows, HV_BOUND)
    check("[13] QM-208 pin 7: a bound row never reaches Compare",
        boundRow.verdict ~= "auction" and boundAsked == 0
            and boundRow.reason == "Soulbound",
        tostring(boundRow.verdict) .. "/asked=" .. tostring(boundAsked)
            .. "/" .. tostring(boundRow.reason))

    -- pin 8: the sentence builder, by code (both numbers, vendor word).
    check("[13] QM-208 RefusalText(under_vendor) = \"AH nets 59s 88c - under vendor 63s 72c\"",
        ns.Judge.RefusalText("under_vendor", 5988, 6372,
            { liquid = 6372, liquidKind = "vendor" })
            == "AH nets 59s 88c - under vendor 63s 72c",
        tostring(ns.Judge.RefusalText("under_vendor", 5988, 6372,
            { liquid = 6372, liquidKind = "vendor" })))
    check("[13] ...and it still names the VENDOR when a quick-sell is higher (the gate compared the vendor)",
        ns.Judge.RefusalText("under_vendor", 5988, 6372,
            { liquid = 6400, liquidKind = "quick" })
            == "AH nets 59s 88c - under vendor 63s 72c",
        tostring(ns.Judge.RefusalText("under_vendor", 5988, 6372,
            { liquid = 6400, liquidKind = "quick" })))

    -- pin 9: the bar is visible in /fac debug without opening the Lua.
    local ok, text = pcall(ns.Debug.Build)
    text = ok and type(text) == "string" and text or ""
    check("[13] QM-208 /fac debug prices line names HIGH_VALUE_NET=5000 beside the other bars",
        has(text, "HIGH_VALUE_NET=5000") and has(text, "MIN_NET=1000")
            and has(text, "VENDOR_RATIO=2"),
        text:match("prices     : ([^\n]*)") or text:sub(1, 200))
end

out(("== pricesgate.lua :: %d PASS / %d FAIL =="):format(passes, failures))

end

RUN = run
