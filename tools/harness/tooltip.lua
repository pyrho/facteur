-- tooltip.lua -- QM-049 evidence: the addon's block on an item tooltip.
-- Run AFTER harness.lua (strict widget/API stub): it replaces RUN, so it runs
-- alone:
--
--   node run.js <addonDir> harness.lua tooltip.lua
--
-- Blocks:
--   [1] the setting: absent means ON, only false disables, Set() writes the
--       shape a fresh save has, a reload reads it back both ways.
--   [2] the hook: TooltipDataProcessor's ITEM post-call, registered once; a
--       client without it is a named state, not an error.
--   [3] the block through the PLAYER path (the registered callback): keep
--       override, mail override, auction-on-alt, quest item, a floored item --
--       the four-line ceiling, the accent header, one block after three fires,
--       a rebuilt tooltip appending once, and no verdict work for a cached row.
--   [4] no decision: header + one dim line, never an empty header; a non-item
--       tooltip draws nothing.
--   [5] OFF means zero work; ON never reads a bag slot (Judge.last rows only).
--   [6] the settings switch: the square toggle, both directions live, the .53
--       hint, and a direct db write repainted by RefreshPage.
--   [7] /fac debug reports the state and the hook.
--   [8] one name constant: the tooltip file carries no display-name literal.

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

local function countText(text, needle)
    local n, pos = 0, 1
    while type(text) == "string" do
        local a, b = text:find(needle, pos, true)
        if not a then break end
        n = n + 1
        pos = b + 1
    end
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
    for k in pairs(_G) do
        if tostring(k):match("^TooltipProbe") or tostring(k):match("^TipB") then _G[k] = nil end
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

-- The hook the addon registers is captured here; a suite has no dispatcher.
local hook, hookCalls = nil, 0
local function plantProcessor()
    hook, hookCalls = nil, 0
    _G.TooltipDataProcessor = {
        AddTooltipPostCall = function(kind, fn)
            hookCalls = hookCalls + 1
            hook = { kind = kind, fn = fn }
        end,
    }
    _G.Enum = { TooltipDataType = { Item = 0, Spell = 1 } }
end

-- id -> item. The linen stack is 26 units so a floor of 20 leaves a 6-unit
-- surplus for the roster -- the card's floor line comes from a real allocation.
local ITEMS = {
    [2318] = { name = "Light Leather", classID = 7, sub = 6, ilvl = 1, q = 1, sell = 2 },
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 26 },
    [1234] = { name = "Quest MacGuffin", classID = 12, sub = 0, ilvl = 1, q = 1, sell = 0 },
    [4444] = { name = "Copper Band", classID = 4, sub = 0, ilvl = 15, q = 1, sell = 5,
        equip = "INVTYPE_FINGER" },
    -- cached but never in a bag: the single-item evaluation path
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
}

local function linkOf(id)
    return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
end

