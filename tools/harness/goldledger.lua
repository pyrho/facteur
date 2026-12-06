-- goldledger.lua -- QM-067 evidence: Facteur owns the purse ledger.
-- Run AFTER harness.lua (strict widget/API stub); it replaces RUN, so it runs
-- alone:
--
--   node run.js <addonDir> harness.lua goldledger.lua
--
-- The decision this pins (player, 2026-12-01): "Maybe we should drop the
-- Syndicator dependency entirely and keep track of everything within Facteur."
-- No seed, no `pursesSeeded`, no `src = "seed"` -- the ledger is filled ONLY by
-- live reads of the character being played.
--
-- Blocks:
--   [1] the ledger: ns.db.purses[key] = { name, copper, at, src }, keyed by the
--       first word (a surname is the same toon), written only by GetMoney; an
--       unreadable purse writes NOTHING (never a 0) and a toon never played is
--       absent, not zero.
--   [2] acceptance 1: fresh db, Syndicator installed with three toons and never
--       consulted -> the page says `no readings yet`, and logging in as Brinwen
--       with 17g 28s adds exactly ONE live entry whose total is 17g 28s.
--   [3] acceptance 2: a second character is a second entry, total = their sum,
--       and no alt is invented from anyone else's data.
--   [4] the triggers: the sample tick, PLAYER_MONEY and a plain snapshot all
--       refresh the live purse, and the sampled row is the ledger's sum.
--   [5] acceptance 7: a 3-day-old reading says `as of 3d ago`, the character
--       being played says `live`, and the age formatter is 3d/5h/12m/40s.
--   [6] acceptance 5: Syndicator absent entirely -> the addon loads, the page
--       works, nothing reaches for a missing API (missing-api calls stays 0),
--       and the item hints degrade to "off" instead of throwing.
--   [7] acceptance 6: the item/inventory hints still answer through Syndicator
--       (Synd.Held / Synd.Short) while gold still comes from the ledger only.
--   [8] acceptance 4: a history row written by an earlier build keeps its
--       per-character split, so the old hours still stack.
--   [9] acceptance 3 + wiring: the gold module never names Syndicator's gold
--       readers, no shipped file does, and the toc still ships Gold once.

unpack = unpack or table.unpack

local out = print
local failures, passes = 0, 0
local function check(name, cond, detail)
    if cond then
        passes = passes + 1
        out("PASS  " .. name)
    else
        failures = failures + 1
        out("FAIL  " .. name .. (detail and (" :: " .. tostring(detail)) or ""))
    end
end

local function has(text, needle)
    return type(text) == "string" and text:find(needle, 1, true) ~= nil
end

local function hasAny(list, needle)
    for _, text in ipairs(type(list) == "table" and list or {}) do
        if type(text) == "string" and text:find(needle, 1, true) then return true end
    end
    return false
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

local frames = {}

local function wrapWidget(w)
    if rawget(w, "__qmWrapped") then return w end
    rawset(w, "__qmWrapped", true)
    local ct = w.CreateTexture
    w.CreateTexture = function(self, ...)
        local t = ct(self, ...)
        t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
        t.SetColorTexture = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
        t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        t.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
        t.ClearAllPoints = function(s) rawset(s, "__pt", nil) end
        return t
    end
    local cfs = w.CreateFontString
    w.CreateFontString = function(self, ...)
        local fs = cfs(self, ...)
        fs.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
        fs.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
        fs.ClearAllPoints = function(s) rawset(s, "__pt", nil) end
        return fs
    end
    w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
    w.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
    return w
end

local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = wrapWidget(base(kind, name, parent, template))
        frames[#frames + 1] = w
        return w
    end)
    wrapWidget(_G.GameTooltip)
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

local DAY, HOUR, MIN = 86400, 3600, 60
local T0 = math.floor(1796000000 / HOUR) * HOUR      -- an hour boundary
local clock = T0
local purse = 0
local me = "Brinwen"
local chat = {}

