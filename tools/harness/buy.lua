-- buy.lua -- QM-146 evidence: the floor-shortfall BUY, logic only.
--
-- The player asked (2026-12-07) for one button on the bank alt that buys what
-- the account's floors are short of: "A needs 3 potions, B needs 4, the bank alt
-- has 5, so buy the 2 missing". The spend-money call belongs to the next card;
-- THIS suite proves what can be proven without it -- the shortfall arithmetic,
-- the live-listing quote (cheapest first, across listings, with the identifiers
-- a buy would need), and the pre-flight gates with one stable sentence each.
--
-- Run after harness.lua (it replaces RUN, so it runs alone):
--   cd tools/harness && node run.js <addonDir> harness.lua buy.lua
--
-- Blocks:
--   [1]  wiring: ns.Buy exists, the five entry points are functions, and the
--        module is in the toc/run.js list (the two lists the gate reads).
--   [2]  Shortfall(): the player's own arithmetic (3 + 4 wanted, 5 in the bank
--        -> 2; 9 in the bank -> 0), no floor / Syndicator off answered as
--        "cannot say" (nil, never 0), and Judge's own `missing` carried beside
--        it so the ONE documented divergence is visible in the dump.
--   [3]  Quote(): cheapest listing first (not the first row), a fill that spans
--        several listings, a commodity bought in PART, whole item stacks (and
--        the smaller stack preferred over an overshoot), bid-only auctions
--        skipped, and the two "no rows" sentences told apart.
--   [4]  PreFlight(): every gate names itself -- nothing to buy, combat, the
--        house (closed vs cannot tell), no live listings, no market line, a
--        stale line, the player's own cap, and the 3x market multiple with its
--        numbers -- plus the SETTING moving the cap with no code change.
--   [5]  Ask(): one search query, counted; the second inside the gap refused;
--        a closed house / no API refused with their own sentences.
--   [6]  the `buy` Dump section: present, read-only, byte-identical twice.
--   [7]  guardrail: no purchase call anywhere in src (the next card owns the
--        only one), and Buy.lua never spells the Classic window global.
--   [8]  QM-156, the listing: a floor shortfall is LISTED whether or not the
--        recorder can price it (with its gate sentence), the stored market line is
--        found under the house the save actually holds (not the one the live
--        client would name), the bank alt's own reserve does not eat the row, and
--        the Dump's `short items=N` IS the list's count (the LOW STOCK notice's).

unpack = unpack or table.unpack

local out = print
local failures, passes = 0, 0
local function check(name, cond, detail)
    if cond then
        passes = passes + 1
        out("PASS  " .. name)
    else
        failures = failures + 1
        out("FAIL  " .. name .. (detail ~= nil and ("  :: " .. tostring(detail)) or ""))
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

local LoadFile = _G.LoadFile or function(file, ns)
    local chunk, err = load(file.code, "@" .. file.name)
    if not chunk then error("LOAD error: " .. file.name .. ": SYNTAX " .. tostring(err), 0) end
    local ok, e = pcall(chunk, "Facteur", ns)
    if not ok then error("LOAD error: " .. file.name .. ": " .. tostring(e), 0) end
    return true
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do
        if LoadFile(f, ns) == false then
            error("LOAD error: " .. tostring(f.name) .. " refused", 0)
        end
    end
    return ns
end

local CLOCK = 1765000000   -- one fixed wall clock, so an age is a number
local SECRET = 77777

-- What the client would answer. Every read is counted, so "the quote asked the
-- client" and "the pre-flight bought nothing" are numbers and not promises.
local AH = { commodity = {}, item = {}, has = {}, sent = 0, throwing = false,
    calls = 0, ready = nil }

local function installAH()
    override("C_AuctionHouse", {
        GetNumCommoditySearchResults = function(id)
            AH.calls = AH.calls + 1
            if AH.throwing then error("the AH refused", 0) end
            return #(AH.commodity[id] or {})
        end,
        GetCommoditySearchResultInfo = function(id, i)
            AH.calls = AH.calls + 1
            local row = (AH.commodity[id] or {})[i]
            if not row then return nil end
            return { itemID = id, quantity = row[2], unitPrice = row[3],
                auctionID = row[1], owners = {} }
        end,
        MakeItemKey = function(id) return { itemID = id, itemLevel = 0, itemSuffix = 0 } end,
        GetNumItemSearchResults = function(key)
            AH.calls = AH.calls + 1
            return #(AH.item[key and key.itemID or 0] or {})
        end,
        GetItemSearchResultInfo = function(key, i)
            AH.calls = AH.calls + 1
            local row = (AH.item[key and key.itemID or 0] or {})[i]
            if not row then return nil end
            return { itemKey = key, quantity = row[2], buyoutAmount = row[3],
                auctionID = row[1] }
        end,
        HasSearchResults = function(key)
            AH.calls = AH.calls + 1
            return AH.has[key and key.itemID or 0] == true
        end,
        SendSearchQuery = function(key, sorts, separate)
            AH.asked = { key = key and key.itemID, sorts = sorts, separate = separate }
            AH.sent = AH.sent + 1
            return true
        end,
        IsThrottledMessageSystemReady = function()
            if AH.ready == nil then return true end
            return AH.ready
        end,
        -- The purchase calls exist in the stub ON PURPOSE (with counters) so a
        -- mutant that calls one is CAUGHT by the counter, not by a crash.
        PlaceBid = function() AH.bought = (AH.bought or 0) + 1 return false end,
        StartCommoditiesPurchase = function() AH.bought = (AH.bought or 0) + 1 return false end,
        ConfirmCommoditiesPurchase = function() AH.bought = (AH.bought or 0) + 1 return false end,
    })
end

-- One Syndicator answer for every character: the shape GetInventoryInfoByItemID
-- returns (info.characters[i].character/.bags/.bank/.mail).
local SYND = { calls = 0, throwing = false }

local function installSynd(spec)
    override("Syndicator", { API = {
        GetInventoryInfoByItemID = function(id)
            SYND.calls = SYND.calls + 1
            if SYND.throwing then error("syndicator refused", 0) end
            local rows = (spec and spec.items and spec.items[id]) or {}
            return { characters = rows }
        end,
        GetAllCharacters = function() return (spec and spec.names) or {} end,
        IsReady = function() return true end,
    } })
end

--- Plant one recorder scan so Market.Series (and so B.MarketLine) has a line.
--- The house key defaults to the recorder's own "unknown" (no house resolved in
--- the VM); QM-156 plants a real house key too, to prove the lookup finds the
--- scans the save actually holds.
local function plantScan(ns, id, d5, min, t, house)
    local agg = ns.Market.AggPack({ { id = id, min = min, n = 2, units = 20,
        median = d5, d5 = d5 } })
    ns.db.market = { houses = { [house or "unknown"] = { scans = { { t = t, agg = agg, auctions = 20 } } } } }
