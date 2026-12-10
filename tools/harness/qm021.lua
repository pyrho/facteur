-- qm021.lua -- QM-021 evidence: "a floor beats the player's mail override" --
-- the precedence rule, the fair split (QM-097) and the allocation ledger.
--
-- RETIRED by QM-199 (2026-12-10). The account-wide "Everyone needs" floor
-- (ns.db.minPerToon) is gone, so the rule this file proved cannot fire:
--
--   [1]..[6]  the floor pours the item into the short toons, override or not
--   [7]..[11] water-fill / supply below demand / the allocation sentence
--   [12]      the row hint names the same single toon as /fac debug
--   [13]      the reason string at every stack shape
--
-- The BEHAVIOUR is gone, not unproven -- and the behaviour WITHOUT it is what
-- this file now pins, because that is what the player will see:
--
--   * a player MAIL override on an item that used to carry a floor is HONOURED
--     (verdict mail, the player's own target, "You set this"), not rewritten;
--   * the cap pass counts that row as SKIPPED (the QM-020e guard still fires);
--   * no chat line says "your mail override yields to the floor";
--   * a save that still carries minPerToon sends nothing anywhere by itself.
--
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN:
--
--   node run.js <addonDir> harness.lua qm021.lua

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

local KIT = 279981
local NOCTURNE, BRINWEN, DEMETRIUS = "Nocturne Shadowglide", "Brinwen Stonecursed", "Demetrius Ironvale"
local BANK = "Amelia Bankerson"

--- The whole mutable world: bag slots (bag 0), what every OTHER character
--- holds (bags / mail), and who the player is. `answer` rebuilds Syndicator's
--- reply from it on every call, so a "Send" shows up on the next scan.
local function buildWorld(w, chat)
    local bag = { size = 8, slots = w.slots }
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[Basic Campfire Kit]|h|r"):format(id)
    end
    override("GetTime", function() return 1000 end)
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        chat[#chat + 1] = table.concat(parts, " ")
    end)
    override("UnitName", function() return w.me or "Amelia", nil end)
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
    override("C_Container", {
        GetContainerNumSlots = function(b) return b == 0 and bag.size or 0 end,
        GetContainerNumFreeSlots = function(b)
            local free = 0
            if b == 0 then
                for s = 1, bag.size do if not bag.slots[s] then free = free + 1 end end
            end
            return free, 0
        end,
        GetContainerItemLink = function(b, s)
            local st = b == 0 and bag.slots[s]
            return st and link(st.id) or nil
        end,
        GetContainerItemInfo = function(b, s)
            local st = b == 0 and bag.slots[s]
            if not st then return nil end
            return { itemID = st.id, stackCount = st.count, quality = 1,
                isLocked = false, hyperlink = link(st.id) }
        end,
        PickupContainerItem = function() return nil end,
    })
    -- Forever's real surface: C_Item only, no bare GetItemInfo.
    override("C_Item.GetItemInfo", function(id)
        if id ~= KIT then return nil end
        return "Basic Campfire Kit", link(id), 1, 1, 1, "Trade Goods", "x", 20, "", "icon", 1, 7, 5, 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        if id ~= KIT then return nil end
        return id, "x", "x", "", "icon", 7, 5
    end)
    if w.synd == false then return end
    local function person(name, held)
        return { character = name, realmNormalized = "Test", className = "PALADIN",
            race = "Human", sex = 2, bags = held.bags or 0, bank = 0, mail = held.mail or 0,
            equipped = 0, auctions = 0, void = 0 }
    end
    override("Syndicator", { API = {
        GetInventoryInfoByItemID = function()
            local rows = {}
            for name, held in pairs(w.held) do rows[#rows + 1] = person(name, held) end
            return { characters = rows, guilds = {} }
        end,
        GetAllCharacters = function()
            local list = {}
            for name in pairs(w.held) do list[#list + 1] = name .. "-Forever-Test" end
            table.sort(list)
            return list
        end,
        IsReady = function() return true end,
    } })
end

--- The user's world: bank alt Amelia, stacks 6 + 20 of the kit, Nocturne holds
--- 6 (short 14), Brinwen 15 (short 5), Demetrius 30.
local function userWorld(extra)
    local w = { me = "Amelia", slots = {
        [1] = { id = KIT, count = 6 }, [2] = { id = KIT, count = 20 } },
        held = {
            [BANK] = { bags = 26 }, [NOCTURNE] = { bags = 6 },
            [BRINWEN] = { bags = 15 }, [DEMETRIUS] = { bags = 30 } } }
    for k, v in pairs(extra or {}) do w[k] = v end
    return w
end

local function kitRows(rows)
    local list = {}
    for _, r in ipairs(rows) do if r.entry.itemID == KIT then list[#list + 1] = r end end
    return list
end

local function byTo(rows, name)
    for _, r in ipairs(rows) do
        if r.verdict == "mail" and type(r.to) == "string" and r.to:match("^(%S+)") == name:match("^(%S+)") then
            return r
        end
    end
end

local function mailUnits(rows)
    local n = 0
    for _, r in ipairs(rows) do if r.verdict == "mail" then n = n + (tonumber(r.sendCount) or 0) end end
    return n
end

--- Every unit of the item that appears in some row: mail rows carry their share,
--- keep rows the units that stay (a whole stack carries its own count).
local function accounted(rows)
    local n = 0
    for _, r in ipairs(rows) do
        if r.verdict == "mail" then n = n + (tonumber(r.sendCount) or 0)
        else n = n + (tonumber(r.units) or tonumber(r.entry.count) or 0) end
    end
    return n
end

-- ----------------------------------------------------------- window plumbing
local created
local function instrument()
    created = {}
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        created[#created + 1] = w
        return w
    end)
end

--- The Fill mail button: the one widget PaintMailButton gave a __count.
local function fillButton()
    for _, w in ipairs(created) do
        if rawget(w, "__count") ~= nil and rawget(w, "label") then return w end
    end
end

-- ------------------------------------------------------------------- cases

local function run(files)
    -- ================================================================== 1
    -- The player's mail override stands. This was QM-021's whole point (the
    -- floor outranked it); the floor is gone, so the override wins again.
    reset()
    do
        local chat = {}
        buildWorld(userWorld(), chat)
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        ns.db.minPerToon = { [KIT] = 20 }
        local okOv = ns.Judge:SetOverride(KIT, "mail", BRINWEN)
        check("[1] the override is written", okOv == true, tostring(okOv))
        local rows = ns.Judge:Verdicts()
        local toB, wrong = byTo(rows, BRINWEN), 0
        for _, r in ipairs(kitRows(rows)) do
            if r.verdict ~= "mail" or not (r.to and r.to:match("^(%S+)") == BRINWEN:match("^(%S+)")) then
                wrong = wrong + 1
            end
        end
        check("[1] every kit row goes to the PLAYER's target", toB ~= nil and wrong == 0,
            ("rows=%d wrong=%d row=%s"):format(#kitRows(rows), wrong, toB and tostring(toB.to)))
        check("[1] ...with the player's own reason, never a floor's",
            toB ~= nil and has(tostring(toB.reason), "You set this")
            and not has(tostring(toB.reason), "Everyone needs"),
            toB and tostring(toB.reason))
        check("[1] no row is kept for a floor", (function()
            for _, r in ipairs(kitRows(rows)) do
                if r.floor ~= nil or r.keepCount ~= nil or r.parts ~= nil then return false end
            end
            return true
        end)())
    end

    -- ================================================================== 2
    -- The cap pass still refuses to touch a row the player classified: it counts
    -- it as skipped and leaves its verdict, reason and destination alone.
    reset()
    do
        local chat = {}
        buildWorld(userWorld(), chat)
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        ns.db.minPerToon = { [KIT] = 20 }
        -- A cap makes the pass do work; the override row must still be left alone.
        ns.db.keepCounts = { [KIT] = 20 }
        ns.Judge:SetOverride(KIT, "mail", BRINWEN)
        local rows = ns.Judge:Verdicts()
        check("[2] the override rows are counted as skipped", ns.Judge:SkipCount() >= 1,
            tostring(ns.Judge:SkipCount()))
        local toB = byTo(rows, BRINWEN)
        check("[2] ...and the cap did not re-route them", toB ~= nil
            and has(tostring(toB.reason), "You set this")
            and not has(tostring(toB.reason), "Keep "), toB and tostring(toB.reason))
    end

    -- ================================================================== 3
    -- The sentence that used to announce the precedence is gone from the chat.
    reset()
    do
        local chat = {}
        buildWorld(userWorld(), chat)
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        ns.db.minPerToon = { [KIT] = 20 }
        ns.Judge:SetOverride(KIT, "mail", BRINWEN)
        ns.Judge:Verdicts()
        check("[3] nothing says the override yields to a floor",
            not has(table.concat(chat, "\n"), "override yields"),
            table.concat(chat, " / "))
        check("[3] ...and nothing says \"Everyone needs\"",
            not has(table.concat(chat, " / "), "Everyone needs"))
    end

    -- ================================================================== 4
    -- A save that still carries minPerToon sends NOTHING by itself: with no
    -- override the kit rows keep the ordinary route.
    reset()
    do
        local chat = {}
        buildWorld(userWorld(), chat)
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        ns.db.minPerToon = { [KIT] = 20 }
        local rows = ns.Judge:Verdicts()
        check("[4] no floor row: nothing becomes mail", #kitRows(rows) > 0
            and mailUnits(rows) == 0,
            ("rows=%d mailUnits=%s"):format(#kitRows(rows), tostring(mailUnits(rows))))
        check("[4] ...and no row names a floor", (function()
            for _, r in ipairs(kitRows(rows)) do
                if has(tostring(r.reason), "Everyone needs") or r.floor ~= nil then return false end
            end
            return true
        end)())
    end

    -- ================================================================== 5
    -- DeliveryTo still answers for a mail row (Fill's route is untouched).
    reset()
    do
        local chat = {}
        buildWorld(userWorld(), chat)
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Amelia" }
        ns.Judge:SetOverride(KIT, "mail", BRINWEN)
        local rows = ns.Judge:Verdicts()
        local to, items = ns.Judge:FirstDeliveryFrom(rows)
        check("[5] Fill still finds the override's rows", to ~= nil and type(items) == "table"
            and #items > 0, tostring(to))
        check("[5] ...under the toon the player named", to ~= nil
            and to:match("^(%S+)") == BRINWEN:match("^(%S+)"), tostring(to))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm021 failures: " .. failures) end
end

_G.RUN = run
