-- market.lua -- Logic/Market.lua evidence: what is LEFT of the market module.
--
-- QM-174 retired the scan recorder (Midas owns market data now): the scan
-- session / slicing / stability watch / verify pass / storage write path, the
-- scan observer and its spinner signal, the watchlist, the retention caps and
-- the market Dump section's session numbers are gone, and so are the blocks
-- that pinned them. Block [22] says what was removed and why it is safe.
--
-- Run after harness.lua (it replaces RUN, so it runs alone):
--   cd tools/harness && node run.js <addonDir> harness.lua market.lua
--
-- Blocks that SURVIVE (unchanged in what they pin):
--   [8]  Pack/Unpack round-trip for 200 random items; a corrupt string decodes
--        to an empty series, never a throw.
--   [20] QM-170: the stored `agg` string is decoded ONCE per scan per session
--        (a sparse id index, memoized session-side and bounded), a hit answers
--        exactly what the linear decoder answers, a hole stays a hole, a second
--        scan decodes independently, a pruned scan frees its index, and a
--        record that is not sorted keeps the old walk.
--   [21] QM-173: the one-way Midas import source -- the def's six members match
--        Midas/API.lua's validation, Keys covers every stored id, Rows are
--        low=min/qty=units on Midas's own day index, Midas absent is a clean
--        no-op, and the fingerprint is stable until storage moves.
--   [14] guardrail: no call to the client's scan request or to any AH action.
-- NEW:
--   [22] QM-174: the recorder machinery is absent and the events that drove it
--        write nothing.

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

-- =========================================================================== RUN
local function run(files)
    FILES = files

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
        -- gone (QM-174): this block reads M.Series on its own fixtures.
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

    -- ------------------------------------------ [22] QM-174: the recorder is GONE
    -- REMOVED with the recorder (each pin measured a surface that no longer
    -- exists; none of them pinned a behaviour that survives): [1] never calls the
    -- scan request, [2] growth + one record per scan, [3] agg/lad against an
    -- independent hand computation, [4] owner hashing, [5] secret and non-number
    -- auctions, [6] slicing / the frame budget / a cancelled scan, [7] flag off =
    -- no hook, [9] retention caps, [10] memory of a 56,000-auction scan, [11]
    -- Synd.HeldIDs and the sticky watchlist, [12] fail-closed reads, [13] the
    -- `market` Dump section and its toggles, [15] replace-a-small-scan, [16] the
    -- verify pass, [17] the scan observer / spinner signal, [18] the scan-END
    -- signal, [19] the measured read cost. Safe because the only reader of those
    -- records is Midas (QM-173's import, pinned in [21]) and the packed-string
    -- DECODER stays pinned in [8] and [20]. What is pinned here instead: the
    -- machinery is absent, and the events that used to drive it write nothing.
    do
        local lots = {}
        for i = 1, 20 do
            lots[i] = { itemID = 2589, count = 1, unit = 100 + i, owner = "Maira", band = 1 }
        end
        local ns, api, db = world({ fix = listFix(lots) })
        local M = ns.Market
        check("[22] the scan observer and spinner API is gone",
            M.ScanActive == nil and M.SetScanWatch == nil and M.Probe == nil,
            "ScanActive/SetScanWatch/Probe still exported")
        check("[22] ...and so are the trend readers only the strips used",
            M.Ladder == nil, "Ladder still exported")
        local code
        for _, f in ipairs(files) do
            if f.name == "Logic/Market.lua" then code = f.code end
        end
        check("[22] Logic/Market.lua is in the shipped file list", type(code) == "string")
        local banned = { "REPLICATE_ITEM_LIST_UPDATE", "hooksecurefunc", "GetReplicateItemInfo",
            "GetNumReplicateItems", "GetReplicateItemTimeLeft", "ReplicateItems",
            "AUCTION_HOUSE_CLOSED", "debugprofilestop" }
        local found = {}
        for _, word in ipairs(banned) do
            for line in ((code or "") .. "\n"):gmatch("([^\n]*)\n") do
                if line:gsub("%-%-.*$", ""):find(word, 1, true) then
                    found[#found + 1] = word
                    break
                end
            end
        end
        check("[22] ...and the module's code never touches the replicate list, the hook, or the clock",
            #found == 0, table.concat(found, ","))

        -- the events that used to drive a scan write nothing and start no read
        local scan = { t = CLOCK.epoch - 7200,
            agg = M.AggPack({ { id = 2589, min = 100, n = 3, units = 9, median = 110, d5 = 105 } }) }
        db.market = { v = 1, houses = { ["unknown"] = { scans = { scan } } } }
        local before = #M.Scans("unknown")
        fire("AUCTION_HOUSE_SHOW")
        fire("REPLICATE_ITEM_LIST_UPDATE")
        fire("AUCTION_HOUSE_CLOSED")
        local after = M.Scans("unknown")
        check("[22] SHOW / the replicate event / CLOSED store no scan and keep the stored one",
            before == 1 and #after == 1 and after[1] == scan, #after)
        check("[22] ...and no post-hook on the scan request was ever installed", #HOOKS == 0, #HOOKS)
        local st = M.Status()
        check("[22] Status is the shrunken shape: session=none, the stored-scan count, the flag",
            st.session == "none" and st.scans == 1 and st.on == true
                and st.seen == nil and st.pending == nil and st.cost == nil and st.cap == nil,
            tostring(st.session) .. "/" .. tostring(st.scans))
        check("[22] stored scans are never pruned any more (an old one stays)",
            (function()
                db.market.houses["unknown"].scans[1].t = 1
                fire("AUCTION_HOUSE_SHOW")
                return #M.Scans("unknown") == 1
            end)())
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

    -- ------------------------------------------- [15] QM-175: the log's records
    -- The own-auction log is retired; a save written before the retirement still
    -- carries its rows (`market.posts` + the `postsBytes` cap counter). The purge
    -- must drop BOTH and leave the rest of the market table alone -- and a save
    -- that never had them must come out of a load untouched (no table created).
    do
        local ns, _, db = world({ db = function()
            return { flags = { recorder = true },
                market = { v = 1, houses = { Horde = { scans = {} } },
                    posts = { { id = 7, item = 2589, qty = 20 } }, postsBytes = 4096 } }
        end })
        local m = db.market
        check("[15] a pre-retirement save loses the log's rows on load",
            type(m) == "table" and m.posts == nil and m.postsBytes == nil,
            ("posts=%s postsBytes=%s"):format(type(m.posts), type(m.postsBytes)))
        check("[15] ...and the rest of the market table survives it",
            type(m) == "table" and m.v == 1 and type(m.houses) == "table"
                and type(m.houses.Horde) == "table",
            ("v=%s houses=%s"):format(tostring(m and m.v), type(m and m.houses)))

        local ns2, _, db2 = world({ db = function()
            return { flags = { recorder = true }, market = { v = 1, houses = {} } }
        end })
        local m2 = db2.market
        check("[15] a save that never had the log keeps its market table as is",
            type(m2) == "table" and m2.v == 1 and m2.posts == nil
                and type(ns2.Market.PurgeRetired) == "function",
            ("market=%s purge=%s"):format(type(m2), type(ns2.Market.PurgeRetired)))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
end

RUN = run
