-- qm020b.lua -- QM-020b evidence: the floor's FILL -- how a floored item's
-- surplus is poured into the short characters, the bank-alt fallback, the row
-- hint and the once-per-plan "Fill goes to ..." chat line.
--
-- RETIRED by QM-199 (2026-12-10). The account-wide "Everyone needs" floor
-- (ns.db.minPerToon) is gone, and every block this file held aimed at it:
--
--   [1]..[4]  the floor keeps X, the surplus goes to a SHORT toon   -> no pass
--   [5]       nobody short: the "everyone has N" hint                -> no hint
--   [6], [7]  the bank alt as sink / QM-100 never-send-back          -> no pass
--   [8]       Syndicator off: "nobody checked" on a floor row        -> no floor
--   [9], [10] the once-per-plan "Fill goes to ..." announcement      -> gone
--   [11], [12] a floor that is blocked on every row                  -> no floor
--
-- The BEHAVIOUR is gone, not unproven. What this file pins now: a scan writes
-- no floor field and no floor hint, Judge:FillLine (the floor pass's own
-- announcement) is absent, the mail line never claims a blocked floor, and the
-- SURVIVING delivery -- the "Keep N here" cap's rows -- still reaches
-- Judge:FirstDeliveryFrom exactly as before.
--
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN:
--
--   node run.js <addonDir> harness.lua qm020b.lua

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

--- Plant Syndicator's read-only API. `answer` is called as answer(itemID) and
--- returns the GetInventoryInfoByItemID shape. opts.chars is what
--- GetAllCharacters() returns; absent means the function is not on the API.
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
        [2318] = "Light Leather" }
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
                isLocked = st.locked == true, hyperlink = link(st.id) }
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

local function clothRows(rows)
    local list = {}
    for _, r in ipairs(rows) do if r.entry.itemID == 2589 then list[#list + 1] = r end end
    return list
end

--- The units each recipient is queued to get, per name, from the rows.
local function unitsByTo(rows)
    local out2 = {}
    for _, r in ipairs(rows) do
        if r.verdict == "mail" and type(r.to) == "string" then
            out2[r.to] = (out2[r.to] or 0) + (tonumber(r.sendCount) or 0)
        end
    end
    return out2
end

--- Run fn and report whether the ns.Call counters (errors and misses) moved
--- (same helper as qm020a.lua; QM-020f block [10] needs it).
local function quietRun(ns, fn)
    local before = ns.CallStats()
    local e0, m0 = before.errors, before.missing
    local ok, err = pcall(fn)
    local after = ns.CallStats()
    local dE, dM = after.errors - e0, after.missing - m0
    return dE == 0 and dM == 0 and ok, ("%+d errors %+d misses%s"):format(dE, dM,
        ok and "" or (" (threw: " .. tostring(err) .. ")"))
end

-- ------------------------------------------------------------------- cases

local function run(files)
    -- ================================================================== 1
    -- A scan writes no floor field, no floor hint and no floor `parts`, even on a
    -- save that still carries minPerToon.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 10 }, [2] = { id = 765, count = 4 } }, chat)
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Coppergate" }
        ns.db.minPerToon = { [2589] = 6 }
        local rows = ns.Judge:Verdicts()
        local floors, hints, parts = 0, 0, 0
        for _, r in ipairs(rows) do
            if r.floor ~= nil then floors = floors + 1 end
            if r.floorHint ~= nil then hints = hints + 1 end
            if type(r.parts) == "table" then parts = parts + 1 end
        end
        check("[1] no row carries floor / floorHint / parts", floors == 0 and hints == 0
            and parts == 0, ("floor=%d hint=%d parts=%d"):format(floors, hints, parts))
        check("[1] Judge.ApplyFloors is gone", rawget(ns.Judge, "ApplyFloors") == nil,
            type(rawget(ns.Judge, "ApplyFloors")))
    end

    -- ================================================================== 2
    -- The floor pass's own announcement ("Fill goes to A, B and the bank alt")
    -- went with it: Mail:Fill still prints its own "N attached for X" summary.
    reset()
    do
        local chat = {}
        buildWorld({}, chat)
        local ns = loadFresh(files)
        check("[2] Judge:FillLine is gone", rawget(ns.Judge, "FillLine") == nil,
            type(rawget(ns.Judge, "FillLine")))
    end

    -- ================================================================== 3
    -- The mail debug line names the cap's own gate, never a "blocked floor".
    reset()
    do
        local chat = {}
        buildWorld({}, chat)
        local ns = loadFresh(files)
        local dump = ns.Debug.Build()
        local mail = dump:match("mail       : ([^\n]*)") or "?"
        check("[3] the mail line never says the floor is blocked",
            not has(mail, "floor is blocked"), mail)
        check("[3] ...and never mentions a minimum", not has(mail, "minimum"), mail)
    end

    -- ================================================================== 4
    -- THE SURVIVOR: the keep cap's rows are what Fill delivers now -- same
    -- sendCount, same recipient, same units.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 10 } }, chat)
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Coppergate" }
        ns.db.keepCounts = { [2589] = 6 }
        local rows = ns.Judge:Verdicts()
        local cloth = clothRows(rows)[1]
        check("[4] the cap rewrote the cloth row", cloth ~= nil and cloth.verdict == "mail"
            and cloth.sendCount == 4 and cloth.to == "Coppergate",
            cloth and (tostring(cloth.verdict) .. "/" .. tostring(cloth.sendCount)))
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[4] Fill carries it: 4 units to the bank alt", to == "Coppergate"
            and type(items) == "table" and items[1] and items[1].count == 4,
            tostring(to) .. "/" .. tostring(items and items[1] and items[1].count))
        check("[4] ...and it is ONE attachment of 4 off a 10-unit stack (a split)",
            items ~= nil and #items == 1 and items[1].split == true
            and items[1].stackCount == 10,
            items and (#items .. "/" .. tostring(items[1].split) .. "/" .. tostring(items[1].stackCount)))
    end

    -- ================================================================== 5
    -- The bank-alt sink rule (QM-100) still holds for the cap: a row the bank
    -- alt sent here is NOT bounced straight back.
    reset()
    do
        local chat = {}
        buildWorld({ [1] = { id = 2589, count = 10 } }, chat)
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Coppergate" }
        ns.db.keepCounts = { [2589] = 6 }
        ns.db.sent = nil
        local rows = ns.Judge:Verdicts()
        check("[5] with no sent ledger the cap still mails (the rule reads the book, not a guess)",
            (function()
                local c = clothRows(rows)[1]
                return c ~= nil and c.verdict == "mail" and c.sendCount == 4
            end)())
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm020b failures: " .. failures) end
end

_G.RUN = run
