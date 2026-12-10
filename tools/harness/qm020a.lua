-- qm020a.lua -- QM-020a evidence: the per-item FLOOR ("every character should
-- hold at least X of this item") -- storage, application in the Judge, the
-- read-only "who is short" query, and one /fac debug line.
--
-- RETIRED by QM-199 (2026-12-10). The player retired the account-wide
-- "Everyone needs" floor (ns.db.minPerToon) with its own surfaces: it
-- overcomplicated both the logic and the UX while the scope was still moving.
-- Every block this file used to hold aimed at code that no longer exists:
--
--   [1]  SetMinimum / Minimum / ClearMinimum / MinimumCount     -> no storage
--   [2]..[4], [13]  a floor keeps X and mails the rest          -> no floor pass
--   [5]  floor vs cap, "overrides keep N"                       -> no floor
--   [6]  the floor on the bank alt                              -> no floor
--   [7], [14]  Synd.Short off / throwing for a floor            -> not asked
--   [8], [9]  the short roster / its fallback name list         -> not asked
--   [10] the `minimums` debug line                              -> no section
--   [11], [12] a floor/cap never routes a bound/quest/override  -> the CAP
--        part survives and is pinned here; the floor half cannot
--
-- The BEHAVIOUR is gone, not unproven: this file pins the RETIREMENT -- the API
-- is absent, an OLD SAVE that still carries minPerToon is IGNORED (not crashed
-- on, not migrated, not deleted), the cap path that shared this model still
-- splits and mails exactly as before, and /fac debug reports the per-toon
-- demand instead of the floor pass. tools/harness/mutate-qm199.py breaks those
-- pins on purpose; a caller that wanted a floor back would resurrect the model
-- AND its blocks together.
--
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN:
--
--   node run.js <addonDir> harness.lua qm020a.lua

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

local function has(text, needle) return type(text) == "string" and text:find(needle, 1, true) ~= nil end

local function countOf(list, pred)
    local n = 0
    for _, v in ipairs(list) do if pred(v) then n = n + 1 end end
    return n
end

-- ----------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}

-- A stub entry replaced for one scenario. A dotted name walks the stub table,
-- so a suite plants C_Item.GetItemInfo instead of a bare global the client does
-- not have (wow_api_diff: bare GetItemInfo is NOT AVAILABLE on Forever).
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

--- Plant Syndicator's read-only API. `answer` is called as answer(itemID).
--- opts.chars is what GetAllCharacters() returns (absent -> the function is
--- not on the API at all, which is the fallback case).
local function plantSyndicator(answer, opts)
    opts = opts or {}
    local API = {
        GetInventoryInfoByItemID = function(itemID)
            if opts.throws then error("syndicator exploded") end
            return answer(itemID)
        end,
        IsReady = function() return true end,
    }
    if opts.chars then
        API.GetAllCharacters = function() return opts.chars end
    end
    override("Syndicator", { API = API })
end

--- One character record the way Syndicator's ItemSummaries builds it.
local function person(name, bags, bank, mail, equipped)
    return { character = name, realmNormalized = "Test", className = "PALADIN",
        race = "Human", sex = 2, bags = bags or 0, bank = bank or 0, mail = mail or 0,
        equipped = equipped or 0, auctions = 0, void = 0 }
end

local function spread(rows) return { characters = rows or {}, guilds = {} } end