--- A fresh addon with a live purse the client can answer.
--- opts.purse / opts.me set the character being played; opts.syndicator plants
--- the real addon's read-only API (only the item hints may touch it); with no
--- opts.syndicator the client has no Syndicator at all.
local function world(files, opts)
    opts = opts or {}
    reset()
    frames = {}
    clock = opts.clock or T0
    purse = opts.purse or 0
    me = opts.me or "Brinwen"
    chat = {}
    instrument()
    override("time", function() return clock end)
    override("date", function(_, t) return "stamp@" .. tostring(t) end)
    override("GetMoney", function() return purse end)
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = t end })
    override("UnitName", function(unit)
        if unit == "player" then return me, "Stonecursed" end
        return nil
    end)
    if opts.syndicator then
        local data = { Characters = {} }
        for fullName, money in pairs(opts.syndicator) do
            data.Characters[fullName] = { money = money }
        end
        override("SYNDICATOR_DATA", data)
        override("Syndicator", { API = {
            GetAllCharacters = function()
                local list = {}
                for k in pairs(data.Characters) do list[#list + 1] = k end
                table.sort(list)
                return list
            end,
            GetByCharacterFullName = function(n) return data.Characters[n] end,
        } })
    else
        override("Syndicator", nil)
    end
    local ns = loadFresh(files)
    return ns
end

--- Deliver a client event the way the client does (the gold module's own
--- boot frame is the only listener that matters here).
local function fire(ns, event)
    local boot = ns.GoldGraph and ns.GoldGraph.boot
    if not (boot and boot.__scripts and boot.__scripts.OnEvent) then return false end
    return boot.__scripts.OnEvent(boot, event)
end

-- ------------------------------------------------------------------- readers
local function texts(frame, acc)
    acc = acc or {}
    for _, kid in ipairs(rawget(frame or {}, "__children") or {}) do
        if rawget(kid, "__kind") == "FontString" then
            acc[#acc + 1] = { fs = kid, text = kid:GetText() }
        end
        texts(kid, acc)
    end
    return acc
end

local function findText(frame, needle)
    for _, t in ipairs(texts(frame)) do
        if type(t.text) == "string" and t.text:find(needle, 1, true) then return t.fs, t.text end
    end
end

--- Every SHOWN string of the details section, as plain text.
local function detTexts()
    local list = {}
    for _, t in ipairs(texts(_G.FacteurGoldDetail)) do
        if type(t.text) == "string" and t.text ~= "" and rawget(t.fs, "__shown") ~= false then
            list[#list + 1] = t.text
        end
    end
    return list
end

local function page() return _G.FacteurGoldGraph end

local function ledger(ns) return type(ns.db) == "table" and ns.db.purses or nil end

local function purseCount(ns)
    local n = 0
    for _ in pairs(ledger(ns) or {}) do n = n + 1 end
    return n
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ================================================ [1] the ledger's rules
    do
        local ns = world(files, { purse = 172800, me = "Brinwen" })
        local G = ns.Gold
        check("[1] a fresh account has no purse ledger at all", ns.db.purses == nil)

        G.PurseRead(clock)
        local snap = G.Snapshot()
        local book = ledger(ns)
        check("[1] the snapshot reads the purse and writes ONE live entry",
            purseCount(ns) == 1 and book.brinwen ~= nil
            and book.brinwen.copper == 172800 and book.brinwen.src == "live"
            and book.brinwen.at == clock and book.brinwen.name == "Brinwen",
            tostring(book.brinwen and book.brinwen.copper))
        check("[1] ...keyed by the FIRST WORD, so a surname is the same toon",
            book["brinwen stonecursed"] == nil and book.brinwen.name == "Brinwen")
        check("[1] ...and the snapshot reports it as the whole account",
            snap.ok == true and snap.source == "ledger" and snap.total == 172800
            and snap.chars == 1 and snap.rows[1].live == true,
            tostring(snap.source) .. "/" .. tostring(snap.total))

        -- an unreadable purse writes NOTHING, never a zero entry
        local before = purseCount(ns)
        override("GetMoney", function() return nil end)
        G.PurseRead(clock + 60)
        local none = G.Snapshot()
        check("[1] an unreadable purse writes nothing into the ledger (never a 0)",
            purseCount(ns) == before and none.total == 172800
            and none.rows[1].live == false, purseCount(ns))
        override("GetMoney", function() return purse end)

        -- a character this account has never played is ABSENT, not zero
        local other = world(files, { purse = 0, me = "Nocturne" })
        other.Gold.PurseRead(clock)
        local snap2 = other.Gold.Snapshot()
        check("[1] a toon that has never been read is absent, not a zero row",
            purseCount(other) == 1 and ledger(other).nocturne ~= nil
            and snap2.chars == 1 and snap2.per["Brinwen"] == nil,
            tostring(snap2.chars))
        check("[1] Gold.Purse / Gold.Purses / Gold.PurseTotal agree with the ledger",
            other.Gold.Purse("Nocturne").copper == 0 and #other.Gold.Purses() == 1
            and other.Gold.PurseTotal() == 0 and other.Gold.Purse("Nobody") == nil)
    end

    -- ============================== [2] acceptance 1: no readings, then 17g 28s
    do
        -- Syndicator INSTALLED with three toons, and never consulted for gold
        local ns = world(files, { purse = 172800, me = "Brinwen", syndicator = {
            ["Amelia-Forever"] = 4000000, ["Brigid-Forever"] = 5000000,
            ["Nocturne-Forever"] = 41100,
        } })
        ns.Tabs.Show("gold")
        local msg, msgText = findText(page(), ns.GoldGraph.NO_READINGS_TEXT)
        check("[2] fresh db: the gold page says 'no readings yet', not an error",
            msg ~= nil and msgText:find("no readings yet", 1, true) ~= nil
            and findText(page(), "error") == nil, tostring(msgText))
        check("[2] ...and no character from Syndicator is invented",
            purseCount(ns) == 0 and ns.Gold.Snapshot().chars == 0, purseCount(ns))

        -- log in as Brinwen with 17g 28s
        fire(ns, "PLAYER_LOGIN")
        local book = ledger(ns)
        check("[2] PLAYER_LOGIN adds exactly one entry: live, 17g 28s, at this hour",
            purseCount(ns) == 1 and book.brinwen.copper == 172800
            and book.brinwen.src == "live" and book.brinwen.at == clock,
            purseCount(ns))
        check("[2] ...and the account total is 17g 28s, not Syndicator's 9,000g",
            ns.Gold.Snapshot().total == 172800, ns.Gold.Snapshot().total)
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        check("[2] ...the page shows her row as live, with the total",
            findText(page(), "17g 28s") ~= nil
            and hasAny(detTexts(), "Brinwen") and hasAny(detTexts(), "live"),
            tostring(findText(page(), "17g 28s")))
    end

    -- ============================ [3] acceptance 2: a second character, summed
    do
        local ns = world(files, { purse = 172800, me = "Brinwen" })
        fire(ns, "PLAYER_LOGIN")
        clock = clock + HOUR
        me, purse = "Nocturne", 1479
        fire(ns, "PLAYER_LOGIN")
        local book = ledger(ns)
        check("[3] a second character adds a second entry, not a replacement",
            purseCount(ns) == 2 and book.brinwen.copper == 172800
            and book.nocturne.copper == 1479, purseCount(ns))
        check("[3] ...and the account total is their sum",
            ns.Gold.Snapshot().total == 172800 + 1479, ns.Gold.Snapshot().total)
        check("[3] ...no alt is invented from any other addon's data",
            book.amelia == nil and book.brigid == nil, purseCount(ns))
    end

    -- ==================================== [4] the triggers that refresh it
    do
        local ns = world(files, { purse = 100000, me = "Brinwen" })
        local G = ns.Gold
        clock = T0
        local row = G.Sample(clock)
        check("[4] the sampling tick writes the live purse and samples it",
            row ~= nil and ledger(ns).brinwen.copper == 100000 and row.total == 100000
            and row.per["Brinwen"] == 100000 and row.source == "ledger",
            tostring(row and row.source))

        clock = clock + 20 * MIN
        purse = 40000
        fire(ns, "PLAYER_MONEY")
        check("[4] PLAYER_MONEY follows the purse into the ledger",
            ledger(ns).brinwen.copper == 40000 and ledger(ns).brinwen.at == clock,
            tostring(ledger(ns).brinwen.copper))
        check("[4] ...and the newest sample's total is the new purse",
            ns.db.goldHistory[#ns.db.goldHistory].total == 40000,
            ns.db.goldHistory[#ns.db.goldHistory].total)

        -- a plain snapshot is a PURE read: it never invents or refreshes a
        -- reading, so the ledger keeps the last trigger's value
        clock = clock + 5 * MIN
        purse = 25000
        local snap = G.Snapshot()
        check("[4] a plain snapshot is a pure read (the ledger keeps its last reading)",
            snap.total == 40000 and ledger(ns).brinwen.at ~= clock, snap.total)
        -- ...and the sample tick is what refreshes it, before its rate gate
        G.Sample(clock)
        check("[4] ...the sample tick refreshes the purse even when the row is rate-limited",
            ledger(ns).brinwen.copper == 25000 and ledger(ns).brinwen.at == clock,
            tostring(ledger(ns).brinwen.copper))
    end

    -- ==================================== [5] acceptance 7: the age is honest
    do
        local ns = world(files, { purse = 500000, me = "Brinwen" })
        clock = T0
        ns.db.purses = {
            brinwen = { name = "Brinwen", copper = 500000, at = T0, src = "live" },
            amelia = { name = "Amelia", copper = 3801, at = T0 - 3 * DAY, src = "live" },
        }
        ns.db.goldHistory = {
            { t = T0 - HOUR, total = 503801, chars = 2, known = 503801,
              per = { Brinwen = 500000, Amelia = 3801 }, source = "ledger" },
        }
        -- the toon you are on was read this session; Amelia's entry is an old one
        ns.Gold.PurseRead(T0)
        ns.Tabs.Show("gold")
        local det = detTexts()
        -- QM-114 re-pin: the age column is a BARE token (`3d`); "as of ... ago"
        -- lives only in the row's tooltip.
        local exact3d = false
        for _, t in ipairs(det) do if t == "3d" then exact3d = true end end
        check("[5] a 3-day-old reading says a bare '3d' (no 'as of', no 'ago')",
            exact3d and not hasAny(det, "as of ") and not hasAny(det, " ago"), table.concat(det, " | "))
        check("[5] ...and the character being played says 'live' (no age at all)",
            hasAny(det, "live") and not (function()
                for _, t in ipairs(det) do if t == "0s" then return true end end
            end)())
        check("[5] the age formatter: 3d / 5h / 12m / 40s",
            ns.Gold.Age(3 * DAY) == "3d" and ns.Gold.Age(5 * HOUR) == "5h"
            and ns.Gold.Age(12 * MIN) == "12m" and ns.Gold.Age(40) == "40s",
            tostring(ns.Gold.Age(3 * DAY)) .. "/" .. tostring(ns.Gold.Age(5 * HOUR)))
    end

    -- ============================ [6] acceptance 5: Syndicator absent entirely
    do
        local ns = world(files, { purse = 9000000, me = "Brinwen" })
        local stats = ns.CallStats()
        local before = tonumber(stats.missing) or 0
        check("[6] the addon loads with no Syndicator at all", type(ns.Gold) == "table")
        fire(ns, "PLAYER_LOGIN")
        ns.Tabs.Show("gold")
        check("[6] ...the gold page works: one live reading, no error",
            ns.GoldGraph.Info().source == "ledger"
            and findText(page(), "900g") ~= nil, tostring(ns.GoldGraph.Info().source))
        check("[6] ...and nothing reached for a missing API (missing-api calls stays 0)",
            (tonumber(stats.missing) or 0) - before == 0,
            (tonumber(stats.missing) or 0) - before)
        check("[6] the item hints degrade to 'off' instead of throwing",
            ns.Synd.Available() == false
            and select(2, ns.Synd.Short(2589, 20)) == "syndicator off")

        local ns2 = world(files, { purse = 9000000, me = "Brinwen" })
        local stats2 = ns2.CallStats()
        local before2 = tonumber(stats2.missing) or 0
        override("GetMoney", function() return nil end)
        ns2.Tabs.Show("gold")
        check("[6] ...and with no readings and no purse it still says 'no readings yet', no throw",
            ns2.GoldGraph.Info().source == "off"
            and findText(page(), ns2.GoldGraph.NO_READINGS_TEXT) ~= nil,
            tostring(ns2.GoldGraph.Info().source))
        check("[6] ...with no missing-API calls behind it either",
            (tonumber(stats2.missing) or 0) - before2 == 0,
            (tonumber(stats2.missing) or 0) - before2)
    end

    -- ====================== [7] acceptance 6: the item hints still use Syndicator
    do
        local ns = world(files, { purse = 100, me = "Brinwen",
            syndicator = { ["Amelia-Forever"] = 4000000 } })
        fire(ns, "PLAYER_LOGIN")     -- the gold page's own account, read live
        local api = _G.Syndicator.API
        api.GetInventoryInfoByItemID = function(id)
            if tonumber(id) ~= 2589 then return nil end
            return { characters = {
                { character = "Amelia", bags = 2, bank = 1, mail = 0 },
                { character = "Brinwen", bags = 0, bank = 0, mail = 0 },
            } }
        end
        ns.db.known = { Amelia = true }
        check("[7] the item hint still answers through Syndicator",
            ns.Synd.Held("Amelia", 2589) == 3, tostring(ns.Synd.Held("Amelia", 2589)))
        local short = ns.Synd.Short(2589, 4)
        check("[7] ...and the shortfall roster still runs (that feature is untouched)",
            type(short) == "table" and #short >= 1 and short[1].held == 3,
            type(short) == "table" and #short or tostring(short))
        local snap = ns.Gold.Snapshot()
        check("[7] ...while gold still comes from the ledger only",
            snap.total == 100 and snap.per["Amelia"] == nil and purseCount(ns) == 1,
            snap.total .. "/" .. table.concat((function()
                local keys = {}
                for k in pairs(snap.per) do keys[#keys + 1] = k end
                return keys
            end)(), ","))
    end

    -- ===================== [8] acceptance 4: history keeps its per-character split
    do
        local ns = world(files, { purse = 100, me = "Brinwen" })
        local G = ns.Gold
        ns.db.goldHistory = {
            { t = T0 - 2 * HOUR, total = 500000, chars = 2, known = 500000,
              per = { Brinwen = 400000, Amelia = 100000 }, source = "ledger" },
            { t = T0 - HOUR, total = 510000, chars = 2, known = 510000,
              per = { Brinwen = 410000, Amelia = 100000 }, source = "ledger" },
        }
        local buckets = G.Bucket(ns.db.goldHistory, 2)
        check("[8] a row written by an earlier build keeps its per-character split",
            #buckets == 2 and buckets[1].per ~= nil and buckets[1].per["Amelia"] == 100000
            and buckets[2].per["Brinwen"] == 410000, #buckets)
        local stack = ns.GoldGraph.Stack(buckets[1], 120)
        check("[8] ...so the old hour still stacks two bands, not one neutral bar",
            #stack == 2 and stack[1].name ~= nil, #stack)
        check("[8] ...and nothing rewrote the saved row",
            ns.db.goldHistory[1].per["Amelia"] == 100000
            and ns.db.goldHistory[1].total == 500000)
    end

    -- ================================ [9] acceptance 3 + the shipping wiring
    do
        local function srcText(name)
            for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
                if f.name == name then return f.code end
            end
        end
        local gold = srcText("Logic/Gold.lua") or ""
        check("[9] the gold module never names Syndicator's gold readers",
            not has(gold, "GetByCharacterFullName") and not has(gold, "GetAllCharacters"),
            "found a Syndicator gold read")
        check("[9] ...and keeps the ledger in the save (db.purses)",
            has(gold, "db.purses") and has(gold, "PurseRead"))
        local byName = false
        local whereName = {}
        for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
            if f.code:find("GetByCharacterFullName", 1, true) then
                byName = true
                whereName[#whereName + 1] = f.name
            end
        end
        -- QM-125 re-pin: the item-hint module reads a character record to
        -- enumerate the items it HOLDS (the market recorder's watchlist). The
        -- gold read is still gone: no other file may do it.
        check("[9] only the item-hint module reads a character record (items, never a purse)",
            byName and #whereName == 1 and whereName[1] == "Logic/Syndicator.lua",
            table.concat(whereName, ","))
        local toc = srcText("Facteur.toc") or ""
        local _, once = toc:gsub("Logic\\Credits%.lua", "")
        check("[9] the toc still ships Gold before Credits, once each",
            once == 1 and (toc:find("Logic\\Gold%.lua") or 0) < (toc:find("Logic\\Credits%.lua") or 0),
            tostring(once))
    end

    out(("%d passed, %d failure(s)"):format(passes, failures))
    return failures
end

RUN = run
