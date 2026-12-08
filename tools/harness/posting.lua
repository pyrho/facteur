-- posting.lua -- QM-132 evidence: posting step one, and NOT one call that spends money.
--
-- The player wants auctions posted from the AH panel the way Crafter's Journal
-- does. That is a spend-money action, so it ships in two cards: THIS one proves
-- everything that can be proven without a posting call (the duration set the
-- client offers, the price arithmetic, the eight pre-flight gates, the probe
-- line the player reads in game), and QM-133 adds the call behind a click.
--
-- Run after harness.lua (it replaces RUN, so it runs alone):
--   cd tools/harness && node run.js <addonDir> harness.lua posting.lua
--
-- Blocks:
--   [1]  Duration(): the ratio rule (12x -> 2/8/24, 4x -> 12/24/48, anything in
--        between -> the fallback set), nil / throwing / absent API, the answer
--        asked ONCE a session (the stub counts), and the hours setting moving
--        the index without a second question.
--   [2]  Quote(): the undercut in copper and in percent, never above the quote,
--        the vendor floor refused with ITS numbers, the deposit+cut floor, Shift
--        letting a money floor through (never "no price"), and no price at all.
--   [3]  Preflight(): the eight gates, each with its own stable sentence, and
--        the ORDER they fire in.
--   [4]  Probe(): one line for every combination of commodity/ready/AH, and the
--        stub's posting counter stays 0 -- the probe posts nothing.
--   [5]  the settings: the master switch defaults OFF, the four controls exist
--        on the settings page, and nothing else in src/ draws a Post button.
--   [6]  the `posting` Dump section: present, read-only, byte-identical twice.
--   [7]  guardrail: the four posting calls may be a CALL in Logic/Posting.lua
--        and nowhere else (Market.lua -- the recorder and the log -- included),
--        and Posting.lua itself makes none today.
--   [8]  the AH window: the real global first, the Classic-era one only as the
--        legacy fallback, and `unknown` kept distinct from `no`.
--   [9]  a REAL Judge row (the bag fields live in `entry`), through the probe,
--        Context and the pre-flight.
--   [10] QM-153's P.PostPlan(): the recorder's median PER UNIT from the newest
--        record (any house), the three price gates by name (off / no record /
--        stale), the vendor floor with Shift's override, the deposit from
--        Posting.Deposit, the Dump's plan line, and NO posting call -- the stub
--        is a bomb, so a plan that posted would die.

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

local SECRET = 77777

-- The auction house the client would answer with. EVERY call is counted, so
-- "the probe posts nothing" is a number and not a promise.
local AH = { calls = {}, posted = 0, open = false, commodity = nil, ready = nil,
    d1 = nil, d3 = nil, throwing = false, itemDeposit = nil, bomb = false,
    log = {}, args = nil, answer = nil }