--- A live bag world: `slots` is { [slot] = { id = , count = } } in bag 0.
local function buildWorld(slots, chat)
    local bags = { [0] = { size = 8, slots = slots or {} }, [1] = { size = 4, slots = {} } }
    local ITEM = { [2589] = "Linen Cloth", [2770] = "Copper Ore", [765] = "Silverleaf",
        [2318] = "Light Leather", [2000] = "Sealed Letter" }
    local function link(id) return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEM[id] or "?") end

    override("GetTime", function() return 1000 end)
    override("InCombatLockdown", function() return false end)
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end)
    override("C_Container", {
        GetContainerNumSlots = function(b) return bags[b] and bags[b].size or 0 end,
        GetContainerNumFreeSlots = function(b)
            local free = 0
            for s = 1, (bags[b] and bags[b].size or 0) do
                if not bags[b].slots[s] then free = free + 1 end
            end
            return free, 0
        end,
        GetContainerItemLink = function(b, s)
            local st = bags[b] and bags[b].slots[s]
            return st and link(st.id) or nil
        end,
        GetContainerItemInfo = function(b, s)
            local st = bags[b] and bags[b].slots[s]
            if not st then return nil end
            return { itemID = st.id, stackCount = st.count, quality = 1,
                isLocked = st.locked == true, hyperlink = link(st.id),
                -- QM-020e fixtures: the two bag-side flags Scan reads.
                isBound = st.bound == true, questID = st.questID }
        end,
        PickupContainerItem = function() return nil end,
    })
    override("C_Item.GetItemInfo", function(id)
        local name = ITEM[id]
        if not name then return nil end
        return name, link(id), 1, 1, 1, "Trade Goods", "x", 20, "", "icon", 1, 7, 5, 0, 0, 0, false
    end)
    return { bags = bags }
end

--- Run fn and report whether the ns.Call counters (errors and misses) moved.
local function quietRun(ns, fn)
    local before = ns.CallStats()
    local e0, m0 = before.errors, before.missing
    local ok, err = pcall(fn)
    local after = ns.CallStats()
    local dE, dM = after.errors - e0, after.missing - m0
    return dE == 0 and dM == 0 and ok, ("%+d errors %+d misses%s"):format(dE, dM,
        ok and "" or (" (threw: " .. tostring(err) .. ")"))
end

--- A synthetic row, for walking ApplyKeepCounts over an exact stack shape.
local function row(id, count, bag, slot)
    return { verdict = "mail", reason = "bank alt", to = "Coppergate",
        entry = { bag = bag or 0, slot = slot or 1, itemID = id, count = count,
            name = "Linen Cloth",
            link = ("|cff9d9d9d|Hitem:%d::::::::::|h[Linen Cloth]|h|r"):format(id) } }
end

