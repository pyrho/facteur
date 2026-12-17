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
--   [9] QM-174: the market block is retired -- an old save with the market flags ON
--       draws the decision block only, and a hover reads nothing from Market.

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

-- QM-174: the market fixtures (QM-128: recorder world, replicate stubs, scan
-- delivery, independent aggregate/ladder maths) are RETIRED with the tooltip's
-- market block they built stored scans for. Midas has its own tooltip price
-- chart, so Facteur's tooltip is the decision block only. What stays is the
-- one hover helper the new [9] pin uses.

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
    -- QM-199: an OLD save's account-wide floor must draw no tooltip line.
    ns.db.minPerToon = { [2589] = 20 }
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
        #texts == 2 and texts[1] == ns.DisplayName and texts[2] == "Stay - You set this",
        join(texts))
    check("[3] the header is drawn in the live accent token",
        sameColour(cols[1], wantR, wantG, wantB), join({ cols[1] and cols[1][1], cols[1] and cols[1][2] }))
    local tr, tg, tb = ns.Shade(ns.Ink("text"))
    check("[3] ...positive control: the decision line is NOT the accent",
        sameColour(cols[2], tr, tg, tb), join({ cols[2] and cols[2][1] }))

    tip = hover(2589)
    -- QM-199: the item that used to wear a floor draws NO floor line now: the
    -- account-wide "Everyone needs" model is retired and the tooltip's own guard
    -- (`Judge.Minimum` absent) drops the line instead of inventing one.
    texts = tipTexts(tip)
    check("[3] an old floor draws no floor line", #texts < 4
        and not has(join(texts), "Floor "), #texts .. "/" .. join(texts))
    check("[3] ...and no line says \"Everyone needs\"",
        not has(join(texts), "Everyone needs"), join(texts))

    tip = hover(1234)
    texts = tipTexts(tip)
    check("[3] a quest item is shown, reason Quest item (the window hides it)",
        #texts == 2 and texts[2] == "Stay - Quest item", join(texts))

    tip = hover(4444)
    texts = tipTexts(tip)
    check("[3] auction on an alt: the reason already names the bank alt", #texts == 2
        and texts[2] == "Bank - You set this -> bank alt", join(texts))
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
    check("[3] three fires leave one block (the header + the decision, 2 lines)",
        #t3 == 2 and countText(join(t3), ns.DisplayName) == 1, join(t3))
    -- QM-199: the 4th line was the floor's; it is retired, so the count is one
    -- lower and no floor line may appear at all.
    check("[3] ...no floor line anywhere in it", countText(join(t3), "Floor ") == 0,
        join(t3))

    -- a client rebuild wipes the lines and the same callback appends once
    tip3.lines = {}
    for i = 1, 6 do _G[tip3.name .. "TextLeft" .. i] = nil end
    hook.fn(tip3)
    local t4 = tipTexts(tip3)
    check("[3] after a rebuild the block is appended once, not stacked",
        #t4 == 2 and countText(join(t4), ns.DisplayName) == 1, join(t4))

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
    -- QM-199: the retired floor used to name the short rosters here. The line is
    -- gone, so the pin is the ABSENCE -- and the positive control is that the
    -- tooltip still draws its own decision line for the item.
    ns.db.minPerToon = { [2589] = 20 }
    ns.Judge:Verdicts()
    local q = hover(2589)
    local qt = tipTexts(q)
    check("[3] an old floor names no short roster on the tooltip",
        not has(join(qt), "Floor ") and not has(join(qt), "short: "), join(qt))
    check("[3] ...and the tooltip still speaks for the item", #qt >= 2, #qt)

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
        -- QM-229: the step is READ from the skin, never pasted as a number. The
        -- pin's intent is "the hint wears the dim step, not the section step";
        -- a literal .53 made a token bump look like a red.
        local sec = ns.Ink("textSection")
        check("[6] ...in the dim grey, not the .41 tag step",
            hint ~= nil and type(hint.__tc) == "table"
                and near(hint.__tc[4], dim[4]) and dim[4] > sec[4] + 0.1,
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
    -- QM-174: the tooltip's market block is RETIRED. REMOVED with it (each pin
    -- measured Facteur's own market lines, which no longer exist -- Midas draws
    -- the price chart on the item tooltip now): [9] the two-flag gate and the
    -- byte-identical decision block, [10] line 1/2 (min/units/lots/median/depth-5/
    -- age and the trend), [11] the ladder line, [12] "you: N posted" (M.Stats
    -- stays a reader for the own-auction log; only its tooltip line died), [13]
    -- the no-data and stale sentences, [14] re-fire / shorter block / throwing
    -- reader / absent module, [15] the Diagnostics "Market tip" button and the
    -- markettip= debug fields. Surviving behaviour [1]-[8] passes unchanged.
    -- What is pinned instead: a save that still carries the old flags draws the
    -- decision block only, and a hover asks the market module NOTHING.
    reset()
    plantProcessor()
    _G.FacteurDB = { flags = { recorder = true, markettip = true } }
    local nsQ = loadFresh(files)
    local readerCalls = 0
    for name, fn in pairs(nsQ.Market) do
        if type(fn) == "function" then
            nsQ.Market[name] = function(...) readerCalls = readerCalls + 1; return fn(...) end
        end
    end
    local tipQ = hoverId(2589, "TipQ")
    local textsQ = tipTexts(tipQ)
    check("[9] markettip=ON + recorder=ON in an old save: no market line is drawn",
        not has(join(textsQ), "market"), join(textsQ))
    check("[9] ... the decision block still draws (header + one line)", #textsQ == 2, #textsQ)
    check("[9] ... and a hover asks the market module nothing", readerCalls == 0, readerCalls)
    check("[9] the market switch and text exports are gone from Tooltip",
        nsQ.Tooltip.MarketEnabled == nil and nsQ.Tooltip.SetMarket == nil
            and nsQ.Tooltip.MarketText == nil)
    local lineQ = nsQ.Tooltip.State()
    check("[9] /fac debug's tooltip line carries no markettip field",
        not has(lineQ, "markettip") and has(lineQ, "hook="), lineQ)
    local menuQ = nsQ.DebugMenu.Popup()
    local marketBtn = false
    for _, child in ipairs(menuQ.__children or {}) do
        if child.__kind == "Button" and tostring(child.__text or ""):find("^Market tip") then
            marketBtn = true
        end
    end
    check("[9] the Diagnostics menu has no Market tip button", marketBtn == false)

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