local function installAH()
    -- The four posting calls are a BOMB when `AH.bomb` is armed: QM-153's plan
    -- must never reach one, and an execution that would have died proves it
    -- better than a counter nobody reads. The counter stays, so the shipped
    -- paths can still assert `posted == 0` without arming anything.
    -- QM-164: `AH.answer` is what the client says back (true = it wants the
    -- player's confirm, false = it posted without asking, "nil" = no answer,
    -- "throw" = the call threw), and `AH.log`/`AH.args` are WHAT was called.
    local function post(word)
        return function(...)
            AH.posted = AH.posted + 1
            AH.log[#AH.log + 1] = word
            AH.args = { ... }
            if AH.bomb then error("THE PLAN CALLED " .. word, 0) end
            if AH.answer == "throw" then error("the client refused the post", 0) end
            if AH.answer == "nil" then return nil end
            return AH.answer or false
        end
    end
    override("C_AuctionHouse", {
        CalculateCommodityDeposit = function(id, index, qty)
            AH.calls.commodity = (AH.calls.commodity or 0) + 1
            AH.asked = { id = id, index = index, qty = qty }
            if AH.throwing then error("the AH refused", 0) end
            if AH.d1 == nil or AH.d3 == nil then return nil end
            if index == 1 then return AH.d1 end
            if index == 3 then return AH.d3 end
            return math.floor((AH.d1 + AH.d3) / 2)
        end,
        CalculateItemDeposit = function(loc, index, qty)
            AH.calls.item = (AH.calls.item or 0) + 1
            if AH.itemDeposit == nil then return nil end
            return index == 3 and AH.itemDeposit * 3 or AH.itemDeposit
        end,
        GetItemCommodityStatus = function(loc)
            AH.calls.status = (AH.calls.status or 0) + 1
            if AH.commodity == "throw" then error("no status", 0) end
            if AH.commodity == nil then return nil end
            return AH.commodity and 1 or 0
        end,
        IsThrottledMessageSystemReady = function()
            AH.calls.ready = (AH.calls.ready or 0) + 1
            if AH.ready == "throw" then error("no answer", 0) end
            return AH.ready
        end,
        -- The four calls this addon may make ONLY from Logic/Posting.lua (QM-133).
        -- They exist in the stub so a mutant that calls one is CAUGHT by the
        -- counter instead of by a "no such field" crash, and QM-153 arms the
        -- bomb so a plan that posted would report it by dying.
        PostItem = post("PostItem"),
        PostCommodity = post("PostCommodity"),
        ConfirmPostItem = post("ConfirmPostItem"),
        ConfirmPostCommodity = post("ConfirmPostCommodity"),
    })
end

local BAG = { list = {} }

local function installBags(list)
    BAG.list = list or {}
    override("C_Container", {
        GetContainerNumSlots = function(bag) return #(BAG.list[bag] or {}) end,
        GetContainerItemInfo = function(bag, slot)
            local e = (BAG.list[bag] or {})[slot]
            if not e then return nil end
            return { itemID = e.itemID, stackCount = e.count or 1, isLocked = e.locked }
        end,
    })
end

local function world(opts)
    opts = opts or {}
    reset()
    AH.calls, AH.posted, AH.open = {}, 0, opts.open == true
    AH.commodity, AH.ready, AH.d1, AH.d3 = nil, nil, nil, nil
    AH.throwing, AH.itemDeposit, AH.asked, AH.bomb = false, nil, nil, false
    AH.log, AH.args, AH.answer = {}, nil, opts.answer
    if opts.noAH then
        _G.C_AuctionHouse = nil
    else
        installAH()
    end
    override("ItemLocation", {
        CreateFromBagAndSlot = function(bag, slot) return { bag = bag, slot = slot } end,
    })
    -- QM-137: the AH window is the REAL global on this client
    -- (`AuctionHouseFrame` -- a LAZY one, nil until the AH UI first loads). The
    -- Classic-era `AuctionFrame` is planted by NO fixture unless it asks for it:
    -- a stub that fakes the Classic name certifies an addon that reads a global
    -- the client does not have, and that is exactly how 0.29.14 shipped
    -- `ahOpen=no` with the window up.
    if opts.throwingFrame then
        override("AuctionHouseFrame", { IsShown = function() error("the frame refused", 0) end })
    elseif opts.noFrame then
        override("AuctionHouseFrame", nil)
    else
        override("AuctionHouseFrame", { IsShown = function() return AH.open end })
    end
    override("AuctionFrame", opts.legacy or nil)
    override("InCombatLockdown", function() return opts.combat == true end)
    override("issecretvalue", function(v) return v == SECRET end)
    override("print", function() end)
    override("UnitName", function() return opts.char or "Amelia" end)
    override("GetUnitName", function() return nil end)
    _G.FacteurDB = opts.db or {}
    local ns = loadFresh(FILES)
    ns.Posting.Reset()
    return ns
end

-- A row as the AH panel draws it: copper PER UNIT, the units in the stack, the
-- vendor value per unit.
local function row(opts)
    opts = opts or {}
    return {
        itemID = opts.itemID or 2589,
        ahPrice = opts.ahPrice,
        qty = opts.qty or 6,
        vendor = opts.vendor,
        bag = 0,
        slot = opts.slot or 1,
        verdict = "auction",
    }
end

-- ---------------------------------------------------------------- the guardrail
-- ONE rule, in ONE place: those four names may be a CALL in Logic/Posting.lua
-- and nowhere else in src/. The recorder (Logic/Market.lua) and the own-auction
-- log stay read-only, and the AH panel never posts by itself -- a call there is
-- exactly the "it posted something I did not ask for" defect.
local POSTING_API = { "PostItem", "PostCommodity", "ConfirmPostItem", "ConfirmPostCommodity" }
local POSTING_FILE = "Logic/Posting.lua"

--- The offending "file:line Word" entries, over a list of { name, code } files.
--- A COMMENT is not a call: prose about the posting API is allowed everywhere.
--- Both call shapes are hits: a direct `Name(` AND a reference handed to
--- `pcall(C_AuctionHouse.Name, ...)` -- a name followed by a comma is a call
--- site too, and catching only the parenthesised form would let the second
--- shape through (the MG mutant proves it).
--- `strict` ignores the allowlist: "no file at all calls one", which is the
--- claim THIS build makes (QM-133 is the card that earns the exemption).
local function PostingGuard(files, strict)
    local hits = {}
    for _, f in ipairs(type(files) == "table" and files or {}) do
        local name = tostring(f.name or "?")
        local allowed = (not strict) and name == POSTING_FILE
        local n = 0
        for line in (tostring(f.code or "") .. "\n"):gmatch("([^\n]*)\n") do
            n = n + 1
            local code = line:gsub("%-%-.*$", "")
            for _, word in ipairs(POSTING_API) do
                if code:find(word .. "[%s]*[%(,]") and not allowed then
                    hits[#hits + 1] = ("%s:%d %s"):format(name, n, word)
                end
            end
        end
    end
    return hits
end

local function srcCode(name)
    for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
        if f.name == name then return f.code end
    end
    return nil
end

-- =========================================================================== RUN
local function run(files)
    -- -------------------------------------------------------- [1] the duration set
    do
        -- 24/2 = 12: the 2/8/24 client.
        local ns = world({})
        AH.d1, AH.d3 = 100, 1200
        local dur = ns.Posting.Duration({ itemID = 2589, qty = 1 })
        check("[1] a 12x deposit ratio is the 2/8/24 set", dur.set == "2/8/24", dur.set)
        check("[1] ...and the rule that fired is `ratio`", dur.rule == "ratio", dur.rule)
        check("[1] ...the default 24 h resolves to index 3 of 2/8/24",
            dur.index == 3 and dur.hours == 24, ("index=%s hours=%s"):format(
                tostring(dur.index), tostring(dur.hours)))
        check("[1] ...and the two deposits it was decided from ride along",
            dur.d1 == 100 and dur.d3 == 1200,
            ("d1=%s d3=%s"):format(tostring(dur.d1), tostring(dur.d3)))

        -- 48/12 = 4: the 12/24/48 client.
        ns = world({})
        AH.d1, AH.d3 = 500, 2000
        dur = ns.Posting.Duration({ itemID = 2589, qty = 1 })
        check("[1] a 4x ratio is the 12/24/48 set", dur.set == "12/24/48", dur.set)
        check("[1] ...24 h is index 2 there", dur.index == 2 and dur.hours == 24,
            ("index=%s hours=%s"):format(tostring(dur.index), tostring(dur.hours)))

        -- 1.5x: between the two rules (a minimum deposit can flatten them).
        ns = world({})
        AH.d1, AH.d3 = 100, 150
        dur = ns.Posting.Duration({ itemID = 2589, qty = 1 })
        check("[1] a ratio between the two rules falls back to 2/8/24",
            dur.set == "2/8/24" and dur.rule == "fallback",
            ("set=%s rule=%s"):format(tostring(dur.set), tostring(dur.rule)))

        -- The client answers nil (an item it does not know as a commodity).
        ns = world({})
        AH.d1, AH.d3 = nil, nil
        dur = ns.Posting.Duration({ itemID = 2589, qty = 1 })
        check("[1] a nil deposit answer is the fallback set, never a crash",
            dur.set == "2/8/24" and dur.rule == "fallback" and dur.d1 == nil,
            ("set=%s rule=%s d1=%s"):format(tostring(dur.set), tostring(dur.rule),
                tostring(dur.d1)))

        -- The client THROWS.
        ns = world({})
        AH.throwing = true
        dur = ns.Posting.Duration({ itemID = 2589, qty = 1 })
        check("[1] a throwing deposit call is the fallback set", dur.set == "2/8/24"
            and dur.rule == "fallback", ("set=%s rule=%s"):format(dur.set, dur.rule))

        -- No C_AuctionHouse at all.
        ns = world({ noAH = true })
        dur = ns.Posting.Duration({ itemID = 2589, qty = 1 })
        check("[1] no C_AuctionHouse at all is the fallback set", dur.set == "2/8/24"
            and dur.rule == "fallback", ("set=%s rule=%s"):format(dur.set, dur.rule))

        -- ONCE a session: two indices, two calls, then nothing more.
        ns = world({})
        AH.d1, AH.d3 = 100, 1200
        ns.Posting.Duration({ itemID = 2589, qty = 1 })
        local first = AH.calls.commodity or 0
        ns.Posting.Duration({ itemID = 774, qty = 20 })
        ns.Posting.Duration({ itemID = 2589, qty = 1 })
        check("[1] the client is asked ONCE per index per session",
            first == 2 and AH.calls.commodity == 2,
            ("after reload=%d, after three more calls=%d"):format(first, AH.calls.commodity))

        -- The HOURS setting moves the index without asking again.
        local db = { post = { amelia = { duration = 8 } } }
        ns = world({ db = db })
        AH.d1, AH.d3 = 100, 1200
        dur = ns.Posting.Duration({ itemID = 2589, qty = 1 })
        check("[1] a saved 8 h is index 2 of 2/8/24, and costs no second question",
            dur.index == 2 and dur.hours == 8 and AH.calls.commodity == 2,
            ("index=%s hours=%s calls=%s"):format(tostring(dur.index), tostring(dur.hours),
                tostring(AH.calls.commodity)))

        -- A caller with NOTHING to ask about (a dump, or a price before the
        -- panel drew a row) must not freeze `fallback` for the session.
        ns = world({})
        AH.d1, AH.d3 = 100, 1200
        local early = ns.Posting.Duration()
        check("[1] no item to ask about: no question asked, the fallback for now",
            early.rule == "fallback" and (AH.calls.commodity or 0) == 0,
            ("rule=%s calls=%s"):format(tostring(early.rule), tostring(AH.calls.commodity)))
        local later = ns.Posting.Duration({ itemID = 2589, qty = 1 })
        check("[1] ...and the first real probe still asks the client",
            later.rule == "ratio" and later.set == "2/8/24"
                and (AH.calls.commodity or 0) == 2,
            ("rule=%s set=%s calls=%s"):format(tostring(later.rule), tostring(later.set),
                tostring(AH.calls.commodity)))
    end

    -- ----------------------------------------------------------------- [2] Quote
    do
        local ns = world({})
        -- No deposit in this block's arithmetic cases: a deposit big enough to
        -- cover the price would make the vendor-floor check pass for the WRONG
        -- reason (the MD mutant proved exactly that).
        AH.d1, AH.d3 = nil, nil
        ns.Posting.Reset()

        -- 1 copper off a 1g quote.
        local q = ns.Posting.Quote(row({ ahPrice = 10000 }), nil, false)
        check("[2] the default undercut is ONE copper", q.ok and q.unit == 9999,
            ("ok=%s unit=%s"):format(tostring(q.ok), tostring(q.unit)))
        check("[2] ...and it never exceeds the quote", q.ok and q.unit <= 10000,
            tostring(q.unit))

        -- Half a percent off 1g.
        q = ns.Posting.Quote(row({ ahPrice = 10000 }), { undercut = "0.5%", minVendor = false })
        check("[2] 0.5 percent off a 1g quote is 9950", q.ok and q.unit == 9950,
            ("ok=%s unit=%s"):format(tostring(q.ok), tostring(q.unit)))

        -- 5 percent, the cap; and a 9 percent token is capped to 5.
        q = ns.Posting.Quote(row({ ahPrice = 10000 }), { undercut = "5%", minVendor = false })
        check("[2] 5 percent off a 1g quote is 9500", q.ok and q.unit == 9500, tostring(q.unit))
        local under = ns.Posting.UndercutValue("9%")
        check("[2] a token above the cap is clamped to 5 percent",
            under.kind == "percent" and under.value == 5,
            ("kind=%s value=%s"):format(tostring(under.kind), tostring(under.value)))

        -- A copper undercut bigger than the quote never makes a free auction.
        q = ns.Posting.Quote(row({ ahPrice = 3 }), { undercut = "25c", minVendor = false }, true)
        check("[2] a price can never go below 1 copper", q.ok and q.unit == 1, tostring(q.unit))

        -- The vendor floor, with ITS numbers.
        q = ns.Posting.Quote(row({ ahPrice = 110, vendor = 120, qty = 1 }))
        check("[2] a price under the vendor value is refused", q.ok == false, tostring(q.ok))
        check("[2] ...and the reason carries both numbers",
            q.reason == "vendor 1s 20c > price 1s 9c", tostring(q.reason))
        check("[2] ...and the floor that fired is named", q.floorWhy == "vendor",
            tostring(q.floorWhy))

        -- Shift lets a money floor through -- and does not invent a price.
        q = ns.Posting.Quote(row({ ahPrice = 110, vendor = 120, qty = 1 }), nil, true)
        check("[2] Shift lets the vendor floor through", q.ok == true and q.unit == 109,
            ("ok=%s unit=%s"):format(tostring(q.ok), tostring(q.unit)))
        q = ns.Posting.Quote(row({ ahPrice = nil }), nil, true)
        check("[2] ...but Shift never turns `no price` into a number",
            q.ok == false and q.reason == "no price", tostring(q.reason))

        -- Nothing priced at all: never 0.
        q = ns.Posting.Quote(row({ ahPrice = 0 }))
        check("[2] a row with no AH price is `no price`, never a zero price",
            q.ok == false and q.reason == "no price" and q.unit == nil,
            ("reason=%s unit=%s"):format(tostring(q.reason), tostring(q.unit)))

        -- The deposit floor: the deposit alone eats the auction.
        ns = world({})
        AH.d1, AH.d3 = 40000, 400000      -- a 40s deposit at index 1, 40g at index 3
        q = ns.Posting.Quote(row({ ahPrice = 60, qty = 1, vendor = nil }),
            { undercut = "0c", minVendor = false })
        check("[2] a price under deposit + the AH cut is refused",
            q.ok == false and q.floorWhy == "deposit", ("ok=%s why=%s"):format(
                tostring(q.ok), tostring(q.floorWhy)))
        check("[2] ...and the sentence carries deposit, cut and the price",
            has(q.reason, "deposit") and has(q.reason, "cut") and has(q.reason, "price"),
            tostring(q.reason))
    end

    -- -------------------------------------------------------------- [3] Preflight
    do
        local ns = world({ open = true })
        local ok, why = ns.Posting.Preflight({ enabled = true, ahOpen = true, combat = false,
            scanning = false, throttled = true, pending = false, units = true, locked = false })
        check("[3] every gate open passes with no reason", ok == true and why == nil,
            tostring(why))

        local cases = {
            { "enabled", "posting is off", false },
            { "ahOpen", "the auction house is not open", false },
            { "combat", "in combat", true },
            { "scanning", "the market scan is running", true },
            { "throttled", "the auction house is not ready", false },
            { "pending", "a post is already pending", true },
            { "units", "the item is no longer in the bags", false },
            { "locked", "the bag slot is locked", true },
        }
        -- One gate at a time, on an otherwise open context.
        for _, c in ipairs(cases) do
            local ctx = { enabled = true, ahOpen = true, combat = false, scanning = false,
                throttled = true, pending = false, units = true, locked = false }
            ctx[c[1]] = c[3]
            local pass, reason = ns.Posting.Preflight(ctx)
            check("[3] " .. c[1] .. " alone refuses: " .. c[2],
                pass == false and reason == c[2], tostring(reason))
        end

        -- The ORDER: every gate failing at once answers with the FIRST of the list.
        local pass, reason = ns.Posting.Preflight({ enabled = false, ahOpen = false,
            combat = true, scanning = true, throttled = false, pending = true,
            units = false, locked = true })
        check("[3] with every gate closed the FIRST one answers", pass == false
            and reason == "posting is off", tostring(reason))
        local _, afterEnabled = ns.Posting.Preflight({ enabled = true, ahOpen = false,
            combat = true, scanning = true, throttled = false, pending = true,
            units = false, locked = true })
        check("[3] ...then the AH, then combat, then the scan, in that order",
            afterEnabled == "the auction house is not open", tostring(afterEnabled))
        local _, afterAH = ns.Posting.Preflight({ enabled = true, ahOpen = true,
            combat = true, scanning = true, throttled = false, pending = true,
            units = false, locked = true })
        check("[3] ...combat outranks the scan", afterAH == "in combat", tostring(afterAH))
        local _, afterCombat = ns.Posting.Preflight({ enabled = true, ahOpen = true,
            combat = false, scanning = true, throttled = false, pending = true,
            units = false, locked = true })
        check("[3] ...the scan outranks the throttle", afterCombat == "the market scan is running",
            tostring(afterCombat))
        local _, afterScan = ns.Posting.Preflight({ enabled = true, ahOpen = true,
            combat = false, scanning = false, throttled = false, pending = true,
            units = false, locked = true })
        check("[3] ...the throttle outranks a pending post",
            afterScan == "the auction house is not ready", tostring(afterScan))
        local _, afterThrottle = ns.Posting.Preflight({ enabled = true, ahOpen = true,
            combat = false, scanning = false, throttled = true, pending = true,
            units = false, locked = true })
        check("[3] ...a pending post outranks the bag re-read",
            afterThrottle == "a post is already pending", tostring(afterThrottle))
        local _, afterPending = ns.Posting.Preflight({ enabled = true, ahOpen = true,
            combat = false, scanning = false, throttled = true, pending = false,
            units = false, locked = true })
        check("[3] ...the bag re-read outranks the locked slot",
            afterPending == "the item is no longer in the bags", tostring(afterPending))

        -- A throttle the client cannot answer is NOT a refusal (n/a).
        local pass2, reason2 = ns.Posting.Preflight({ enabled = true, ahOpen = true,
            throttled = nil, units = true })
        check("[3] a client with no throttle call is not refused", pass2 == true,
            tostring(reason2))

        -- The LIVE context: bags, combat, AH frame, throttle, scan.
        ns = world({ open = true, db = { post = { amelia = { on = true } } } })
        installBags({ [0] = { { itemID = 2589, count = 6 }, { itemID = 774, count = 1 } } })
        AH.ready = true
        local ctx = ns.Posting.Context(row({ itemID = 2589, qty = 6 }))
        check("[3] Context: the AH frame is open and the bags hold the units",
            ctx.ahOpen == true and ctx.units == true and ctx.held == 6,
            ("ahOpen=%s units=%s held=%s"):format(tostring(ctx.ahOpen),
                tostring(ctx.units), tostring(ctx.held)))
        ctx = ns.Posting.Context(row({ itemID = 2589, qty = 7 }))
        check("[3] Context: a row asking for more units than the bags hold refuses",
            ctx.units == false, ("held=%s want=%s"):format(tostring(ctx.held),
                tostring(ctx.want)))
        check("[3] ...and the sentence says which gate it was",
            select(2, ns.Posting.Preflight(ctx)) == "the item is no longer in the bags",
            tostring(select(2, ns.Posting.Preflight(ctx))))

        -- Locked slot.
        installBags({ [0] = { { itemID = 2589, count = 6, locked = true } } })
        ctx = ns.Posting.Context(row({ itemID = 2589, qty = 6 }))
        check("[3] Context: a locked bag slot is its own refusal",
            ctx.locked == true, tostring(ctx.locked))

        -- The scan gate reads the recorder, READ-ONLY.
        installBags({ [0] = { { itemID = 2589, count = 6 } } })
        ns.Market.Status = function() return { session = "reading", seen = 0 } end
        ctx = ns.Posting.Context(row({ itemID = 2589, qty = 6 }))
        check("[3] a recorder mid-scan refuses the post", ctx.scanning == true
            and select(2, ns.Posting.Preflight(ctx)) == "the market scan is running",
            tostring(ctx.scanning))
        ns.Market.Status = function() return { session = "none" } end
        ctx = ns.Posting.Context(row({ itemID = 2589, qty = 6 }))
        check("[3] an idle recorder does not", ctx.scanning == false, tostring(ctx.scanning))

        -- A client that cannot answer the bags is not a refusal.
        _G.C_Container = nil
        ctx = ns.Posting.Context(row({ itemID = 2589, qty = 99 }))
        check("[3] a client with no bag API invents no refusal",
            ctx.units == true and ctx.held == nil,
            ("units=%s held=%s"):format(tostring(ctx.units), tostring(ctx.held)))

        -- The last sentence is kept for the Dump, and a pass clears it.
        ns.Posting.Preflight({ enabled = false })
        check("[3] the Dump can read the last refusal",
            ns.Posting.Last() == "posting is off", tostring(ns.Posting.Last()))
        ns.Posting.Preflight({ enabled = true, ahOpen = true, throttled = true, units = true })
        check("[3] ...and a passing context clears it", ns.Posting.Last() == nil,
            tostring(ns.Posting.Last()))
    end

    -- ----------------------------------------------------------------- [4] Probe
    do
        local ns = world({ open = true })
        AH.d1, AH.d3 = 100, 1200
        AH.ready = true
        installBags({ { itemID = 2589, count = 6 } })
        local line = ns.Posting.Probe(row({ itemID = 2589, qty = 6 }))
        check("[4] the line names the set and the rule",
            has(line, "post probe: set=2/8/24 (rule=ratio)"), line)
        -- QM-138: every Diagnostics line starts with the loaded version, so a
        -- stale build pasted into a report is visible on the first line.
        check("[4] ...and it wears the loaded version prefix",
            line:sub(1, #("Facteur " .. ns.version .. " | ")) == "Facteur " .. ns.version .. " | ", line)
        check("[4] ...the two deposits it read",
            has(line, "deposit(1)=100 deposit(3)=1200"), line)
        check("[4] ...the commodity status, the AH and the throttle",
            has(line, "commodity=unknown") and has(line, "ahOpen=yes")
                and has(line, "ready=yes") and has(line, "combat=no"), line)
        check("[4] the probe posts NOTHING", AH.posted == 0, AH.posted)

        -- commodity true, ready false
        AH.commodity, AH.ready = true, false
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 6 }))
        check("[4] a commodity item prints commodity=true", has(line, "commodity=true"), line)
        check("[4] a throttled AH prints ready=no", has(line, "ready=no"), line)
        AH.commodity = false
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 6 }))
        check("[4] a non-commodity prints commodity=false", has(line, "commodity=false"), line)

        -- The status call throws or is absent -> unknown, never a guess.
        AH.commodity = "throw"
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 6 }))
        check("[4] a throwing status call is `unknown`", has(line, "commodity=unknown"), line)
        local ns2 = world({ open = false, noAH = true })
        line = ns2.Posting.Probe(row({ itemID = 2589, qty = 6 }))
        check("[4] no C_AuctionHouse at all: ready=n/a, ahOpen=no, commodity=unknown",
            has(line, "ready=n/a") and has(line, "ahOpen=no")
                and has(line, "commodity=unknown"), line)
        check("[4] ...and it still posts nothing", AH.posted == 0, AH.posted)

        -- combat=yes when the client says so
        ns = world({ open = true, combat = true })
        AH.d1, AH.d3 = 100, 1200
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 6 }))
        check("[4] combat prints combat=yes", has(line, "combat=yes"), line)

        -- No row drawn: the probe still answers, and says unknown.
        ns = world({ open = true })
        AH.d1, AH.d3 = 100, 1200
        line = ns.Posting.Probe(nil)
        check("[4] with no auction row drawn the line still prints",
            has(line, "post probe:") and has(line, "commodity=unknown"), line)

        -- The first AUCTION row is what it reads when handed nothing.
        ns.Judge.last = { rows = {
            { itemID = 2589, verdict = "keep", count = 6 },
            { itemID = 774, verdict = "auction", count = 2, bag = 1, slot = 3 },
        } }
        ns.Posting.Reset()
        AH.calls.commodity = 0
        line = ns.Posting.Probe(nil)
        check("[4] no row handed in: it reads the FIRST auction-verdict row",
            AH.asked ~= nil and AH.asked.id == 774, AH.asked and AH.asked.id)
    end

    -- -------------------------------------------------------------- [5] settings
    do
        local ns = world({})
        local s = ns.Posting.Settings()
        check("[5] the master switch defaults OFF", s.on == false, tostring(s.on))
        check("[5] the undercut defaults to 1 copper", s.undercut == "1c", s.undercut)
        check("[5] the duration defaults to 24 h", s.duration == 24, s.duration)
        check("[5] the vendor floor defaults ON", s.minVendor == true, tostring(s.minVendor))

        -- A write lands in the per-toon book, under SameToon's key rule.
        check("[5] turning it on writes the per-toon key", ns.Posting.SetOn(true) == true
            and ns.db.post ~= nil and ns.db.post.amelia ~= nil
            and ns.db.post.amelia.on == true, tostring(ns.db.post))
        check("[5] ...and survives a re-read", ns.Posting.On() == true)
        ns.Posting.Set("undercut", "2%")
        ns.Posting.Set("duration", 8)
        ns.Posting.Set("minVendor", false)
        s = ns.Posting.Settings()
        check("[5] the three values round-trip",
            s.undercut == "2%" and s.duration == 8 and s.minVendor == false,
            ("%s/%s/%s"):format(s.undercut, tostring(s.duration), tostring(s.minVendor)))

        -- A FULL name reads the SAME book: one toon, one first word (QM-060's rule).
        local db = { post = { amelia = { on = true, undercut = "5%" } } }
        local ns2 = world({ db = db, char = "Amelia Stonecursed" })
        check("[5] a character with a surname reads the same book",
            ns2.Posting.On() == true and ns2.Posting.Settings().undercut == "5%",
            tostring(ns2.Posting.Settings().key))

        -- The ladder cycles and wraps.
        local tok = "1c"
        for _ = 1, #ns.Posting.UNDERCUTS do tok = ns.Posting.NextUndercut(tok) end
        check("[5] the undercut ladder wraps back to where it started", tok == "1c", tok)

        -- The settings page carries the four controls, and only this card's four.
        -- A FRESH world, so the chips read the DEFAULTS and the click writes them.
        local pageNs = world({})
        local page = CreateFrame("Frame", "PostingParent", UIParent)
        page:SetSize(618, 497)
        local built = pcall(pageNs.Settings.BuildPage, page, nil, nil, nil)
        check("[5] the settings page builds with the posting group", built == true
            and _G.FacteurPostToggle ~= nil and _G.FacteurPostUndercut ~= nil
            and _G.FacteurPostDuration ~= nil and _G.FacteurPostVendor ~= nil,
            tostring(built))
        if _G.FacteurPostUndercut then
            check("[5] the chips read the saved values",
                _G.FacteurPostUndercut.text:GetText() == "Undercut 1 copper"
                    and _G.FacteurPostDuration.text:GetText() == "Duration 24 h",
                ("%s | %s"):format(tostring(_G.FacteurPostUndercut.text:GetText()),
                    tostring(_G.FacteurPostDuration.text:GetText())))
            -- QM-038's rule, one page along: the settings page draws no purse
            -- value, and "1c" reads as one to any scanner of this page (qm014 [5]
            -- and tabs [8] both grep for %d+c). The chip says the words instead.
            check("[5] ...and the undercut prints words, not a money amount",
                not _G.FacteurPostUndercut.text:GetText():find("%d+c"),
                _G.FacteurPostUndercut.text:GetText())
            check("[5] the master switch starts hollow (OFF)",
                _G.FacteurPostToggle.fill:IsShown() == false)
            -- Clicking the master switch writes and repaints.
            _G.FacteurPostToggle.__scripts.OnClick(_G.FacteurPostToggle)
            check("[5] clicking the master switch turns it on for this toon",
                pageNs.Posting.On() == true, tostring(pageNs.Posting.On()))
            check("[5] ...and the fill follows it", _G.FacteurPostToggle.fill:IsShown() == true)
            -- The undercut chip cycles the ladder and writes it.
            _G.FacteurPostUndercut.__scripts.OnClick(_G.FacteurPostUndercut)
            check("[5] clicking the undercut chip moves down the ladder",
                pageNs.Posting.Settings().undercut == "2c"
                    and _G.FacteurPostUndercut.text:GetText() == "Undercut 2 copper",
                pageNs.Posting.Settings().undercut)
            -- The duration chip stays inside the client's own set.
            _G.FacteurPostDuration.__scripts.OnClick(_G.FacteurPostDuration)
            check("[5] clicking the duration chip moves to the next hour of the set",
                pageNs.Posting.Settings().duration == 2,
                tostring(pageNs.Posting.Settings().duration))
            -- The vendor floor starts ON and toggles OFF.
            check("[5] the vendor floor starts filled (ON)",
                _G.FacteurPostVendor.fill:IsShown() == true)
            _G.FacteurPostVendor.__scripts.OnClick(_G.FacteurPostVendor)
            check("[5] ...and its click turns it off", pageNs.Posting.Settings().minVendor == false
                and _G.FacteurPostVendor.fill:IsShown() == false,
                tostring(pageNs.Posting.Settings().minVendor))
        end

        -- QM-164: the panel DOES post now -- ONE left press on a row -- so the
        -- QM-132 claim is narrowed to what is still true and is the reason the
        -- switch exists: no posting CONTROL is drawn on the panel (no POST
        -- button), and every post it makes walks through Logic/Posting.lua's
        -- plan (PostPlan) and its one call (PostAuction) -- never a posting API
        -- spelled here, and never the confirm.
        local auctionCode = srcCode("UI/Auction.lua") or ""
        -- Prose about the posting API is allowed everywhere (the guardrail's own
        -- rule): read the CODE, not the comments.
        local auctionBody = auctionCode:gsub("%-%-[^\n]*", "")
        check("[5] the AH panel draws no POST button (its posting control is the row press)",
            not auctionBody:find('"POST"', 1, true)
                and not auctionBody:find("PostButton", 1, true)
                and not auctionBody:find("C_AuctionHouse.Post", 1, true),
            "UI/Auction.lua draws or spells a posting call")
        check("[5] ...and the press goes through the logic layer's plan and its ONE call",
            auctionBody:find("PostPlan", 1, true) ~= nil
                and auctionBody:find("PostAuction", 1, true) ~= nil
                and auctionBody:find("ConfirmPost", 1, true) == nil,
            "UI/Auction.lua does not funnel the press through Posting.PostPlan/PostAuction")
        local settingsCode = srcCode("UI/Settings.lua") or ""
        check("[5] ...and the settings page is the ONLY place the group is built",
            settingsCode:find("BuildPostingGroup", 1, true) ~= nil, "no group in Settings.lua")
    end

    -- ------------------------------------------------------------------ [6] Dump
    do
        local db = { post = { amelia = { on = true, undercut = "0.5%" } } }
        local ns = world({ db = db, open = true })
        AH.d1, AH.d3 = 100, 1200

        -- The `posting` block of a dump, as printed: from its label to the next
        -- section. (The FULL dump is not byte-identical on this stub -- other
        -- sections ask APIs the stub lacks and their counter moves -- so the
        -- claim under test is exactly the one the card makes: THIS section.)
        local function block(text)
            local out, on = {}, false
            for line in (tostring(text) .. "\n"):gmatch("([^\n]*)\n") do
                if line:find("^posting    :", 1) then on = true end
                if on and line:find("^tooltip    :", 1) then break end
                if on then out[#out + 1] = line end
            end
            return table.concat(out, "\n")
        end

        local first = block(ns.Debug.Build())
        local second = block(ns.Debug.Build())
        check("[6] the dump carries a `posting` section", first ~= "", "<missing>")
        check("[6] ...with the switch, the set and the undercut",
            has(first, "switch=ON") and has(first, "set=2/8/24")
                and has(first, "undercut=0.5%"), first)
        check("[6] the section is idempotent: two dumps carry the SAME block",
            first ~= "" and first == second, first == second and "-" or first .. " | " .. second)

        -- It adds no counter: the duration memo is the only client question, and
        -- it was asked before either dump.
        local calls = AH.calls.commodity or 0
        local before = ns.CallStats()
        ns.Debug.Build()
        local asked = (AH.calls.commodity or 0) - calls
        check("[6] ...and a dump asks the client nothing", asked == 0, tostring(asked))
        check("[6] ...and the read-only block adds no ns.Call miss",
            (ns.CallStats().missing or 0) == (before.missing or 0),
            ("%s -> %s"):format(tostring(before.missing), tostring(ns.CallStats().missing)))

        -- Read-only: the Dump creates no saved table.
        local empty = world({})
        empty.Debug.Build()
        check("[6] a dump on an empty save leaves it empty",
            _G.FacteurDB.post == nil, tostring(_G.FacteurDB.post))
    end

    -- ------------------------------------------------------------ [7] guardrail
    do
        -- The rule itself: a call in Market.lua is a HIT.
        local synt = { { name = "Logic/Market.lua",
            code = "local x = C_AuctionHouse.PostItem(1, 3, 1)\n" } }
        check("[7] a posting call in Logic/Market.lua is a hit (the recorder stays read-only)",
            #PostingGuard(synt) == 1, table.concat(PostingGuard(synt), ", "))
        -- ...and the allowed file is allowed.
        local ok = { { name = "Logic/Posting.lua",
            code = "C_AuctionHouse.PostCommodity(1, 2, 3, 4)\n" } }
        check("[7] the same call in Logic/Posting.lua is not a hit", #PostingGuard(ok) == 0,
            table.concat(PostingGuard(ok), ", "))
        -- ...and a comment is not a call.
        local prose = { { name = "UI/Auction.lua",
            code = "-- no PostItem( here, ever\nlocal a = 1\n" } }
        check("[7] prose about the API is not a call", #PostingGuard(prose) == 0,
            table.concat(PostingGuard(prose), ", "))
        -- ...and BOTH call shapes are hits: pcall(C_AuctionHouse.PostItem, ...)
        -- is a call site even without the parenthesis.
        local indirect = { { name = "Logic/Market.lua",
            code = "pcall(C_AuctionHouse.PostCommodity, 1, 2, 3, 4)\n" } }
        check("[7] a call handed to pcall is a hit too", #PostingGuard(indirect) == 1,
            table.concat(PostingGuard(indirect), ", "))

        -- The SHIPPED tree: no file but Logic/Posting.lua may call one, and
        -- Logic/Posting.lua makes none in this build.
        local hits = PostingGuard(SRC_TEXT)
        check("[7] no file but Logic/Posting.lua calls a posting API in src/",
            #hits == 0, table.concat(hits, ", "))
        local postingCode = srcCode(POSTING_FILE) or ""
        check("[7] Posting.lua made no posting call in this build (QM-133 adds it)",
            #PostingGuard({ { name = POSTING_FILE, code = postingCode } }, true) == 0,
            "Posting.lua calls one today")
        check("[7] ...and Market.lua is scanned, not exempt (it is in src/)",
            srcCode("Logic/Market.lua") ~= nil, "Market.lua missing from src")
    end

    -- ------------------------------------------------------- [8] the AH window
    -- QM-137: the probe and the pre-flight ask the client's OWN window. The
    -- fixtures plant ONLY `AuctionHouseFrame`; the Classic-era name is planted
    -- by the one block that proves the legacy ORDER.
    do
        -- The fixture itself is honest: the real global, and no Classic-era one.
        local probeNs = world({ open = true })
        check("[8] a fixture plants the REAL window global and not the Classic name",
            type(rawget(_G, "AuctionHouseFrame")) == "table"
                and rawget(_G, "AuctionFrame") == nil,
            tostring(rawget(_G, "AuctionFrame")))

        -- (a) the real frame SHOWN -> yes, and the pre-flight passes the AH gate.
        AH.ready = true
        local line = probeNs.Posting.Probe(row({ itemID = 2589, qty = 1 }))
        check("[8] AuctionHouseFrame shown: the probe says ahOpen=yes",
            has(line, "ahOpen=yes"), line)
        local ctx = probeNs.Posting.Context(row({ itemID = 2589, qty = 1 }))
        ctx.enabled = true
        check("[8] ...the Context carries ahOpen=true", ctx.ahOpen == true, tostring(ctx.ahOpen))
        check("[8] ...and Preflight passes the AH gate",
            select(1, probeNs.Posting.Preflight(ctx)) == true,
            tostring(select(2, probeNs.Posting.Preflight(ctx))))

        -- (b) the real frame HIDDEN -> no.
        local ns = world({ open = false })
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 1 }))
        check("[8] AuctionHouseFrame hidden: the probe says ahOpen=no",
            has(line, "ahOpen=no"), line)

        -- (c) no frame at all (the AH UI never loaded), the recorder mid-scan.
        ns = world({ noFrame = true })
        ns.Market.Status = function() return { session = "reading" } end
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 1 }))
        check("[8] no frame, the recorder scanning: ahOpen=yes", has(line, "ahOpen=yes"), line)

        -- (d) no source can speak -> unknown, and the pre-flight says SO.
        ns = world({ noFrame = true })
        ns.Market.Status = function() return { session = "none" } end
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 1 }))
        check("[8] no source answers: ahOpen=unknown, never `no`",
            has(line, "ahOpen=unknown") and not has(line, "ahOpen=no "), line)
        ctx = ns.Posting.Context(row({ itemID = 2589, qty = 1 }))
        ctx.enabled = true
        local pass, why = ns.Posting.Preflight(ctx)
        check("[8] ...and the pre-flight refuses in its OWN words",
            pass == false and why == "cannot tell whether the auction house is open",
            tostring(why))
        check("[8] ...which is a different sentence from the closed window",
            ns.Posting.Preflight({ enabled = true, ahOpen = false }) == false
                and select(2, ns.Posting.Preflight({ enabled = true, ahOpen = false }))
                    == "the auction house is not open",
            tostring(select(2, ns.Posting.Preflight({ enabled = true, ahOpen = false }))))

        -- (e) the LEGACY frame shown, the real one hidden: the real one wins.
        ns = world({ open = false, legacy = { IsShown = function() return true end } })
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 1 }))
        check("[8] AuctionFrame shown but AuctionHouseFrame hidden: ahOpen=no",
            has(line, "ahOpen=no"), line)
        -- ...and the legacy name is not dead: with the real global absent it answers.
        ns = world({ noFrame = true, legacy = { IsShown = function() return true end } })
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 1 }))
        check("[8] the Classic-era frame still answers when the real one is absent",
            has(line, "ahOpen=yes"), line)

        -- (f) a frame that THROWS is unknown, and the line still prints.
        ns = world({ throwingFrame = true })
        local okp, thrown = pcall(ns.Posting.Probe, row({ itemID = 2589, qty = 1 }))
        check("[8] a throwing IsShown is `unknown`, not an error",
            okp == true and has(thrown, "ahOpen=unknown"), tostring(thrown))

        -- (g) the deposits and the commodity are ASKED whatever the flag says:
        --     here the window is closed, and the client still answers.
        ns = world({ open = false })
        AH.commodity = true
        local before = (AH.calls.commodity or 0) + (AH.calls.item or 0) + (AH.calls.status or 0)
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 1 }))
        local after = (AH.calls.commodity or 0) + (AH.calls.item or 0) + (AH.calls.status or 0)
        check("[8] with the window CLOSED the probe still asks the client",
            after > before and has(line, "ahOpen=no") and has(line, "commodity=true"), line)
        check("[8] ...and a deposit dash names the input it did not get",
            has(line, "deposit(1)=- deposit(3)=- (the client refused)"), line)

        -- A row with an itemID but no bag slot: the commodity call needs the
        -- LOCATION, so the line says which half is missing.
        line = ns.Posting.Probe({ itemID = 2589, qty = 1 })
        check("[8] a row with no bag slot says so, in both fields",
            has(line, "commodity=unknown (no item location)")
                and has(line, "deposit(1)=- deposit(3)=- (no item location)"), line)
        -- No row drawn at all: both fields say `no row` / `no item or location`.
        line = ns.Posting.Probe(nil)
        check("[8] with no row drawn the line names what the probe never had",
            has(line, "commodity=unknown (no row)")
                and has(line, "deposit(1)=- deposit(3)=- (no item or location)"), line)

        -- A deposit that only the LOCATION form can answer is a number, not a
        -- dash: the gear row the player actually posts.
        ns = world({ open = true })
        AH.itemDeposit = 40            -- index 1 = 40c, index 3 = 120c (12x)
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 1 }))
        check("[8] the item-location deposit form answers when the itemID one does not",
            has(line, "deposit(1)=40 deposit(3)=120") and has(line, "rule=ratio"), line)
        check("[8] ...and that dash carries no explanation",
            has(line, "deposit(1)=40 deposit(3)=120 commodity="), line)

        -- (h) the NAME guard: one legacy read, in Posting.lua, and the other two
        --     AH-window readers use the real name.
        local legacy = {}
        for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
            local n = 0
            for ln in (tostring(f.code or "") .. "\n"):gmatch("([^\n]*)\n") do
                n = n + 1
                local code = (ln:gsub("%-%-.*$", ""))
                if code:find('"AuctionFrame"', 1, true) then
                    legacy[#legacy + 1] = ("%s:%d"):format(tostring(f.name), n)
                end
            end
        end
        check("[8] the Classic-era global is READ in exactly one place, in Posting.lua",
            #legacy == 1 and has(legacy[1], "Logic/Posting.lua"), table.concat(legacy, ", "))
        -- QM-174: Logic/Market.lua's own AHOpen (the recorder's window probe)
        -- died with the recorder, so Market.lua no longer READS the window at
        -- all: its pin is now "never the Classic-era name"; UI/Auction.lua keeps
        -- the full "reads AuctionHouseFrame" pin.
        for _, name in ipairs({ "Logic/Market.lua", "UI/Auction.lua" }) do
            local code = srcCode(name) or ""
            local label = " reads AuctionHouseFrame, not the Classic-era name"
            local readsReal = code:find('"AuctionHouseFrame"', 1, true) ~= nil
            if name == "Logic/Market.lua" then
                label, readsReal = " never reads the Classic-era window name", true
            end
            check("[8] " .. name .. label,
                readsReal and code:find('"AuctionFrame"', 1, true) == nil,
                ("real=%s legacy=%s"):format(
                    tostring(code:find('"AuctionHouseFrame"', 1, true)),
                    tostring(code:find('"AuctionFrame"', 1, true))))
        end
        check("[8] ...and Posting.lua reads the real name too, with one legacy fallback",
            tostring(srcCode("Logic/Posting.lua")):find('"AuctionHouseFrame"', 1, true) ~= nil)
    end

    -- ------------------------------------------ [9] a REAL Judge row (QM-143)
    -- The defect: the probe and the pre-flight read itemID / count / bag / slot
    -- off the ROW's top level, but a real Judge row keeps them in `row.entry`
    -- (`Logic/Judge.lua`: { verdict=, reason=, to=, entry=<bag entry>, ... }).
    -- So every fixture below builds its row by RUNNING the real Judge over a fake
    -- bag and taking `Judge.last.rows`: the hand-written FLAT row is what kept
    -- QM-132's suite green while the client printed `deposit(1)=-`.
    do
        --- A plain substring tally, so "this field is read in exactly one place"
        --- is a number and not an opinion.
        local function countOf(text, needle)
            local n, at = 0, 1
            while true do
                local a, b = text:find(needle, at, true)
                if not a then return n end
                n = n + 1
                at = b + 1
            end
        end
        local function auctionRowOf(rows)
            for _, r in ipairs(type(rows) == "table" and rows or {}) do
                if type(r) == "table" and r.verdict == "auction" then return r end
            end
            return nil
        end

        -- A REAL auction row: Linen Cloth is an unbound trade good with no
        -- Auctionator answer, so VerdictOf routes it `auction` (QM-124).
        local ns = world({ open = true, db = { post = { amelia = { on = true } } } })
        AH.d1, AH.d3, AH.ready = 100, 1200, true
        installBags({ [0] = { { itemID = 2589, count = 6 } } })
        local rows = ns.Judge:Verdicts()
        local real = auctionRowOf(rows)
        check("[9] the fixture row is a REAL Judge row: entry carries the bag fields",
            real ~= nil and type(real.entry) == "table"
                and real.entry.itemID == 2589 and real.entry.count == 6
                and real.entry.bag == 0 and real.entry.slot == 1
                and real.itemID == nil and real.bag == nil,
            real and ("verdict=%s entry=%s topID=%s"):format(tostring(real.verdict),
                tostring(type(real.entry)), tostring(real.itemID)))

        -- (a) the probe reads the row through its entry.
        AH.commodity = true
        local line = ns.Posting.Probe(real)
        check("[9] the probe on a REAL Judge row prints real deposit numbers",
            has(line, "deposit(1)=100 deposit(3)=1200"), line)
        check("[9] ...and the commodity answer the client gave",
            has(line, "commodity=true"), line)
        AH.commodity = false
        line = ns.Posting.Probe(real)
        check("[9] ...commodity=false for a non-commodity", has(line, "commodity=false"), line)

        -- (b) Context: the STACK count, the bags, the slot.
        -- A routed row carries `sendCount` (a MAIL quantity) -- a post's quantity
        -- is `entry.count`, and this field is what mutant MF flips.
        real.sendCount = 99
        local ctx = ns.Posting.Context(real)
        check("[9] Context on a real row: want is the stack count, not sendCount",
            ctx.want == 6, ("want=%s sendCount=%s"):format(tostring(ctx.want),
                tostring(real.sendCount)))
        check("[9] ...held is re-read from the bags, and the units pass",
            ctx.held == 6 and ctx.units == true,
            ("held=%s units=%s"):format(tostring(ctx.held), tostring(ctx.units)))
        check("[9] ...and the slot lock is read off the row's own bag slot",
            ctx.locked == false, tostring(ctx.locked))

        -- (c) the pre-flight passes a real row instead of refusing it blind.
        local pass, why = ns.Posting.Preflight(ctx)
        check("[9] the pre-flight PASSES on a real row with the AH open and posting on",
            pass == true and why == nil, tostring(why))
        -- ...and the units gate still fires when the stack really HAS left the
        -- bags: the normaliser fixes the false refusal without disarming it.
        installBags({ [0] = { { itemID = 774, count = 6 } } })
        local gone = ns.Posting.Context(real)
        check("[9] ...and a real row whose stack left the bags still refuses",
            gone.units == false and select(2, ns.Posting.Preflight(gone))
                == "the item is no longer in the bags",
            tostring(select(2, ns.Posting.Preflight(gone))))

        -- (d) a Judge row with NO entry: a row exists, the bag fields do not.
        -- A FRESH world so the duration memo cannot hand back numbers.
        ns = world({ open = true })
        AH.d1, AH.d3 = 100, 1200
        line = ns.Posting.Probe({ verdict = "auction", reason = "a row with no entry" })
        check("[9] a row WITHOUT an entry says `(no bag entry)` in both fields",
            has(line, "deposit(1)=- deposit(3)=- (no bag entry)")
                and has(line, "commodity=unknown (no bag entry)"), line)

        -- (e) NO auction row anywhere: the bag item the Judge scanned answers,
        -- LABELLED, with its own id -- never an invented one.
        ns = world({ open = true })
        AH.d1, AH.d3 = 100, 1200
        installBags({ [0] = { { itemID = 1234, count = 1 } } })   -- Quest MacGuffin
        rows = ns.Judge:Verdicts()
        check("[9] the no-auction-row fixture really has no auction row",
            auctionRowOf(rows) == nil, "the bag produced one")
        line = ns.Posting.Probe(nil)
        check("[9] no auction row: the probe falls back to a bag item and LABELS it",
            has(line, "not an auction row") and has(line, "probe item: Quest MacGuffin"),
            line)
        check("[9] ...asking with that item's own id, never an invented one",
            AH.asked ~= nil and AH.asked.id == 1234,
            AH.asked and AH.asked.id)

        -- (f) the legacy FLAT shape still works, unchanged.
        ns = world({ open = true })
        AH.d1, AH.d3 = 100, 1200
        installBags({ [0] = { { itemID = 2589, count = 6 } } })
        line = ns.Posting.Probe(row({ itemID = 2589, qty = 6 }))
        check("[9] the legacy FLAT shape still answers the same way",
            has(line, "deposit(1)=100 deposit(3)=1200")
                and not has(line, "probe item:"), line)
        local flatCtx = ns.Posting.Context(row({ itemID = 2589, qty = 6 }))
        check("[9] ...and a flat row's Context is unchanged",
            flatCtx.want == 6 and flatCtx.held == 6 and flatCtx.units == true,
            ("want=%s held=%s"):format(tostring(flatCtx.want), tostring(flatCtx.held)))

        -- (g) the static half: ONE normaliser, and no bag field read off a row's
        -- top level anywhere else in the module.
        local code = srcCode("Logic/Posting.lua") or ""
        local bodyStart = code:find("local function RowFields", 1, true)
        local bodyEnd = bodyStart and code:find("\nend\n", bodyStart, true) or nil
        local outside = code
        if bodyStart and bodyEnd then
            outside = code:sub(1, bodyStart - 1) .. code:sub(bodyEnd + 1)
        end
        local tokens = { "row.itemID", "row.id", "row.bag", "row.slot",
                         "row.count", "row.qty", "row.location", "row.entry" }
        local stray, names = 0, {}
        for _, tok in ipairs(tokens) do
            local n = countOf(outside, tok)
            if n > 0 then stray = stray + n; names[#names + 1] = tok .. " x" .. n end
        end
        check("[9] no bag field is read off a row's top level; RowFields owns them all",
            bodyStart ~= nil and stray == 0, table.concat(names, ", "))
        check("[9] ...and every reader goes through it",
            countOf(code, "RowFields(") >= 6, countOf(code, "RowFields("))
    end

    -- -------------------------------------------- [10] the median post plan (QM-153)
    -- P.PostPlan prices ONE auction at the RECORDER'S MEDIAN and answers every
    -- gate that has to pass first, as data. The bomb is armed for the whole
    -- block: the four posting stubs ERROR when called, so "the plan posts
    -- nothing" is proven by an execution that would have died.
    do
        local NOW = 1796000000
        --- One packed agg segment: ";id:min:n:units:median:d5;" -- `median` is
        --- PER UNIT (Logic/Market.lua's unit-weighted median, not a stack total).
        local function packed(id, min, n, units, median, d5)
            return (";%d:%d:%d:%d:%d:%d;"):format(id, min, n, units, median, d5)
        end
        --- One stored scan, the shape Market.lua hands to its own readers.
        local function scan(t, aggstr)
            return { t = t, auctions = 1, items = 1, watch = 0, ms = 1, wf = 1,
                secret = 0, skipped = 0, agg = aggstr, lad = "" }
        end
        --- A plan needs four things at once: the recorder's switch ON, a saved
        --- market table, the client's own window open, and the stack in the bags.
        local function planWorld(houses, opts)
            opts = opts or {}
            local db = { post = { amelia = { on = true } },
                flags = { recorder = opts.recorder ~= false },
                market = { v = 1, houses = houses or {}, watch = {} } }
            local world_ = world({ db = db, open = true })
            override("time", function() return NOW end)
            AH.d1, AH.d3, AH.ready = 100, 1200, true
            AH.bomb = true
            installBags({ [0] = { { itemID = 2589, count = 6 } } })
            return world_
        end
        local linen = { itemID = 2589, qty = 6, vendor = 100, name = "Linen Cloth",
            bag = 0, slot = 1, ahPrice = 15500 }
        -- Two scans of one item under the house the recorder files under with no
        -- session yet ("unknown", Market.lua K.unknown): the OLDER one is cheaper.
        local twoScans = { unknown = { scans = {
            scan(NOW - 7200, packed(2589, 12000, 4, 9, 13000, 12500)),
            scan(NOW - 3600, packed(2589, 14000, 3, 5, 15200, 14900)),
        } } }

        -- (a) the price: the NEWEST record's median, per unit.
        local ns = planWorld(twoScans)
        local plan, why = ns.Posting.PostPlan(linen)
        check("[10] the plan prices at the recorder's NEWEST median, PER UNIT",
            type(plan) == "table" and plan.unitPrice == 15200,
            ("unitPrice=%s why=%s"):format(tostring(plan and plan.unitPrice), tostring(why)))
        check("[10] ...never the OLDER scan's 13000, never the row's undercut quote 15499",
            type(plan) == "table" and plan.unitPrice ~= 13000 and plan.unitPrice ~= 15499,
            tostring(plan and plan.unitPrice))
        check("[10] ...per UNIT, not the stack total",
            type(plan) == "table" and plan.unitPrice ~= 15200 * 6,
            ("unitPrice=%s units=%s"):format(tostring(plan and plan.unitPrice),
                tostring(plan and plan.units)))
        check("[10] ...and the plan carries the source, the row's units and the duration",
            type(plan) == "table" and plan.source == "median" and plan.units == 6
                and plan.duration == 3 and plan.hours == 24 and plan.itemID == 2589,
            type(plan) == "table" and ("source=%s units=%s index=%s hours=%s"):format(
                tostring(plan.source), tostring(plan.units), tostring(plan.duration),
                tostring(plan.hours)) or tostring(why))

        -- The house fallback (QM-156's lesson): a scan filed under a house the
        -- live session has NOT resolved is still found, not refused.
        local otherHouse = { ["gm1000-Alliance"] = { scans = {
            scan(NOW - 3600, packed(2589, 14000, 3, 5, 15200, 14900)) } } }
        local moved = planWorld(otherHouse)
        local movedPlan, movedWhy = moved.Posting.PostPlan(linen)
        check("[10] a record filed under another house still prices the plan",
            type(movedPlan) == "table" and movedPlan.unitPrice == 15200,
            ("unitPrice=%s why=%s"):format(tostring(movedPlan and movedPlan.unitPrice),
                tostring(movedWhy)))

        -- A REAL Judge row: `entry` carries itemID / count / sellPrice. The plan
        -- must read the stack's units AND the vendor value through RowFields --
        -- the normaliser QM-143 built, because a hand-written flat row hid the
        -- last bug of exactly this shape. Linen Cloth's stub vendor value is 1c.
        local judgeWorld = planWorld(twoScans)
        local realRows = judgeWorld.Judge:Verdicts()
        local realRow
        for _, r in ipairs(type(realRows) == "table" and realRows or {}) do
            if type(r) == "table" and r.verdict == "auction" then realRow = r break end
        end
        local realPlan, realWhy
        if realRow then realPlan, realWhy = judgeWorld.Posting.PostPlan(realRow) end
        check("[10] a REAL Judge row plans through its `entry`: units AND vendor",
            type(realPlan) == "table" and realPlan.units == 6 and realPlan.unitPrice == 15200
                and has(table.concat(realPlan.gates, " | "), "vendor 1c <= price 1g 52s"),
            tostring(realWhy) .. " | " .. tostring(type(realPlan) == "table"
                and table.concat(realPlan.gates, " | ") or "-"))

        -- ...and the OTHER source is still reachable: `source="quote"` asks for
        -- P.Quote's undercut path (15500 - 1c = 15499), untouched for its callers.
        local qPlan, qWhy = ns.Posting.PostPlan(linen, { source = "quote" })
        check("[10] `source=quote` prices through P.Quote's undercut path",
            type(qPlan) == "table" and qPlan.unitPrice == 15499 and qPlan.source == "quote",
            ("unitPrice=%s source=%s why=%s"):format(tostring(qPlan and qPlan.unitPrice),
                tostring(qPlan and qPlan.source), tostring(qWhy)))

        -- (b) the three price gates, each with ITS OWN sentence.
        local off = planWorld(twoScans, { recorder = false })
        local pOff, whyOff = off.Posting.PostPlan(linen)
        check("[10] recorder off refuses with its own gate sentence",
            pOff == nil and whyOff == "median: recorder off", tostring(whyOff))

        local empty = planWorld({})
        local pNone, whyNone = empty.Posting.PostPlan(linen)
        check("[10] an item no scan has seen refuses and NAMES the item",
            pNone == nil and whyNone == "median: no scan has seen Linen Cloth",
            tostring(whyNone))
        local pUnnamed, whyUnnamed = empty.Posting.PostPlan({ itemID = 2589, qty = 6 })
        check("[10] ...and an unnamed row names its item ID instead",
            pUnnamed == nil and whyUnnamed == "median: no scan has seen item 2589",
            tostring(whyUnnamed))

        local noMed = planWorld({ unknown = { scans = {
            scan(NOW - 3600, packed(2589, 14000, 3, 5, 0, 14900)) } } })
        local pNoMed, whyNoMed = noMed.Posting.PostPlan(linen)
        check("[10] a record with no usable median is its own gate, not `no record`",
            pNoMed == nil and whyNoMed == "median: the newest scan has no median",
            tostring(whyNoMed))

        local old = planWorld({ unknown = { scans = {
            scan(NOW - 30 * 3600, packed(2589, 14000, 3, 5, 15200, 14900)) } } })
        local stalePlan, staleWhy = old.Posting.PostPlan(linen)
        check("[10] a 30 h-old record still plans, and the plan SAYS `stale 30 h`",
            type(stalePlan) == "table" and stalePlan.staleH == 30
                and has(stalePlan.gates[1], "stale 30 h"),
            ("why=%s gate1=%s"):format(tostring(staleWhy),
                tostring(type(stalePlan) == "table" and stalePlan.gates[1] or "-")))

        -- (c) the vendor floor: Quote's own sentence, and Shift says so.
        local cheap = planWorld({ unknown = { scans = {
            scan(NOW - 3600, packed(2589, 400, 3, 5, 500, 450)) } } })
        local vendorRow = { itemID = 2589, qty = 6, vendor = 1000, name = "Linen Cloth" }
        local pVendor, whyVendor = cheap.Posting.PostPlan(vendorRow)
        check("[10] a median under the vendor value refuses in the existing sentence",
            pVendor == nil and whyVendor == "vendor 10s 0c > price 5s 0c", tostring(whyVendor))
        local pShift, whyShift = cheap.Posting.PostPlan(vendorRow, { shift = true })
        check("[10] Shift posts it anyway, and the plan SAYS which floor it overrode",
            type(pShift) == "table" and pShift.override == true
                and has(table.concat(pShift.gates, " | "),
                    "shift override: vendor 10s 0c > price 5s 0c"),
            type(pShift) == "table" and table.concat(pShift.gates, " | ") or tostring(whyShift))
        -- ...and a floor that is NOT overridden is never marked as one.
        check("[10] a clean plan is not marked overridden",
            type(plan) == "table" and plan.override == false, tostring(plan and plan.override))

        -- (d) the deposit is the deposit helper's own answer for the same row.
        local dur = ns.Posting.Duration({ itemID = 2589, qty = 6 })
        check("[10] the plan's deposit is Posting.Deposit's answer for the same row",
            type(plan) == "table" and plan.deposit == ns.Posting.Deposit(linen, dur.index)
                and plan.deposit == 1200,
            ("plan=%s helper=%s"):format(tostring(plan and plan.deposit),
                tostring(ns.Posting.Deposit(linen, dur.index))))

        -- (e) nothing was posted: the bomb stayed armed and the counter is 0.
        check("[10] the plan made NO posting call (the bomb was armed, never fired)",
            AH.posted == 0, AH.posted)

        -- /fac debug: the posting section's plan line, read-only and idempotent.
        local function block(text)
            local lines, on = {}, false
            for line in (tostring(text) .. "\n"):gmatch("([^\n]*)\n") do
                if line:find("^posting    :", 1) then on = true end
                if on and line:find("^tooltip    :", 1) then break end
                if on then lines[#lines + 1] = line end
            end
            return table.concat(lines, "\n")
        end
        local dbg = planWorld(twoScans)
        dbg.Posting.PostPlan(linen)
        local dumpA = block(dbg.Debug.Build())
        local dumpB = block(dbg.Debug.Build())
        check("[10] /fac debug's posting section prints the plan line",
            has(dumpA, "plan: item=2589 x6 at 1g 52s per unit") and has(dumpA, "source=median")
                and has(dumpA, "gates: median 1g 52s per unit"), dumpA)
        check("[10] ...and two dumps carry the SAME posting block",
            dumpA ~= "" and dumpA == dumpB, dumpA == dumpB and "-" or "two dumps differ")
        local refusedDbg = planWorld({})
        refusedDbg.Posting.PostPlan(linen)
        local refusedBlock = block(refusedDbg.Debug.Build())
        check("[10] ...and a refusal is printed with its own sentence",
            has(refusedBlock, "plan: refused - median: no scan has seen Linen Cloth"),
            refusedBlock)
    end

    -- ============================================ 11 QM-164: the ONE post call
    -- P.PostAuction is the GO half of the AH panel's row press: ONE call per
    -- plan, the commodity/item shape taken from the client's own commodity
    -- status, the args the PLAN decided -- and NEVER a Confirm* call: the
    -- client's own dialog, which the player clicks, is the confirmation. A
    -- refusal comes back as a sentence so the caller can fall back to the
    -- sell-frame fill (the panel does; this module never falls back by itself).
    do
        local loc = { bag = 0, slot = 1 }     -- ItemLocation.CreateFromBagAndSlot's stub
        local function planOf(opts)
            opts = opts or {}
            return { itemID = opts.itemID or 2589, units = opts.units or 6,
                duration = opts.duration or 3, unitPrice = opts.unitPrice or 150,
                location = opts.location or loc }
        end

        -- (a) a commodity: PostCommodity(loc, duration, quantity, unitPrice) ----
        local ns = world({ open = true })
        AH.commodity, AH.answer = true, true
        local ok, res, word, why, mode = ns.Posting.PostAuction(planOf())
        check("[11] (a) a commodity plan makes exactly ONE posting call",
            ok == true and AH.posted == 1 and #AH.log == 1,
            ("ok=%s posted=%d log=%s"):format(tostring(ok), AH.posted, table.concat(AH.log, ",")))
        check("[11] (a) ...it is PostCommodity, with the plan's own args",
            word == "C_AuctionHouse.PostCommodity" and mode == "commodity"
                and AH.args[1] == loc and AH.args[2] == 3 and AH.args[3] == 6
                and AH.args[4] == 150,
            ("word=%s mode=%s args=%s/%s/%s/%s"):format(tostring(word), tostring(mode),
                tostring(AH.args[1] == loc), tostring(AH.args[2]), tostring(AH.args[3]),
                tostring(AH.args[4])))
        check("[11] (a) ...and the client's `true` is the needs-confirmation GO",
            res == true and ns.Posting.Held() == true and ns.Posting.Status().pending == true,
            ("res=%s held=%s"):format(tostring(res), tostring(ns.Posting.Held())))
        check("[11] (a) ...it never confirmed on the player's behalf",
            (table.concat(AH.log, ",")):find("Confirm", 1, true) == nil and AH.posted == 1,
            table.concat(AH.log, ","))
        -- The pre-flight's own gate is what a second press meets through the plan.
        local gateOk, gateWhy = ns.Posting.Preflight({ enabled = true, ahOpen = true,
            combat = false, scanning = false, throttled = true,
            pending = ns.Posting.Held(), units = true, locked = false })
        check("[11] (a) while it is held the pre-flight refuses `a post is already pending`",
            gateOk == false and gateWhy == "a post is already pending", tostring(gateWhy))
        ns.Posting.Settle()
        check("[11] (a) ...and the client's answer releases it",
            ns.Posting.Held() == false and ns.Posting.Status().pending == false,
            tostring(ns.Posting.Held()))

        -- (b) a non-commodity: PostItem(loc, duration, quantity, nil, buyout) ---
        ns = world({ open = true })
        AH.commodity, AH.answer = false, false
        ok, res, word, why, mode = ns.Posting.PostAuction(planOf({ unitPrice = 120, units = 5 }))
        check("[11] (b) an item plan makes ONE PostItem with a WHOLE-auction buyout",
            ok == true and AH.posted == 1 and word == "C_AuctionHouse.PostItem"
                and mode == "item" and AH.args[2] == 3 and AH.args[3] == 5
                and AH.args[4] == nil and AH.args[5] == 600,
            ("ok=%s word=%s q=%s bid=%s buyout=%s"):format(tostring(ok), tostring(word),
                tostring(AH.args[3]), tostring(AH.args[4]), tostring(AH.args[5])))
        check("[11] (b) ...a `false` answer is a post that went through without asking",
            res == false and ns.Posting.Held() == false, tostring(res))

        -- (c) the refusals, each with its own sentence -------------------------
        ns = world({ open = true })
        AH.commodity = true
        local noLoc = planOf()
        noLoc.location = nil
        ok, res, word, why = ns.Posting.PostAuction(noLoc)
        check("[11] (c) no item location refuses with its own sentence",
            ok == false and why == "the plan carries no item location" and AH.posted == 0,
            ("why=%s posted=%d"):format(tostring(why), AH.posted))
        ok, res, word, why = ns.Posting.PostAuction(planOf({ units = 0 }))
        check("[11] (c) no units refuses", ok == false and why == "the plan carries no units",
            tostring(why))
        ok, res, word, why = ns.Posting.PostAuction(planOf({ unitPrice = 0 }))
        check("[11] (c) no price refuses", ok == false and why == "the plan carries no price",
            tostring(why))
        AH.answer = "throw"
        ok, res, word, why = ns.Posting.PostAuction(planOf())
        check("[11] (c) a throwing call refuses and NAMES the call",
            ok == false and word == "C_AuctionHouse.PostCommodity"
                and has(why, "threw") and has(why, "C_AuctionHouse.PostCommodity"),
            tostring(why))
        AH.answer = "nil"
        ok, res, word, why = ns.Posting.PostAuction(planOf())
        check("[11] (c) a call that answers nothing refuses too",
            ok == false and has(why, "gave no answer"), tostring(why))
        check("[11] (c) ...and a refused call is never held as pending",
            ns.Posting.Held() == false, tostring(ns.Posting.Held()))

        -- the client cannot say whether the item is a commodity: no guess ----
        local beforeCall = AH.posted
        AH.answer, AH.commodity = nil, nil
        ok, res, word, why = ns.Posting.PostAuction(planOf())
        check("[11] (c) an unknown commodity status refuses instead of guessing",
            ok == false and word == nil and has(why, "does not know whether this item is a commodity"),
            tostring(why))
        check("[11] (c) ...and it called nothing", AH.posted == beforeCall, AH.posted - beforeCall)

        local noAH = world({ open = true, noAH = true })
        ok, res, word, why = noAH.Posting.PostAuction(planOf())
        check("[11] (c) no auction house API refuses with its own sentence",
            ok == false and why == "no auction house API on this client", tostring(why))
    end

    -- ============================================ 12 QM-172: the fair post price
    -- P.PostPlan's DEFAULT price is the market's FAIR price when Midas has one
    -- (post AT the market); the recorder's median is the fallback and the
    -- undercut path is still the `source = "quote"` switch. Every stub posting
    -- call is a bomb here, so "the plan posts nothing" is proven by execution.
    do
        local NOW = 1796000000
        local function packed(id, min, n, units, median, d5)
            return (";%d:%d:%d:%d:%d:%d;"):format(id, min, n, units, median, d5)
        end
        local function scan(t, aggstr)
            return { t = t, auctions = 1, items = 1, watch = 0, ms = 1, wf = 1,
                secret = 0, skipped = 0, agg = aggstr, lad = "" }
        end
        local function fairWorld(houses)
            local db = { post = { amelia = { on = true } },
                flags = { recorder = true },
                market = { v = 1, houses = houses or {}, watch = {} } }
            local world_ = world({ db = db, open = true })
            override("time", function() return NOW end)
            AH.d1, AH.d3, AH.ready = 100, 1200, true
            AH.bomb = true
            installBags({ [0] = { { itemID = 2589, count = 6 } } })
            return world_
        end
        local linen = { itemID = 2589, qty = 6, vendor = 100, name = "Linen Cloth",
            bag = 0, slot = 1, ahPrice = 15500 }
        local twoScans = { unknown = { scans = {
            scan(NOW - 3600, packed(2589, 14000, 3, 5, 15200, 14900)) } } }

        -- (a) Midas has a fair price: the plan posts AT it, not the median.
        local ns = fairWorld(twoScans)
        local m = InstallMidas({ fair = { ["2589"] = 16000 },
            info = { ["2589"] = { lastSeen = NOW - 3600 } } })
        local plan, why = ns.Posting.PostPlan(linen)
        local gates = type(plan) == "table" and table.concat(plan.gates, " | ") or ""
        check("[12] (a) the plan prices at Midas's FAIR price, not the median",
            type(plan) == "table" and plan.unitPrice == 16000 and plan.priceSource == "midas:fair",
            ("unitPrice=%s source=%s why=%s"):format(tostring(plan and plan.unitPrice),
                tostring(plan and plan.priceSource), tostring(why)))
        check("[12] (a) ...GetFairPrice was the getter that answered", m.calls.fair >= 1,
            "calls.fair=" .. tostring(m.calls.fair))
        check("[12] (a) ...and the gate line says who priced it",
            has(gates, "fair 1g 60s per unit (midas:fair)"), gates)
        check("[12] (a) ...it posted nothing (the bomb stayed armed)",
            AH.posted == 0, AH.posted)
        check("[12] (a) ...the plan's price source is on the debug line",
            has(ns.Debug.Build(), "price=midas:fair"), "no price=midas:fair in the dump")

        -- (b) no Midas: the recorder's median takes over again, unchanged.
        ns = fairWorld(twoScans)
        local medPlan, medWhy = ns.Posting.PostPlan(linen)
        check("[12] (b) without Midas the plan prices at the median, and says so",
            type(medPlan) == "table" and medPlan.unitPrice == 15200
                and medPlan.priceSource == "median"
                and has(table.concat(medPlan.gates, " | "), "median 1g 52s per unit"),
            ("unitPrice=%s source=%s why=%s"):format(tostring(medPlan and medPlan.unitPrice),
                tostring(medPlan and medPlan.priceSource), tostring(medWhy)))

        -- (c) Midas ready but silent for this item: the median, not a refusal.
        ns = fairWorld(twoScans)
        InstallMidas({ fair = { ["2593"] = 9000 } })
        local silentPlan, silentWhy = ns.Posting.PostPlan(linen)
        check("[12] (c) a nil fair price falls back to the median instead of refusing",
            type(silentPlan) == "table" and silentPlan.unitPrice == 15200
                and silentPlan.priceSource == "median",
            ("unitPrice=%s source=%s why=%s"):format(tostring(silentPlan and silentPlan.unitPrice),
                tostring(silentPlan and silentPlan.priceSource), tostring(silentWhy)))

        -- (d) the undercut rule is still the existing switch, untouched.
        ns = fairWorld(twoScans)
        InstallMidas({ fair = { ["2589"] = 16000 } })
        local qPlan, qWhy = ns.Posting.PostPlan(linen, { source = "quote" })
        check("[12] (d) `source=quote` still takes the undercut path (15500 - 1c)",
            type(qPlan) == "table" and qPlan.unitPrice == 15499 and qPlan.source == "quote",
            ("unitPrice=%s why=%s"):format(tostring(qPlan and qPlan.unitPrice), tostring(qWhy)))

        -- (e) an old scan behind the fair price says its age, as the median does.
        ns = fairWorld(twoScans)
        InstallMidas({ fair = { ["2589"] = 16000 },
            info = { ["2589"] = { lastSeen = NOW - 2 * 86400 } } })
        local oldPlan, oldWhy = ns.Posting.PostPlan(linen)
        check("[12] (e) a fair price from a 2-day-old scan says its age",
            type(oldPlan) == "table" and oldPlan.staleH == 48
                and has(table.concat(oldPlan.gates, " | "), "fair 1g 60s per unit (midas:fair) - stale 48 h"),
            tostring(oldWhy) .. " | " .. tostring(type(oldPlan) == "table"
                and table.concat(oldPlan.gates, " | ") or "-"))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("posting: " .. failures .. " failure(s)", 0) end
end

RUN = run
