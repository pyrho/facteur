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
--- The house key is the recorder's own "unknown" (no house resolved in the VM).
local function plantScan(ns, id, d5, min, t)
    local agg = ns.Market.AggPack({ { id = id, min = min, n = 2, units = 20,
        median = d5, d5 = d5 } })
    ns.db.market = { houses = { unknown = { scans = { { t = t, agg = agg, auctions = 20 } } } } }
end

-- The player's roster: Amelia (you), Brinwen (bank alt), Cedric short 3,
-- Demetrius short 4. Everyone floored at 20.
local function spec(opts)
    local bank = opts.bank or 5
    return {
        names = { "Amelia", "Brinwen", "Cedric", "Demetrius" },
        items = {
            [2589] = {
                { character = "Amelia", bags = 0, bank = 0, mail = 0 },
                { character = "Brinwen", bags = bank, bank = 0, mail = 0 },
                { character = "Cedric", bags = 17, bank = 0, mail = 0 },
                { character = "Demetrius", bags = 16, bank = 0, mail = 0 },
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
    if db.minPerToon == nil and opts.floor ~= false then db.minPerToon = { [2589] = 20 } end
    if db.roles == nil and opts.bankName ~= false then db.roles = { bank = "Brinwen" } end
    _G.FacteurDB = db
    local ns = loadFresh(FILES)
    ns.Buy.Reset()
    if opts.scan ~= false then
        plantScan(ns, opts.scanID or 2589, opts.d5 or 100, opts.min or 100, opts.scanAt or CLOCK)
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
        local fns = { "Shortfall", "Detail", "Quote", "PreFlight", "Ask", "MarketLine", "Status" }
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
    -- The shortfall: the player's own arithmetic.
    do
        local ns = world({ bank = 5 })
        local want, why = ns.Buy.Shortfall(2589)
        check("[2] A short 3 + B short 4 with 5 in the bank: buy 2", want == 2,
            ("want=%s why=%s"):format(tostring(want), tostring(why)))
        local det = ns.Buy.Detail(2589)
        check("[2] ...demand is the roster's 7 and the routable stock is the bank's 5",
            det and det.demand == 7 and det.routable == 5,
            det and ("demand=%s routable=%s"):format(det.demand, det.routable))
        check("[2] ...and the bank's whole holding counts, though the floor is 20",
            det and det.bankHeld == 5 and det.bankAdded == 5,
            det and ("bankHeld=%s added=%s"):format(tostring(det.bankHeld), det.bankAdded))
        check("[2] ...Judge's own number is carried beside it (the one documented divergence)",
            det and det.judgeMissing == 7, det and det.judgeMissing)

        ns = world({ bank = 9 })
        local want9, why9 = ns.Buy.Shortfall(2589)
        local det9 = ns.Buy.Detail(2589)
        check("[2] the bank holding 9 covers the 7: buy 0", want9 == 0,
            ("want=%s why=%s"):format(tostring(want9), tostring(why9)))
        check("[2] ...and the detail says why (routable 9 of demand 7)",
            det9 and det9.routable == 9 and det9.want == 0,
            det9 and ("routable=%s want=%s"):format(det9.routable, det9.want))

        ns = world({ bank = 0 })
        local want0, why0 = ns.Buy.Shortfall(2589)
        check("[2] an empty bank leaves the whole 7 to buy", want0 == 7,
            ("want=%s why=%s"):format(tostring(want0), tostring(why0)))

        ns = world({ bank = 5 })
        local n, whyNo = ns.Buy.Shortfall(9999)
        check("[2] no floor set is `cannot say`, never 0",
            n == nil and has(whyNo, "no floor is set for it"), tostring(whyNo))

        ns = world({ bank = 5, noSynd = true })
        local n2, whySynd = ns.Buy.Shortfall(2589)
        check("[2] Syndicator absent is `cannot say`, never 0",
            n2 == nil and has(whySynd, "Syndicator cannot say who is short"), tostring(whySynd))

        ns = world({ bank = 5, syndThrowing = true })
        local n3, whyThrow = ns.Buy.Shortfall(2589)
        check("[2] ...and so is a THROWING Syndicator (fail closed, not 0)",
            n3 == nil and has(whyThrow, "Syndicator cannot say who is short"), tostring(whyThrow))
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
            db = { minPerToon = { [2589] = 20 }, roles = { bank = "Brinwen" },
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
            ok == false and has(why, "Syndicator cannot say who is short"), tostring(why))

        ns = world({ open = true, commodity = commodity, bank = 9 })
        ok, why = ns.Buy.PreFlight(2589, nil)
        check("[4] want omitted and everybody covered: nothing to buy",
            ok == false and why == "nothing to buy: no floor is short of it", tostring(why))

        ns = world({ open = true, commodity = commodity, scan = false })
        ok, why = ns.Buy.PreFlight(2589, 2)
        check("[4] no market line refuses, naming the recorder",
            ok == false and has(why, "no market line for it: the recorder has not scanned it"),
            tostring(why))

        ns = world({ open = true, commodity = commodity, scanAt = CLOCK - 9 * 86400 })
        ok, why = ns.Buy.PreFlight(2589, 2)
        check("[4] a 9-day-old market line refuses instead of capping with it",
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
        check("[6] ...and the per-item shortfall row", has(second, "2589 short 2 of 20"), second)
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

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("buy: " .. failures .. " failure(s)", 0) end
end

RUN = run