--- The bag world: 2318 keep-override, 2589 floored, 1234 quest, 4444 auction.
local function installWorld()
    local reads = { info = 0 }
    local BAGS = { [0] = { 2318, 2589, 1234, 4444 } }
    override("C_Container", {
        GetContainerNumSlots = function(bag) return #(BAGS[bag] or {}) end,
        GetContainerItemLink = function(bag, slot)
            local id = (BAGS[bag] or {})[slot]
            return id and linkOf(id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            reads.info = reads.info + 1
            local id = (BAGS[bag] or {})[slot]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.stack or 1, quality = it.q,
                isBound = false, hasNoValue = it.sell == 0,
                questID = (it.classID == 12) and 1 or nil }
        end,
        PickupContainerItem = function() return nil end,
    })
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, linkOf(id), it.q, it.ilvl, 1, "x", "x", it.stack or 1,
            it.equip or "", "icon", it.sell, it.classID, it.sub, it.bind or 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", it.equip or "", "icon", it.classID, it.sub
    end)
    override("UnitName", function() return "Amelia", nil end)
    override("UnitClass", function() return "Paladin", "PALADIN" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
    return reads
end

--- Syndicator, the floor's shortfall source. Nocturne holds 6, Brinwen 15; the
--- bank alt holds the floor, so only the two are short (the toon you are on and
--- the bank alt never enter the roster).
local function installSyndicator()
    override("Syndicator", {
        API = {
            IsReady = function() return true end,
            GetAllCharacters = function()
                return { "Nocturne-Shadowglide", "Brinwen-Stonecursed", "Coppergate-Amalgam" }
            end,
            GetInventoryInfoByItemID = function()
                return { characters = {
                    { character = "Nocturne", bags = 6, bank = 0, mail = 0 },
                    { character = "Brinwen", bags = 15, bank = 0, mail = 0 },
                    { character = "Coppergate", bags = 20, bank = 0, mail = 0 },
                } }
            end,
        },
    })
end

-- --------------------------------------------------------------- instrument
-- The stub keeps no fontstring text/colour, and the tooltip is ours anyway: a
-- fake tooltip records what the addon draws, the way the client's fontstrings
-- would (_G<name>TextLeft<i>), so the "rewritten, not appended" path is real.
local function FakeTip(name)
    local tip = { lines = {}, colours = {}, name = name }
    function tip:GetName() return self.name end
    function tip:GetItem() return self.item, self.link end
    function tip:NumLines() return #self.lines end
    function tip:AddLine(text, r, g, b)
        local n = #self.lines + 1
        self.lines[n] = text
        self.colours[n] = { r, g, b }
        local fs = { __text = text, __col = { r, g, b }, __hidden = false }
        function fs:GetText() return self.__text end
        function fs:SetText(t) self.__text = t; self.__hidden = false end
        function fs:SetTextColor(rr, gg, bb) self.__col = { rr, gg, bb } end
        function fs:Show() self.__hidden = false end
        function fs:Hide() self.__hidden = true end
        _G[self:GetName() .. "TextLeft" .. n] = fs
        return fs
    end
    return tip
end

--- The tooltip's lines as the client would read them (fontstrings first).
local function tipTexts(tip)
    local texts = {}
    for i = 1, tip:NumLines() do
        local fs = _G[tip.name .. "TextLeft" .. i]
        texts[#texts + 1] = fs and fs:GetText() or ""
    end
    return texts
end

local function tipColours(tip)
    local cols = {}
    for i = 1, tip:NumLines() do
        local fs = _G[tip.name .. "TextLeft" .. i]
        cols[#cols + 1] = fs and fs.__col or {}
    end
    return cols
end

local function join(list, sep)
    return table.concat(list, sep or " | ")
end

local function near(a, b)
    return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 0.001
end

local function sameColour(col, r, g, b)
    return type(col) == "table" and near(col[1], r) and near(col[2], g) and near(col[3], b)
end

--- Wrap CreateFrame so the settings page's fontstrings record the colour they
--- are painted with (ns.PaintText -> SetTextColor).
local function instrumentFonts()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        local cfs = w.CreateFontString
        w.CreateFontString = function(self, ...)
            local fs = cfs(self, ...)
            fs.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
            return fs
        end
        return w
    end)
end

-- ============================================ market fixtures (QM-128)
-- The market block reads Logic/Market.lua's STORED scans, so these fixtures
-- build them the way the recorder does: a replicate list the client grows, a
-- 4 s stable count, then a sliced read and ONE commit. Same stub as
-- tools/harness/market.lua (the suite that owns that path); the only thing
-- seeded by hand is the sticky `market.watch` map, because that IS the
-- recorder's storage for "which items get a ladder".
local NOW = 2000000000
local TIMERS = {}

local function installMarketClock()
    override("time", function() return NOW end)
    override("debugprofilestop", function() return 0 end)
    override("C_Timer", {
        After = function(delay, fn) TIMERS[#TIMERS + 1] = { d = delay, fn = fn } end,
    })
end

local function flushTimers()
    local ran = 0
    while #TIMERS > 0 and ran < 100000 do
        local t = table.remove(TIMERS, 1)
        ran = ran + 1
        t.fn()
    end
    return ran
end

local function fireEvent(event, arg)
    local f = rawget(_G, "FacteurMarketFrame")
    local script = f and f.__scripts and f.__scripts.OnEvent
    if type(script) == "function" then script(f, event, arg) end
end

--- The client's replicate table over a mutable fixture. `api.fix` is swapped
--- per scan, so the same stubs serve the whole block.
local function installAH()
    local api = { called = 0, byClient = false, owned = {},
        fix = { count = 0, lot = function() return nil end } }
    local function info(i)
        local a = api.fix.lot(i)
        if not a then return nil end
        return a.name or ("item" .. tostring(a.itemID)), "tex", a.count, 1, true, 1, "1",
            100, 5, a.buyout, 0, nil, nil, a.owner,
            a.owner and (a.owner .. "-Full") or nil, nil, a.itemID, true
    end
    override("C_AuctionHouse", {
        GetNumReplicateItems = function() return api.fix.count end,
        GetReplicateItemInfo = info,
        GetReplicateItemTimeLeft = function(i)
            local a = api.fix.lot(i)
            return a and a.band or nil
        end,
        GetOwnedAuctions = function() return api.owned end,
        ReplicateItems = function()
            if not api.byClient then api.called = api.called + 1 end
        end,
    })
    return api
end

--- lot(i) is 0-based, like the client; every fixture lot states its buyout.
local function listFix(lots)
    for i = 1, #lots do
        local a = lots[i]
        if a.buyout == nil and a.unit then a.buyout = a.unit * (tonumber(a.count) or 1) end
    end
    local fix = { lots = lots, count = #lots }
    function fix.lot(i) return lots[i + 1] end
    return fix
end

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

--- One world: the AH stubs, the clock/timer, the saved table, the addon.
--- `recorder`/`markettip` are the two gates; a missing flag is OFF.
local function marketWorld(opts)
    opts = opts or {}
    reset()
    plantProcessor()
    installMarketClock()
    local api = installAH()
    installHook()
    override("issecretvalue", function() return false end)
    override("print", function() end)
    override("UnitFactionGroup", function() return "Alliance" end)
    override("UnitName", function() return "Amelia", nil end)
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 1000 end })
    local db = { flags = { recorder = opts.recorder == true, markettip = opts.markettip == true } }
    if opts.watch then
        db.market = { v = 1, houses = {}, watch = {} }
        for _, id in ipairs(opts.watch) do db.market.watch[id] = NOW end
    end
    _G.FacteurDB = db
    local ns = loadFresh(opts.files or FILES)
    if opts.recorder == true then fireEvent("ADDON_LOADED", "Facteur") end
    return ns, api, db
end

--- The client delivers one full scan: the AH is open, the replicate list
--- updates, and 4 s later the recorder reads it. `NOW` moves first, so the
--- recorder's 10-minute "too soon" gate is never what a fixture is testing.
local function deliver(api, lots, step)
    NOW = NOW + (step or 3600)
    api.fix = listFix(lots)
    fireEvent("AUCTION_HOUSE_SHOW")
    fireEvent("REPLICATE_ITEM_LIST_UPDATE")
    return flushTimers()
end

--- An INDEPENDENT aggregate: sorted by unit, cumulative units for the median,
--- 5 for the depth-5 price. Deliberately not Tooltip.lua's or Market.lua's code.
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

--- The 1.5x band, ascending -- the ladder's rule, computed here again.
local function expectLadder(lots)
    local sorted = {}
    for i = 1, #lots do sorted[i] = { lots[i].count, lots[i].unit, lots[i].owner, lots[i].mine } end
    table.sort(sorted, function(a, b) return a[2] < b[2] end)
    local cap, result = sorted[1][2] * 1.5, {}
    for i = 1, #sorted do
        if sorted[i][2] > cap or #result >= 40 then break end
        result[#result + 1] = sorted[i]
    end
    return result
end

--- The addon's own money format, recomputed here so a fixture states its
--- expectation in copper and the check reads as text.
local function gold(copper)
    copper = math.floor(copper or 0)
    local g = math.floor(copper / 10000)
    local s = math.floor(copper / 100) % 100
    local c = copper % 100
    if g > 0 then return ("%dg %ds"):format(g, s) end
    if s > 0 then return ("%ds %dc"):format(s, c) end
    return ("%dc"):format(c)
end

local function oneDecimal(v, signed)
    local fmt = signed and "%+.1f" or "%.1f"
    local s = fmt:format(v or 0)
    if s:sub(-2) == ".0" then s = s:sub(1, -3) end
    return s
end

--- A hover through the player path (the registered post-call).
local function hoverId(itemID, tipName)
    local tip = FakeTip(tipName or "TipM")
    local it = ITEMS[itemID]
    tip.item = it and it.name or ("item" .. tostring(itemID))
    tip.link = it and linkOf(itemID)
        or ("|cff9d9d9d|Hitem:%d::::::::::|h[mystery]|h|r"):format(itemID)
    hook.fn(tip)
    return tip
end

-- -------------------------------------------------------------------- RUN
local function run(files)
    FILES = files
    -- ================================================================== [1]
    -- The setting: absent is ON, false is OFF, and the reload reads it back.
    reset()
    plantProcessor()
    local ns = loadFresh(files)
    check("[1] a save with no tooltip key starts enabled (absent = on)",
        ns.Tooltip.Enabled() == true)
    check("[1] Set(false) turns it off", ns.Tooltip.Set(false) == true
        and ns.db.tooltip == false and ns.Tooltip.Enabled() == false)
    ns.Tooltip.Set(true)
    check("[1] Set(true) DELETES the key (nil is the fresh-save shape)",
        ns.db.tooltip == nil and ns.Tooltip.Enabled() == true,
        tostring(ns.db.tooltip))
    ns.db.tooltip = false
    local nsOff = loadFresh(files)
    check("[1] ...and an explicit false survives a reload (off stays off)",
        nsOff.Tooltip.Enabled() == false)
    nsOff.db.tooltip = nil
    local nsOn = loadFresh(files)
    check("[1] ...while a save without the key reloads enabled",
        nsOn.Tooltip.Enabled() == true)

    -- ================================================================== [2]
    reset()
    plantProcessor()
    ns = loadFresh(files)
    check("[2] the item post-call is registered once, for Enum.TooltipDataType.Item",
        hookCalls == 1 and type(hook) == "table" and hook.kind == 0
            and type(hook.fn) == "function", hookCalls .. " calls")
    ns.Tooltip.Register()
    check("[2] Register() again does not add a second hook", hookCalls == 1, hookCalls)
    check("[2] /fac debug says the hook is installed",
        has(ns.Tooltip.State(), "hook=installed"), ns.Tooltip.State())

    reset()
    -- no processor and no Enum: a named state, never a load error
    local nsNoHook = loadFresh(files)
    check("[2] a client without TooltipDataProcessor loads and says so",
        has(nsNoHook.Tooltip.State(), "hook=no TooltipDataProcessor"),
        nsNoHook.Tooltip.State())

    -- ================================================================== [3]
    -- The player path: the scan the window runs, then the registered callback.
    reset()
    plantProcessor()
    instrumentFonts()
    ns = loadFresh(files)
    local reads = installWorld()
    installSyndicator()
    ns.Synd.Invalidate()
    ns.Alts:Set("bank", "Coppergate")
    ns.Judge:SetOverride(2318, "keep")
    ns.Judge:SetOverride(4444, "auction")
    ns.Judge:SetMinimum(2589, 20)
    ns.Judge:Verdicts()

    local function hover(itemID, name)
        local tip = FakeTip(name or "TooltipProbe")
        tip.item = ITEMS[itemID] and ITEMS[itemID].name or nil
        tip.link = "|cff9d9d9d|Hitem:" .. tostring(itemID) .. "::::::::::|h[x]|h|r"
        tip.itemID = itemID
        hook.fn(tip)
        return tip
    end

    -- the accent the header must carry, read from the live skin token
    local accent = ns.Skin.T.accent
    local wantR, wantG, wantB = ns.Shade(accent)

    local tip = hover(2318)
    local texts = tipTexts(tip)
    local cols = tipColours(tip)
    check("[3] keep override: header + decision, nothing else (2 lines)",
        #texts == 2 and texts[1] == ns.DisplayName and texts[2] == "KEEP - You set this",
        join(texts))
    check("[3] the header is drawn in the live accent token",
        sameColour(cols[1], wantR, wantG, wantB), join({ cols[1] and cols[1][1], cols[1] and cols[1][2] }))
    local tr, tg, tb = ns.Shade(ns.Ink("text"))
    check("[3] ...positive control: the decision line is NOT the accent",
        sameColour(cols[2], tr, tg, tb), join({ cols[2] and cols[2][1] }))

    tip = hover(2589)
    check("[3] the floored item: 4 lines and no more (decision, destination, floor)",
        #tipTexts(tip) == 4, #tipTexts(tip))
    texts = tipTexts(tip)
    -- QM-097: 6 to give against 14 + 5 needed -- the decision line says the
    -- floor stays 13 short (it read "(send 6)" alone while the first-come loop
    -- looked like a met floor).
    check("[3] ...the decision names the send amount and the shortfall",
        texts[2] == "MAIL - Everyone needs 20 (13 short of what's needed, send 6)", texts[2])
    check("[3] ...the destination carries the share (-> Nocturne +6)",
        texts[3] == "-> Nocturne +6", texts[3])
    check("[3] ...the floor line names the floor and the shortfall roster",
        texts[4] == "Floor 20 / toon - short: Nocturne +14, Brinwen +5", texts[4])

    tip = hover(1234)
    texts = tipTexts(tip)
    check("[3] a quest item is shown, reason Quest item (the window hides it)",
        #texts == 2 and texts[2] == "KEEP - Quest item", join(texts))

    tip = hover(4444)
    texts = tipTexts(tip)
    check("[3] auction on an alt: the reason already names the bank alt", #texts == 2
        and texts[2] == "AH - You set this -> bank alt", join(texts))
    check("[3] ...so the destination is not said a second time",
        countText(join(texts), "-> bank alt") == 1)

    -- three fires on the same tooltip state: one block, rewritten in place
    local tip3 = FakeTip("TipB")
    tip3.item = ITEMS[2589].name
    tip3.link = linkOf(2589)
    hook.fn(tip3)
    hook.fn(tip3)
    hook.fn(tip3)
    local t3 = tipTexts(tip3)
    check("[3] three fires leave one block (the header once, 4 lines)",
        #t3 == 4 and countText(join(t3), ns.DisplayName) == 1, join(t3))
    check("[3] ...and each line once", countText(join(t3), "Floor 20 / toon") == 1)

    -- a client rebuild wipes the lines and the same callback appends once
    tip3.lines = {}
    for i = 1, 6 do _G[tip3.name .. "TextLeft" .. i] = nil end
    hook.fn(tip3)
    local t4 = tipTexts(tip3)
    check("[3] after a rebuild the block is appended once, not stacked",
        #t4 == 4 and countText(join(t4), ns.DisplayName) == 1, join(t4))

    -- cached-row path: no per-hover verdict
    local verdicts = 0
    local realVerdict = ns.Judge.Verdict
    ns.Judge.Verdict = function(...) verdicts = verdicts + 1; return realVerdict(...) end
    hover(2318)
    ns.Judge.Verdict = realVerdict
    check("[3] a cached row does not re-run the verdict", verdicts == 0, verdicts)

    -- QM-096: a bank alt who holds LESS than the floor is the surplus SINK,
    -- never a recipient -- so the floor line must not name him. Same fixture as
    -- the row hint and /fac debug blocks: bank alt Amelia Bankerson 0, Brinwen
    -- 15 (short 5), Nocturne exactly the floor of 20, Demetrius (you) 0.
    reset()
    plantProcessor()
    instrumentFonts()
    ns = loadFresh(files)
    installWorld()
    override("UnitName", function() return "Demetrius", nil end)
    override("Syndicator", {
        API = {
            IsReady = function() return true end,
            GetAllCharacters = function()
                return { "Amelia Bankerson-Forever-Test", "Brinwen-Forever-Test",
                    "Nocturne-Forever-Test", "Demetrius-Forever-Test" }
            end,
            GetInventoryInfoByItemID = function()
                return { characters = {
                    { character = "Amelia Bankerson", bags = 0, bank = 0, mail = 0 },
                    { character = "Brinwen", bags = 15, bank = 0, mail = 0 },
                    { character = "Nocturne", bags = 20, bank = 0, mail = 0 },
                    { character = "Demetrius", bags = 0, bank = 0, mail = 0 },
                } }
            end,
        },
    })
    ns.Synd.Invalidate()
    ns.Alts:Set("bank", "Amelia Bankerson")
    ns.Judge:SetMinimum(2589, 20)
    ns.Judge:Verdicts()
    local q = hover(2589)
    local qt = tipTexts(q)
    check("[3] QM-096: the floor line names the short toon, not the bank alt",
        qt[#qt] == "Floor 20 / toon - short: Brinwen +5", join(qt))
    check("[3] QM-096: ...the short list carries no bank-alt name",
        not has(qt[#qt] or "", "Amelia"), tostring(qt[#qt]))

    -- ================================================================== [4]
    reset()
    plantProcessor()
    instrumentFonts()
    ns = loadFresh(files)
    installWorld()
    ns.Judge:Verdicts()
    local unknown = FakeTip("TooltipProbe")
    unknown.link = "|cff9d9d9d|Hitem:999999::::::::::|h[Mystery]|h|r"
    hook.fn(unknown)
    texts = tipTexts(unknown)
    check("[4] an uncached item: header + one dim line saying why (2 lines)",
        #texts == 2 and texts[1] == ns.DisplayName
            and texts[2] == "no decision - item not cached yet",
        tostring(#texts) .. " / " .. join(texts))
    local dr, dg, db = ns.Shade(ns.Ink("textDim"))
    check("[4] ...the refusal line is the dim ink",
        sameColour(tipColours(unknown)[2], dr, dg, db))

    local noItem = FakeTip("TooltipProbe")
    noItem.link = nil
    noItem.item = nil
    hook.fn(noItem)
    check("[4] a tooltip with no item link draws nothing (never an empty header)",
        #tipTexts(noItem) == 0)

    -- Re-entry: judging an item that is not in a bag runs the real verdict, and
    -- that can probe Disenchant Buddy, whose hidden tooltip fires this same item
    -- post-call from inside our call. The nested fire must draw nothing (the
    -- busy guard), and the outer block must still land.
    local inner = FakeTip("TipB")
    inner.item = ITEMS[2589].name
    inner.link = linkOf(2589)
    local nested = 0
    local realVerdict4 = ns.Judge.Verdict
    ns.Judge.Verdict = function()
        nested = nested + 1
        if nested == 1 then hook.fn(inner) end
        return "look", "Leave it"
    end
    local outer = FakeTip("TooltipProbe")
    outer.item = ITEMS[2770].name
    outer.link = linkOf(2770)
    hook.fn(outer)
    ns.Judge.Verdict = realVerdict4
    check("[4] a nested fire from our own verdict draws nothing (re-entry guard)",
        nested == 1 and #tipTexts(inner) == 0 and #tipTexts(outer) == 2,
        ("nested=%d inner=%d outer=%d"):format(nested, #tipTexts(inner), #tipTexts(outer)))

    -- ================================================================== [5]
    reset()
    plantProcessor()
    ns = loadFresh(files)
    reads = installWorld()
    ns.Judge:Verdicts()
    ns.db.tooltip = false
    local getItems, entries, verdictsOff, alls, carried = 0, 0, 0, 0, 0
    local realGetItem = nil
    local realEntry, realAll, realCarried = ns.Scan.Entry, ns.Scan.All, ns.Scan.Carried
    local realVerdictOff = ns.Judge.Verdict
    ns.Scan.Entry = function(...) entries = entries + 1; return realEntry(...) end
    ns.Scan.All = function(...) alls = alls + 1; return realAll(...) end
    ns.Scan.Carried = function(...) carried = carried + 1; return realCarried(...) end
    ns.Judge.Verdict = function(...) verdictsOff = verdictsOff + 1; return realVerdictOff(...) end
    local offTip = FakeTip("TooltipProbe")
    offTip.link = linkOf(2589)
    realGetItem = offTip.GetItem
    function offTip:GetItem() getItems = getItems + 1; return realGetItem(self) end
    reads.info = 0
    hook.fn(offTip)
    check("[5] off: no line, no verdict, no cache read, no tooltip call",
        #tipTexts(offTip) == 0 and getItems == 0 and entries == 0
            and verdictsOff == 0 and alls == 0 and carried == 0 and reads.info == 0,
        ("lines=%d get=%d entry=%d verdict=%d all=%d carried=%d bagreads=%d")
            :format(#tipTexts(offTip), getItems, entries, verdictsOff, alls, carried, reads.info))
    check("[5] ...and the counters in /fac debug stayed at zero",
        has(ns.Tooltip.State(), "fires=0 blocks=0"), ns.Tooltip.State())

    ns.db.tooltip = nil
    reads.info, alls, carried, verdictsOff, entries = 0, 0, 0, 0, 0
    local onTip = FakeTip("TooltipProbe")
    onTip.item = ITEMS[2589].name
    onTip.link = linkOf(2589)
    hook.fn(onTip)
    check("[5] on: a hover scans no bag slot (Judge.last is the cache)",
        reads.info == 0 and alls == 0 and carried == 0,
        ("bagreads=%d all=%d carried=%d"):format(reads.info, alls, carried))
    check("[5] ...and draws the block", #tipTexts(onTip) >= 2, #tipTexts(onTip))

    -- ================================================================== [6]
    reset()
    plantProcessor()
    instrumentFonts()
    ns = loadFresh(files)
    installWorld()
    ns.Judge:Verdicts()
    ns.Settings:Build()
    local sw = _G.FacteurTooltipToggle
    check("[6] the settings page carries the Item tooltip switch", sw ~= nil)
    if sw then
        check("[6] the switch starts on and its square is filled",
            sw.on == true and sw.fill ~= nil,
            tostring(sw.on) .. "/" .. tostring(sw.fill and sw.fill.__shown))
        local said = {}
        local realPrint = _G.print
        _G.print = function(...)
            local parts = {}
            for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
            said[#said + 1] = table.concat(parts, " ")
        end
        sw:Click()
        local afterOff = join(said, "\n")
        local offDb, offOn, offFill = ns.db.tooltip, sw.on, sw.fill.__shown
        said = {}
        sw:Click()
        local afterOn = join(said, "\n")
        _G.print = realPrint
        check("[6] click: the setting goes off, the square empties, chat says so",
            offDb == false and offOn == false and offFill == false
                and has(afterOff, "item tooltip: off"),
            tostring(offDb) .. "/" .. tostring(offOn) .. "/"
                .. tostring(offFill) .. " :: " .. afterOff)
        check("[6] click again: on, the key deleted, the square filled",
            ns.db.tooltip == nil and sw.on == true and sw.fill.__shown == true
                and has(afterOn, "item tooltip: on"), afterOn)
        -- a value written elsewhere is picked up by the page's own repaint
        ns.db.tooltip = false
        ns.Settings.RefreshPage()
        check("[6] RefreshPage repaints a value written elsewhere", sw.on == false
            and sw.fill.__shown == false)
        ns.db.tooltip = nil
        ns.Settings.RefreshPage()
        local hint
        for _, kid in ipairs(rawget(_G.FacteurSettings, "__children") or {}) do
            if kid.__kind == "FontString" and kid.__text == "show the decision on item tooltips" then
                hint = kid
            end
        end
        check("[6] the hint explains the switch", hint ~= nil)
        local dim = ns.Ink("textDim")
        check("[6] ...in the .53 grey, not the .41 tag step",
            hint ~= nil and type(hint.__tc) == "table"
                and near(hint.__tc[4], dim[4]) and near(dim[4], 0.53),
            hint and hint.__tc and tostring(hint.__tc[4]))
    end

    -- ================================================================== [7]
    reset()
    plantProcessor()
    ns = loadFresh(files)
    local dump = ns.Debug.Build()
    check("[7] /fac debug has a tooltip section in the dump", has(dump, "tooltip    :"),
        dump:sub(1, 120))
    check("[7] ...it reports the setting, the hook and the counters",
        has(dump, "tooltip    : on hook=installed fires=0 blocks=0"),
        (dump:match("tooltip%s*: [^\n]*") or "?"))
    ns.Tooltip.Set(false)
    local dumpOff = ns.Debug.Build()
    check("[7] ...and says off once the setting is off",
        has(dumpOff, "tooltip    : off hook=installed"), (dumpOff:match("tooltip%s*: [^\n]*") or "?"))

    -- ================================================================== [9]
    -- QM-128 (a): the gate. Both flags must be on; with either off the tooltip
    -- is the block the player already had -- same lines, same order -- and the
    -- market module is never asked a question.
    local LOTS_A = {
        { itemID = 2589, count = 4, unit = 12000, owner = "Maira", band = 1 },
        { itemID = 2589, count = 30, unit = 13500, owner = "Tobias", band = 2 },
        { itemID = 4444, count = 1, unit = 50000, owner = "Deep", band = 3 },
        { itemID = 7777, count = 1, unit = 30000, owner = "Deep", band = 2 },
    }
    local LOTS_B = {
        { itemID = 2589, count = 4, unit = 13000, owner = "Maira", band = 1 },
        { itemID = 2589, count = 30, unit = 14000, owner = "Tobias", band = 2 },
        { itemID = 4444, count = 1, unit = 50000, owner = "Deep", band = 3 },
        { itemID = 7777, count = 1, unit = 30000, owner = "Deep", band = 2 },
    }
    -- scan C is the full fixture: five lots for 2589 inside the 1.5x band plus
    -- one far outside it, one lot the player owns, one the client names nobody.
    -- 7777 is scanned but held by nobody, so it is NOT on the watchlist.
    local LOTS_C = {
        { itemID = 2589, count = 4, unit = 14700, owner = "Tobias", band = 1, mine = 0 },
        { itemID = 2589, count = 30, unit = 15000, owner = "Maira", band = 2, mine = 0 },
        { itemID = 2589, count = 5, unit = 15200, owner = "Amelia", band = 3, mine = 1 },
        { itemID = 2589, count = 1, unit = 18000, owner = nil, band = 1, mine = 0 },
        { itemID = 2589, count = 1, unit = 90000, owner = "Tobias", band = 4, mine = 0 },
        { itemID = 4444, count = 1, unit = 50000, owner = "Deep", band = 3, mine = 0 },
        { itemID = 7777, count = 1, unit = 30000, owner = "Deep", band = 2, mine = 0 },
    }

    local nsM, apiM, dbM = marketWorld({ recorder = true, markettip = false, watch = { 2589 } })
    deliver(apiM, LOTS_A)
    deliver(apiM, LOTS_B)
    deliver(apiM, LOTS_C)
    check("[9] the fixture built three stored scans through the recorder's own path",
        #nsM.Market.Scans("gm1000-Alliance") == 3, #nsM.Market.Scans("gm1000-Alliance"))

    local mCalls = 0
    local function countM(name)
        local real = nsM.Market[name]
        nsM.Market[name] = function(...) mCalls = mCalls + 1; return real(...) end
    end
    for _, name in ipairs({ "Enabled", "Series", "Scans", "Ladder", "Stats", "Posts" }) do
        countM(name)
    end

    mCalls = 0
    local offTip = hoverId(2589, "TipOff")
    local offTexts = tipTexts(offTip)
    check("[9] markettip OFF with three scans stored: the market module is never asked",
        mCalls == 0, mCalls)
    check("[9] ... and no market line is drawn",
        not has(join(offTexts), "market (debug)"), join(offTexts))

    dbM.flags.markettip = true
    local onTip = hoverId(2589, "TipOn")
    local onTexts = tipTexts(onTip)
    local prefixOk = #onTexts > #offTexts
    for i = 1, #offTexts do
        if onTexts[i] ~= offTexts[i] then prefixOk = false end
    end
    check("[9] flag ON: the decision block is byte-identical, the market block follows it",
        prefixOk and onTexts[#offTexts + 1] == "market (debug)",
        ("off=%d on=%d :: %s"):format(#offTexts, #onTexts, join(onTexts)))
    mCalls = 0
    hoverId(2589, "TipOff2")
    check("[9] ... and the reader calls only happen with the flag ON", mCalls > 0, mCalls)

    -- ================================================================== [10]
    -- (b) the latest scan, the trend and the scan's age -- every number
    -- recomputed here from the raw fixture lots, never read back from the line.
    NOW = NOW + 7200                     -- two hours after scan C
    local tip10 = hoverId(2589, "Tip10")
    local t10 = tipTexts(tip10)
    local at
    for i = 1, #t10 do if t10[i] == "market (debug)" then at = i end end
    local scanC = {}
    for _, lot in ipairs(LOTS_C) do
        if lot.itemID == 2589 then scanC[#scanC + 1] = lot end
    end
    local aggC = expectAgg(scanC)
    local want1 = ("min %s · %d units in %d lots · median %s · 5th unit at %s · scan 2h ago")
        :format(gold(aggC.min), aggC.units, aggC.n, gold(aggC.median), gold(aggC.d5))
    check("[10] line 1: min / units / lots / median / depth-5 / age from the raw lots",
        at ~= nil and t10[at + 1] == want1, tostring(t10[at and (at + 1) or 1]) .. " want " .. want1)
    check("[10] ... the aggregate counts FIVE lots (the band cut is the ladder's, not the row's)",
        aggC.n == 5 and t10[at + 1] ~= nil and has(t10[at + 1], "41 units in 5 lots"), aggC.n)

    local aggA = expectAgg({ LOTS_A[1], LOTS_A[2] })
    local pct = (aggC.min - aggA.min) / aggA.min * 100
    local want2 = ("min %s -> %s over 3 scans / 2 h  (%s%%)")
        :format(gold(aggA.min), gold(aggC.min), oneDecimal(pct, true))
    check("[10] line 2: first -> last min, scan count, the span and the percent",
        t10[at + 2] == want2, tostring(t10[at + 2]) .. " want " .. want2)
    check("[10] ... the percent carries ONE decimal (22.5), never two",
        has(t10[at + 2] or "", "(+22.5%)"), tostring(t10[at + 2]))

    -- ================================================================== [11]
    -- (c)/(d) the ladder: lots inside the band, my own lots, distinct sellers,
    -- and the client's "no owner" answer is named, never invented.
    local lad = expectLadder(scanC)
    local cap, own, sellers, unknown = 0, 0, 0, 0
    local sellerSeen = {}
    for i = 1, #lad do
        local unit, owner, mine = lad[i][2], lad[i][3], lad[i][4]
        if unit > cap then cap = unit end
        if mine == 1 then
            own = own + 1
        elseif owner == nil then
            unknown = unknown + 1
        elseif not sellerSeen[owner] then
            sellerSeen[owner] = true
            sellers = sellers + 1
        end
    end
    local want3 = ("ladder: %d lots <= %s, your own: %d · sellers: %d")
        :format(#lad, gold(cap), own, sellers)
    if unknown > 0 then want3 = want3 .. (", %d owner unknown"):format(unknown) end
    check("[11] line 3: lot count, band price, my own lots, other sellers, unknown owners",
        t10[at + 3] == want3, tostring(t10[at + 3]) .. " want " .. want3)
    check("[11] ... four lots are inside the 1.5x band; the 9g lot is not in the ladder",
        #lad == 4 and countText(t10[at + 3] or "", "lots <=") == 1, #lad)
    check("[11] ... my own lot is not counted as competition (sellers = 2)",
        sellers == 2 and has(t10[at + 3] or "", "your own: 1 · sellers: 2"),
        tostring(t10[at + 3]))

    -- a scanned item that is NOT on the watchlist has an aggregate and no ladder
    -- (7777: the recorder saw it, but no character holds one, so it never
    -- qualified for the watchlist -- 4444 would, it sits in the bags).
    local tip11 = hoverId(7777, "Tip11")
    local t11 = tipTexts(tip11)
    local at11
    for i = 1, #t11 do if t11[i] == "market (debug)" then at11 = i end end
    check("[11] (d) a non-watchlist item: the aggregate and the trend, no ladder line",
        at11 ~= nil and has(t11[at11 + 1] or "", "min ") and not has(join(t11), "ladder:"),
        join(t11))

    -- the other gate order, AFTER the fixtures above have used this world (a new
    -- world registers a new hook, and the hover path follows the newest one)
    local nsR = marketWorld({ recorder = false, markettip = true })
    local recOff = hoverId(2589, "TipRecOff")
    check("[9] recorder OFF + markettip ON: no market line, tooltip unchanged",
        not has(join(tipTexts(recOff)), "market") and #tipTexts(recOff) == 2,
        join(tipTexts(recOff)))
    check("[9] ... the tooltip's own switch is what /fac debug reports",
        has(nsR.Tooltip.State(), "markettip=on"), nsR.Tooltip.State())

    -- ================================================================== [12]
    -- (e) the player's own history: the line equals what M.Stats answers, and
    -- the records it sums came through the log's own diff of the owned list.
    local nsP, apiP = marketWorld({ recorder = true, markettip = true, watch = { 2589 } })
    deliver(apiP, {
        { itemID = 2589, count = 4, unit = 14700, owner = "Tobias", band = 1 },
        { itemID = 2589, count = 30, unit = 15000, owner = "Maira", band = 2 },
    })
    -- one auction already owned: the first read ADOPTS it (never records it)
    apiP.owned = {
        { auctionID = 1111, itemKey = { itemID = 2770 }, quantity = 1, buyoutAmount = 500,
            timeLeft = 2, timeLeftSeconds = 90000 },
    }
    fireEvent("AUCTION_HOUSE_SHOW")
    flushTimers()
    for k = 1, 5 do
        apiP.owned[#apiP.owned + 1] = {
            auctionID = 5000 + k, itemKey = { itemID = 2589 },
            quantity = 20, buyoutAmount = 20000 * k, timeLeft = 1,
            timeLeftSeconds = 43200,
        }
    end
    fireEvent("OWNED_AUCTIONS_UPDATED")
    flushTimers()
    check("[12] five posts were logged from the owned list",
        #nsP.Market.Posts({ item = 2589 }) == 5, #nsP.Market.Posts({ item = 2589 }))
    -- one cancelled by the client's own event
    fireEvent("AUCTION_CANCELED", 5001)
    apiP.owned = { apiP.owned[1], apiP.owned[3], apiP.owned[4], apiP.owned[5], apiP.owned[6] }
    fireEvent("OWNED_AUCTIONS_UPDATED")
    flushTimers()
    -- two gone from the list with no evidence: the clock classifies them
    NOW = NOW + 3 * 86400
    apiP.owned = { apiP.owned[1], apiP.owned[3], apiP.owned[4] }
    fireEvent("OWNED_AUCTIONS_UPDATED")
    flushTimers()

    local st = nsP.Market.Stats(2589)
    local closed = 0
    for _, rec in ipairs(nsP.Market.Posts({ item = 2589 })) do
        if rec.outcome ~= nil then closed = closed + 1 end
    end
    check("[12] three of the five records are closed, two still open",
        st.posted == 5 and closed == 3, ("posted=%s closed=%d"):format(tostring(st.posted), closed))
    local wantYou = ("you: %d posted · %d sold · %d expired"):format(st.posted, st.sold, st.expired)
    if st.cancelled > 0 then wantYou = wantYou .. (" · %d cancelled"):format(st.cancelled) end
    wantYou = wantYou .. (" · %d gone"):format(st.gone)
    if st.medianHoursToSell then
        wantYou = wantYou .. (" · median %s h to sell"):format(oneDecimal(st.medianHoursToSell))
    end
    local tip12 = hoverId(2589, "Tip12")
    local t12 = tipTexts(tip12)
    check("[12] line 4 equals M.Stats, field for field",
        has(join(t12), wantYou), join(t12) .. " want " .. wantYou)
    check("[12] ... and it says how many were posted",
        has(join(t12), "you: 5 posted"), join(t12))

    -- ================================================================== [13]
    -- (f) the no-data sentences and the stale suffix. ONE line, never a blank.
    local nsN, apiN = marketWorld({ recorder = true, markettip = true })
    local tip13 = hoverId(2589, "Tip13")
    local t13 = tipTexts(tip13)
    check("[13] no scan at all: 'no scan recorded yet (open the AH and scan)'",
        has(join(t13), "market: recorder ON, no scan recorded yet (open the AH and scan)"),
        join(t13))
    deliver(apiN, { { itemID = 7777, count = 1, unit = 30000, owner = "Deep", band = 2 } })
    local tip13b = hoverId(2589, "Tip13b")
    check("[13] scans exist for other items: 'no scan has seen this item'",
        has(join(tipTexts(tip13b)), "market: recorder ON, no scan has seen this item"),
        join(tipTexts(tip13b)))
    NOW = NOW + 30 * 3600
    local tip13c = hoverId(7777, "Tip13c")
    check("[13] a scan older than 24 h carries '(stale: N h)'",
        has(join(tipTexts(tip13c)), "(stale: 30 h)") and not has(join(tipTexts(tip13c)), "ladder:"),
        join(tipTexts(tip13c)))

    -- ================================================================== [14]
    -- (g)/(h)/(i) re-fire, a shorter block, a throwing reader, an absent module
    -- and two hovers of the same item.
    local tip14 = FakeTip("Tip14")
    tip14.item = ITEMS[2589].name
    tip14.link = linkOf(2589)
    hook.fn(tip14)
    local first14 = join(tipTexts(tip14))
    hook.fn(tip14)
    local second14 = join(tipTexts(tip14))
    check("[14] a second fire on the same tooltip prints the same lines, once each",
        first14 == second14 and countText(second14, "market (debug)") == 1,
        second14)
    local blank = 0
    for _, line in ipairs(tipTexts(tip14)) do if line == "" then blank = blank + 1 end end
    check("[14] ... and no leftover row is left blank", blank == 0, blank)

    -- the same tooltip, an item with a SHORTER market block: the leftovers go
    local shortItem = 4444
    tip14.item = ITEMS[shortItem].name
    tip14.link = linkOf(shortItem)
    hook.fn(tip14)
    local shortTexts = tipTexts(tip14)
    blank = 0
    for _, line in ipairs(shortTexts) do if line == "" then blank = blank + 1 end end
    check("[14] a shorter market block blanks the rows the longer one used",
        blank == 0 and countText(join(shortTexts), "market (debug)") == 1, join(shortTexts))

    -- wrapping the tooltip twice must not move a recorder counter
    local before = nsN.Market.PostsStatus().bytes
    local tip14b = hoverId(4444, "Tip14b")
    local textA = join(tipTexts(tip14b))
    local tip14c = hoverId(4444, "Tip14c")
    local textB = join(tipTexts(tip14c))
    check("[14] (i) hovering twice gives identical text and stores nothing",
        textA == textB and nsN.Market.PostsStatus().bytes == before,
        textA .. " / " .. textB .. " bytes " .. tostring(before))

    -- a reader that throws: ONE line, the decision block intact
    local realSeries = nsN.Market.Series
    nsN.Market.Series = function() error("boom") end
    local tip14d = hoverId(2589, "Tip14d")
    local t14d = tipTexts(tip14d)
    check("[14] (h) a throwing reader: one 'unreadable' line, the decision block intact",
        has(join(t14d), "market: recorder ON, the scan data is unreadable")
            and #t14d == 4 and countText(join(t14d), "market (debug)") == 1,
        join(t14d))
    nsN.Market.Series = realSeries

    -- the module absent: nothing at all, and the tooltip is what it always was
    local savedMarket = nsN.Market
    nsN.Market = nil
    local tip14e = hoverId(2589, "Tip14e")
    local t14e = tipTexts(tip14e)
    check("[14] (h) ns.Market == nil: no market line, the block still draws",
        not has(join(t14e), "market") and #t14e == 2, join(t14e))
    nsN.Market = savedMarket

    -- ================================================================== [15]
    -- (j)/(k) the Diagnostics switch and the /fac debug line.
    local nsB = marketWorld({ recorder = true, markettip = false })
    local popped = nsB.DebugMenu.Popup()
    local function buttonWhere(pred)
        for _, child in ipairs(popped.__children or {}) do
            if child.__kind == "Button" and pred(tostring(child.__text or "")) then return child end
        end
        return nil
    end
    local tipBtn = buttonWhere(function(t) return t:find("^Market tip: ") ~= nil end)
    check("[15] the Diagnostics menu carries a Market tip button", tipBtn ~= nil,
        tipBtn and tipBtn.__text or "no button")
    if tipBtn then
        check("[15] ... OFF by default, and the label says so",
            tostring(tipBtn.__text) == "Market tip: OFF", tipBtn.__text)
        tipBtn.__scripts.OnClick(tipBtn)
        check("[15] (j) clicking turns the flag ON and relabels",
            nsB.db.flags.markettip == true and tostring(tipBtn.__text) == "Market tip: ON",
            tostring(tipBtn.__text))
        tipBtn.__scripts.OnClick(tipBtn)
        check("[15] ... and clicking again turns it OFF",
            nsB.db.flags.markettip == false and tostring(tipBtn.__text) == "Market tip: OFF",
            tostring(tipBtn.__text))
        -- The label never carries the second gate: "Market tip: ON (recorder off)"
        -- measured ~184 px of ink in a 118 px button at 0.65 and clipped, so the
        -- chat line names the recorder instead.
        nsB.db.flags.recorder = false
        local said = {}
        local savedPrint = nsB.Print
        nsB.Print = function(line) said[#said + 1] = tostring(line) end
        tipBtn.__scripts.OnClick(tipBtn)
        nsB.Print = savedPrint
        check("[15] with the recorder OFF the label stays short and chat names the gate",
            tostring(tipBtn.__text) == "Market tip: ON"
                and has(join(said, "\n"), "turn Recorder: ON too"),
            tostring(tipBtn.__text) .. " :: " .. join(said, "\n"))
        local tipOff = hoverId(2589, "Tip15b")
        check("[15] ... and markettip ON with the recorder OFF still draws no line",
            not has(join(tipTexts(tipOff)), "market"), join(tipTexts(tipOff)))
        tipBtn.__scripts.OnClick(tipBtn)
        nsB.db.flags.recorder = true
    end

    local lineA = nsB.Tooltip.State()
    local lineB = nsB.Tooltip.State()
    check("[15] (k) the tooltip debug line is idempotent",
        lineA == lineB and has(lineA, "markettip=off"), lineA)
    nsB.Tooltip.SetMarket(true)
    hoverId(2589, "Tip15")
    local lineC = nsB.Tooltip.State()
    check("[15] ... and it reports the block's last answer",
        has(lineC, "markettip=on lines=1 lastItem=2589"), lineC)

    -- ================================================================== [8]
    local code
    for _, f in ipairs(files) do
        if f.name == "UI/Tooltip.lua" then code = f.code end
    end
    check("[8] UI/Tooltip.lua is in the shipped file list", type(code) == "string")
    if code then
        check("[8] the header comes from ns.DisplayName, no name literal in the file",
            has(code, "ns.DisplayName") and not has(code, "Facteur")
                and not has(code, "Facteur"))
        check("[8] the hook is registered through TooltipDataProcessor (one path)",
            has(code, "AddTooltipPostCall") and not has(code, "RegisterEvent"))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("tooltip failures: " .. failures) end
end

_G.RUN = run