local function clothRows(rows)
    local list = {}
    for _, r in ipairs(rows) do if r.entry.itemID == 2589 then list[#list + 1] = r end end
    return list
end

--- The row judged for one item id, or nil.
local function byItem(rows, id)
    for _, r in ipairs(rows) do if r.entry.itemID == id then return r end end
end

-- ------------------------------------------------------------------- cases

local function run(files)
    -- ================================================================== 1
    -- The storage API is gone: no setter, no reader, no counter, and the stock
    -- pass that answered "who is short" went with them.
    reset()
    do
        local chat = {}
        buildWorld({}, chat)
        local ns = loadFresh(files)
        local J = ns.Judge
        check("[1] Judge:SetMinimum is gone", rawget(J, "SetMinimum") == nil)
        check("[1] Judge:Minimum is gone", rawget(J, "Minimum") == nil)
        check("[1] Judge:ClearMinimum is gone", rawget(J, "ClearMinimum") == nil)
        check("[1] Judge:MinimumCount is gone", rawget(J, "MinimumCount") == nil)
        check("[1] ...and the pass it fed (StockPass/Stock/FloorStatus) is gone",
            rawget(J, "StockPass") == nil and rawget(J, "Stock") == nil
            and rawget(J, "FloorStatus") == nil,
            "StockPass=" .. tostring(rawget(J, "StockPass")))
        check("[1] the per-toon DEMAND reader is what is left", type(J.Demand) == "function",
            type(J.Demand))
    end

    -- ================================================================== 2
    -- An OLD INSTALL's save still carries minPerToon. It is ignored: no row gets
    -- a floor, no reason says "Everyone needs", nothing is routed by it -- and
    -- the key is left in the save exactly as it was (never a destructive edit).
    reset()
    do
        -- The same world twice: the second save carries an old floor. Every
        -- row must come out IDENTICAL -- the strongest form of "ignored".
        local function scan(withFloor)
            local chat = {}
            buildWorld({ [1] = { id = 2589, count = 10 } }, chat)
            local ns = loadFresh(files)
            ns.db.roles = { bank = "Coppergate" }
            ns.db.keepCounts = nil
            if withFloor then ns.db.minPerToon = { [2589] = 8 } end
            local rows = ns.Judge:Verdicts()
            local sig, floored, hinted = {}, 0, 0
            for _, r in ipairs(rows) do
                sig[#sig + 1] = table.concat({ tostring(r.verdict), tostring(r.reason),
                    tostring(r.to), tostring(r.sendCount), tostring(r.keepCount) }, "|")
                if r.floor ~= nil then floored = floored + 1 end
                if r.floorHint ~= nil then hinted = hinted + 1 end
            end
            return table.concat(sig, "\n"), floored, hinted, ns
        end
        local plain = scan(false)
        local withKey, floored, hinted, ns = scan(true)
        check("[2] an old minPerToon changes NOT ONE row (verdict/reason/to/counts)",
            plain == withKey, ("plain=%s\nwithKey=%s"):format(plain, withKey))
        check("[2] no row carries a floor", floored == 0, floored)
        check("[2] no row carries a floor hint", hinted == 0, hinted)
        check("[2] nothing says \"Everyone needs\"", not has(withKey, "Everyone needs"),
            withKey)
        check("[2] ...and the old key is left in the save, untouched",
            type(ns.db.minPerToon) == "table" and ns.db.minPerToon[2589] == 8,
            tostring(ns.db.minPerToon and ns.db.minPerToon[2589]))
    end

    -- ================================================================== 3
    -- ApplyKeepCounts no longer reads the floor book: rows a floor used to
    -- rewrite come back exactly as they were handed in.
    reset()
    do
        local chat = {}
        buildWorld({}, chat)
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Coppergate" }
        ns.db.minPerToon = { [2589] = 4 }
        local rows = { row(2589, 10) }
        ns.Judge:ApplyKeepCounts(rows)
        check("[3] a minPerToon entry rewrites nothing",
            rows[1].verdict == "mail" and rows[1].sendCount == nil
            and rows[1].keepCount == nil and rows[1].floor == nil,
            tostring(rows[1].verdict) .. "/" .. tostring(rows[1].sendCount))
        check("[3] ...and nothing was counted as skipped", ns.Judge:SkipCount() == 0,
            tostring(ns.Judge:SkipCount()))
    end

    -- ================================================================== 4
    -- THE SURVIVOR: the "Keep N here" cap still splits a straddling stack and
    -- mails the surplus to the bank alt, with the same row fields as before.
    reset()
    do
        local chat = {}
        buildWorld({}, chat)
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Coppergate" }
        ns.db.keepCounts = { [2589] = 6 }
        local rows = { row(2589, 10) }
        ns.Judge:ApplyKeepCounts(rows)
        check("[4] the cap still splits a straddling stack",
            rows[1].verdict == "mail" and rows[1].sendCount == 4 and rows[1].keepCount == 6
            and rows[1].reason == "Keep 6, mail 4" and rows[1].to == "Coppergate",
            tostring(rows[1].reason) .. "/" .. tostring(rows[1].sendCount))
        check("[4] ...and a stack under the cap is kept whole", (function()
            local only = { row(2589, 3) }
            ns.Judge:ApplyKeepCounts(only)
            return only[1].verdict == "keep" and only[1].reason == "Keep 6 here"
                and only[1].sendCount == nil
        end)())
    end

    -- ================================================================== 5
    -- /fac debug: the `minimums` line is gone; the `stock` line reports the
    -- per-toon DEMAND, and an old save's floor is nowhere in the dump.
    reset()
    do
        local chat = {}
        buildWorld({}, chat)
        local ns = loadFresh(files)
        -- the new normal: no key at all (and an empty table) draws NO note.
        check("[5] no minPerToon key: the dump has no save note",
            not has(ns.Debug.Build(), "Everyone needs"))
        ns.db.minPerToon = {}
        check("[5] an empty minPerToon table draws none either",
            not has(ns.Debug.Build(), "Everyone needs"))
        ns.db.minPerToon = { [2589] = 8 }
        local dump = ns.Debug.Build()
        check("[5] the dump has no minimums line", not has(dump, "minimums   :"),
            (dump:match("minimums   : ([^\n]*)") or "?"))
        check("[5] the stock line says none short", has(dump, "stock      : none short"),
            (dump:match("stock      : ([^\n]*)") or "?"))
        check("[5] ...and the home of the demand is still one `stock` row",
            select(2, dump:gsub("\nstock      :", "")) == 1)

        -- QM-199: an old save's key is IGNORED, and the dump says so exactly
        -- ONCE -- one footnote under `stock:`, naming the count, never per item.
        check("[5] an old save's floor is reported once, as one `save:` note",
            has(dump, "save: 1 old \"Everyone needs\" floor ignored"),
            (dump:match("save: ([^\n]*)") or "no save note"))
        check("[5] ...that is the only place the retired word appears",
            select(2, dump:gsub("Everyone needs", "")) == 1,
            select(2, dump:gsub("Everyone needs", "")))

        -- one per-toon hold, 5 of 20 -> the demand line names it and its gap
        ns.db.stock = { brinwen = { ["2589"] = { hold = 20, toon = "Brinwen" } } }
        plantSyndicator(function() return spread({ person("Brinwen", 5) }) end,
            { chars = { "Brinwen-Test" } })
        ns.Synd.Invalidate()
        dump = ns.Debug.Build()
        check("[5] a per-toon hold short by 15 reads `stock : 1 short (2589 -15)`",
            has(dump, "stock      : 1 short (2589 -15)"),
            (dump:match("stock      : ([^\n]*)") or "?"))
        check("[5] ...and the save note names the ONE old floor, not the hold",
            has(dump, "save: 1 old \"Everyone needs\" floor ignored")
            and not has(dump, "minPerToon"),
            (dump:match("save: ([^\n]*)") or "no save note"))
    end

    -- ================================================================== 6
    -- The demand pass itself: no book, no demand -- and a book with an
    -- unreadable Syndicator is UNKNOWN, never a shortfall of zero.
    reset()
    do
        local chat = {}
        buildWorld({}, chat)
        local ns = loadFresh(files)
        local dem = ns.Judge.Demand()
        check("[6] no per-toon book -> no demand", type(dem) == "table"
            and #dem.list == 0 and #dem.order == 0, dem and #dem.list)
        ns.db.stock = { brinwen = { ["2589"] = { hold = 20, toon = "Brinwen" } } }
        dem = ns.Judge.Demand()
        check("[6] Syndicator off -> the pair is UNKNOWN, not 0",
            #dem.unknown == 1 and #dem.list == 1 and dem.list[1].gap == nil,
            #dem.unknown .. "/" .. tostring(dem.list[1] and dem.list[1].gap))
        check("[6] ...and the sentence names the toon and its floor",
            has(table.concat(dem.unknown, ";"), "Brinwen: floor 20, held unknown"),
            table.concat(dem.unknown, ";"))
        plantSyndicator(function() return spread({ person("Brinwen", 5) }) end,
            { chars = { "Brinwen-Test" } })
        ns.Synd.Invalidate()
        dem = ns.Judge.Demand()
        check("[6] a readable pair answers held 5, gap 15",
            dem.list[1].held == 5 and dem.list[1].gap == 15,
            tostring(dem.list[1].held) .. "/" .. tostring(dem.list[1].gap))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm020a failures: " .. failures) end
end

_G.RUN = run
