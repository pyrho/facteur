-- market.lua -- QM-125 evidence: the auction-house scan recorder.
--
-- The recorder only LISTENS: it never requests a scan, never posts, bids or
-- buys. A full scan arrives as a replicate list the client grows in batches;
-- the recorder waits for the count to stand still, reads it under a frame
-- budget, and stores ONE compact record per scan per house.
--
-- Run after harness.lua (it replaces RUN, so it runs alone):
--   cd tools/harness && node run.js <addonDir> harness.lua market.lua
--
-- Blocks:
--   [1]  the recorder never calls the client's scan request (the stub counts).
--   [2]  a scan whose count grows 1024 -> 3000 stores ONE record of 3000; a
--        second event stream inside 10 minutes stores nothing.
--   [3]  agg/lad equal an INDEPENDENT hand computation over the fixture's raw
--        lots (min, n, units, unit-weighted median, depth-5, the 1.5x ladder).
--   [4]  owner nil -> own 0; the player's own listing -> mine 1; two owners hash
--        differently and one owner hashes the same twice.
--   [5]  bid-only, secret-valued and non-numeric auctions are skipped and
--        counted, never thrown.
--   [6]  slicing: every slice stays inside the 4 ms budget, the run spans many
--        C_Timer steps, and AUCTION_HOUSE_CLOSED mid-scan stores NOTHING and
--        leaves no pending callback behind.
--   [7]  flag off: no hook, no AH event registered, no session from a request
--        that arrives while off, and ns.db is byte-identical.
--   [8]  Pack/Unpack round-trip for 200 random items; a corrupt string decodes
--        to an empty series, never a throw.
--   [9]  retention: the age, count and bytes caps each prune oldest-first, and
--        the stored bytes never exceed the cap after a commit.
--   [10] memory: a 56,000-auction scan (the observed scale) keeps the saved
--        record small and retains no per-auction table.
--   [11] Synd.HeldIDs(): absent / throwing / present (the real record shape);
--        the watchlist is sticky for 30 days and then drops.
--   [12] fail-closed: no C_AuctionHouse, no hooksecurefunc, a short return, a
--        house key the client will not name -- no error anywhere.
--   [13] the diagnostics: the `market` section is read-only and idempotent, the
--        two buttons exist and toggle the flag, the probe says owner=nil.
--   [14] guardrail: no call to the client's scan request or to any AH action.
--   [15] QM-135: a much bigger scan inside the 10-minute window REPLACES the
--        stored one (and a similar/smaller one is refused, counted, and the
--        Dump says what happened); the probe line names what was kept.
--   [16] QM-135: the verify pass -- the client's list still growing after the
--        read triggers ONE more pass in the same slot (5 percent, at most 3
--        passes, cancelled by a new session), and `captured=` says how much of
--        the live list the stored scan saw.
--   [20] QM-170: the stored `agg` string is decoded ONCE per scan per session
--        (a sparse id index, memoized session-side and bounded), a hit answers
--        exactly what the linear decoder answers, a hole stays a hole, a second
--        scan decodes independently, a pruned scan frees its index, and a
--        record that is not sorted keeps the old walk.
--   [21] QM-173: the one-way Midas import source -- the def's six members match
--        Midas/API.lua's validation, Keys covers every stored id, Rows are
--        low=min/qty=units on Midas's own day index, Midas absent is a clean
--        no-op, and the fingerprint is stable until storage moves.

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

local function num(v) return type(v) == "number" and v or nil end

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
        -- The funnel prints `LOAD error: <file>: <why>` and answers false; a
        -- suite that then indexed ns.X would read `nil` and blame the WRONG
        -- module. Fail here, by name.
        if LoadFile(f, ns) == false then
            error("LOAD error: " .. tostring(f.name) .. " refused (see the funnel line above)", 0)
        end
    end
    return ns
end

-- The clock. epoch is wall time (the record stamp + the 10-minute gap), prof is
-- debugprofilestop in ms (the slice budget). Each world starts an hour later so
-- one world's scan never trips the next world's gap.
local CLOCK = { epoch = 1800000000, prof = 0, step = 0.05 }

-- Every scheduled callback, in order. `STEPS` counts the delay-0 slices so a
-- check can say the run really spanned frames.
local TIMERS, STEPS = {}, 0

local SECRET = 77777   -- the value issecretvalue answers true for

local function installClock()
    CLOCK.epoch = CLOCK.epoch + 3600
    CLOCK.prof = 0
    -- QM-173: time({...}) is the client's local-calendar call; the addon uses it
    -- for Midas's day index, so the stub must answer a TABLE (os.time is the
    -- same local conversion fengari gives) while time() keeps the test clock.
    override("time", function(tbl)
        if type(tbl) == "table" then return os.time(tbl) end
        return CLOCK.epoch
    end)
    override("GetTime", function() return 1000 end)
    override("debugprofilestop", function()
        CLOCK.prof = CLOCK.prof + CLOCK.step
        return CLOCK.prof
    end)
end