end

-- The player's roster: Amelia (you), Brinwen (bank alt), Cedric short 3,
-- Demetrius short 4. QM-199: the floor is PER TOON now, so the bags are the
-- only fixture knob -- Cedric and Demetrius are floored at 20 by `world()`'s
-- `db.stock` seed (or by `opts.holds`), and their gaps are 20 - bags.
local function spec(opts)
    local bank = opts.bank or 5
    return {
        names = { "Amelia", "Brinwen", "Cedric", "Demetrius" },
        items = {
            [2589] = {
                { character = "Amelia", bags = 0, bank = 0, mail = 0 },
                { character = "Brinwen", bags = bank, bank = 0, mail = 0 },
                { character = "Cedric", bags = opts.cedric or 17, bank = 0, mail = 0 },
                { character = "Demetrius", bags = opts.demetrius or 16, bank = 0, mail = 0 },
            },
        },
    }
end

local function world(opts)
    opts = opts or {}
    reset()
    AH = { commodity = opts.commodity or {}, item = opts.item or {}, has = opts.has or {},
        sent = 0, throwing = false, calls = 0, ready = opts.ready, bought = 0 }
    if opts.noAH then
        _G.C_AuctionHouse = nil
    else
        installAH()
    end
    SYND = { calls = 0, throwing = opts.syndThrowing == true }
    if opts.noSynd then
        _G.Syndicator = nil
    else
        installSynd(opts.spec or spec(opts))
    end
    if opts.noFrame then
        override("AuctionHouseFrame", nil)
    else
        override("AuctionHouseFrame", { IsShown = function() return opts.open == true end })
    end
    override("InCombatLockdown", function() return opts.combat == true end)
    override("issecretvalue", function(v) return v == SECRET end)
    override("print", function() end)
    override("UnitName", function() return opts.char or "Amelia" end)
    override("GetUnitName", function() return nil end)
    override("GetTime", function() return 100 end)
    override("time", function() return CLOCK end)
    local db = opts.db or {}
    -- QM-199: the floor model is the PER-TOON book (`db.stock[toonKey][itemKey]
    -- .hold`, the STOCK page's own rows), not the retired account-wide
    -- `db.minPerToon`. The suite's roster: Cedric and Demetrius each want 20 of
    -- 2589 and hold 17 and 16 in their bags -- the player's own "3 + 4" example.
    if opts.floor ~= false and db.stock == nil then
        local hold = opts.hold or 20
        db.stock = {
            cedric = { ["2589"] = { hold = hold, toon = "Cedric" } },
            demetrius = { ["2589"] = { hold = hold, toon = "Demetrius" } },
        }
    end
    if opts.holds then db.stock = opts.holds end
    if db.roles == nil and opts.bankName ~= false then db.roles = { bank = "Brinwen" } end
    _G.FacteurDB = db
    local ns = loadFresh(FILES)
    ns.Buy.Reset()
    if opts.scan ~= false then
        plantScan(ns, opts.scanID or 2589, opts.d5 or 100, opts.min or 100, opts.scanAt or CLOCK,
            opts.house)
    end
    return ns
end

local function srcCode(name)
    for _, f in ipairs(FILES) do
        if f.name == name then return f.code end
    end
    return nil
end

local function countOf(text, needle)
    local n, at = 0, 1
    while true do
        local a, b = text:find(needle, at, true)
        if not a then return n end
        n = n + 1
        at = b + 1
    end
end

-- -------------------------------------------------------------------- RUN
local function run(files)
    FILES = files

    -- ===================================================================== 1
    -- Wiring.
    do
        local ns = world({})
        check("[1] the buy module is wired as ns.Buy",
            type(ns.Buy) == "table", type(ns.Buy))
        local fns = { "Shortfall", "Detail", "Quote", "PreFlight", "Ask", "MarketLine",
            "Status", "List", "Unqueried", "AskUnqueried" }
        local missing = {}
        for _, name in ipairs(fns) do
            if type(ns.Buy[name]) ~= "function" then missing[#missing + 1] = name end
        end
        check("[1] every entry point is a function", #missing == 0, table.concat(missing, ", "))
        check("[1] the default multiple is a number the settings page can override",
            type(ns.Buy.MAX_MARKET_MULT) == "number" and ns.Buy.MAX_MARKET_MULT == 3,
            ns.Buy.MAX_MARKET_MULT)
        local code = srcCode("Logic/Buy.lua")
        check("[1] Logic/Buy.lua ships in the file list", type(code) == "string")
    end

    -- ===================================================================== 2
    -- The shortfall: Judge.Demand's own gaps, and nothing invented on top of it.
    do
        -- QM-199: the floor is the PER-TOON book now, so the fixture is the book
        -- itself: Cedric wants 20 of 2589 and holds 17, Demetrius wants 20 and
        -- holds 16 -- the player's own "3 + 4" example.
        local ns = world({})
        local want, why = ns.Buy.Shortfall(2589)
        check("[2] Cedric short 3 + Demetrius short 4: 7 to buy", want == 7,
            ("want=%s why=%s"):format(tostring(want), tostring(why)))
        local det = ns.Buy.Detail(2589)
        check("[2] ...the demand is the two holds (40) and 33 of it is held",
            det and det.demand == 40 and det.held == 33,
            det and ("demand=%s held=%s"):format(det.demand, det.held))
        check("[2] ...and the row is drawn against the biggest hold asked for",
            det and det.floor == 20, det and tostring(det.floor))
        check("[2] ...one entry per toon that ASKS, each with its own gap",
            det and #det.toons == 2 and det.toons[1].gap + det.toons[2].gap == 7,
            det and ("toons=%d"):format(#det.toons))
        check("[2] ...which is the demand pass's own sum (the two surfaces cannot disagree)",
            det and #det.toons == 2
                and want == det.toons[1].gap + det.toons[2].gap,
            det and ("want=%s gaps=%s+%s"):format(tostring(want),
                tostring(det.toons[1] and det.toons[1].gap),
                tostring(det.toons[2] and det.toons[2].gap)))

        -- QM-199: the bank alt's SPARE no longer nets out of the buy. The
        -- account-wide pass that subtracted it is retired; the bank alt's stock
        -- above its own floor is DELIVERED by FILL MAIL (QM-196), and the units
        -- to BUY are what each toon's own floor is short of.
        ns = world({ bank = 25 })
        local wantSpare, whySpare = ns.Buy.Shortfall(2589)
        local detSpare = ns.Buy.Detail(2589)
        check("[2] the bank alt's spare does not net out of the buy: still 7", wantSpare == 7,
            ("want=%s why=%s"):format(tostring(wantSpare), tostring(whySpare)))
        check("[2] ...and the detail carries no routable-share fiction",
            detSpare and detSpare.routable == nil and detSpare.bankShare == nil
                and detSpare.bankHeld == nil,
            detSpare and ("routable=%s share=%s bankHeld=%s"):format(
                tostring(detSpare.routable), tostring(detSpare.bankShare),
                tostring(detSpare.bankHeld)))

        -- Every floored toon at or above its hold: nothing to buy.
        ns = world({ cedric = 20, demetrius = 20 })
        local wantFull, whyFull = ns.Buy.Shortfall(2589)
        local detFull = ns.Buy.Detail(2589)
        check("[2] a toon holding its whole hold is not short: buy 0", wantFull == 0,
            ("want=%s why=%s"):format(tostring(wantFull), tostring(whyFull)))
        check("[2] ...and the demand still says who asked for how much",
            detFull and detFull.demand == 40 and detFull.held == 40,
            detFull and ("demand=%s held=%s"):format(detFull.demand, detFull.held))

        -- Over-held toons answer 0, never nil: "covered" is a number.
        ns = world({ cedric = 25, demetrius = 21 })
        local over, whyOver = ns.Buy.Shortfall(2589)
        check("[2] over-held toons answer 0, not `cannot say`", over == 0, tostring(whyOver))

        ns = world({})
        local n, whyNo = ns.Buy.Shortfall(9999)
        check("[2] no floor set is `cannot say`, never 0",
            n == nil and has(whyNo, "no floor is set for it"), tostring(whyNo))

        ns = world({ noSynd = true })
        local n2, whySynd = ns.Buy.Shortfall(2589)
        check("[2] Syndicator absent is `cannot say`, never 0",
            n2 == nil and whySynd ==
                "Syndicator cannot say how much a toon holds (off or still warming up)",
            tostring(whySynd))

        ns = world({ syndThrowing = true })
        local n3, whyThrow = ns.Buy.Shortfall(2589)
        check("[2] ...and so is a THROWING Syndicator (fail closed, not 0)",
            n3 == nil and whyThrow ==
                "Syndicator cannot say how much a toon holds (off or still warming up)",
            tostring(whyThrow))
    end

    -- ===================================================================== 3
    -- The quote: cheapest first, across listings, with buyable identifiers.
    do
        -- (a) the FIRST row is the expensive one: the plan must take the cheap.
        local ns = world({ open = true, commodity = {
            [2589] = { { 11, 3, 500 }, { 12, 5, 300 } } } })
        local plan, why = ns.Buy.Quote(2589, 2)
        check("[3] the quote takes the CHEAPEST listing, not the first row",
            plan and plan.rows[1].auctionID == 12, plan and plan.rows[1].auctionID or why)
        check("[3] ...for the units asked, at the cheap unit price",
            plan and plan.units == 2 and plan.cost == 600 and plan.minUnit == 300,
            plan and ("units=%s cost=%s unit=%s"):format(plan.units, plan.cost, plan.minUnit))
        check("[3] ...and a commodity listing is bought in PART (2 of its 5)",
            plan and plan.rows[1].quantity == 2, plan and plan.rows[1].quantity)

        -- (b) a fill that spans three one-unit listings.
        ns = world({ open = true, commodity = {
            [2589] = { { 21, 1, 100 }, { 22, 1, 200 }, { 23, 1, 300 } } } })
        plan = ns.Buy.Quote(2589, 2)
        check("[3] two units span two listings, cheapest first",
            plan and plan.units == 2 and plan.cost == 300 and #plan.rows == 2
                and plan.rows[1].auctionID == 21 and plan.rows[2].auctionID == 22,
            plan and ("units=%s cost=%s rows=%s"):format(plan.units, plan.cost, #plan.rows))

        -- (c) a market that cannot cover the want says so with its numbers.
        ns = world({ open = true, commodity = { [2589] = { { 31, 1, 100 } } } })
        local none, whyShort = ns.Buy.Quote(2589, 2)
        check("[3] a short market refuses with the units it has",
            none == nil and has(whyShort, "the market lists only 1 of the 2 units"), tostring(whyShort))

        -- (d) item auctions: a whole stack, and the SMALLER stack preferred so
        -- the buy does not overshoot the want.
        ns = world({ open = true, item = {
            [2589] = { { 41, 5, 500 }, { 42, 2, 300 } } } })
        plan = ns.Buy.Quote(2589, 2)
        check("[3] an item auction is bought as a WHOLE stack",
            plan and plan.source == "item" and plan.rows[1].auctionID == 42
                and plan.rows[1].quantity == 2 and plan.cost == 300,
            plan and ("rows=%s cost=%s"):format(#plan.rows, plan.cost))
        check("[3] ...and it does not overshoot when a fitting stack exists",
            plan and plan.overshoot == false, plan and tostring(plan.overshoot))

        ns = world({ open = true, item = { [2589] = { { 43, 5, 500 } } } })
        plan = ns.Buy.Quote(2589, 2)
        check("[3] with only a big stack it buys it and SAYS it overshoots",
            plan and plan.units == 5 and plan.overshoot == true,
            plan and ("units=%s overshoot=%s"):format(plan.units, tostring(plan.overshoot)))

        -- (e) a bid-only auction has no buyout: not buyable now.
        ns = world({ open = true, item = { [2589] = { { 44, 1, nil } } } })
        local bidOnly, whyBid = ns.Buy.Quote(2589, 1)
        check("[3] a bid-only auction is skipped, and the answer still names the market",
            bidOnly == nil and has(whyBid, "the market lists none of it right now"), tostring(whyBid))

        -- (f) the two empty answers are DIFFERENT facts.
        ns = world({ open = true })
        local never, whyNever = ns.Buy.Quote(2589, 1)
        check("[3] nothing cached and no search ever run: `ask the auction house first`",
            never == nil and has(whyNever, "no live listings: ask the auction house for it first"),
            tostring(whyNever))
        ns = world({ open = true, has = { [2589] = true } })
        local empty, whyEmpty = ns.Buy.Quote(2589, 1)
        check("[3] a search that came back empty is `the market lists none`",
            empty == nil and has(whyEmpty, "the market lists none of it right now"), tostring(whyEmpty))
    end

    -- ===================================================================== 4
    -- The pre-flight: every refusal names its gate.
    do
        local commodity = { [2589] = { { 51, 5, 400 } } }   -- 4s a unit

        local ns = world({ open = true, commodity = commodity })
        local ok, why, plan = ns.Buy.PreFlight(2589, 2)
        check("[4] a unit above 3x the market line is refused, naming the numbers",
            ok == false and has(why, "the cheapest unit 4s 00c is over the 3x cap 3s 00c")
                and has(why, "(market line 1s 00c)"), tostring(why))
        check("[4] ...and no plan rides along on a refusal", plan == nil)

        -- the SETTING moves the cap: 5x 1s = 5s, so the same 4s unit passes.
        ns = world({ open = true, commodity = commodity,
            db = { stock = { cedric = { ["2589"] = { hold = 20, toon = "Cedric" } },
                    demetrius = { ["2589"] = { hold = 20, toon = "Demetrius" } } },
                roles = { bank = "Brinwen" },
                buy = { mult = 5 } } })
        ok, why, plan = ns.Buy.PreFlight(2589, 2)
        check("[4] the multiple is a SETTING: 5x lets the same 4s unit through",
            ok == true and type(plan) == "table" and plan.cost == 800, tostring(why))

        -- the player's own cap wins over the multiple, and says so.
        ns = world({ open = true, commodity = commodity })
        ok, why = ns.Buy.PreFlight(2589, 2, 250)
        check("[4] the player's own cap refuses with ITS sentence",
            ok == false and has(why, "the cheapest unit 4s 00c is over your cap 2s 50c"), tostring(why))

        ns = world({ open = true, commodity = commodity, combat = true })
        ok, why = ns.Buy.PreFlight(2589, 2)
        check("[4] combat alone refuses: in combat", ok == false and why == "in combat", tostring(why))

        ns = world({ open = false, commodity = commodity })
        ok, why = ns.Buy.PreFlight(2589, 2)
        check("[4] a closed house refuses: the auction house is not open",
            ok == false and why == "the auction house is not open", tostring(why))

        ns = world({ noFrame = true, commodity = commodity })
        ok, why = ns.Buy.PreFlight(2589, 2)
        check("[4] an unreadable house is its OWN sentence, not `closed`",
            ok == false and why == "cannot tell whether the auction house is open", tostring(why))

        ns = world({ open = true, commodity = commodity })
        ok, why = ns.Buy.PreFlight(2589, 0)
        check("[4] want 0 refuses: nothing to buy",
            ok == false and why == "nothing to buy: no floor is short of it", tostring(why))

        -- want omitted: the floors answer, and an UNKNOWN shortfall keeps its
        -- own sentence -- "nobody is short" is not "cannot say".
        ns = world({ open = true, commodity = commodity, noSynd = true })
        ok, why = ns.Buy.PreFlight(2589, nil)
        check("[4] an unreadable floor answer is not `nothing to buy`",
            ok == false and why ==
                "Syndicator cannot say how much a toon holds (off or still warming up)",
            tostring(why))

        ns = world({ open = true, commodity = commodity, cedric = 20, demetrius = 20 })
        ok, why = ns.Buy.PreFlight(2589, nil)
        check("[4] want omitted and everybody covered: nothing to buy",
            ok == false and why == "nothing to buy: no floor is short of it", tostring(why))

        ns = world({ open = true, commodity = commodity, scan = false })
        ok, why = ns.Buy.PreFlight(2589, 2)
        check("[4] no market line refuses, naming the recorder",
            ok == false and has(why, "no market line for it: the recorder has not scanned it"),
            tostring(why))

        -- QM-251: the LIVE source outranks the frozen recorder store. The old
        -- order walked `ns.Market.Series` first, so a stored scan's age was
        -- reported as a live-market age -- and the "rescan" it advised could
        -- never be done, because nothing writes that store any more (QM-174).
        -- (a) a 9-day-old stored scan PLUS a live Midas line: the line is
        -- Midas's, unmarked as frozen, and the plan STAGES.
        ns = world({ open = true, commodity = { [2589] = { { 52, 5, 400 } } },
            scanAt = CLOCK - 9 * 86400 })
        InstallMidas({ current = { ["2589"] = 400 },
            info = { ["2589"] = { lastSeen = CLOCK } } })
        local liveLine, liveWhy = ns.Buy.MarketLine(2589)
        check("[4] (a) a live Midas line outranks a 9-day-old stored scan",
            type(liveLine) == "table" and liveLine.unit == 400
                and liveLine.kind == "midas current" and liveLine.frozen == nil
                and liveWhy == nil,
            ("unit=%s kind=%s frozen=%s why=%s"):format(tostring(liveLine and liveLine.unit),
                tostring(liveLine and liveLine.kind), tostring(liveLine and liveLine.frozen),
                tostring(liveWhy)))
        ok, why, plan = ns.Buy.PreFlight(2589, 2)
        check("[4] (a) ...so the plan STAGES instead of refusing on that age",
            ok == true and type(plan) == "table" and plan.cost == 800,
            ("ok=%s why=%s cost=%s"):format(tostring(ok), tostring(why),
                tostring(plan and plan.cost)))
        -- ...and the ceiling is 3 x the MIDAS price (12s), not 3 x the stored
        -- 1s: a 12s 01c lot is refused and the sentence names both numbers.
        ns = world({ open = true, commodity = { [2589] = { { 53, 5, 1201 } } },
            scanAt = CLOCK - 9 * 86400 })
        InstallMidas({ current = { ["2589"] = 400 },
            info = { ["2589"] = { lastSeen = CLOCK } } })
        ok, why = ns.Buy.PreFlight(2589, 2)
        check("[4] (a) ...and the cap is 3x the Midas current price, named",
            ok == false and has(why, "over the 3x cap 12s 00c")
                and has(why, "(market line 4s 00c)"), tostring(why))

        -- (b) no Midas, no Auctionator: the stored scan is all there is, and its
        -- age is the FROZEN store's -- the refusal must say so instead of
        -- sending him to rescan something no code path can refresh.
        ns = world({ open = true, commodity = commodity, scanAt = CLOCK - 9 * 86400 })
        local frozenLine, frozenWhy = ns.Buy.MarketLine(2589)
        check("[4] (b) with no live source the stored line is marked frozen",
            type(frozenLine) == "table" and frozenLine.unit == 100
                and frozenLine.frozen == true and frozenWhy == nil,
            ("unit=%s frozen=%s why=%s"):format(tostring(frozenLine and frozenLine.unit),
                tostring(frozenLine and frozenLine.frozen), tostring(frozenWhy)))
        ok, why = ns.Buy.PreFlight(2589, 2)
        check("[4] (b) a frozen stored line names the retired recorder, not a rescan",
            ok == false and why == "the saved market scan for it is 9 days old "
                .. "and the recorder is retired: Facteur cannot price a buy from it",
            tostring(why))

        -- (c) the LIVE age is still a real one: Midas scanned it 9 days ago, so
        -- "rescan before buying" is advice he can actually follow.
        ns = world({ open = true, commodity = commodity, scanAt = CLOCK - 9 * 86400 })
        InstallMidas({ current = { ["2589"] = 400 },
            info = { ["2589"] = { lastSeen = CLOCK - 9 * 86400 } } })
        ok, why = ns.Buy.PreFlight(2589, 2)
        check("[4] (c) a 9-day-old Midas line still refuses with the rescan sentence",
            ok == false and why == "the market line is 9 days old: rescan before buying",
            tostring(why))

        ns = world({ open = true })
        ok, why = ns.Buy.PreFlight(2589, 2)
        check("[4] no live listings passes the quote's sentence through",
            ok == false and has(why, "no live listings: ask the auction house for it first"),
            tostring(why))

        -- the pre-flight bought NOTHING: the stub's counter is the number.
        check("[4] the pre-flight made no purchase call", (AH.bought or 0) == 0, AH.bought)
        check("[4] ...and left its refusal in the Dump's slot",
            ns.Buy.Last() ~= nil and has(ns.Buy.Last(), "no live listings"),
            tostring(ns.Buy.Last()))
    end

    -- ===================================================================== 5
    -- Ask(): the search request (a read), guarded.
    do
        local ns = world({ open = true })
        local ok, why = ns.Buy.Ask(2589)
        check("[5] Ask issues ONE search query",
            ok == true and AH.sent == 1 and AH.asked and AH.asked.key == 2589,
            ("ok=%s sent=%s"):format(tostring(ok), AH.sent))
        local again, whyAgain = ns.Buy.Ask(2589)
        check("[5] a second ask inside the gap is refused",
            again == false and has(whyAgain, "asked a moment ago"), tostring(whyAgain))
        check("[5] ...and the client saw only the first one", AH.sent == 1, AH.sent)

        ns = world({ open = false })
        ok, why = ns.Buy.Ask(2589)
        check("[5] a closed house refuses to ask", ok == false
            and why == "the auction house is not open", tostring(why))

        ns = world({ noAH = true })
        ok, why = ns.Buy.Ask(2589)
        check("[5] no search API refuses with its own sentence",
            ok == false and has(why, "no auction house search API"), tostring(why))

        ns = world({ open = true, ready = false })
        ok, why = ns.Buy.Ask(2589)
        check("[5] a throttled house refuses to ask",
            ok == false and why == "the auction house is not ready", tostring(why))
    end

    -- ===================================================================== 6
    -- /fac debug: the buy section, read-only.
    do
        local ns = world({ open = true, commodity = { [2589] = { { 61, 5, 400 } } } })
        override("C_AddOns", { GetAddOnMetadata = function(addon, field)
            if addon == "Facteur" and field == "Version" then return _G.__tocVersion end
        end })
        _G.__tocVersion = ns.version
        local ok, text = pcall(ns.Debug.Build)
        check("[6] the Dump builds", ok and type(text) == "string", text)
        text = ok and text or ""
        check("[6] it carries a `buy` section", has(text, "\nbuy        :"), "no buy header")
        local section = text:match("\nbuy        : ([^\n]*)") or ""
        check("[6] ...that says how many items are short", has(section, "short items=1"), section)
        local second = text:match("short: ([^\n]*)") or ""
        check("[6] ...and the per-item shortfall row", has(second, "2589 short 7 of 20"), second)
        local whyline = text:match("why: ([^\n]*)") or ""
        check("[6] ...and a `why:` line that says nothing is standing in the way", has(whyline, "none"),
            whyline)
        check("[6] ...which is the SAME list the buy surface reads (Buy.List)",
            type(ns.Buy.List) == "function" and #ns.Buy.List() == 1,
            type(ns.Buy.List) == "function" and #ns.Buy.List() or "no Buy.List")
        local ok2, text2 = pcall(ns.Debug.Build)
        check("[6] two dumps of the same second are identical (the buy section is a READ)",
            ok and ok2 and text == text2, "the dump moved between two builds")
        local after = (text2:match("\nbuy        : ([^\n]*)") or "")
        check("[6] ...and the section itself did not change", after == section,
            ("%s -> %s"):format(section, after))
    end

    -- ===================================================================== 7
    -- Guardrail: this card ships NO purchase call and no scan request.
    do
        local banned = { "PlaceBid", "StartCommoditiesPurchase",
            "ConfirmCommoditiesPurchase", "PostItem", "PostCommodity",
            "ConfirmPostItem", "ConfirmPostCommodity", "ReplicateItems" }
        local hits = {}
        for _, f in ipairs(FILES) do
            -- A CALL, not a mention: this file's own header names the calls it
            -- refuses to make, and a guardrail that fails on prose is a
            -- guardrail nobody can keep green.
            local body = f.code:gsub("%-%-[^\n]*", "")
            for _, name in ipairs(banned) do
                if body:find(name .. "%s*%(") then
                    hits[#hits + 1] = name .. "( in " .. f.name
                end
            end
        end
        check("[7] no purchase call and no scan request anywhere in src",
            #hits == 0, table.concat(hits, ", "))

        local code = srcCode("Logic/Buy.lua") or ""
        local body = code:gsub("%-%-[^\n]*", "")
        check("[7] Buy.lua itself makes none of them",
            not body:find("PlaceBid%s*%(") and not body:find("StartCommoditiesPurchase%s*%(")
                and not body:find("PostItem%s*%("),
            "a purchase call is in Logic/Buy.lua")
        check("[7] ...and never spells the Classic window global",
            not body:find("AuctionFrame", 1, true), "AuctionFrame in Logic/Buy.lua")
        check("[7] ...every client read goes through ns.Call / ns.PCall",
            countOf(body, "ns.Call(") >= 7 and countOf(body, "ns.PCall(") == 1,
            ("ns.Call=%d ns.PCall=%d"):format(countOf(body, "ns.Call("), countOf(body, "ns.PCall(")))
    end

    -- ===================================================================== 8
    -- QM-156: the LISTING tells the truth. The bank alt printed `short items=0`
    -- while the LOW STOCK notice above it said "3 items - 28 short": the rows were
    -- zeroed by the bank alt's own reserve and the dump never said why.
    do
        -- (a) a floor shortfall and NO market line: listed WITH its gate sentence.
        local ns = world({ bank = 20, scan = false })
        local rows = ns.Buy.List()
        check("[8] (a) a shortfall the recorder has never priced is LISTED, not dropped",
            #rows == 1 and rows[1].id == 2589 and rows[1].want == 7,
            ("rows=%d id=%s want=%s"):format(#rows, rows[1] and rows[1].id or "-",
                rows[1] and rows[1].want or "-"))
        check("[8] (a) ...with the gate sentence on the row itself",
            rows[1] ~= nil and rows[1].line == nil
                and has(rows[1].why, "no market line for it: the recorder has not scanned it"),
            rows[1] and tostring(rows[1].why))

        ns = world({ bank = 20, scan = false, open = true,
            commodity = { [2589] = { { 71, 10, 400 } } } })
        local ok, why = ns.Buy.PreFlight(2589, 7)
        check("[8] (a) ...and the press refuses with that SAME sentence, buying nothing",
            ok == false and has(why, "no market line for it") and (AH.bought or 0) == 0,
            tostring(why))

        -- (b) the stored line sits under a house key the live client does not
        -- report (the bank alt's own dump: `house=unknown`, stored=11 scans).
        ns = world({ bank = 20, house = "stormwind" })
        local lo = ns.Buy.MarketLine(2589)
        check("[8] (b) a line stored under ANOTHER house key is still found",
            type(lo) == "table" and lo.unit == 100, tostring(lo))
        local walk = world({ bank = 20, house = "stormwind", open = true,
            commodity = { [2589] = { { 72, 12, 100 } } } })
        local okw, whyw = walk.Buy.PreFlight(2589, 7)
        check("[8] (b) ...so the price ceiling is not the thing that refuses", okw == true,
            tostring(whyw))

        -- ...and when the LIVE house has a line of its own, that one wins.
        ns = world({ bank = 20 })
        local aggLive = ns.Market.AggPack({ { id = 2589, min = 77, n = 2, units = 20,
            median = 77, d5 = 77 } })
        local aggOld = ns.Market.AggPack({ { id = 2589, min = 999, n = 2, units = 20,
            median = 999, d5 = 999 } })
        ns.db.market = { houses = {
            unknown = { scans = { { t = CLOCK, agg = aggLive, auctions = 20 } } },
            stormwind = { scans = { { t = CLOCK - 500, agg = aggOld, auctions = 20 } } } } }
        local live = ns.Buy.MarketLine(2589)
        check("[8] (b) ...and the live house's own line is preferred over a stranger's",
            type(live) == "table" and live.unit == 77, live and live.unit)

        -- ...and with no live house at all, the newest stranger still answers.
        ns = world({ bank = 20, scan = false })
        local aggFar = ns.Market.AggPack({ { id = 2589, min = 88, n = 2, units = 20,
            median = 88, d5 = 88 } })
        ns.db.market = { houses = {
            stormwind = { scans = { { t = CLOCK - 60, agg = aggFar, auctions = 20 } } } } }
        local far = ns.Buy.MarketLine(2589)
        check("[8] (b) ...with an age that is the line's, not the house's",
            type(far) == "table" and far.unit == 88 and far.age == 60,
            far and ("unit=%s age=%s"):format(tostring(far.unit), tostring(far.age)))

        -- (c) QM-199: the bank alt's holdings are no longer a routable share of
        -- the buy. A bank alt holding its own floor's worth changes nothing: the
        -- row lists the per-toon gaps (3 + 4), and it is FILL MAIL -- not the
        -- BUY -- that moves the bank alt's stock to the toons that want it.
        ns = world({ bank = 20, open = true, commodity = { [2589] = { { 81, 12, 150 } } } })
        rows = ns.Buy.List()
        check("[8] (c) a bank alt holding enough for ITSELF does not eat the row",
            #rows == 1 and rows[1].want == 7 and rows[1].held == 33,
            ("rows=%d want=%s held=%s"):format(#rows, rows[1] and rows[1].want or "-",
                rows[1] and tostring(rows[1].held) or "-"))
        ns = world({ bank = 25, open = true, commodity = { [2589] = { { 82, 12, 150 } } } })
        rows = ns.Buy.List()
        check("[8] (c) ...and 5 SPARE in the bank still lists the same 7 (no netting)",
            #rows == 1 and rows[1].want == 7, ("rows=%d want=%s"):format(#rows,
                rows[1] and rows[1].want or "-"))

        -- (d) the dump's count IS the list's count IS Judge's (the LOW STOCK
        -- notice's) count: `short items=N` can never disagree with the rows again.
        override("C_AddOns", { GetAddOnMetadata = function(addon, field)
            if addon == "Facteur" and field == "Version" then return _G.__tocVersion end
        end })
        local two = {
            names = { "Amelia", "Brinwen", "Cedric", "Demetrius" },
            items = {
                [2589] = {
                    { character = "Amelia", bags = 0, bank = 0, mail = 0 },
                    { character = "Brinwen", bags = 20, bank = 0, mail = 0 },
                    { character = "Cedric", bags = 17, bank = 0, mail = 0 },
                    { character = "Demetrius", bags = 16, bank = 0, mail = 0 },
                },
                [2593] = {
                    { character = "Amelia", bags = 0, bank = 0, mail = 0 },
                    { character = "Brinwen", bags = 0, bank = 0, mail = 0 },
                    { character = "Cedric", bags = 8, bank = 0, mail = 0 },
                    { character = "Demetrius", bags = 9, bank = 0, mail = 0 },
                },
            },
        }
        ns = world({ open = true, spec = two, floor = false,
            holds = {
                cedric = { ["2589"] = { hold = 20, toon = "Cedric" },
                    ["2593"] = { hold = 10, toon = "Cedric" } },
                demetrius = { ["2589"] = { hold = 20, toon = "Demetrius" },
                    ["2593"] = { hold = 10, toon = "Demetrius" } },
            } })
        _G.__tocVersion = ns.version
        local st = ns.Buy.Status()
        local dem = ns.Judge.Demand()
        local low = 0
        for _, list in pairs(dem.byItem) do
            for _, d in ipairs(list) do
                if d.gap and d.gap > 0 then low = low + 1 break end
            end
        end
        local text = ns.Debug.Build()
        local n = tonumber(text:match("\nbuy        : short items=(%d+)") or "")
        check("[8] (d) the debug's `short items=` is the LIST's count",
            n ~= nil and n == #st.rows and n == 2,
            ("debug=%s rows=%d"):format(tostring(n), #st.rows))
        check("[8] (d) ...and it is the demand pass's own low count",
            low == n, ("demand low=%s debug=%s"):format(tostring(low), tostring(n)))
        check("[8] (d) ...with every short item named on the `short:` line",
            has(text:match("short: ([^\n]*)") or "", "2589 short 7 of 20")
                and has(text:match("short: ([^\n]*)") or "", "2593 short 3 of 10"),
            text:match("short: ([^\n]*)") or "no short: line")

        -- (e) genuinely nothing short: the count stays 0 and no row draws.
        ns = world({ open = true, cedric = 20, demetrius = 20 })
        _G.__tocVersion = ns.version
        st = ns.Buy.Status()
        text = ns.Debug.Build()
        n = tonumber(text:match("\nbuy        : short items=(%d+)") or "")
        check("[8] (e) nothing short: `short items=0` and no rows at all",
            n == 0 and #st.rows == 0 and has(text, "short: none"),
            ("debug=%s rows=%d"):format(tostring(n), #st.rows))
        check("[8] (e) ...and the buy surface has nothing to list either",
            #ns.Buy.List() == 0, #ns.Buy.List())
    end

    -- ================================================================== 9
    -- QM-172: the SHORTFALL BUY's price is what buying costs NOW. With no
    -- recorder line of its own, B.MarketLine (and so the price ceiling and the
    -- `line` on the row) asks the price source's CURRENT price -- Midas's
    -- GetCurrentPrice first, Auctionator as the fallback.
    do
        -- (a) Midas answers: the line is Midas's current price, no age invented.
        local ns = world({ bank = 20, scan = false, open = true,
            commodity = { [2589] = { { 71, 10, 400 } } } })
        local m = InstallMidas({ current = { ["2589"] = 400 } })
        local line, why = ns.Buy.MarketLine(2589)
        check("[9] (a) no recorder line -> Midas's CURRENT price answers",
            type(line) == "table" and line.unit == 400 and line.kind == "midas current"
                and line.age == nil,
            ("unit=%s kind=%s age=%s"):format(tostring(line and line.unit),
                tostring(line and line.kind), tostring(line and line.age)))
        check("[9] (a) ...GetCurrentPrice was the getter asked, not the fair price",
            m.calls.current >= 1 and m.calls.fair == 0,
            ("current=%s fair=%s"):format(tostring(m.calls.current), tostring(m.calls.fair)))
        check("[9] (a) ...(the refusal sentence is not the one that fired)", why == nil, tostring(why))

        -- (b) the ceiling a press uses is that line x the market multiple: 400 x 3
        -- = 1g 20s >= 71c, so the press passes; at 20c it refuses and NAMES the
        -- line, which is the proof the cap read Midas and not something else.
        local okPass, whyPass = ns.Buy.PreFlight(2589, 7)
        check("[9] (b) the press passes on a Midas-priced ceiling", okPass == true, tostring(whyPass))
        ns = world({ bank = 20, scan = false, open = true,
            commodity = { [2589] = { { 71, 10, 400 } } } })
        InstallMidas({ current = { ["2589"] = 20 } })
        local okStop, whyStop = ns.Buy.PreFlight(2589, 7)
        check("[9] (b) a 20c current price caps the press at 60c and says which line",
            okStop == false and has(whyStop, "market line 20c"), tostring(whyStop))

        -- (c) no Midas: Auctionator's one number is the fallback, source named.
        ns = world({ bank = 20, scan = false, open = true,
            commodity = { [2589] = { { 71, 10, 400 } } } })
        override("Auctionator", InstallAuctionator({ prices = { ["2589"] = 55 } }))
        local fallback = ns.Buy.MarketLine(2589)
        check("[9] (c) without Midas the CURRENT price is Auctionator's, and the line says so",
            type(fallback) == "table" and fallback.unit == 55
                and fallback.kind == "auctionator current" and fallback.source == "Auctionator",
            ("unit=%s kind=%s"):format(tostring(fallback and fallback.unit),
                tostring(fallback and fallback.kind)))

        -- (d) neither source can price it: the pre-QM-172 sentence, unchanged.
        ns = world({ bank = 20, scan = false })
        local none, noneWhy = ns.Buy.MarketLine(2589)
        check("[9] (d) both silent -> the existing 'recorder has not scanned it' sentence",
            none == nil and noneWhy == "no market line for it: the recorder has not scanned it",
            tostring(noneWhy))
    end

    -- ==================================================================== 10
    -- QM-179: the pre-flight's "ask the auction house for it first" is a PROMISE.
    -- A press that meets it must issue that one search (never a purchase) and
    -- keep its row; a searched-empty market is a different fact and asks nothing.
    do
        local ns = world({ open = true })          -- a house, nothing cached
        local ok, why = ns.Buy.PreFlight(2589, 2)
        check("[10] (a) an unasked item quotes the promise sentence",
            ok == false and ns.Buy.Unqueried(why) == true, tostring(why))
        check("[10] (a) ...a searched-empty market is NOT the promise",
            ns.Buy.Unqueried("the market lists none of it right now") == false)
        check("[10] (a) ...and neither is a missing price line",
            ns.Buy.Unqueried("no market line for it: the recorder has not scanned it") == false)
        check("[10] (b) the press's ask issues ONE query and moves the counter",
            ns.Buy.AskUnqueried(2589, why) == true and AH.sent == 1
                and ns.Buy.Status().asked == 1 and AH.asked.key == 2589,
            ("sent=%s asked=%s key=%s"):format(tostring(AH.sent),
                tostring(ns.Buy.Status().asked), tostring(AH.asked and AH.asked.key)))
        check("[10] (b) ...a second press inside the gap sends nothing",
            ns.Buy.AskUnqueried(2589, why) == false and AH.sent == 1, AH.sent)
        check("[10] (b) ...and the ask was no purchase at all",
            (AH.bought or 0) == 0, AH.bought)

        ns = world({ open = true, has = { [2589] = true } })
        local _, whyEmpty = ns.Buy.PreFlight(2589, 2)
        check("[10] (c) a searched-empty refusal asks nothing (the client already answered)",
            has(whyEmpty, "the market lists none of it right now")
                and ns.Buy.AskUnqueried(2589, whyEmpty) == false and AH.sent == 0,
            tostring(whyEmpty))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("buy: " .. failures .. " failure(s)", 0) end
end

RUN = run