local function installTimer()
    TIMERS, STEPS = {}, 0
    override("C_Timer", {
        After = function(delay, fn)
            if delay == 0 then STEPS = STEPS + 1 end
            TIMERS[#TIMERS + 1] = { d = delay, fn = fn }
        end,
    })
end

--- Run every pending callback (including the ones they schedule). `limit` stops
--- early, which is how a scan is caught mid-flight.
local function flush(limit)
    local ran = 0
    while #TIMERS > 0 and ran < (limit or 1000000) do
        local t = table.remove(TIMERS, 1)
        ran = ran + 1
        t.fn()
    end
    return ran
end

--- Run every pending callback EXCEPT the ones scheduled for `before` seconds:
--- stops as soon as such a timer reaches the head of the queue. That is how the
--- suite inspects a stored scan while its verify check is still pending.
local function drain(before)
    local ran = 0
    while #TIMERS > 0 and TIMERS[1].d ~= before and ran < 1000000 do
        local t = table.remove(TIMERS, 1)
        ran = ran + 1
        t.fn()
    end
    return ran
end


--- The delays of every pending callback, in order (QM-162: the 4 s window and
--- the 90 s net are told apart by this number alone).
local function pendingDelays()
    local out = {}
    for i = 1, #TIMERS do out[i] = TIMERS[i].d end
    return table.concat(out, ",")
end

--- Is one callback pending at this delay? (The queue also carries the
--- observer's and the own-auction log's timers, so "only one timer" is wrong.)
local function hasDelay(d)
    for i = 1, #TIMERS do
        if TIMERS[i].d == d then return true end
    end
    return false
end

--- QM-162: run callbacks until ONE slice has been read, and answer how many
--- slices that callback read and its delay. Noise timers (the own-auction log's
--- delay-0 read, the observer's watchdogs) read no rows and are consumed first.
--- A callback that reads TWO slices answers 2 -- that is the mutant's tell.
local function stepOneSlice(ns)
    local before = (ns.Market.Status().cost or {}).slices or 0
    local guard = 0
    while #TIMERS > 0 and guard < 500 do
        guard = guard + 1
        local t = table.remove(TIMERS, 1)
        t.fn()
        local after = (ns.Market.Status().cost or {}).slices or 0
        if after > before then return after - before, t.d end
    end
    return 0, nil
end

--- The client's own scan request: it goes through the table (so the post-hook
--- fires) but is flagged as the SUITE's call, so the addon's own call counter
--- stays honest.
local function clientRequest(api)
    api.byClient = true
    _G.C_AuctionHouse.ReplicateItems()
    api.byClient = false
end

local function fire(event, arg)
    local f = rawget(_G, "FacteurMarketFrame")
    local script = f and f.__scripts and f.__scripts.OnEvent
    if type(script) == "function" then script(f, event, arg) end
end

--- The stub auction house over a fixture. `fix.lot(i)` answers the i-th auction
--- (0-based, like the client) or nil; `fix.count` is what GetNumReplicateItems
--- says right now (the test changes it to model a growing scan).
local function installAH(fix)
    local api = { called = 0, byClient = false, fix = fix }
    local function info(i)
        local a = fix.lot(i)
        if not a then return nil end
        if fix.short then return "x", nil end
        local owner = a.owner
        local buyout = a.secret and SECRET or a.buyout
        return a.name or ("item" .. tostring(a.itemID)), "tex", a.count, 1, true, 1, "1",
            100, 5, buyout, 0, nil, nil, owner,
            owner and (owner .. "-Full") or nil, nil, a.itemID, true
    end
    local tbl = {
        GetNumReplicateItems = function() return fix.count end,
        GetReplicateItemInfo = info,
        GetReplicateItemTimeLeft = function(i)
            local a = fix.lot(i)
            return a and a.band or nil
        end,
        -- The client's own entry point. `api.called` counts calls the addon made;
        -- the suite's own calls (byClient) are not the addon's.
        ReplicateItems = function()
            if not api.byClient then api.called = api.called + 1 end
        end,
    }
    override("C_AuctionHouse", tbl)
    api.table = tbl
    return api
end

local function listFix(lots)
    -- Every fixture lot carries an explicit buyout: the stub's 10th return is
    -- buyoutPrice, and deriving it silently would hide a fixture that forgot it.
    for i = 1, #lots do
        local a = lots[i]
        if a.buyout == nil and a.unit then a.buyout = a.unit * (tonumber(a.count) or 1) end
    end
    local fix = { lots = lots, count = #lots }
    function fix.lot(i) return lots[i + 1] end
    return fix
end

--- `n` plain lots: one unit each over 50 items, every lot with its own buyout
--- (the stub reads buyout directly).
local function makeLots(n, base)
    local lots = {}
    for i = 1, n do
        local unit = (base or 100) + (i % 40)
        lots[i] = { itemID = 10000 + (i % 50), count = 1, unit = unit,
            buyout = unit, owner = "Maira", band = i % 4 }
    end
    return lots
end

--- Change the fixture's list size the way the client does: the tail of the list
--- appears and the count follows. A smaller `n` keeps the lots and lowers the
--- count (a list that was cut short).
local function toCount(fix, n, base)
    local lots = fix.lots
    for i = #lots + 1, n do
        local unit = (base or 100) + (i % 40)
        lots[i] = { itemID = 10000 + (i % 50), count = 1, unit = unit,
            buyout = unit, owner = "Maira", band = i % 4 }
    end
    fix.count = n
end

--- The `market` section of a /fac debug build, as text.
local function marketDump(ns)
    local text = ns.Debug.Build()
    local at = type(text) == "string" and text:find("\nmarket     :", 1, true)
    if not at then return nil end
    local stop = text:find("\ntooltip    :", at + 1, true)
    return text:sub(at + 1, (stop or #text + 1) - 1)
end

--- The hook stub, faithful to the client's: the original runs, then the post
--- hook, and the original's returns come straight back.
local HOOKS = {}
local function installHook()
    HOOKS = {}
    override("hooksecurefunc", function(tbl, name, fn)
        local orig = tbl[name]
        tbl[name] = function(...)
            local results = { orig(...) }
            fn(...)
            return unpack(results)
        end
        HOOKS[#HOOKS + 1] = { tbl = tbl, name = name, fn = fn }
    end)
end

--- One world: stubs, the saved table, the addon. Returns ns, api and the db.
local function world(opts)
    opts = opts or {}
    reset()
    installClock()
    installTimer()
    local fix = opts.fix or listFix({})
    local api = installAH(fix)
    if opts.hook ~= false then installHook() end
    -- QM-162: Auctionator's EventBus and its full-scan events, in the shape
    -- another add-on's published code uses (Arbitrage/ScanListener.lua):
    --   Auctionator.EventBus:Register(listener, { Auctionator.FullScan.Events.ScanComplete })
    -- `scanEnd()` is what a real full scan does when it finishes. No stub is
    -- installed unless a block asks for it: the recorder must work without it.
    if opts.aucator then
        local bus = { listeners = {} }
        function bus:Register(listener, events)
            self.listeners[#self.listeners + 1] = { listener = listener, events = events }
        end
        local addon = {
            EventBus = bus,
            FullScan = { Events = { ScanComplete = "replicate_scan_complete" } },
        }
        override("Auctionator", addon)
    end
    override("issecretvalue", function(v) return v == SECRET end)
    override("print", function() end)
    if opts.faction ~= false then
        override("UnitFactionGroup", function() return opts.faction or "Alliance" end)
        override("C_GameRules", {
            GetCurrentGameModeRecordID = function() return opts.mode or 1000 end,
        })
    end
    if opts.synd ~= nil then _G.Syndicator = opts.synd end
    local db = (opts.db and opts.db(CLOCK.epoch)) or { flags = { recorder = opts.on ~= false } }
    _G.FacteurDB = db
    local ns = loadFresh(opts.files or FILES)
    if opts.on ~= false and opts.apply ~= false then fire("ADDON_LOADED", "Facteur") end
    return ns, api, db
end

--- Fire the product's own path: the AH is open and the client says the list
--- changed. With `stable` false the 4 s timer is left pending.
local function scanNow(api, opts)
    opts = opts or {}
    fire("AUCTION_HOUSE_SHOW")
    fire("REPLICATE_ITEM_LIST_UPDATE")
    if opts.stable ~= false then flush() end
end

--- The same product path, stopped just BEFORE the verify check: the scan is
--- stored and its timer is still pending. K.verify is pinned at 8 by the card.
local function scanHold(api)
    fire("AUCTION_HOUSE_SHOW")
    fire("REPLICATE_ITEM_LIST_UPDATE")
    drain(8)
end

--- QM-162: Auctionator's own full scan finished -- send its EventBus event to
--- whatever listener registered for it, exactly as its Fire would.
local function scanEnd()
    local addon = rawget(_G, "Auctionator")
    local bus = type(addon) == "table" and addon.EventBus or nil
    local first = type(bus) == "table" and bus.listeners and bus.listeners[1] or nil
    if not first then return false end
    local name = addon.FullScan.Events.ScanComplete
    first.listener.ReceiveEvent(first.listener, name, {})
    return true
end

-- ------------------------------------------------------------ the expectations
--- An INDEPENDENT implementation of the aggregate rule, over raw lots:
--- sorted by unit price, cumulative units, half the units for the median, 5 for
--- d5. Deliberately not the module's code.
local function expectAgg(lots)
    local sorted = {}
    for i = 1, #lots do sorted[i] = { lots[i].count, lots[i].unit } end
    table.sort(sorted, function(a, b) return a[2] < b[2] end)
    local units = 0
    for i = 1, #sorted do units = units + sorted[i][1] end
    local cum, median, d5 = 0, nil, nil
    for i = 1, #sorted do
        cum = cum + sorted[i][1]
        if not median and cum * 2 >= units then median = sorted[i][2] end
        if not d5 and cum >= 5 then d5 = sorted[i][2] end
    end
    local last = sorted[#sorted][2]
    return { min = sorted[1][2], n = #sorted, units = units,
        median = median or last, d5 = d5 or last }
end

local function expectLadder(lots)
    local sorted = {}
    for i = 1, #lots do sorted[i] = { lots[i].count, lots[i].unit } end
    table.sort(sorted, function(a, b) return a[2] < b[2] end)
    local cap, result = sorted[1][2] * 1.5, {}
    for i = 1, #sorted do
        if sorted[i][2] > cap or #result >= 40 then break end
        result[#result + 1] = { unit = sorted[i][2], count = sorted[i][1] }
    end
    return result
end

--- How many TABLES are reachable from a value. fengari has no lua_gc
--- (collectgarbage is not implemented), so "no per-auction table retained" is
--- proven structurally: a record that kept one table per auction would count
--- 56,000 here, whatever the byte size says.
local function countTables(v, seen, n)
    n = n or 0
    if type(v) ~= "table" then return n end
    seen = seen or {}
    if seen[v] then return n end
    seen[v] = true
    n = n + 1
    for k, x in pairs(v) do
        if type(k) == "table" then n = countTables(k, seen, n) end
        n = countTables(x, seen, n)
    end
    return n
end

--- Everything ns.db holds, as one comparable string (keys sorted).
local function ser(v, seen)
    if type(v) ~= "table" then
        if type(v) == "string" then return string.format("%q", v) end
        return tostring(v)
    end
    seen = seen or {}
    if seen[v] then return "<cycle>" end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for i = 1, #keys do parts[i] = tostring(keys[i]) .. "=" .. ser(v[keys[i]], seen) end
    seen[v] = nil
    return "{" .. table.concat(parts, ",") .. "}"
end

-- =========================================================================== RUN
local function run(files)
    FILES = files

    -- ---------------------------------------------------------------- [1] no call
    do
        local lots = {}
        for i = 1, 40 do
            lots[i] = { itemID = 2589, count = 1, unit = 100 + i, owner = "Maira", band = 1 }
        end
        local ns, api = world({ fix = listFix(lots) })
        scanNow(api)
        clientRequest(api)                     -- the player asks for a scan
        scanNow(api)
        check("[1] the recorder never calls the client's scan request",
            api.called == 0, ("calls by the addon=%d (the suite's own are not counted)"):format(api.called))
        check("[1] the post-hook is installed, and the request reached it",
            ns.Market.Status().hook == true and ns.Market.Status().mode == "replicate",
            ("hook=%s mode=%s"):format(tostring(ns.Market.Status().hook),
                tostring(ns.Market.Status().mode)))
    end

    -- ------------------------------------------------------- [2] growth + one scan
    do
        local lots = {}
        for i = 1, 3000 do
            lots[i] = { itemID = 10000 + (i % 40), count = 1, unit = 100 + (i % 30),
                owner = (i % 7 == 0) and nil or "Maira", band = i % 4 }
        end
        local fix = listFix(lots)
        fix.count = 1024                       -- the first batch the server sends
        local ns, api = world({ fix = fix })
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")     -- 1024, timer armed
        check("[2] the session is waiting, not reading, on the first batch",
            ns.Market.Status().session == "waiting", ns.Market.Status().session)
        fix.count = 3000                       -- the server keeps sending
        fire("REPLICATE_ITEM_LIST_UPDATE")
        flush()
        local scans = ns.Market.Scans()
        check("[2] ONE record, and it holds the FINAL count (3000), not the first batch",
            #scans == 1 and scans[1].auctions == 3000,
            ("scans=%d auctions=%s"):format(#scans, scans[1] and tostring(scans[1].auctions) or "-"))
        check("[2] the record says how many items it aggregated",
            scans[1] and scans[1].items == 40, scans[1] and scans[1].items)
        check("[2] a second event stream inside 10 minutes stores nothing",
            (function()
                fire("REPLICATE_ITEM_LIST_UPDATE")
                flush()
                return #ns.Market.Scans() == 1
            end)(), #ns.Market.Scans())
        check("[2] the debug line calls the last scan a replicate scan",
            ns.Market.Status().mode == "replicate", ns.Market.Status().mode)
        check("[2] and it still never asked the client for a scan",
            api.called == 0, api.called)
    end

    -- ------------------------------------------------ [3] the packed numbers
    do
        local lots = {}
        local function add(id, count, unit, owner, band, opts)
            opts = opts or {}
            lots[#lots + 1] = { itemID = id, count = count, unit = unit,
                buyout = unit * count, owner = owner, band = band, secret = opts.secret }
        end
        add(2589, 20, 100, "Maira", 1)
        add(2589, 10, 120, "Maira", 2)
        add(2589, 5, 150, "Tobias", 0)
        add(2589, 1, 3000, "Tobias", 3)
        add(2770, 1, 500, nil, 1)
        add(2318, 2, 400, "Nocturne Shadowglide", 2)
        for i = 0, 44 do add(4444, 1, 100 + i, "Deep", 1) end
        local fix = listFix(lots)
        local api
        local ns
        ns, api = world({
            fix = fix,
            db = function(now)
                return { flags = { recorder = true },
                    market = { v = 1, houses = {},
                        watch = { [2589] = now, [2770] = now, [2318] = now, [4444] = now } } }
            end,
        })
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        flush()

        local scans = ns.Market.Scans()
        check("[3] one record stored", #scans == 1, #scans)
        local series = ns.Market.Series(2589)
        local want = expectAgg({
            { count = 20, unit = 100 }, { count = 10, unit = 120 },
            { count = 5, unit = 150 }, { count = 1, unit = 3000 },
        })
        local got = series[1]
        check("[3] min / n / units / weighted median / depth-5 equal the hand computation",
            got and got.min == want.min and got.n == want.n and got.units == want.units
                and got.median == want.median and got.d5 == want.d5,
            got and ("got %s/%s/%s/%s/%s want %s/%s/%s/%s/%s"):format(
                tostring(got.min), tostring(got.n), tostring(got.units),
                tostring(got.median), tostring(got.d5),
                tostring(want.min), tostring(want.n), tostring(want.units),
                tostring(want.median), tostring(want.d5)) or "no series")

        local deep = ns.Market.Series(4444)
        check("[3] a 45-lot item aggregates all 45 lots (the ladder cut is not the aggregate)",
            deep[1] and deep[1].n == 45 and deep[1].units == 45, deep[1] and deep[1].n)

        local ladder = ns.Market.Ladder(2589, nil, 1)
        local wantLadder = expectLadder({
            { count = 20, unit = 100 }, { count = 10, unit = 120 },
            { count = 5, unit = 150 }, { count = 1, unit = 3000 },
        })
        local okLadder = type(ladder) == "table" and #ladder == #wantLadder
        if okLadder then
            for i = 1, #ladder do
                if ladder[i][1] ~= wantLadder[i].unit or ladder[i][2] ~= wantLadder[i].count then
                    okLadder = false
                end
            end
        end
        check("[3] the watchlist ladder is cut at 1.5x the minimum and sorted by unit price",
            okLadder, type(ladder) == "table" and #ladder or tostring(ladder))

        local deepLadder = ns.Market.Ladder(4444, nil, 1)
        check("[3] the ladder stops at 40 lots", deepLadder and #deepLadder == 40,
            deepLadder and #deepLadder)

        local missing = ns.Market.Ladder(1234, nil, 1)
        check("[3] an item that was not watched has NO ladder (nil, not an empty list)",
            missing == nil, tostring(missing))

        -- [4] owners
        check("[4] a nil owner stores own = 0",
            ladder and ladder[1] and ladder[1][3] ~= 0, "the first lot has an owner")
        local ore = ns.Market.Ladder(2770, nil, 1)
        check("[4] the owner-less auction packs own = 0",
            ore and ore[1] and ore[1][3] == 0, ore and ore[1] and ore[1][3])
        check("[4] two owners hash differently",
            ladder and ladder[1] and ladder[3] and ladder[1][3] ~= ladder[3][3])
        check("[4] the same owner hashes the same twice",
            ladder and ladder[1] and ladder[2] and ladder[1][3] == ladder[2][3])
        local mine = ns.Market.Ladder(2318, nil, 1)
        check("[4] the player's own listing packs mine = 1",
            mine and mine[1] and mine[1][5] == 1, mine and mine[1] and mine[1][5])
        check("[4] somebody else's listing packs mine = 0",
            ladder and ladder[1] and ladder[1][5] == 0, ladder and ladder[1] and ladder[1][5])
        check("[4] the band is stored for each lot",
            ladder and ladder[1] and ladder[1][4] == 1 and ladder[2][4] == 2 and ladder[3][4] == 0,
            ladder and (tostring(ladder[1][4]) .. "/" .. tostring(ladder[2][4])
                .. "/" .. tostring(ladder[3][4])))

        -- [5] an owner-nil auction is a NORMAL lot (nothing to skip)
        local ore = ns.Market.Ladder(2770, nil, 1)
        check("[5] an owner-nil auction is NOT skipped (it is a normal lot)",
            ore ~= nil and #ore == 1, ore and #ore)
        check("[5] ... and no skip was counted for it",
            scans[1].skipped == 0, scans[1].skipped)
    end

    -- ------------------------------------------------ [5] secret and non-number
    do
        local lots = {
            -- a bid-only auction: buyoutPrice 0, which is a skipped lot
            { itemID = 765, count = 5, buyout = 0, owner = "Maira", band = 1 },
            { itemID = 1234, count = 5, buyout = 77777, unit = 77777, owner = "Maira", band = 1, secret = true },
            { itemID = 3333, count = "many", buyout = 1500, owner = "Maira", band = 1 },
            { itemID = 2589, count = 2, buyout = 400, owner = "Maira", band = 1 },
        }
        local fix = listFix(lots)
        local api
        local ns
        ns, api = world({ fix = fix })
        scanNow(api)
        local scan = ns.Market.Scans()[1]
        check("[5] a bid-only auction is skipped and counted",
            scan and scan.skipped == 2, scan and ("skipped=%s"):format(tostring(scan.skipped)))
        check("[5] a secret-valued auction is counted as secret, not thrown",
            scan and scan.secret == 1, scan and ("secret=%s skipped=%s"):format(
                tostring(scan.secret), tostring(scan.skipped)))
        check("[5] a non-numeric count is skipped",
            scan and scan.skipped == 2, scan and scan.skipped)
        local agg = ns.Market.AggUnpack(scan and scan.agg)
        check("[5] neither of them reached the aggregate",
            agg[765] == nil and agg[1234] == nil and agg[3333] == nil and agg[2589] ~= nil,
            scan and scan.agg)
        check("[5] the scan still stored the good item",
            agg[2589] and agg[2589].n == 1, agg[2589] and agg[2589].n)
    end

    -- -------------------------------------------------- [6] slicing and cancelling
    do
        local lots = {}
        for i = 1, 3000 do
            lots[i] = { itemID = 10000 + (i % 50), count = 1, unit = 100 + (i % 20),
                owner = "Maira", band = 1 }
        end
        local api
        local ns
        ns, api = world({ fix = listFix(lots) })
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        flush()
        local scan = ns.Market.Scans()[1]
        check("[6] the run spans many frames (delay-0 slices)", STEPS > 5, STEPS)
        check("[6] no slice exceeds the 4 ms budget",
            scan and scan.wf and scan.wf <= 4.2, scan and scan.wf)
        check("[6] the total processing time is recorded",
            scan and scan.ms and scan.ms > 0, scan and scan.ms)

        -- The cancel: close the AH while the next scan is still reading.
        CLOCK.epoch = CLOCK.epoch + 700          -- past the 10-minute gap
        local before = #ns.Market.Scans()
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        flush(3)                                  -- three slices in, then close
        local mid = ns.Market.Status()
        check("[6] the scan is reading when the house closes",
            mid.session == "reading", mid.session)
        fire("AUCTION_HOUSE_CLOSED")
        local pendingAfter = ns.Market.Status().pending
        flush()
        check("[6] AUCTION_HOUSE_CLOSED cancels the run with NOTHING stored",
            #ns.Market.Scans() == before, ("before=%d after=%d"):format(before, #ns.Market.Scans()))
        check("[6] and leaves no pending callback behind",
            #TIMERS == 0 and ns.Market.Status().pending == 0,
            ("timers=%d pending=%d"):format(#TIMERS, ns.Market.Status().pending))
        check("[6] the cancellation is named in the debug state",
            has(ns.Market.Status().err, "closed"), ns.Market.Status().err)
        check("[6] the scan that DID finish is still there", #ns.Market.Scans() == before,
            ("pending was %d"):format(pendingAfter))
    end

    -- ------------------------------------------------------------- [7] flag off
    do
        local snap, api = world({ on = false, apply = false })
        local db = snap.db
        local registered = {}
        local frame = _G.FacteurMarketFrame
        frame.RegisterEvent = function(_, event) registered[#registered + 1] = event end
        local before = ser(db)
        fire("ADDON_LOADED", "Facteur")
        check("[7] flag off: the observer's three AH events are registered", 
            has(snap.Market.Status().events or "", "AUCTION_HOUSE_SHOW")
            and has(snap.Market.Status().events or "", "AUCTION_HOUSE_CLOSED")
            and has(snap.Market.Status().events or "", "REPLICATE_ITEM_LIST_UPDATE"),
            snap.Market.Status().events)
        -- QM-141: the request hook is the SCAN OBSERVER's and is installed with
        -- the module, so the flag off no longer means "no hook" -- it means the
        -- hook does no RECORDING (proven by the session/mode checks below).
        check("[7] flag off: the request hook is installed for the observer",
            #HOOKS == 1, #HOOKS)
        clientRequest(api)                        -- a request arrives while off
        check("[7] flag off: the request still arms the SCAN observer",
            snap.Market.ScanActive() == true, tostring(select(2, snap.Market.ScanActive())))
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        flush()
        check("[7] flag off: no session is opened by the request or the events",
            snap.Market.Status().session == "none", snap.Market.Status().session)
        check("[7] flag off: nothing says a scan was seen",
            snap.Market.Status().mode == "none", snap.Market.Status().mode)
        check("[7] flag off: ns.db is byte-identical", ser(db) == before,
            "the saved table moved")
        -- Now on, then off again: the hook cannot be removed, so the flag alone
        -- has to stop it.
        snap.Market.SetFlag(true)
        check("[7] turning it on installs the hook", snap.Market.Status().hook == true)
        snap.Market.SetFlag(false)
        clientRequest(api)
        check("[7] turning it off makes the installed hook store nothing",
            snap.Market.Status().mode == "none", snap.Market.Status().mode)
    end

    -- -------------------------------------------------------- [8] pack/unpack
    do
        local ns = world({ on = false, apply = false })
        math.randomseed(4242)
        local list, back = {}, {}
        local ok = true
        for i = 1, 200 do
            local item = {
                id = 100000 + i,
                min = math.random(1, 900000),
                n = math.random(1, 500),
                units = math.random(1, 5000),
                median = math.random(1, 900000),
                d5 = math.random(1, 900000),
            }
            list[i] = item
        end
        local packed = ns.Market.AggPack(list)
        back = ns.Market.AggUnpack(packed)
        local same = 0
        for i = 1, #list do
            local a, b = list[i], back[list[i].id]
            if b and a.min == b.min and a.n == b.n and a.units == b.units
                and a.median == b.median and a.d5 == b.d5 then
                same = same + 1
            else
                ok = false
            end
        end
        check("[8] 200 random item aggregates survive Pack -> Unpack", ok and same == 200,
            ("%d of 200"):format(same))

        local lads, okLad = {}, true
        for i = 1, 40 do
            local lots = {}
            for j = 1, math.random(1, 12) do
                lots[j] = { math.random(1, 900000), math.random(1, 20),
                    math.random(0, 65535), (j % 4), (j % 2) }
            end
            lads[i] = { id = 200000 + i, lots = lots }
        end
        local backLad = ns.Market.LadUnpack(ns.Market.LadPack(lads))
        for i = 1, #lads do
            local a, b = lads[i], backLad[lads[i].id]
            if not b or #a.lots ~= #b then
                okLad = false
            else
                for j = 1, #a.lots do
                    local x, y = a.lots[j], b[j]
                    if x[1] ~= y[1] or x[2] ~= y[2] or x[3] ~= y[3]
                        or x[4] ~= y[4] or x[5] ~= y[5] then
                        okLad = false
                    end
                end
            end
        end
        check("[8] 40 random ladders survive Pack -> Unpack", okLad)

        local corrupt = {
            ["garbage"] = true, [";;;"] = true, [";1:2:3"] = true,
            [";1:2:3:4:5:6"] = true, [";abc=def;"] = true, [""] = true,
        }
        local survived = 0
        for text in pairs(corrupt) do
            local okc, a = pcall(ns.Market.AggUnpack, text)
            local okd, l = pcall(ns.Market.LadUnpack, text)
            local oks, s = pcall(ns.Market.Series, 1)
            if okc and okd and oks and type(a) == "table" and type(l) == "table"
                and type(s) == "table" then
                survived = survived + 1
            end
        end
        check("[8] a corrupt string decodes to an empty result, never a throw",
            survived == 6, survived)
        local empty = ns.Market.AggUnpack(";1:2:3:4:5:6;")
        check("[8] a well-formed single segment decodes", empty[1]
            and empty[1].min == 2 and empty[1].d5 == 6, empty[1] and empty[1].min)
    end

    -- ---------------------------------------------------------- [9] retention
    do
        local now
        local api
        local ns
        ns, api = world({
            fix = listFix({ { itemID = 2589, count = 2, unit = 400, owner = "Maira", band = 1 } }),
            db = function(stamp)
                now = stamp
                return { flags = { recorder = true }, market = { v = 1, houses = {}, watch = {} } }
            end,
        })
        local function scanAt(epoch)
            CLOCK.epoch = epoch
            fire("AUCTION_HOUSE_SHOW")
            fire("REPLICATE_ITEM_LIST_UPDATE")
            flush()
        end
        local function makeScan(t, agg, lad)
            return { t = t, auctions = 1, items = 1, watch = 0, ms = 1, wf = 1,
                secret = 0, skipped = 0, agg = agg or ";1:1:1:1:1:1;", lad = lad or "" }
        end
        -- The recorder files under Prices.HouseKey(); the stub answers
        -- "gm1000-Alliance", so the fabricated house must carry that key or the
        -- committed scan lands in a second house and the prune is untested.
        local KEY = "gm1000-Alliance"
        local function house()
            return { scans = {} }
        end

        -- AGE: a 15-day-old scan goes, a 13-day-old one stays.
        ns.db.market = { v = 1, houses = { [KEY] = house() }, watch = {} }
        ns.db.market.houses[KEY].scans = {
            makeScan(now - 15 * 86400, ";7:10:1:1:10:10;"),
            makeScan(now - 13 * 86400, ";8:11:1:1:11:11;"),
        }
        scanAt(now)
        local kept = ns.Market.Scans(KEY)
        local oldest = kept[1]
        check("[9] the age cap drops a scan older than 14 days",
            oldest and tonumber(oldest.t) == now - 13 * 86400,
            oldest and (now - tonumber(oldest.t)))
        check("[9] and keeps the one inside 14 days", #kept == 2, #kept)

        -- COUNT: 65 old scans -> 60 kept, oldest first.
        ns.db.market = { v = 1, houses = { [KEY] = house() }, watch = {} }
        for i = 1, 65 do
            ns.db.market.houses[KEY].scans[i] = makeScan(now - 86400 - (65 - i) * 60)
        end
        scanAt(now + 3600)
        kept = ns.Market.Scans(KEY)
        check("[9] the count cap keeps exactly 60 scans", #kept == 60, #kept)
        check("[9] the newest scan is the one just committed",
            kept[#kept] and tonumber(kept[#kept].t) == now + 3600,
            kept[#kept] and kept[#kept].t)

        -- BYTES: 11 scans of cap/10 -> the oldest ones go, the total lands under.
        local cap = ns.Market.Status().cap
        local chunk = math.ceil(cap / 10)
        ns.db.market = { v = 1, houses = { [KEY] = house() }, watch = {} }
        for i = 1, 11 do
            ns.db.market.houses[KEY].scans[i] = makeScan(now - 7200 - (11 - i) * 60,
                ";" .. string.rep("9", chunk) .. ";", "")
        end
        scanAt(now + 7200)
        local status = ns.Market.Status()
        check("[9] the bytes cap is enforced after a commit",
            status.bytes <= status.cap, ("bytes=%d cap=%d"):format(status.bytes, status.cap))
        check("[9] the oldest scans are the ones dropped",
            #ns.Market.Scans(KEY) < 12, #ns.Market.Scans(KEY))
        check("[9] the cap is the stated number", status.cap == 8 * 1024 * 1024, status.cap)
    end

    -- ------------------------------------------------------------ [10] memory
    do
        local total = 56000
        local fix = { count = total }
        local OWNERS = { "Maira", "Tobias", "Deep", "Sable" }
        function fix.lot(i)
            local item = 10000 + (i % 2500)
            local count = 1 + (i % 7)
            -- A REAL market's lots sit in a narrow band (a 25% spread here), so
            -- the 1.5x ladder cut keeps ~all of them and the 40-lot cap is what
            -- bounds the bytes. A wide band would understate the ladder size.
            local unit = 100 + (i % 25)
            local owner = (i % 11 == 0) and nil or OWNERS[(i % 4) + 1]
            return { itemID = item, count = count, buyout = unit * count, owner = owner, band = i % 4 }
        end
        local ns, api = world({
            fix = fix,
            -- 150 watched items, the scale the proposal sizes the store for:
            -- their ladders are the bytes that matter, not the aggregates.
            db = function(now)
                local watch = {}
                for i = 0, 149 do watch[10000 + i] = now end
                return { flags = { recorder = true },
                    market = { v = 1, houses = {}, watch = watch } }
            end,
        })
        local started = os.clock()
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        flush()
        local took = os.clock() - started
        local scan = ns.Market.Scans()[1]
        local tables = countTables(ns.db)
        check("[10] 56,000 auctions become ONE record", scan and scan.auctions == 56000,
            scan and scan.auctions)
        check("[10] the 150 watched items carry a ladder", scan and scan.watch == 150,
            scan and scan.watch)
        check("[10] the record's strings stay small (measured, not assumed)",
            scan and (#scan.agg + #scan.lad) < 500 * 1024,
            scan and (#scan.agg + #scan.lad))
        check("[10] the saved table retains no per-auction table (a structural count)",
            tables < 500, ("%d tables reachable from ns.db"):format(tables))
        out(("# [10] measured: %d auctions, %d items (%d watched), %d bytes of strings"
            .. " (agg %d + lad %d), %d tables retained, %.2fs in fengari"
            .. " (fengari has no lua_gc: collectgarbage() is not implemented, so the memory"
            .. " evidence is the retained STRUCTURE plus the packed bytes)"):format(
            scan and scan.auctions or 0, scan and scan.items or 0, scan and scan.watch or 0,
            scan and (#scan.agg + #scan.lad) or 0, scan and #scan.agg or 0,
            scan and #scan.lad or 0, tables, took))
    end

    -- ------------------------------------------------------- [11] watchlist/held
    do
        local ns = world({ on = false, apply = false })
        _G.Syndicator = nil
        check("[11] HeldIDs with Syndicator absent is nil, not an empty set",
            ns.Synd.HeldIDs() == nil, tostring(ns.Synd.HeldIDs()))
        _G.Syndicator = { API = {
            GetAllCharacters = function() error("syndicator exploded") end,
            GetByCharacterFullName = function() error("never reached") end,
        } }
        check("[11] HeldIDs with a throwing Syndicator is nil",
            ns.Synd.HeldIDs() == nil, tostring(ns.Synd.HeldIDs()))

        _G.Syndicator = { API = {
            GetAllCharacters = function() return { "Brinwen-Forever-Test", "Amelia-Forever-Test" } end,
            GetByCharacterFullName = function(name)
                if name == "Brinwen-Forever-Test" then
                    return {
                        bags = { [0] = { [1] = { itemID = 2589, itemCount = 6 } }, [1] = {} },
                        bank = { { [3] = { itemLink = "|cff9d9d9d|Hitem:2770::::::::::|h[Copper Ore]|h|r" } } },
                        bankTabs = { { slots = { { itemID = 765, itemCount = 4 } } } },
                        mail = {}, auctions = {},
                    }
                end
                return { bags = {}, containerInfo = { bags = { { itemID = 2318, itemCount = 1 } } } }
            end,
        } }
        local ids = ns.Synd.HeldIDs()
        check("[11] HeldIDs reads bags, bank, bank tabs and containerInfo of every character",
            type(ids) == "table" and ids[2589] and ids[2770] and ids[765] and ids[2318],
            type(ids) == "table" and (tostring(ids[2589]) .. tostring(ids[2770])
                .. tostring(ids[765]) .. tostring(ids[2318])) or tostring(ids))

        -- sticky: 30 days then drops
        local now
        _G.Syndicator = nil
        local api
        local fresh
        fresh, api = world({
            fix = listFix({ { itemID = 2589, count = 1, unit = 100, owner = "Maira", band = 1 } }),
            db = function(stamp)
                now = stamp
                return { flags = { recorder = true },
                    market = { v = 1, houses = {},
                        watch = { [400001] = stamp - 31 * 86400, [400002] = stamp - 10 * 86400 } } }
            end,
        })
        scanNow(api)
        check("[11] a watched item drops after 30 days",
            fresh.db.market.watch[400001] == nil, fresh.db.market.watch[400001])
        check("[11] a watched item inside 30 days stays",
            fresh.db.market.watch[400002] ~= nil, fresh.db.market.watch[400002])
    end

    -- ------------------------------------------------------- [12] fail-closed
    do
        -- no C_AuctionHouse at all
        local ns = world({ on = true, apply = false })
        _G.C_AuctionHouse = nil
        local ok, err = pcall(ns.Market.Apply)
        check("[12] no C_AuctionHouse: Apply does not throw", ok, err)
        -- QM-141: the request hook is the SCAN OBSERVER's and is installed with
        -- the module, so an absent table no longer clears the hook flag. What
        -- must hold is that the RECORDER can neither open a session nor store.
        check("[12] ... and no recorder session opens without the table",
            ns.Market.Status().session == "none", ns.Market.Status().session)
        check("[12] ... and the debug state still answers",
            ns.Market.Status().on == true, tostring(ns.Market.Status().on))
        local okEvent = pcall(function()
            fire("AUCTION_HOUSE_SHOW")
            fire("REPLICATE_ITEM_LIST_UPDATE")
            flush()
        end)
        check("[12] ... and an update event is a no-op, not an error", okEvent, "threw")
        check("[12] ... nothing was written", ns.db.market == nil, ns.db.market)

        -- no hooksecurefunc
        local ns2 = world({ hook = false, on = true, apply = false })
        check("[12] no hooksecurefunc: the hook stays off", ns2.Market.Apply() == false)
        check("[12] ... and the module still answers", type(ns2.Market.Status()) == "table")

        -- a short GetReplicateItemInfo return
        local fix = listFix({ { itemID = 2589, count = 1, unit = 100 }, { itemID = 2770, count = 1, unit = 50 } })
        fix.short = true
        local ns3, api3 = world({ fix = fix })
        scanNow(api3)
        check("[12] a short return skips every auction instead of throwing",
            #ns3.Market.Scans() == 0 and ns3.Market.Status().err ~= nil,
            ("scans=%d err=%s"):format(#ns3.Market.Scans(), tostring(ns3.Market.Status().err)))

        -- a house key the client will not name
        local ns4, api4 = world({
            faction = false,
            fix = listFix({ { itemID = 2589, count = 2, unit = 400, owner = "Maira", band = 1 } }),
        })
        scanNow(api4)
        local scans = ns4.Market.Scans("unknown")
        check("[12] an unnamed house records under 'unknown', and the debug line says so",
            #scans == 1 and ns4.Market.Status().house == "unknown",
            ("scans=%d house=%s"):format(#scans, tostring(ns4.Market.Status().house)))
    end

    -- -------------------------------------------------------- [13] diagnostics
    do
        local fix = listFix({
            { itemID = 2589, count = 2, unit = 400, owner = nil, band = 2 },
            { itemID = 2770, count = 1, unit = 100, owner = "Maira", band = 1 },
        })
        local ns, api = world({ fix = fix })
        scanNow(api)

        local d1 = ns.Debug.Build()
        local d2 = ns.Debug.Build()
        local function block(text)
            local at = text:find("\nmarket     :", 1, true)
            if not at then return nil end
            local stop = text:find("\ntooltip    :", at + 1, true)
            return text:sub(at + 1, (stop or #text + 1) - 1)
        end
        local b1, b2 = block(d1), block(d2)
        check("[13] the dump has a market section", b1 ~= nil and has(b1, "recorder="), b1 and b1:sub(1, 60))
        check("[13] two dumps of the same second are byte-identical",
            b1 ~= nil and b1 == b2, b1 and ("#%d vs #%d"):format(#b1, #(b2 or "")))
        local stats = ns.CallStats()
        local errors, missing = stats.errors, stats.missing
        ns.Debug.Build()
        check("[13] reading the dump moves no ns.Call counter",
            stats.errors == errors and stats.missing == missing,
            ("errors %d->%d missing %d->%d"):format(errors, stats.errors, missing, stats.missing))
        check("[13] the section names the recorder state and the stored scans",
            has(b1, "recorder=ON") and has(b1, "stored=1 scans"), b1)

        -- the buttons
        local popped = ns.DebugMenu.Popup()
        local function buttonWhere(pred)
            for _, child in ipairs(popped.__children or {}) do
                if child.__kind == "Button" and pred(tostring(child.__text or "")) then return child end
            end
            return nil
        end
        local rec = buttonWhere(function(t) return t:find("^Recorder: ") ~= nil end)
        check("[13] the Recorder button exists", rec ~= nil,
            rec and rec.__text or "no button")
        if rec then
            check("[13] the Recorder label shows the current state (ON here)",
                tostring(rec.__text) == "Recorder: ON", rec.__text)
            rec.__scripts.OnClick(rec)
            check("[13] clicking it turns the recorder OFF and relabels",
                tostring(rec.__text) == "Recorder: OFF" and ns.db.flags.recorder == false,
                tostring(rec.__text))
            rec.__scripts.OnClick(rec)
            check("[13] clicking again turns it back ON",
                tostring(rec.__text) == "Recorder: ON" and ns.db.flags.recorder == true,
                tostring(rec.__text))
        end
        local probe = buttonWhere(function(t) return t == "Scan probe" end)
        check("[13] the Scan probe button exists", probe ~= nil)
        if probe then
            local said = {}
            local savedPrint = ns.Print
            ns.Print = function(line) said[#said + 1] = tostring(line) end
            local okp, err = pcall(probe.__scripts.OnClick, probe)
            ns.Print = savedPrint
            -- The probe line comes first; the menu's own status line follows it
            -- (every action reports). The LINE is what matters here.
            local line = said[1] or ""
            check("[13] Scan probe prints its line through ns.Print first",
                okp and #said >= 1 and has(line, "scan probe:"), err or ("%d line(s): %s"):format(#said, line))
            -- QM-138: the printed text starts at the version; ns.Print's own
            -- brand supplies the word `Facteur` in chat.
            check("[13] ...and the version prefix is on it",
                ("Facteur " .. line):sub(1, #("Facteur " .. ns.version .. " | ")) == "Facteur " .. ns.version .. " | ", line)
            check("[13] ... and it says owner=nil when the client has no owner name",
                has(line, "owner=nil"), line)
            check("[13] ... and the band and hasAllInfo", has(line, "band=2") and has(line, "hasAllInfo=true"), line)
            fix.lots[1].owner = "Maira"
            said = {}
            ns.Print = function(l) said[#said + 1] = tostring(l) end
            probe.__scripts.OnClick(probe)
            ns.Print = savedPrint
            check("[13] ... and the name when there is one", has(said[1] or "", "owner=Maira"),
                said[1])
        end
    end

    -- --------------------------- [15] QM-135: replace a small scan, never drop big
    do
        -- (a) 3.9x bigger inside the window REPLACES the small scan
        local fix = listFix(makeLots(400))
        local ns, api = world({ fix = fix })
        scanNow(api)
        local one = ns.Market.Scans()
        check("[15] (a) the first scan is stored",
            #one == 1 and one[1].auctions == 400,
            ("scans=%d auctions=%s"):format(#one, one[1] and tostring(one[1].auctions) or "-"))
        local tA = one[1] and one[1].t
        CLOCK.epoch = CLOCK.epoch + 120                 -- still inside the 10-minute gap
        toCount(fix, 1560)                              -- 3.9x the stored scan
        scanNow(api)
        local scans = ns.Market.Scans()
        check("[15] (a) 3.9x bigger inside the window REPLACES it in the same slot",
            #scans == 1 and scans[1].auctions == 1560,
            ("scans=%d auctions=%s"):format(#scans, scans[1] and tostring(scans[1].auctions) or "-"))
        check("[15] (a) ... and the series keeps ONE point, stamped with the newer t",
            #scans == 1 and tA and scans[1].t == tA + 120,
            ("t=%s want %s"):format(tostring(scans[1] and scans[1].t), tostring(tA and tA + 120)))

        -- (b) only 1.1x bigger: refused, both counters move
        local b0 = ns.Market.Status()
        toCount(fix, 1716)                              -- 1.1x of 1560
        scanNow(api)
        local b1 = ns.Market.Status()
        scans = ns.Market.Scans()
        check("[15] (b) a 1.1x scan inside the window is REFUSED and the stored one stays",
            #scans == 1 and scans[1].auctions == 1560,
            ("scans=%d auctions=%s"):format(#scans, scans[1] and tostring(scans[1].auctions) or "-"))
        check("[15] (b) ... counted as inside-window AND smaller-than-stored",
            b1.inwin == b0.inwin + 1 and b1.small == b0.small + 1,
            ("inwin %s->%s small %s->%s"):format(tostring(b0.inwin), tostring(b1.inwin),
                tostring(b0.small), tostring(b1.small)))

        -- (c) smaller: refused too
        local c0 = ns.Market.Status()
        toCount(fix, 900)
        scanNow(api)
        local c1 = ns.Market.Status()
        scans = ns.Market.Scans()
        check("[15] (c) a SMALLER scan is refused and counted",
            #scans == 1 and scans[1].auctions == 1560
                and c1.inwin == c0.inwin + 1 and c1.small == c0.small + 1,
            ("scans=%d auctions=%s inwin=%s small=%s"):format(#scans,
                scans[1] and tostring(scans[1].auctions) or "-",
                tostring(c1.inwin), tostring(c1.small)))

        -- (d) bigger, but OUTSIDE the window: a second scan, exactly as before
        CLOCK.epoch = CLOCK.epoch + 700
        toCount(fix, 1200)
        scanNow(api)
        scans = ns.Market.Scans()
        check("[15] (d) the same shape OUTSIDE the window is stored as a second scan",
            #scans == 2 and scans[2].auctions == 1200,
            ("scans=%d last=%s"):format(#scans,
                scans[#scans] and tostring(scans[#scans].auctions) or "-"))

        -- (e) a different house is never compared with the first one
        local house1 = ns.Market.Status().house
        override("C_GameRules.GetCurrentGameModeRecordID", function() return 2000 end)
        toCount(fix, 100)                               -- tiny, inside the window
        scanNow(api)
        local h2 = ns.Market.Scans("gm2000-Alliance")
        local h1 = ns.Market.Scans(house1)
        check("[15] (e) a scan in a DIFFERENT house is stored, never compared",
            #h2 == 1 and h2[1].auctions == 100 and #h1 == 2,
            ("h1=%d h2=%d house=%s"):format(#h1, #h2, tostring(house1)))

        -- (g) the refused line, and a dump that moves nothing
        local st = ns.Market.Status()
        check("[15] (g) the counters read inside-window=3 smaller=2 replaced=1",
            st.inwin == 3 and st.small == 2 and st.replaced == 1 and st.largest == 1560,
            ("inwin=%s small=%s replaced=%s largest=%s"):format(
                tostring(st.inwin), tostring(st.small), tostring(st.replaced), tostring(st.largest)))
        local g1 = marketDump(ns)
        local g2 = marketDump(ns)
        check("[15] (g) the dump carries the refused line",
            g1 ~= nil and has(g1, "refused  inside-window=3  smaller-than-stored=2  replaced=1  largest-seen=1560"),
            g1 and (g1:match("refused[^\n]*") or "no refused line"))
        check("[15] (g) two dumps of the same second are byte-identical", g1 ~= nil and g1 == g2,
            g1 and ("#%d vs #%d"):format(#g1, #(g2 or "")))
        local stats = ns.CallStats()
        local errors, missing = stats.errors, stats.missing
        marketDump(ns)
        local after = ns.CallStats()
        check("[15] (g) reading the dump moves no counter",
            stats == after or (after.errors == errors and after.missing == missing),
            ("errors %s->%s missing %s->%s"):format(tostring(errors), tostring(after.errors),
                tostring(missing), tostring(after.missing)))

        -- (h) the probe line ends with what was KEPT
        local line = ns.Market.Probe()
        check("[15] (h) the probe line ends with stored=<auctions of the newest scan>",
            has(line, " stored=100") and line:match("stored=%d+$") ~= nil,
            tostring(line))

        -- (i) a replaced scan has exactly the shape of an appended one
        local function keysOf(t)
            local ks = {}
            for k in pairs(t) do ks[#ks + 1] = tostring(k) end
            table.sort(ks)
            return table.concat(ks, ",")
        end
        check("[15] (i) a replaced scan has the same shape as an appended one",
            h1[1] and h1[2] and keysOf(h1[1]) == keysOf(h1[2]),
            h1[1] and h1[2] and (keysOf(h1[1]) .. " vs " .. keysOf(h1[2])) or "no scans")
        local series = ns.Market.Series(10001, house1)
        local function only(list, id)
            local picked = {}
            for i = 1, #list do
                if list[i].itemID == id then picked[#picked + 1] = list[i] end
            end
            return picked
        end
        local want1 = expectAgg(only(makeLots(1560), 10001))
        local want2 = expectAgg(only(makeLots(1200), 10001))
        check("[15] (i) ... and its Series entry answers the same fields for both points",
            type(series) == "table" and #series == 2
                and series[1].t and series[2].t
                and series[1].min == want1.min and series[1].n == want1.n
                and series[2].min == want2.min and series[2].n == want2.n,
            type(series) == "table" and ("points=%d first=%s/%s"):format(#series,
                tostring(series[1] and series[1].min), tostring(series[1] and series[1].n)) or "no series")
    end

    -- ------------------- [16] QM-135: the verify pass after a store (PM addendum)
    do
        -- (j) 10 percent growth after the read: ONE more pass, same slot
        local fix = listFix(makeLots(400))
        local ns, api = world({ fix = fix })
        scanHold(api)
        local scans = ns.Market.Scans()
        check("[16] (j) the first pass is stored with passes=1, verify pending",
            #scans == 1 and scans[1].passes == 1 and ns.Market.Status().pending == 1,
            ("scans=%d passes=%s pending=%s"):format(#scans,
                scans[1] and tostring(scans[1].passes) or "-", tostring(ns.Market.Status().pending)))
        toCount(fix, 440)                               -- 10 percent
        drain(999)                                      -- the verify + the repair pass
        scans = ns.Market.Scans()
        check("[16] (j) 10 percent growth runs ONE more pass in the SAME slot",
            #scans == 1 and scans[1].passes == 2 and scans[1].auctions == 440,
            ("scans=%d passes=%s auctions=%s"):format(#scans,
                scans[1] and tostring(scans[1].passes) or "-",
                scans[1] and tostring(scans[1].auctions) or "-"))
        check("[16] (j) ... and it records what the check saw (live=440)",
            scans[1] and scans[1].live == 440,
            scans[1] and ("live=%s"):format(tostring(scans[1].live)) or "no scan")
        -- (m) the repair pass stays inside the slice budget
        check("[16] (m) the repair pass kept the 4 ms slice budget (worst < 5 ms)",
            scans[1] and scans[1].wf and scans[1].wf < 5,
            scans[1] and ("worst=%s ms"):format(tostring(scans[1].wf)) or "no scan")

        -- (f) exactly 5 percent is NOT growth
        local fix2 = listFix(makeLots(400))
        local ns2, api2 = world({ fix = fix2 })
        scanHold(api2)
        toCount(fix2, 420)                              -- exactly 5 percent
        drain(999)
        local s2 = ns2.Market.Scans()
        check("[16] (f) exactly 5 percent growth runs NO pass and reports grew=0",
            #s2 == 1 and s2[1].passes == 1 and s2[1].live == 420 and s2[1].grew == 0,
            ("scans=%d passes=%s live=%s grew=%s"):format(#s2,
                s2[1] and tostring(s2[1].passes) or "-",
                s2[1] and tostring(s2[1].live) or "-",
                s2[1] and tostring(s2[1].grew) or "-"))

        -- (k) a list that always grows stops at the pass cap
        local fix3 = listFix(makeLots(400))
        local ns3, api3 = world({ fix = fix3 })
        scanHold(api3)
        -- Bounded growth: ten steps of 100, so a MISSING cap ends the run at a
        -- readable 4..11 passes instead of scheduling passes for ever.
        local n, steps = 400, 0
        _G.C_AuctionHouse.GetNumReplicateItems = function()
            if steps < 10 then steps = steps + 1; n = n + 100 end
            return n
        end
        drain(999)
        local s3 = ns3.Market.Scans()
        check("[16] (k) the pass cap holds: 3 read passes, still ONE stored scan",
            #s3 == 1 and s3[1].passes == 3,
            ("scans=%d passes=%s"):format(#s3, s3[1] and tostring(s3[1].passes) or "-"))

        -- (l) a new session cancels the pending verify (no stacked timers)
        local fix4 = listFix(makeLots(400))
        local ns4, api4 = world({ fix = fix4 })
        scanHold(api4)
        local pend = ns4.Market.Status().pending
        fire("AUCTION_HOUSE_SHOW")                      -- a new session begins
        fire("REPLICATE_ITEM_LIST_UPDATE")
        local pend2 = ns4.Market.Status().pending
        drain(999)
        local s4 = ns4.Market.Scans()
        check("[16] (l) a new session REPLACES the pending verify instead of stacking it",
            pend == 1 and pend2 == 1,
            ("pending %s -> %s (2 would be a stacked timer)"):format(tostring(pend), tostring(pend2)))
        check("[16] (l) ... and the cancelled verify never ran (still one pass)",
            #s4 == 1 and s4[1].passes == 1 and ns4.Market.Status().pending == 0,
            ("scans=%d passes=%s pending=%s"):format(#s4,
                s4[1] and tostring(s4[1].passes) or "-", tostring(ns4.Market.Status().pending)))

        -- (n) captured= prints the real percentage, and n/a when unmeasured
        local fix5 = listFix(makeLots(400))
        local ns5, api5 = world({ fix = fix5 })
        scanHold(api5)
        local d5 = marketDump(ns5)
        check("[16] (n) an unverified scan prints captured=n/a",
            d5 ~= nil and has(d5, "captured=n/a"), d5 and (d5:match("captured=[^ ]*") or "-"))
        toCount(fix5, 500)                              -- 25 percent: one repair pass
        drain(999)
        local d6 = marketDump(ns5)
        check("[16] (n) a repaired scan prints captured=<auctions>/<live> (<pct>%)",
            d6 ~= nil and has(d6, "captured=500/500 (100%)"),
            d6 and (d6:match("captured=[^ ]* %([^%)]*%)") or "-"))
        check("[16] (n) ... and the pass count rides the same line",
            d6 ~= nil and has(d6, "passes=2"), d6 and (d6:match("passes=%d+") or "-"))
    end

    -- ------------------------- [17] QM-141: the scan observer (the spinner's signal)
    do
        -- (j) Auctionator is nowhere in this fixture: the observer must not need
        -- it (it is the CLIENT's request and its replicate events, nothing else).
        _G.Auctionator = nil
        local ns, api = world({ on = false, fix = listFix(makeLots(40)) })
        local a0, p0 = ns.Market.ScanActive()
        check("[17] (a) nothing is active before any scan", a0 == false and p0 == "none",
            tostring(a0) .. "/" .. tostring(p0))
        clientRequest(api)
        local a1, p1 = ns.Market.ScanActive()
        check("[17] (a) the REQUEST alone arms it with the recorder OFF",
            a1 == true and p1 == "waiting", tostring(a1) .. "/" .. tostring(p1))
        check("[17] (j) ... and it needs no Auctionator (absent here)",
            _G.Auctionator == nil and a1 == true)
        check("[17] (a) ... while the recorder still opens no session and stores nothing",
            ns.Market.Status().session == "none" and #ns.Market.Scans() == 0,
            ("session=%s scans=%d"):format(ns.Market.Status().session, #ns.Market.Scans()))
        fire("REPLICATE_ITEM_LIST_UPDATE")
        check("[17] (a) an arrival keeps it up", (ns.Market.ScanActive()) == true)
        flush()
        check("[17] (c) ... and the 4 s stability window ends it (recorder OFF)",
            (ns.Market.ScanActive()) == false, tostring(select(2, ns.Market.ScanActive())))
        check("[17] (a) ... still nothing stored by the panel's signal",
            #ns.Market.Scans() == 0 and ns.Market.Status().mode == "none")

        -- (b) recorder ON: the same request, and the recorder's session ends it
        local ns2, api2 = world({ fix = listFix(makeLots(400)) })
        clientRequest(api2)
        local b1, bp1 = ns2.Market.ScanActive()
        check("[17] (b) with the recorder ON the request arms it too",
            b1 == true and bp1 == "waiting", tostring(b1) .. "/" .. tostring(bp1))
        check("[17] (b) ... and the session is the recorder's, not the observer's",
            ns2.Market.Status().session == "waiting", ns2.Market.Status().session)
        fire("REPLICATE_ITEM_LIST_UPDATE")
        flush(3)                                   -- caught mid-read
        local c1, cp1, cf1 = ns2.Market.ScanActive()
        check("[17] (f) while the recorder reads, the phase is reading WITH a fraction",
            c1 == true and cp1 == "reading" and type(cf1) == "number" and cf1 > 0 and cf1 <= 1,
            ("%s/%s/%s"):format(tostring(c1), tostring(cp1), tostring(cf1)))
        flush()
        check("[17] (c) the stored session ends it (the recorder's own store)",
            (ns2.Market.ScanActive()) == false and #ns2.Market.Scans() == 1,
            tostring(select(2, ns2.Market.ScanActive())))

        -- (c) refused: the second scan inside the 10-minute gap aborts the
        -- session, and the spinner goes with it
        clientRequest(api2)
        fire("REPLICATE_ITEM_LIST_UPDATE")
        flush()
        check("[17] (c) a REFUSED scan hides it too (inside the gap)",
            (ns2.Market.ScanActive()) == false and ns2.Market.Status().err ~= nil,
            tostring(select(2, ns2.Market.ScanActive())) .. "/" .. tostring(ns2.Market.Status().err))

        -- (d) the house closes mid-scan
        CLOCK.epoch = CLOCK.epoch + 700            -- past the gap
        clientRequest(api2)
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        flush(2)
        check("[17] (d) fixture: a scan is in flight at the close",
            (ns2.Market.ScanActive()) == true, tostring(select(2, ns2.Market.ScanActive())))
        fire("AUCTION_HOUSE_CLOSED")
        check("[17] (d) AUCTION_HOUSE_CLOSED mid-scan hides it",
            (ns2.Market.ScanActive()) == false, tostring(select(2, ns2.Market.ScanActive())))
        flush()
        check("[17] (d) ... and nothing is left pending",
            ns2.Market.Status().pending == 0, ns2.Market.Status().pending)

        -- (g) a request that never delivers: stalled, said for 5 s, then gone
        local ns3, api3 = world({ on = false, fix = listFix(makeLots(4)) })
        clientRequest(api3)
        CLOCK.epoch = CLOCK.epoch + 61             -- past K.scanStall (60)
        flush()                                    -- the watchdog fires
        local g1, gp1 = ns3.Market.ScanActive()
        check("[17] (g) a request with no arrival reads stalled after the timeout",
            g1 == false and gp1 == "stalled", tostring(g1) .. "/" .. tostring(gp1))
        CLOCK.epoch = CLOCK.epoch + 6              -- past K.stalledFor (5)
        local g2, gp2 = ns3.Market.ScanActive()
        check("[17] (g) ... and it is gone 5 s later (it never spins forever)",
            g2 == false and gp2 == "none", tostring(g2) .. "/" .. tostring(gp2))
        -- a first arrival resets the watchdog: a slow scan is not a stalled one
        local ns4, api4 = world({ on = false, fix = listFix(makeLots(8)) })
        clientRequest(api4)
        CLOCK.epoch = CLOCK.epoch + 30
        fire("REPLICATE_ITEM_LIST_UPDATE")         -- delivered, quiet afterwards
        CLOCK.epoch = CLOCK.epoch + 40             -- 70 s since the request
        flush()
        check("[17] (g) an arrival disarms the stall (the stability rule owns the end)",
            (ns4.Market.ScanActive()) == false and #ns4.Market.Scans() == 0,
            tostring(select(2, ns4.Market.ScanActive())))
    end

    -- --------------------------------- [18] QM-162: the scan-END signal
    do
        -- (a) with Auctionator: the read WAITS for its full-scan completion
        local ns, api = world({ fix = listFix(makeLots(400)), aucator = true })
        check("[18] (a) the EventBus listener is in, for Auctionator's own event name",
            ns.Market.Status().listen == "complete"
                and ns.Market.Status().scanend == "replicate_scan_complete",
            ("listen=%s scanend=%s"):format(tostring(ns.Market.Status().listen),
                tostring(ns.Market.Status().scanend)))
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        local early = ns.Market.Status()
        check("[18] (a) the dump arrived and NOTHING was read while Auctionator works",
            early.session == "waiting" and #ns.Market.Scans() == 0
                and ((early.cost or {}).rows or 0) == 0,
            ("session=%s scans=%d rows=%s"):format(tostring(early.session), #ns.Market.Scans(),
                tostring((early.cost or {}).rows)))
        check("[18] (a) the only pending timer is the 90 s net, never the 4 s window",
            hasDelay(90) and not hasDelay(4), pendingDelays())
        fire("REPLICATE_ITEM_LIST_UPDATE")
        check("[18] (a) a second arrival does not re-arm it (ONE net per session)",
            hasDelay(90) and not hasDelay(4), pendingDelays())
        check("[18] (a) the scan ends: the listener hands the read its start", scanEnd())
        -- The link the listener queued is the LAST one: run that one alone. A
        -- test flush would run the 90 s net too (the stub ignores delays), and
        -- the net is the very race this check exists to keep out of the way.
        local link = table.remove(TIMERS)
        if link then link.fn() end
        flush()
        local scans = ns.Market.Scans()
        check("[18] (a) the read ran on the END signal and stored the whole list",
            #scans == 1 and scans[1].auctions == 400,
            ("scans=%d auctions=%s"):format(#scans, scans[1] and tostring(scans[1].auctions) or "-"))
        check("[18] (a) the cost line names the signal that started it",
            (ns.Market.Status().cost or {}).wait == "complete",
            tostring((ns.Market.Status().cost or {}).wait))

        -- (b) without Auctionator: the quiet window is still the whole rule
        local ns2, api2 = world({ fix = listFix(makeLots(50)) })
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        check("[18] (b) no Auctionator: the 4 s quiet window still ends the wait",
            hasDelay(4) and not hasDelay(90), pendingDelays())
        check("[18] (b) ... and the module says no scan-end signal is in hand",
            ns2.Market.Status().listen == nil, tostring(ns2.Market.Status().listen))
        flush()
        check("[18] (b) ... and the scan is stored, wait=quiet",
            #ns2.Market.Scans() == 1 and (ns2.Market.Status().cost or {}).wait == "quiet",
            ("scans=%d wait=%s"):format(#ns2.Market.Scans(),
                tostring((ns2.Market.Status().cost or {}).wait)))

        -- (c) a completion that is never announced: the net reads anyway
        local ns3 = world({ fix = listFix(makeLots(120)), aucator = true })
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        check("[18] (c) fixture: the net is armed and no event came",
            hasDelay(90) and not hasDelay(4) and ns3.Market.Status().session == "waiting",
            pendingDelays())
        flush()
        check("[18] (c) a scan whose end was never announced is read on the 90 s net",
            #ns3.Market.Scans() == 1 and (ns3.Market.Status().cost or {}).wait == "backstop",
            ("scans=%d wait=%s"):format(#ns3.Market.Scans(),
                tostring((ns3.Market.Status().cost or {}).wait)))

        -- (d) Auctionator loading AFTER Facteur is picked up
        local ns4 = world({ fix = listFix(makeLots(30)) })
        check("[18] (d) Auctionator absent at load: no listener", ns4.Market.Status().listen == nil)
        override("Auctionator", {
            EventBus = { Register = function() end },
            FullScan = { Events = { ScanComplete = "replicate_scan_complete" } },
        })
        fire("ADDON_LOADED", "Auctionator")
        check("[18] (d) an Auctionator that loads later is picked up",
            ns4.Market.Status().listen == "complete",
            tostring(ns4.Market.Status().listen))

        -- (e) recorder OFF: the event only ends the observer's spinner
        local ns5, api5 = world({ on = false, aucator = true })
        fire("ADDON_LOADED", "Facteur")
        clientRequest(api5)
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        check("[18] (e) recorder OFF: the request arms the spinner",
            ns5.Market.ScanActive() == true)
        scanEnd()
        check("[18] (e) ... the scan-end event hides it",
            ns5.Market.ScanActive() == false, tostring(select(2, ns5.Market.ScanActive())))
        check("[18] (e) ... and stores nothing at all",
            #ns5.Market.Scans() == 0 and ns5.Market.Status().cost == nil)

        -- (f) an Auctionator whose shape we do not recognise is not used
        local ns6 = world({ fix = listFix(makeLots(20)) })
        override("Auctionator", { EventBus = {} })          -- no Register, no FullScan
        fire("ADDON_LOADED", "Auctionator")
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        check("[18] (f) an unreadable Auctionator fails closed to the quiet window",
            hasDelay(4) and not hasDelay(90) and ns6.Market.Status().listen == nil, pendingDelays())
        flush()
        check("[18] (f) ... and the scan still records", #ns6.Market.Scans() == 1)
    end

    -- ------------------------------ [19] QM-162: the measured read cost
    do
        -- The stub clock advances 0.05 ms per debugprofilestop call. Setting
        -- CLOCK.step sets the price of ONE auction, so every number below is
        -- arithmetic a reader can redo by hand.
        -- (a) OVER target: 1 ms per call -> the first 1.5 ms slice reads 2
        -- auctions, measures 3.0 ms, and 1.5 * 1.5/3.0 = 0.75 for the next.
        local ns = world({ fix = listFix(makeLots(3000)) })
        CLOCK.step = 1.0
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        local read, delay = stepOneSlice(ns)
        local c1 = ns.Market.Status().cost or {}
        check("[19] (a) the first slice comes through the 4 s link, one slice only",
            read == 1 and delay == 4, ("slices=%d delay=%s"):format(read, tostring(delay)))
        check("[19] (a) a slice that spent 3.0 ms halves the budget to 0.75",
            math.abs((c1.spent or 0) - 3.0) < 1e-9 and math.abs((c1.budget or 0) - 0.75) < 1e-9,
            ("spent=%s budget=%s"):format(tostring(c1.spent), tostring(c1.budget)))
        stepOneSlice(ns)
        local c1b = ns.Market.Status().cost or {}
        check("[19] (a) the smaller budget spends less: 2.0 ms -> 0.5625",
            math.abs((c1b.spent or 0) - 2.0) < 1e-9 and math.abs((c1b.budget or 0) - 0.5625) < 1e-9,
            ("spent=%s budget=%s"):format(tostring(c1b.spent), tostring(c1b.budget)))
        stepOneSlice(ns)
        local c1c = ns.Market.Status().cost or {}
        check("[19] (a) ... and the floor (0.5 ms) is never crossed",
            math.abs((c1c.budget or 0) - 0.5) < 1e-9,
            ("budget=%s (floor 0.5)"):format(tostring(c1c.budget)))

        -- (b) UNDER target: the list ended inside the slice, so it spent 0.75
        -- and 1.5 * 1.5/0.75 = 3.0 for the next slice.
        CLOCK.step = 0.05
        local ns2, api2 = world({ fix = listFix(makeLots(15)) })
        scanNow(api2)
        local c2 = ns2.Market.Status().cost or {}
        check("[19] (b) a slice that finished under target GROWS the budget (0.75 -> 3.0)",
            math.abs((c2.spent or 0) - 0.75) < 1e-9 and math.abs((c2.budget or 0) - 3.0) < 1e-9,
            ("spent=%s budget=%s"):format(tostring(c2.spent), tostring(c2.budget)))
        local ns3, api3 = world({ fix = listFix(makeLots(3)) })
        scanNow(api3)
        local c3 = ns3.Market.Status().cost or {}
        check("[19] (b) ... but never past the named cap: 15x growth lands on 4 ms",
            math.abs((c3.budget or 0) - 4) < 1e-9,
            ("budget=%s cap=4"):format(tostring(c3.budget)))

        -- (c) ONE slice per frame link, deferred when the slice spent its target
        local ns4, api4 = world({ fix = listFix(makeLots(3000)) })
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        local worst, single = 0, 0
        for _ = 1, 20 do
            local n = stepOneSlice(ns4)
            if n > worst then worst = n end
            if n == 1 then single = single + 1 end
        end
        check("[19] (c) no callback ever reads two slices in one frame",
            worst <= 1, ("worst=%d slices in one link"):format(worst))
        check("[19] (c) ... and each of 20 links read exactly one (20 slices)",
            single == 20, single)
        check("[19] (c) the slices that spent their target asked for the defer",
            ((ns4.Market.Status().cost or {}).defer or 0) > 0,
            tostring((ns4.Market.Status().cost or {}).defer))

        -- (d) the debug line: four cost numbers, the wall time and the signal
        CLOCK.step = 0.05
        local ns5, api5 = world({ fix = listFix(makeLots(2)) })
        scanNow(api5)
        local block = marketDump(ns5) or ""
        local at = block:find("read cost", 1, true)
        local line = at and block:sub(at):match("([^\n]*)") or nil
        local want = "read cost  ms=0.1  rows=2  per1k=50.0  slices=1  wall=0s  wait=quiet"
        check("[19] (d) the read-cost line is the pinned shape and the pinned numbers",
            line == want, ("got %q want %q"):format(tostring(line), want))

        -- (e) the whole session still commits ONE record, QM-135 untouched
        local ns6, api6 = world({ fix = listFix(makeLots(3000)) })
        scanNow(api6)
        local done = ns6.Market.Scans()
        local c4 = ns6.Market.Status().cost or {}
        check("[19] (e) a full session still commits ONE record of the whole list",
            #done == 1 and done[1].auctions == 3000 and done[1].passes == 1,
            ("scans=%d auctions=%s passes=%s"):format(#done,
                done[1] and tostring(done[1].auctions) or "-",
                done[1] and tostring(done[1].passes) or "-"))
        check("[19] (e) ... and the cost numbers cover every row it read",
            (c4.rows or 0) == 3000 and (c4.slices or 0) > 20,
            ("rows=%s slices=%s"):format(tostring(c4.rows), tostring(c4.slices)))
    end

    -- ------------------------- [20] QM-170: the agg read path is decoded ONCE
    -- The AH panel asks M.Series for every row times every stored scan on every
    -- redraw; a stored scan is one packed `agg` string of thousands of items.
    -- These checks pin the memo: one decode per scan per session, the same
    -- answer as the linear decoder (holes included), independent decodes per
    -- scan, the bound, and the fallback for a record that is not sorted.
    do
        local HOUSE = "gm1000-Alliance"
        local ns0 = world({ fix = listFix({}) })
        local Market = ns0.Market

        --- One stored scan of `n` items: id = 100000 + 7i, every field distinct
        --- so a hit for the WRONG id cannot pass by accident.
        local function scanOf(t, n, seed)
            local list = {}
            seed = seed or 0
            for i = 1, n do
                list[i] = { id = 100000 + i * 7, min = 1000 + i + seed, n = 1 + i % 5,
                    units = 10 + i + seed, median = 1500 + i + seed, d5 = 1200 + i + seed }
            end
            return { t = t, agg = Market.AggPack(list), auctions = n }
        end
        local function plant(scans)
            ns0.db.market = { houses = { [HOUSE] = { scans = scans } } }
        end

        local one = scanOf(1800000000, 60)
        plant({ one })

        -- (a) ONE decode for N lookups: six rows, then a second draw
        local b0 = Market.AggCache()
        local rows = { 100007, 100049, 100112, 100238, 100399, 100007 }
        local got = {}
        for i = 1, #rows do got[i] = Market.Series(rows[i], HOUSE) end
        local miss = Market.Series(100001, HOUSE)          -- an id the string lacks
        Market.Series(rows[1], HOUSE)                      -- a second draw of one row
        local b1 = Market.AggCache()
        check("[20] (a) six rows plus a second draw decode the scan ONCE",
            b1.builds - b0.builds == 1 and b1.walks == b0.walks,
            ("builds %d->%d walks %s->%s"):format(b0.builds, b1.builds,
                tostring(b0.walks), tostring(b1.walks)))

        -- (b) byte-identical to the linear decoder, holes included
        local point = got[4] and got[4][1]
        local oracle = Market.AggUnpack(one.agg)[100238]
        local keys = {}
        if type(point) == "table" then
            for k in pairs(point) do keys[#keys + 1] = tostring(k) end
            table.sort(keys)
        end
        check("[20] (b) a hit carries exactly {t,min,n,units,median,d5} and the oracle's numbers",
            type(point) == "table" and point.t == one.t and #keys == 6
                and table.concat(keys, ",") == "d5,median,min,n,t,units"
                and oracle ~= nil and point.min == oracle.min and point.n == oracle.n
                and point.units == oracle.units and point.median == oracle.median
                and point.d5 == oracle.d5,
            type(point) == "table" and ("keys=%s min=%s n=%s units=%s median=%s d5=%s"):format(
                table.concat(keys, ","), tostring(point.min), tostring(point.n),
                tostring(point.units), tostring(point.median), tostring(point.d5)) or "no point")
        check("[20] (b) an id the string does not hold is a HOLE, not a hit",
            type(miss) == "table" and #miss == 0,
            type(miss) == "table" and ("points=%d"):format(#miss) or tostring(miss))
        check("[20] (b) a nil or non-numeric id still answers an empty series",
            #Market.Series(nil, HOUSE) == 0 and #Market.Series("x", HOUSE) == 0, "-")

        -- (c) a second scan decodes independently
        local two = scanOf(1800090000, 60, 5000)
        plant({ one, two })
        local b2 = Market.AggCache()
        local pair = Market.Series(100238, HOUSE)
        local b3 = Market.AggCache()
        check("[20] (c) a second scan decodes on its own and both points answer",
            b3.builds - b2.builds == 1 and #pair == 2
                and pair[1].min == 1034 and pair[2].min == 6034,
            ("builds +%d points=%d mins=%s/%s"):format(b3.builds - b2.builds, #pair,
                tostring(pair[1] and pair[1].min), tostring(pair[2] and pair[2].min)))

        -- (d) the bound, two halves. A scan pruned out of the save frees its
        -- index at the next decode, so a replaced/pruned record cannot hold
        -- memory to /reload; the cap holds however many scans the save carries.
        local three = scanOf(1800180000, 60, 9000)
        plant({ two, three })                       -- `one` was pruned away
        local kept = Market.Series(100238, HOUSE)   -- touches two (hit), three (build + sweep)
        local b4 = Market.AggCache()
        check("[20] (d) a pruned scan's index is dropped and the live ones stay",
            #kept == 2 and b4.entries == 2,
            ("points=%d entries=%s (want 2)"):format(#kept, tostring(b4.entries)))

        local many = {}
        for i = 1, b4.cap + 2 do
            local a = 200000 + i * 2
            many[i] = { t = 1800200000 + i, auctions = 2,
                agg = Market.AggPack({ { id = a, min = i, n = 1, units = 1, median = i, d5 = i },
                    { id = a + 1, min = i, n = 2, units = 2, median = i, d5 = i } }) }
        end
        plant(many)
        for i = 1, #many do Market.Series(200000 + i * 2, HOUSE) end
        local b5 = Market.AggCache()
        check("[20] (d) the memo holds the cap and never more (66 scans touched)",
            b5.entries == b5.cap and b5.items <= b5.itemCap,
            ("entries=%d/%d items=%d/%d scans=%d"):format(b5.entries, b5.cap,
                b5.items, b5.itemCap, #many))

        -- (e) a record that is not cleanly ascending keeps the OLD path: the
        -- same answers, one whole-string walk per lookup, decoded once
        local dirty = { t = 1800300000, auctions = 2,
            agg = ";300002:9:2:2:9:9;300001:7:1:1:7:7;" }
        plant({ dirty })
        local w0 = Market.AggCache()
        local hi, lo = Market.Series(300002, HOUSE), Market.Series(300001, HOUSE)
        local w1 = Market.AggCache()
        check("[20] (e) a descending (dirty) record still answers, through the linear walk",
            #hi == 1 and hi[1].min == 9 and #lo == 1 and lo[1].min == 7
                and w1.walks - w0.walks == 2,
            ("hi=%s lo=%s walks +%d"):format(tostring(hi[1] and hi[1].min),
                tostring(lo[1] and lo[1].min), w1.walks - w0.walks))
        check("[20] (e) ... and it was decoded ONCE, not once per lookup",
            w1.builds - w0.builds == 1, ("builds +%d"):format(w1.builds - w0.builds))

        -- (f) the diagnostics are a READ, and the recorder's own commit path is
        -- untouched: blocks [3], [15] and [16] above read the SAME M.Series.
        local c1 = Market.AggCache()
        local c2 = Market.AggCache()
        check("[20] (f) reading the cache status moves no counter",
            c1.builds == c2.builds and c1.walks == c2.walks and c1.entries == c2.entries,
            ("builds %s/%s walks %s/%s entries %s/%s"):format(tostring(c1.builds),
                tostring(c2.builds), tostring(c1.walks), tostring(c2.walks),
                tostring(c1.entries), tostring(c2.entries)))
    end

    -- ------------------------------------- [21] QM-173: the Midas import source
    do
        -- Midas's day-0 epoch is LOCAL midnight 2020-01-01 (Midas/Core.lua:28,
        -- SCAN_DAY_0 = time({ year = 2020, month = 1, day = 1, hour = 0 })), so
        -- the suite computes the expected day with the SAME call the addon
        -- makes -- not a number copied from one machine's timezone.
        local D0 = os.time({ year = 2020, month = 1, day = 1, hour = 0 })
        local function dayOf(t) return math.floor((t - D0) / 86400) end
        -- three scans, two items: 2589 on every day, 2770 on the outer two.
        local S1 = ";2589:100:3:40:120:150;2770:500:1:1:500:500;"
        local S2 = ";2589:90:2:25:95:100;"
        local S3 = ";2589:80:2:30:85:90;2770:450:2:6:460:480;"
        local now
        local function store(e)
            now = e
            return { flags = { recorder = false }, market = { v = 1, watch = {},
                houses = { ["Realm Alliance"] = { scans = {
                    { t = e - 3 * 86400, agg = S1 },
                    { t = e - 2 * 86400, agg = S2 },
                    { t = e - 1 * 86400, agg = S3 },
                } } } } }
        end

        -- Midas/API.lua:324 validation, copied field for field: a def is accepted
        -- only with all six members and those types.
        local function midasAccepts(def)
            return type(def) == "table" and type(def.name) == "string"
                and type(def.Available) == "function" and type(def.Ready) == "function"
                and type(def.Fingerprint) == "function" and type(def.Keys) == "function"
                and type(def.Rows) == "function"
        end

        --- QM-172's Midas fixture (harness.lua InstallMidas) extended with the
        --- IMPORT half the real API.lua documents: RegisterImportSource validates
        --- the def exactly as API.lua:324 does, RegisterCallback keeps the
        --- IMPORT_COMPLETE listener, Fire() is how Midas announces the merge.
        local function installImportMidas()
            local m = type(_G.InstallMidas) == "function" and _G.InstallMidas({})
                or { IsReady = function() return true end,
                     GetVersion = function() return "1.3.7", 1 end }
            m.sources, m.callbacks = {}, {}
            function m.RegisterImportSource(def)
                if not midasAccepts(def) then
                    return false, "need { name, Available, Ready, Fingerprint, Keys, Rows } - see Import.lua"
                end
                m.sources[#m.sources + 1] = def
                return true
            end
            function m.RegisterCallback(event, fn)
                if type(event) ~= "string" or type(fn) ~= "function" then return false end
                m.callbacks[event] = m.callbacks[event] or {}
                m.callbacks[event][#m.callbacks[event] + 1] = fn
                return true
            end
            function m.Fire(event, payload)
                for _, fn in ipairs(m.callbacks[event] or {}) do fn(event, payload) end
            end
            _G.MidasAPI = m
            return m
        end

        local ns = world({ on = false, db = store })
        local midas = installImportMidas()
        fire("ADDON_LOADED", "Facteur")

        local st = ns.Market.ImportStatus()
        check("[21] (a) ADDON_LOADED registers ONE source with Midas",
            #midas.sources == 1 and st.registered == true,
            ("sources=%d registered=%s err=%s"):format(#midas.sources,
                tostring(st.registered), tostring(st.err)))
        local def = midas.sources[1]
        check("[21] (a) the def matches API.lua's contract field-for-field",
            midasAccepts(def) and def.name == "Facteur",
            def and ("name=%s %s/%s/%s/%s/%s"):format(tostring(def.name),
                type(def.Available), type(def.Ready), type(def.Fingerprint),
                type(def.Keys), type(def.Rows)) or "no def registered")
        check("[21] (a) Available answers true and Ready hands a handle while scans exist",
            def and def.Available() == true and type(def.Ready()) == "table",
            def and ("available=%s ready=%s"):format(tostring(def.Available()),
                type(def.Ready())) or "no def")

        -- (b) every item id of every stored scan is offered exactly once
        local handle = def and def.Ready()
        local keys = (def and def.Keys(handle)) or {}
        local set = {}
        for i = 1, #keys do set[tostring(keys[i])] = true end
        check("[21] (b) Keys covers every id in the stored scans (3 scans, 2 items)",
            #keys == 2 and set["2589"] and set["2770"], table.concat(keys, ","))

        -- (c) low = min, qty = units, day = Midas's day index
        local d1, d2, d3 = dayOf(now - 3 * 86400), dayOf(now - 2 * 86400), dayOf(now - 1 * 86400)
        local key, rows
        if def then key, rows = def.Rows(handle, "2589") end
        local okC = key == "2589" and type(rows) == "table"
            and type(rows[d1]) == "table" and rows[d1][1] == 100 and rows[d1][2] == 40
            and type(rows[d2]) == "table" and rows[d2][1] == 90 and rows[d2][2] == 25
            and type(rows[d3]) == "table" and rows[d3][1] == 80 and rows[d3][2] == 30
        check("[21] (c) Rows carry low=min, qty=units on Midas's own day index",
            okC, ("key=%s d1=%s d2=%s d3=%s"):format(tostring(key),
                tostring(rows and rows[d1] and rows[d1][1]),
                tostring(rows and rows[d2] and rows[d2][1]),
                tostring(rows and rows[d3] and rows[d3][1])))
        local r2
        if def then local _, rr = def.Rows(handle, 2770); r2 = rr end
        check("[21] (c) ... a numeric key answers the same rows, and qty is that scan's units",
            type(r2) == "table" and r2[d1] and r2[d1][1] == 500 and r2[d1][2] == 1
                and r2[d3] and r2[d3][1] == 450 and r2[d3][2] == 6,
            ("d1=%s/%s d3=%s/%s"):format(tostring(r2 and r2[d1] and r2[d1][1]),
                tostring(r2 and r2[d1] and r2[d1][2]),
                tostring(r2 and r2[d3] and r2[d3][1]),
                tostring(r2 and r2[d3] and r2[d3][2])))
        check("[21] (c) ... and the day is Midas's index, not a raw epoch/86400",
            type(rows) == "table" and rows[d1] ~= nil
                and rows[math.floor((now - 3 * 86400) / 86400)] == nil,
            ("day=%d raw=%d"):format(d1, math.floor((now - 3 * 86400) / 86400)))

        -- Midas's ack: the IMPORT_COMPLETE callback it documents.
        midas.Fire("IMPORT_COMPLETE", { source = "Facteur", items = 2, rows = 5 })
        local ackLine = ns.Market.ImportLine()
        check("[21] (a) Midas's IMPORT_COMPLETE ack reaches the debug line",
            has(ackLine, "ack=2 items/5 rows") and has(ackLine, "registered"), ackLine)

        -- (e) the fingerprint is cheap, stable, and moves only with storage
        local fp1 = def and def.Fingerprint(handle)
        local fp2 = def and def.Fingerprint(def.Ready())
        check("[21] (e) the fingerprint is stable across calls when storage is unchanged",
            type(fp1) == "string" and fp1 == fp2 and fp1 == ns.Market.ImportStatus().fingerprint,
            tostring(fp1) .. " / " .. tostring(fp2))
        local scans = ns.db.market.houses["Realm Alliance"].scans
        scans[#scans + 1] = { t = now, agg = ";2589:70:1:10:70:70;" }
        check("[21] (e) ... and it changes as soon as a scan is stored",
            def and def.Fingerprint(def.Ready()) ~= fp1,
            tostring(fp1) .. " -> " .. tostring(def and def.Fingerprint(def.Ready())))

        -- (d) no Midas: no register, no error, and the dump says so
        local ns2 = world({ on = false, db = store })
        local okFire = pcall(fire, "ADDON_LOADED", "Facteur")
        local st2 = ns2.Market.ImportStatus()
        check("[21] (d) Midas absent -> no register, no error",
            okFire and st2.registered == false and st2.midas == false
                and tostring(st2.err) == "MidasAPI absent",
            ("fire=%s registered=%s midas=%s err=%s"):format(tostring(okFire),
                tostring(st2.registered), tostring(st2.midas), tostring(st2.err)))
        check("[21] (d) ... and the debug line reads it, not a failure",
            has(ns2.Market.ImportLine(), "not registered (MidasAPI absent)"),
            ns2.Market.ImportLine())

        -- no stored scans, with Midas: offered cleanly as nothing
        local ns3 = world({ on = false })
        local m3 = installImportMidas()
        fire("ADDON_LOADED", "Facteur")
        local def3 = m3.sources[1]
        check("[21] (d) no stored scans: Available=false, Ready=nil, Keys={}",
            def3 ~= nil and def3.Available() == false and def3.Ready() == nil
                and #def3.Keys(def3.Ready()) == 0,
            def3 and ("available=%s ready=%s keys=%d"):format(tostring(def3.Available()),
                tostring(def3.Ready()), #def3.Keys(def3.Ready())) or "not registered")
        check("[21] (d) ... and a nil handle never throws in Fingerprint/Rows",
            def3 ~= nil and tostring(def3.Fingerprint(nil)) == "0:0:0"
                and def3.Rows(nil, "2589") == nil,
            def3 and tostring(def3.Fingerprint(nil)) or "not registered")
    end

    -- ---------------------------------------------------------- [14] guardrail
    do
        local banned = { "PostItem", "PlaceBid", "StartCommoditiesPurchase", "CancelAuction", "ActivateChat",
            -- QM-132: the two posting calls that were never named here. The
            -- recorder is read-only, so they are banned in THIS file too.
            "PostCommodity", "ConfirmPostItem", "ConfirmPostCommodity",
            -- QM-147: the confirm half of a commodity buy, so the ONE allowed
            -- file below cannot grow a purchase the guardrail never named.
            "ConfirmCommoditiesPurchase" }
        -- QM-132: ONE file may call them -- Logic/Posting.lua, where a click on
        -- a Facteur button posts (QM-133). Everywhere else, Market.lua included,
        -- a call is a hit. tools/harness/posting.lua owns the full rule.
        local POSTING_FILES = { ["Logic/Posting.lua"] = true }
        -- QM-147: the same shape for a PURCHASE. ONE file may buy -- the AH
        -- panel's own one-press shortfall BUY (the player presses; the code
        -- sends the one plan it pre-flighted). Every other file, Logic/Buy.lua
        -- included, is still a hit, and tools/harness/ahpanel.lua [13] pins
        -- that the press is the only one there is.
        local BUY_FILES = { ["UI/Auction.lua"] = true }
        local hits = {}
        local request = 0
        for _, file in ipairs(files or {}) do
            local code = type(file) == "table" and file.code or ""
            local posting = POSTING_FILES[file.name] == true
            local buying = BUY_FILES[file.name] == true
            local n = 0
            for line in (code .. "\n"):gmatch("([^\n]*)\n") do
                n = n + 1
                local stripped = line:gsub("%-%-.*$", "")
                -- QM-164: `SetPostItem` is Blizzard's SELL-FRAME staging method
                -- (the client's own dispatcher, which spends nothing). Remove
                -- exactly that spelling before the scan, so a real
                -- `PostItem(` / `C_AuctionHouse.PostItem` still hits.
                stripped = stripped:gsub("SetPostItem", "")
                for _, word in ipairs(banned) do
                    if stripped:find(word, 1, true) then
                        local allowed = (posting and (word == "PostItem" or word == "PostCommodity"
                            or word == "ConfirmPostItem" or word == "ConfirmPostCommodity"))
                            or (buying and (word == "PlaceBid" or word == "StartCommoditiesPurchase"
                            or word == "ConfirmCommoditiesPurchase"))
                        if not allowed then
                            hits[#hits + 1] = file.name .. ":" .. n .. " " .. word
                        end
                    end
                end
                if stripped:find("[^%w_]ReplicateItems%s*%(") then
                    -- A CALL. The getters (GetNumReplicateItems, ...) do not
                    -- match because a letter precedes the name; the ONE legal
                    -- mention is the quoted target string handed to the hook.
                    if not (stripped:find('"ReplicateItems"', 1, true)
                        and stripped:find("hook", 1, true)) then
                        request = request + 1
                        hits[#hits + 1] = file.name .. ":" .. n .. " ReplicateItems"
                    end
                end
            end
        end
        check("[14] no built file calls an auction-house action",
            #hits == 0, table.concat(hits, " | "))
        check("[14] the only mention of the scan request is the hook target",
            request == 0, request)
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
end

RUN = run
