-- ahpanel.lua -- QM-094 evidence: the AH helper panel beside AuctionHouseFrame.
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN,
-- so it runs on its own:
--
--   node run.js <addonDir> harness.lua ahpanel.lua
--
-- The plumbing (check / has / override / reset / instrument / loadFresh /
-- fireEvent / rect) is qm019.lua's, copied, so the two panels are proven the same
-- way. What the card asks for, one block each:
--   [1] hidden at login, shown on AUCTION_HOUSE_SHOW, hidden on
--       AUCTION_HOUSE_CLOSED; a stray event builds nothing.
--   [2] rows == the verdict-`auction` rows of the same bag, in bag order, the
--       price text == the window's own sentence (read off Judge:Verdicts, never a
--       literal), grouped per item with xN; a routed row carries -> toon; a muted
--       verdict lists nothing.
--   [3] right-click writes the keep override and the row leaves in the same frame.
--   [4] QM-142: the verdict chip is GONE -- no chip frame, no verdict tag string,
--       and no left-click where it used to sit writes anything.
--   [5] drag = exactly one C_Container.PickupContainerItem on the row's own
--       stack; the static proof that the file posts nothing.
--   [6] placement: right when it fits, left when it does not, parked above the
--       bottom edge when neither fits; never over the AH frame; drag / scale /
--       lazy-frame / retry rules.
--   [7] combat: drag and right-click both refuse, and the counters say why.
--   [8] /fac debug: the `ahpanel:` line, in order, read-only.
--   [14] QM-152: while a scan runs the price lines name the record's age; with no
--       record they draw the empty state; the idle panel is untouched.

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

local frames = {}   -- every frame the addon made, in creation order

-- Wrap CreateFrame BEFORE the load: the panel's event frame is created at load
-- time, so a wrapper installed after it would never see the handler. The same
-- wrapper records the anchors / sizes / colours / registrations the strict stub
-- otherwise forgets.
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        local ct = w.CreateTexture
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
            t.SetTexture = function(s, tex) rawset(s, "__tex", tex) end
            return t
        end
        w.SetAlpha = function(s, a) rawset(s, "__alpha", a) end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetHeight = function(s, hh) rawset(s, "__h", hh) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        -- The client only delivers an OnClick for a registered button and only a
        -- registered drag button starts a drag, so WHAT a frame registers is part
        -- of the feature. The strict stub has these as no-ops; record the names.
        w.RegisterForClicks = function(s, ...)
            local list = rawget(s, "__clicks") or {}
            for i = 1, select("#", ...) do list[#list + 1] = tostring((select(i, ...))) end
            rawset(s, "__clicks", list)
        end
        w.RegisterForDrag = function(s, ...)
            local list = rawget(s, "__drags") or {}
            for i = 1, select("#", ...) do list[#list + 1] = tostring((select(i, ...))) end
            rawset(s, "__drags", list)
        end
        w.RegisterEvent = function(s, event)
            local list = rawget(s, "__events") or {}
            list[#list + 1] = tostring(event)
            rawset(s, "__events", list)
        end
        return w
    end)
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

local function fireEvent(event, ...)
    local fired = 0
    for _, f in ipairs(frames) do
        local cb = rawget(f, "__scripts") and rawget(f, "__scripts").OnEvent
        if cb then
            pcall(cb, f, event, ...)
            fired = fired + 1
        end
    end
    return fired
end

--- Give a frame (or a plain fake) the rectangle the panel measures.
local function rect(f, l, b, w, h)
    if type(f) ~= "table" then return end
    rawset(f, "GetLeft", function() return l end)
    rawset(f, "GetBottom", function() return b end)
    rawset(f, "GetWidth", function() return w end)
    rawset(f, "GetHeight", function() return h end)
    rawset(f, "GetRight", function() return l + w end)
    rawset(f, "GetTop", function() return b + h end)
end

-- ------------------------------------------------------------------ the items
-- Linen Cloth: 6 per stack, a trade good with an AH price. Copper Ore: a single,
-- priced. Silkweave: a trade good with NO price (the reagent rule still routes it
-- to the AH). Rag and Plate: vendor. MacGuffin: quest -> keep. Band: an upgrade on
-- an empty finger -> keep.
local ITEMS = {
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 6 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
    [8888] = { name = "Silkweave", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 3 },
    [7001] = { name = "Tattered Rag", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 40, stack = 5 },
    [3322] = { name = "Soulbound Plate", classID = 4, sub = 4, ilvl = 40, q = 2, sell = 90, bind = 1,
        equip = "INVTYPE_CHEST" },
    [1234] = { name = "Quest MacGuffin", classID = 12, sub = 0, ilvl = 1, q = 1, sell = 0 },
    [4444] = { name = "Copper Band", classID = 4, sub = 0, ilvl = 15, q = 1, sell = 5,
        equip = "INVTYPE_FINGER" },
    -- QM-120: ten unpriced trade goods. The reagent rule routes them to the AH,
    -- so the scrolling-count fixture can draw 13 rows without planting prices.
    [2601] = { name = "QM120 Reagent 01", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1 },
    [2602] = { name = "QM120 Reagent 02", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1 },
    [2603] = { name = "QM120 Reagent 03", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1 },
    [2604] = { name = "QM120 Reagent 04", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1 },
    [2605] = { name = "QM120 Reagent 05", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1 },
    [2606] = { name = "QM120 Reagent 06", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1 },
    [2607] = { name = "QM120 Reagent 07", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1 },
    [2608] = { name = "QM120 Reagent 08", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1 },
    [2609] = { name = "QM120 Reagent 09", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1 },
    [2610] = { name = "QM120 Reagent 10", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1 },
}

local pickups, uses = {}, {}   -- every PickupContainerItem / UseContainerItem the fake client saw
local said = {}                -- every chat line the addon printed
local reads = 0                -- every bag read the fake client answered

local function defaultBags()
    -- Bag order of the auction pile: Linen (b0s1), Ore (b0s3), Silkweave (b1s2);
    -- the second Linen stack (b1s1) must fold into the first row.
    return { [0] = { 2589, 7001, 2770, 1234 }, [1] = { 2589, 8888, 4444, 3322 } }
end

local function installBags(contents)
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
    end
    override("C_Container", {
        GetContainerNumSlots = function(bag) reads = reads + 1; return #(contents[bag] or {}) end,
        GetContainerItemLink = function(bag, slot)
            reads = reads + 1
            local id = (contents[bag] or {})[slot]
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            reads = reads + 1
            local id = (contents[bag] or {})[slot]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.stack or 1, quality = it.q,
                isBound = (it.bind == 1), hasNoValue = (it.sell == 0),
                questID = (it.classID == 12) and 1 or nil,
                hyperlink = link(id) }
        end,
        UseContainerItem = function(bag, slot) uses[#uses + 1] = { bag = bag, slot = slot } end,
        PickupContainerItem = function(bag, slot) pickups[#pickups + 1] = { bag = bag, slot = slot } end,
    })
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        -- QM-165: the 10th return is a texture FILE ID -- a NUMBER on 16001, not
        -- the string path a Classic-era client answered. A stub that hands back a
        -- string certifies the string-only reader the player's "?" came from, so
        -- this models the client's contract and a string-only read fails HERE.
        return it.name, link(id), it.q, it.ilvl, 1, "x", "x", it.stack or 1, it.equip or "",
            100000 + (tonumber(id) or 0), it.sell, it.classID, it.sub, it.bind or 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", it.equip or "", "icon", it.classID, it.sub
    end)
    -- A hunter: plate is not wearable, so the bound plate chest is vendor trash,
    -- and every worn slot reads empty so the ring is an upgrade.
    override("UnitClass", function() return "Hunter", "HUNTER" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
end

--- The AH prices Crafters Journal would have left behind: 6 Linen for 18s (3s
--- each), one Ore for 15s. Silkweave has no listing on purpose.
local function plantPrices()
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 1 end })
    override("UnitFactionGroup", function() return "Alliance", "Alliance" end)
    override("time", function() return 1000 + 3 * 3600 end)
    -- QM-124: Auctionator is the only price source (the ONE fixture).
    override("Auctionator", InstallAuctionator({ prices = { ["2589"] = 300, ["2770"] = 1500 } }))
end

--- A stand-in for Blizzard's lazy AuctionHouseFrame: a plain table with the
--- rectangle the panel measures and IsShown.
local function fakeAH(spec)
    spec = spec or {}
    local f = { shown = spec.shown ~= false }
    f.IsShown = function(self) return rawget(self, "shown") and true or false end
    if not spec.noRect then rect(f, spec.l or 100, spec.b or 200, spec.w or 800, spec.h or 600) end
    override("AuctionHouseFrame", f)
    return f
end

--- A fresh addon + world. opts: { bags, ah = spec | false, bank = "toon",
--- combat = true, noShow = true, scan = { count = n } }.
--- QM-141: `scan` installs the client's own scan request (hooked exactly as on
--- 16001: the addon's hooksecurefunc wraps it and the original still runs) so
--- the spinner can be driven the way the player drives it. Returns the scan
--- stub too (its `requested` counter is the client's, never the addon's).
local function openAH(files, opts)
    opts = opts or {}
    reset()
    frames, pickups, uses, said, reads = {}, {}, {}, {}, 0
    local contents = opts.bags or defaultBags()
    installBags(contents)
    plantPrices()
    local scanApi
    if opts.scan then
        scanApi = { requested = 0, count = opts.scan.count or 0 }
        local tbl = {
            ReplicateItems = function() scanApi.requested = scanApi.requested + 1 end,
            GetNumReplicateItems = function() return scanApi.count end,
        }
        override("C_AuctionHouse", tbl)
        override("hooksecurefunc", function(t, name, fn)
            local orig = t[name]
            t[name] = function(...)
                local res = { orig(...) }
                fn(...)
                return unpack(res)
            end
            scanApi.hooked = name
        end)
    end
    -- QM-120: the scale a geometry pass measures at (Skin reads
    -- C_CVar.GetCVar("uiScale") first; no override means 1.0).
    if opts.scale then
        override("C_CVar", { GetCVar = function(k)
            if k == "uiScale" then return tostring(opts.scale) end
            return nil
        end })
    end
    instrument()
    rect(_G.UIParent, 0, 0, 1920, 1080)
    override("print", function(...)
        local p = {}
        for i = 1, select("#", ...) do p[#p + 1] = tostring((select(i, ...))) end
        said[#said + 1] = table.concat(p, " ")
    end)
    local ah
    if opts.ah ~= false then ah = fakeAH(opts.ah) end
    local ns = loadFresh(files)
    if opts.bank then ns.Alts:Set("bank", opts.bank) end
    if opts.combat then override("InCombatLockdown", function() return true end) end
    if not opts.noShow then fireEvent("AUCTION_HOUSE_SHOW") end
    return ns, contents, ah, scanApi
end

-- ------------------------------------------------------------------- readers
local function panel() return _G.FacteurAuctionPanel end

--- The shown item rows of the list, top to bottom (the order they are drawn in).
local function ahRows()
    local list = {}
    local content = _G.FacteurAuctionContent
    if not content then return list end
    for _, k in ipairs(rawget(content, "__children") or {}) do
        if rawget(k, "__shown") and rawget(k, "__itemID") then list[#list + 1] = k end
    end
    local function top(r)
        local pts = rawget(r, "__pts") or {}
        return pts[1] and tonumber(pts[1][5]) or 0
    end
    table.sort(list, function(a, b) return top(a) > top(b) end)
    return list
end

local function rowFor(itemID)
    for _, r in ipairs(ahRows()) do
        if rawget(r, "__itemID") == itemID then return r end
    end
end

local function ids()
    local list = {}
    for _, r in ipairs(ahRows()) do list[#list + 1] = rawget(r, "__itemID") end
    return table.concat(list, ",")
end

local function labelOf(row) return row and row.label and row.label:GetText() or nil end
local function hintOf(row) return row and row.hint and row.hint:GetText() or nil end
local function valueOf(row) return row and row.value and row.value:GetText() or nil end

--- QM-142: the plain text of every string the row owns (the chip's verdict tag was
--- one of them), so a resurrected chip is visible even if the frame is not `chip`.
--- QM-141: read GetText off the WIDGET (the stub's methods live on the metatable;
--- `rawget(k, "GetText")` is nil, which made this helper an empty list -- a vacuous
--- check), and give the WidgetBase call its self.
local function rowTexts(row)
    local list = {}
    for _, k in ipairs(rawget(row, "__children") or {}) do
        local get = type(k) == "table" and k.GetText or nil
        if type(get) == "function" then
            local ok, t = pcall(get, k)
            if ok and type(t) == "string" then
                list[#list + 1] = (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
    end
    return list
end

--- QM-142: the Buttons the row owns. The chip was one; the market strip is the
--- only one that may remain.
local function rowButtons(row)
    local list = {}
    for _, k in ipairs(rawget(row, "__children") or {}) do
        if rawget(k, "__kind") == "Button" then list[#list + 1] = k end
    end
    return list
end

local function scriptOf(w, name)
    return type(w) == "table" and rawget(w, "__scripts") and rawget(w, "__scripts")[name] or nil
end

local function rightClick(row)
    local h = scriptOf(row, "OnClick")
    if h then return h(row, "RightButton") end
end

local function dragStart(row)
    local h = scriptOf(row, "OnDragStart")
    if h then return h(row) end
end

local function overrideOf(ns, id)
    local o = type(ns.db.overrides) == "table" and ns.db.overrides[id] or nil
    return type(o) == "table" and o.verdict or nil
end

--- The auction pile as the JUDGE sees it: one group per item, bag order, with the
--- row's own sentence and its routed destination. The oracle the panel is held to.
local function expectedPile(ns)
    local list, by = {}, {}
    for _, r in ipairs(ns.Judge:Verdicts()) do
        local e = type(r.entry) == "table" and r.entry or nil
        if e and r.verdict == "auction" and not r.questItem then
            local g = by[e.itemID]
            if g then
                g.total = g.total + (tonumber(e.count) or 1)
                g.stacks = g.stacks + 1
            else
                g = { itemID = e.itemID, reason = r.reason, to = ns.Judge.DeliveryTo(r),
                    total = tonumber(e.count) or 1, stacks = 1, bag = e.bag, slot = e.slot }
                by[e.itemID] = g
                list[#list + 1] = g
            end
        end
    end
    return list
end

local function expectedIds(pile)
    local list = {}
    for _, g in ipairs(pile) do list[#list + 1] = g.itemID end
    return table.concat(list, ",")
end

local function anchor()
    local pts = rawget(panel(), "__pts") or {}
    local first = pts[1]
    if not first then return "" end
    local parts = {}
    for i = 1, #first do parts[i] = tostring(first[i]) end
    return table.concat(parts, ",")
end

--- The frame the panel's first anchor point hangs off.
local function anchorFrame()
    local pts = rawget(panel(), "__pts") or {}
    local first = pts[1]
    return first and first[2] or nil
end

--- A region's corners from the getters the suite gave it.
local function cornersOf(f)
    return { left = f:GetLeft(), bottom = f:GetBottom(), right = f:GetRight(), top = f:GetTop() }
end

--- Where the panel's first anchor actually puts it, in screen units: the anchor
--- point is read off the frame it names, then the panel's own box hangs from it.
local function panelRect()
    local p = panel()
    local pts = rawget(p, "__pts") or {}
    local pt = pts[1]
    if not pt then return nil end
    local size = rawget(p, "__size") or {}
    local w = tonumber(size[1]) or 0
    local h = tonumber(rawget(p, "__h") or size[2]) or 0
    local rel = cornersOf(pt[2])
    local relPoint, point = tostring(pt[3]), tostring(pt[1])
    local ax = (relPoint:find("LEFT", 1, true) and rel.left)
        or (relPoint:find("RIGHT", 1, true) and rel.right) or (rel.left + rel.right) / 2
    local ay = (relPoint:find("TOP", 1, true) and rel.top)
        or (relPoint:find("BOTTOM", 1, true) and rel.bottom) or (rel.bottom + rel.top) / 2
    ax, ay = ax + (tonumber(pt[4]) or 0), ay + (tonumber(pt[5]) or 0)
    local left = (point:find("LEFT", 1, true) and ax) or (point:find("RIGHT", 1, true) and ax - w) or ax - w / 2
    local top = (point:find("TOP", 1, true) and ay) or (point:find("BOTTOM", 1, true) and ay + h) or ay + h / 2
    return { left = left, right = left + w, top = top, bottom = top - h, w = w, h = h }
end

local function overlaps(a, b)
    return a.left < b.right and b.left < a.right and a.bottom < b.top and b.bottom < a.top
end

local function serialize(v, seen)
    seen = seen or {}
    if type(v) ~= "table" then return type(v) .. ":" .. tostring(v) end
    if seen[v] then return "<cycle>" end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. serialize(v[k], seen) end
    return "{" .. table.concat(parts, ",") .. "}"
end

local function srcText(name)
    for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
        if f.name == name then return f.code end
    end
end

-- ---------------------------------------------------- QM-120 geometry readers
-- Panel-local rects read from the anchors AS WRITTEN (the panel's top-left is
-- the origin, y downward NEGATIVE). Frames carry instrument()'s __pts (its
-- ClearAllPoints resets it); strings/textures carry the base stub's __points,
-- which ACCUMULATE across draws -- a re-draw is measured by clearing those
-- first (the [9] block's clearChildPts). Resolution follows the client's
-- origin rules: LEFT/RIGHT name the vertical MIDDLE, TOP family the top edge,
-- BOTTOM family the bottom edge (mirrored on the x axis).
local GM = {}

local function ptAs(p)
    if p[1] ~= nil then return p[1], p[2], p[3], tonumber(p[4]) or 0, tonumber(p[5]) or 0 end
    return p.pt, p.rel, p.rpt, tonumber(p.x) or 0, tonumber(p.y) or 0
end

local function sizeAs(w)
    local ww, hh = w:GetWidth(), w:GetHeight()
    if type(ww) ~= "number" or type(hh) ~= "number" then
        local sz = rawget(w, "__size")
        if type(sz) == "table" then
            if type(ww) ~= "number" then ww = tonumber(sz[1]) end
            if type(hh) ~= "number" then hh = tonumber(sz[2]) end
        end
    end
    return tonumber(ww), tonumber(hh)
end

local function anchXY(r, rpt, x, y)
    local ax, ay
    if rpt:find("LEFT", 1, true) then ax = r.left + x
    elseif rpt:find("RIGHT", 1, true) then ax = r.right + x
    else ax = (r.left + r.right) / 2 + x end
    if rpt:find("TOP", 1, true) then ay = r.top + y
    elseif rpt:find("BOTTOM", 1, true) then ay = r.bottom + y
    else ay = (r.top + r.bottom) / 2 + y end
    return ax, ay
end

local function rectIn(w)
    if w == nil then return nil end
    if GM[w] ~= nil then return GM[w] or nil end
    if w == _G.FacteurAuctionPanel then
        -- QM-139: the panel's width is LIVE now (it follows its text), so the
        -- panel-local origin is read off the frame's own size, never a 300.
        local pw, ph = sizeAs(w)
        pw, ph = pw or 300, ph or 240
        GM[w] = { left = 0, top = 0, right = pw, bottom = -ph, w = pw, h = ph }
        return GM[w]
    end
    local pts = rawget(w, "__pts") or rawget(w, "__points") or {}
    if #pts == 0 then
        local pr = rectIn(rawget(w, "__parent"))
        GM[w] = pr and { left = pr.left, top = pr.top, right = pr.right,
            bottom = pr.bottom, w = pr.w, h = pr.h } or false
        return GM[w] or nil
    end
    local gw, gh = sizeAs(w)
    gw, gh = gw or 0, gh or 0
    local pt, rel, rpt, x, y = ptAs(pts[1])
    local rr = rectIn(rel)
    if not rr then GM[w] = false; return nil end
    local ax, ay = anchXY(rr, rpt, x, y)
    local left, top
    if pt:find("LEFT", 1, true) then left = ax
    elseif pt:find("RIGHT", 1, true) then left = ax - gw
    else left = ax - gw / 2 end
    if pt:find("TOP", 1, true) then top = ay
    elseif pt:find("BOTTOM", 1, true) then top = ay + gh
    else top = ay + gh / 2 end
    local right, bottom = left + gw, top - gh
    for i = 2, #pts do
        local pt2, rel2, rpt2, x2, y2 = ptAs(pts[i])
        local r2 = rectIn(rel2)
        if r2 then
            local ax2, ay2 = anchXY(r2, rpt2, x2, y2)
            if pt2:find("LEFT", 1, true) then left = ax2
            elseif pt2:find("RIGHT", 1, true) then right = ax2 end
            if pt2:find("TOP", 1, true) then top = ay2
            elseif pt2:find("BOTTOM", 1, true) then bottom = ay2 end
        end
    end
    GM[w] = { left = left, right = right, top = top, bottom = bottom,
        w = right - left, h = top - bottom }
    return GM[w]
end

local function geoReset() GM = {} end

-- A y inside a rect's vertical span (downward-negative: top edge is the LEAST
-- negative y, bottom edge the most).
local function insidePt(p, r)
    return p <= r.top + 0.01 and p >= r.bottom - 0.01
end

local function rectsOverlap(a, b)
    return (a and b and a.left < b.right and b.left < a.right
        and a.bottom < b.top and b.bottom < a.top) or false
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ========================= 1 hidden at login, shown on SHOW, hidden on CLOSED
    do
        local ns = openAH(files, { noShow = true })
        check("[1] nothing is built at login (no FacteurAuctionPanel before the event)",
            _G.FacteurAuctionPanel == nil and _G.FacteurAuctionScroll == nil
            and _G.FacteurAuctionContent == nil, type(_G.FacteurAuctionPanel))
        check("[1] ...the module is wired and reports hidden",
            type(ns.AuctionPanel) == "table" and ns.AuctionPanel.IsShown() == false
            and ns.AuctionPanel.Info().built == false, type(ns.AuctionPanel))

        -- The event frame is the only thing the file made, and it listens for the
        -- pair the card names (the lazy AuctionHouseFrame is never anchored to at load).
        local registered = {}
        for _, f in ipairs(frames) do
            for _, ev in ipairs(rawget(f, "__events") or {}) do registered[ev] = true end
        end
        check("[1] AUCTION_HOUSE_SHOW and AUCTION_HOUSE_CLOSED are registered",
            registered.AUCTION_HOUSE_SHOW == true and registered.AUCTION_HOUSE_CLOSED == true)

        -- A stray event builds nothing: only SHOW opens the panel.
        for _, ev in ipairs({ "BAG_UPDATE", "UI_SCALE_CHANGED", "AUCTION_HOUSE_AUCTION_CREATED",
            "ITEM_DATA_LOAD_RESULT", "AUCTION_HOUSE_CLOSED", "MERCHANT_SHOW", "MERCHANT_CLOSED",
            "PLAYER_ENTERING_WORLD" }) do
            fireEvent(ev, 1, true)
        end
        _G.RUN_TIMERS()
        check("[1] a stray event builds nothing and shows nothing",
            _G.FacteurAuctionPanel == nil and ns.AuctionPanel.IsShown() == false,
            type(_G.FacteurAuctionPanel))

        fireEvent("AUCTION_HOUSE_SHOW")
        local p = panel()
        check("[1] AUCTION_HOUSE_SHOW builds the panel", p ~= nil, type(p))
        check("[1] ...and it is on screen", p and p:IsShown() == true and ns.AuctionPanel.IsShown() == true)
        check("[1] ...with the three global names the suite reads",
            _G.FacteurAuctionScroll ~= nil and _G.FacteurAuctionContent ~= nil)
        fireEvent("AUCTION_HOUSE_CLOSED")
        check("[1] AUCTION_HOUSE_CLOSED takes it down", p and p:IsShown() == false
            and ns.AuctionPanel.IsShown() == false and ns.AuctionPanel.Info().shown == false)
        fireEvent("AUCTION_HOUSE_SHOW")
        check("[1] the next visit shows the SAME frame again", panel() == p and p:IsShown() == true)

        -- A fight does not stop it opening: the panel is plain display + drag.
        local nsC = openAH(files, { combat = true })
        check("[1] opening in combat still shows the panel (nothing protected is touched)",
            panel() ~= nil and panel():IsShown() == true and nsC.AuctionPanel.IsShown() == true)
    end

    -- ====================== 2 rows == the auction rows of the same bag, same text
    do
        local ns = openAH(files)
        local pile = expectedPile(ns)
        check("[2] fixture: the judge files three items under AH (Linen, Ore, Silkweave)",
            expectedIds(pile) == "2589,2770,8888", expectedIds(pile))
        check("[2] rows are exactly the verdict-auction rows, in bag order",
            ids() == expectedIds(pile) and #ahRows() == #pile, ids() .. " vs " .. expectedIds(pile))
        check("[2] ...and Info() counts them", ns.AuctionPanel.Info().rows == 3, ns.AuctionPanel.Info().rows)
        check("[2] Collect() returns the same groups",
            #ns.AuctionPanel.Collect() == 3 and ns.AuctionPanel.Collect()[1].itemID == 2589)

        local linen, ore, silk = rowFor(2589), rowFor(2770), rowFor(8888)
        check("[2] the two Linen stacks fold into ONE row with the summed xN",
            linen and has(labelOf(linen), "Linen Cloth") and has(labelOf(linen), "x12"),
            linen and labelOf(linen))
        check("[2] ...a single stack shows no count", ore and has(labelOf(ore), "Copper Ore")
            and not has(labelOf(ore), "x1"), ore and labelOf(ore))
        for _, g in ipairs(pile) do
            local r = rowFor(g.itemID)
            check("[2] the price text of " .. tostring(g.itemID) .. " is the judge's own sentence, read as is",
                r ~= nil and hintOf(r) == g.reason and type(g.reason) == "string" and g.reason ~= "",
                tostring(r and hintOf(r)) .. " vs " .. tostring(g.reason))
        end
        check("[2] ...in the card's shape (AH <net> (<unit> ea))",
            ore and (hintOf(ore) or ""):match("^AH 14s 25c %(15s 0c ea%)") ~= nil, ore and hintOf(ore))
        check("[2] ...an unpriced reagent keeps its reagent sentence",
            silk and has(hintOf(silk), "reagent -> AH (no Auctionator price yet)"), silk and hintOf(silk))
        -- QM-142: the verdict chip used to sit here and read "AH". It is gone: no
        -- chip frame, no string repeating the verdict, and nothing but the market
        -- strip is a Button on the row.
        local tagged, extraButtons = {}, {}
        for _, r in ipairs(ahRows()) do
            if rawget(r, "chip") ~= nil then tagged[#tagged + 1] = "chip frame" end
            for _, t in ipairs(rowTexts(r)) do
                if t == "AH" then tagged[#tagged + 1] = "AH string" end
            end
            for _, b in ipairs(rowButtons(r)) do
                if b ~= rawget(r, "strip") then extraButtons[#extraButtons + 1] = "button" end
            end
        end
        check("[2] no row carries a verdict chip (no frame, no AH string, no extra Button)",
            #tagged == 0 and #extraButtons == 0 and #ahRows() == 3,
            table.concat(tagged, ",") .. " / buttons " .. #extraButtons)
        check("[2] no bank alt set -> no destination tag on any row",
            (valueOf(linen) or "") == "" and (valueOf(ore) or "") == "" and (valueOf(silk) or "") == "",
            tostring(valueOf(linen)))

        -- A vendor / keep / quest / mail row is never listed.
        local judged = {}
        for _, r in ipairs(ns.Judge:Verdicts()) do
            if r.entry then judged[r.entry.itemID] = r.verdict end
        end
        check("[2] fixture: the other four items are judged vendor / keep",
            judged[7001] == "vendor" and judged[3322] == "vendor" and judged[1234] == "keep"
            and judged[4444] == "keep", serialize(judged))
        check("[2] a vendor / keep / quest row is never listed",
            rowFor(7001) == nil and rowFor(3322) == nil and rowFor(1234) == nil and rowFor(4444) == nil, ids())
        -- QM-103: a soulbound item can no longer take a mail override (the
        -- mailbox refuses it), so the panel rule is exercised on an UNBOUND item
        -- and the refusal itself is pinned here.
        local refusedBound, boundWhy = ns.Judge:SetOverride(3322, "mail", "Brinwen")
        check("[2] a soulbound item's mail override is refused, not stored",
            refusedBound == false and boundWhy == "BoP - the mailbox refuses it", tostring(boundWhy))
        local tookMail = ns.Judge:SetOverride(7001, "mail", "Brinwen")
        ns.AuctionPanel.Draw()
        local mailed
        for _, r in ipairs(ns.Judge:Verdicts()) do
            if r.entry and r.entry.itemID == 7001 then mailed = r.verdict end
        end
        check("[2] a mail row (the player's override) is never listed either",
            tookMail == true and mailed == "mail" and rowFor(7001) == nil and #ahRows() == 3,
            tostring(mailed) .. " / " .. ids())

        -- A muted verdict's rows never appear here.
        ns.Main:Build()
        ns.Main:Toggle()
        check("[2] Main answers whether a verdict is muted", type(ns.Main.IsMuted) == "function"
            and ns.Main.IsMuted("auction") == false)
        local chip = ns.Main.filterChips and ns.Main.filterChips.auction
        local click = scriptOf(chip, "OnClick")
        if click then pcall(click, chip) end
        check("[2] muting AH in /fac is visible through Main.IsMuted",
            ns.Main.IsMuted("auction") == true and ns.Main.IsMuted("vendor") == false)
        ns.AuctionPanel.Draw()
        check("[2] a muted verdict lists nothing here", #ahRows() == 0 and ns.AuctionPanel.Info().rows == 0, ids())
        if click then pcall(click, chip) end
        ns.AuctionPanel.Draw()
        check("[2] ...and unmuting brings the pile back", #ahRows() == 3 and ids() == "2589,2770,8888", ids())
        -- An older Main with no reader mutes nothing: the panel still works.
        local reader = ns.Main.IsMuted
        ns.Main.IsMuted = nil
        ns.AuctionPanel.Draw()
        check("[2] against a Main without IsMuted the panel still lists the pile", #ahRows() == 3, ids())
        ns.Main.IsMuted = reader

        -- A routed row carries "-> toon" (the bank-alt rule).
        local nsR = openAH(files, { bank = "Coppergate" })
        local pileR = expectedPile(nsR)
        check("[2] fixture: with a bank alt the same three rows are routed to it",
            #pileR == 3 and pileR[1].to == "Coppergate" and pileR[2].to == "Coppergate"
            and pileR[3].to == "Coppergate", pileR[1] and tostring(pileR[1].to))
        check("[2] a routed row carries the -> toon tag (from Judge.DeliveryTo)",
            valueOf(rowFor(2589)) == "-> Coppergate" and valueOf(rowFor(2770)) == "-> Coppergate"
            and valueOf(rowFor(8888)) == "-> Coppergate", tostring(valueOf(rowFor(2589))))
        check("[2] ...and the price text is still the judge's sentence (with its own -> bank alt)",
            hintOf(rowFor(2770)) == pileR[2].reason and has(hintOf(rowFor(2770)), "-> bank alt"),
            hintOf(rowFor(2770)))
        check("[2] ...same rows, same order as the unrouted toon", ids() == "2589,2770,8888", ids())
    end

    -- ============================ 3 right-click: the override, and the row leaves
    do
        local ns = openAH(files)
        local refreshes = 0
        local origRefresh = ns.Main.Refresh
        ns.Main.Refresh = function(...) refreshes = refreshes + 1; return origRefresh(...) end
        local ore = rowFor(2770)
        check("[3] three rows to work with", #ahRows() == 3 and ore ~= nil, ids())
        local seen = {}
        for _, b in ipairs(rawget(ore, "__clicks") or {}) do seen[b] = true end
        check("[3] the row registers the right button (else the client never sends the click)",
            seen.RightButtonUp == true, table.concat(rawget(ore, "__clicks") or {}, ","))
        local before = ns.Judge:OverrideCount()
        local ok, res = pcall(function() return rightClick(ore) end)
        check("[3] the right-click is handled", ok and res == true, tostring(res))
        -- NO event and NO timer ran between the click and these reads.
        check("[3] the right-click wrote the keep override",
            ns.Judge:OverrideCount() == before + 1 and overrideOf(ns, 2770) == "keep",
            tostring(overrideOf(ns, 2770)))
        check("[3] ...the row left the panel in the same frame", rowFor(2770) == nil and #ahRows() == 2
            and ids() == "2589,8888", ids())
        check("[3] ...and the rebuilt count says 2", ns.AuctionPanel.Info().rows == 2, ns.AuctionPanel.Info().rows)
        check("[3] ...without taking the other rows with it", rowFor(2589) ~= nil and rowFor(8888) ~= nil)
        check("[3] the recat counter counts it", ns.AuctionPanel.Info().recat == 1, ns.AuctionPanel.Info().recat)
        check("[3] ...ApplyVerdict refreshed /fac exactly once", refreshes == 1, refreshes)
        check("[3] ...and one chat line said so", has(said[#said], "Copper Ore"), tostring(said[#said]))
        local fresh
        for _, r in ipairs(ns.Judge:Verdicts()) do
            if r.entry and r.entry.itemID == 2770 then fresh = r end
        end
        check("[3] a fresh verdict for that item is keep", fresh and fresh.verdict == "keep",
            fresh and tostring(fresh.verdict))
        check("[3] it picked nothing up and sold nothing", #pickups == 0 and #uses == 0)

        -- QM-142/QM-164: the chip is gone, and the row's LEFT release is now the
        -- SELL press (one press, one auction) -- never a verdict path. It writes
        -- no override, and it goes through Posting.PostPlan (here the master
        -- switch is OFF, so the plan refuses and says so).
        local silk = rowFor(8888)
        local regs = {}
        for _, b in ipairs(rawget(silk, "__clicks") or {}) do regs[b] = true end
        local beforeL = ns.Judge:OverrideCount()
        local hLeft = scriptOf(silk, "OnClick")
        local resL = hLeft and hLeft(silk, "LeftButton")
        check("[3] a left-click is the SELL press now, and writes no verdict",
            type(resL) == "boolean" and ns.Judge:OverrideCount() == beforeL
                and overrideOf(ns, 8888) == nil and regs.LeftButtonUp == true
                and rowFor(8888) ~= nil,
            tostring(resL) .. " / " .. tostring(overrideOf(ns, 8888)))

        -- A row with no item id: nothing written, nothing thrown.
        local beforeNil = ns.Judge:OverrideCount()
        local okN, resN = pcall(function() return rightClick({ __name = "Ghost" }) end)
        check("[3] a right-click on a row with no item id does not throw and writes nothing",
            okN == true and ns.Judge:OverrideCount() == beforeNil and ns.AuctionPanel:KeepRow({ __name = "Ghost" }) == false,
            tostring(resN))
        check("[3] ...and says why", has(ns.AuctionPanel.Info().lastBlock, "row lost its item id"),
            tostring(ns.AuctionPanel.Info().lastBlock))
    end

    -- ============ 4 QM-142: the verdict chip is gone, and nothing replaces it
    -- The chip used to be this panel's only way to reach a NON-keep verdict; that
    -- belongs to the /fac window. What remains here is the right-click `keep`.
    do
        local ns = openAH(files, { bags = { [0] = { 2770 } } })
        local row = rowFor(2770)
        check("[4] one AH row to inspect", row ~= nil and #ahRows() == 1, ids())
        check("[4] the row has no chip frame", row ~= nil and rawget(row, "chip") == nil,
            row and tostring(rawget(row, "chip")))

        -- The row's own children: the only Button on it is the market strip, and no
        -- child string reads the verdict tag the chip used to paint.
        local buttons, tags = rowButtons(row), {}
        for _, t in ipairs(rowTexts(row)) do
            if t == "AH" then tags[#tags + 1] = t end
        end
        check("[4] ...no child string repeats the verdict", #tags == 0, table.concat(tags, ","))
        check("[4] ...and its only Button is the market strip",
            #buttons == 1 and buttons[1] == rawget(row, "strip"), #buttons)
        check("[4] the panel no longer exposes a chip cycle",
            type(ns.AuctionPanel.CycleRow) ~= "function")

        -- A left click is the row's SELL press now (QM-164), not a verdict: it
        -- writes no override, and the row registers BOTH buttons -- right keeps,
        -- left posts at the median (on release, never on press).
        local before = ns.Judge:OverrideCount()
        local regs = {}
        for _, b in ipairs(rawget(row, "__clicks") or {}) do regs[b] = true end
        local hLeft = scriptOf(row, "OnClick")
        local resL = hLeft and hLeft(row, "LeftButton")
        check("[4] a left-click on the row writes no verdict",
            type(resL) == "boolean" and ns.Judge:OverrideCount() == before and rowFor(2770) ~= nil,
            tostring(resL) .. " / " .. tostring(ns.Judge:OverrideCount()))
        check("[4] ...and the row registers both buttons (right = keep, left = the sell press)",
            regs.RightButtonUp == true and regs.LeftButtonUp == true,
            table.concat(rawget(row, "__clicks") or {}, ","))

        -- The panel's REMAINING verdict path, named: right-click = keep. It still
        -- writes the override and the row still leaves in the same frame.
        local okK = rightClick(row)
        check("[4] the right-click `keep` still changes a verdict from this panel",
            okK == true and overrideOf(ns, 2770) == "keep" and #ahRows() == 0,
            tostring(okK) .. " / " .. tostring(overrideOf(ns, 2770)))
    end

    -- ===================== 5 drag = one pickup of the row's own stack, never a post
    do
        local ns = openAH(files)
        local linen, ore = rowFor(2589), rowFor(2770)
        local drags = rawget(ore, "__drags") or {}
        check("[5] the row registers the left drag button", drags[1] == "LeftButton", table.concat(drags, ","))
        local started = dragStart(linen)
        check("[5] OnDragStart calls PickupContainerItem exactly once",
            #pickups == 1 and started == true, #pickups)
        check("[5] ...on the row's own stack (the first Linen stack: bag 0, slot 1)",
            pickups[1] and pickups[1].bag == 0 and pickups[1].slot == 1,
            pickups[1] and (tostring(pickups[1].bag) .. "/" .. tostring(pickups[1].slot)))
        check("[5] ...and never UseContainerItem (that would sell at a vendor)", #uses == 0, #uses)
        check("[5] the pickup is counted and remembered",
            ns.AuctionPanel.Info().picked == 1 and ns.AuctionPanel.Info().lastPick
            and ns.AuctionPanel.Info().lastPick.itemID == 2589, tostring(ns.AuctionPanel.Info().picked))
        dragStart(ore)
        check("[5] another row picks up ITS stack (bag 0, slot 3)",
            #pickups == 2 and pickups[2].bag == 0 and pickups[2].slot == 3 and ns.AuctionPanel.Info().picked == 2,
            #pickups)
        check("[5] the drag changed nothing in the saved verdicts", ns.Judge:OverrideCount() == 0)
        check("[5] ...and the rows are all still listed", #ahRows() == 3, ids())

        -- A stack that moved since the row was drawn is not picked up blind.
        local nsM, contents = openAH(files)
        local rowM = rowFor(2589)
        table.remove(contents[0], 1)
        local movedRes = dragStart(rowM)
        check("[5] a stack that moved is refused, not picked up",
            movedRes == false and #pickups == 0 and has(nsM.AuctionPanel.Info().lastBlock, "stack moved"),
            tostring(nsM.AuctionPanel.Info().lastBlock) .. " / " .. #pickups)

        -- The static proof: this file spells NO posting API. Read the shipped text
        -- itself. QM-164: the panel does post now -- through Logic/Posting.lua's
        -- P.PostPlan / P.PostAuction -- so the needles are the four
        -- C_AuctionHouse entry points and the two ways to drive Blizzard's own
        -- Post button; `AuctionHouseFrame:SetPostItem` (the sell-frame staging
        -- call) is Blizzard's frame method and is read with rawget, not spelled
        -- as a call.
        local code = srcText("UI/Auction.lua")
        check("[5] the file under test is the shipped UI/Auction.lua", type(code) == "string" and #code > 1000,
            type(code))
        -- The guardrail's own rule: prose about the posting API is allowed
        -- everywhere, so strip the comments before scanning the CODE.
        code = (code or ""):gsub("%-%-[^\n]*", "")
        local needles = { "C_AuctionHouse.PostItem", "C_AuctionHouse.PostCommodity",
            "C_AuctionHouse.ConfirmPostItem", "C_AuctionHouse.ConfirmPostCommodity",
            "PostButton:Click", "Click(" }
        local found = {}
        for _, n in ipairs(needles) do
            local at = code:find(n, 1, true)
            if at then
                local line = select(2, code:sub(1, at):gsub("\n", ""))
                found[#found + 1] = n .. " @line " .. (line + 1)
            end
        end
        out(("      grep UI/Auction.lua (%d bytes): C_AuctionHouse.PostItem=%s PostButton:Click=%s Click(=%s  -> %s"):format(
            #code, tostring(code:find("C_AuctionHouse.PostItem", 1, true) ~= nil),
            tostring(code:find("PostButton:Click", 1, true) ~= nil),
            tostring(code:find("Click(", 1, true) ~= nil),
            #found == 0 and "none found" or table.concat(found, "; ")))
        check("[5] the file spells no C_AuctionHouse posting call and clicks no Blizzard button",
            #found == 0, table.concat(found, "; "))
        check("[5] ...positive control: the same scan DOES find the pickup it is meant to make",
            code:find("C_Container.PickupContainerItem", 1, true) ~= nil)
        check("[5] ...and it never names UseContainerItem", code:find("UseContainerItem", 1, true) == nil)
        -- The lazy global is only ever read through rawget inside the placement code.
        local bad = {}
        for line in (code .. "\n"):gmatch("([^\n]*)\n") do
            local c = (line:gsub("%-%-.*$", ""))
            if c:find("AuctionHouseFrame", 1, true) and not c:find('rawget(_G, "AuctionHouseFrame")', 1, true) then
                bad[#bad + 1] = c:match("^%s*(.-)%s*$")
            end
        end
        check("[5] AuctionHouseFrame is only ever read with rawget (never a bare global)",
            #bad == 0, table.concat(bad, " | "))
    end

    -- ============================================================ 6 the placement
    do
        -- (a) room on the right.
        local ns, _, ah = openAH(files, { ah = { l = 100, b = 200, w = 800, h = 600 } })
        local p = panel()
        check("[6] room on the right -> the panel is on the RIGHT of the AH frame",
            ns.AuctionPanel.Info().side == "RIGHT" and ns.AuctionPanel.Info().anchored == "ah"
            and has(anchor(), "TOPLEFT") and anchorFrame() == ah and has(anchor(), ",8,0"), anchor())
        local pr, ar = panelRect(), cornersOf(ah)
        check("[6] ...and its rect does not overlap the AH frame", pr and not overlaps(pr, ar),
            pr and ("panel " .. pr.left .. ".." .. pr.right) or "no rect")
        check("[6] ...and it sits on the screen", pr and pr.left >= 2 and pr.right <= 1918, pr and pr.right)

        -- (b) no room on the right -> the LEFT.
        local nsL, _, ahL = openAH(files, { ah = { l = 1000, b = 200, w = 800, h = 600 } })
        check("[6] near the right edge the panel flips to the LEFT side",
            nsL.AuctionPanel.Info().side == "LEFT" and nsL.AuctionPanel.Info().anchored == "ah"
            and has(anchor(), "TOPRIGHT") and anchorFrame() == ahL and has(anchor(), ",-8,0"), anchor())
        local prL = panelRect()
        check("[6] ...still not over the AH frame, and on the screen",
            prL and not overlaps(prL, cornersOf(ahL)) and prL.left >= 2 and prL.right <= 1918,
            prL and (prL.left .. ".." .. prL.right))

        -- (c) neither side fits (a doublewide frame): park it above the bottom edge.
        local nsB, _, ahB = openAH(files, { ah = { l = 20, b = 500, w = 1880, h = 500 } })
        check("[6] no room either side -> BOTTOM, anchored to the screen with a positive lift",
            nsB.AuctionPanel.Info().side == "BOTTOM" and anchorFrame() == _G.UIParent
            and has(anchor(), "BOTTOM,") and (tonumber((rawget(panel(), "__pts")[1] or {})[5]) or 0) > 0,
            anchor())
        local prB = panelRect()
        check("[6] ...above the bottom edge and not over the AH frame",
            prB and prB.bottom > 0 and not overlaps(prB, cornersOf(ahB)), prB and (prB.bottom .. ".." .. prB.top))
        check("[6] ...the lift is the card's 120 when the frame is well above it",
            (rawget(panel(), "__pts")[1] or {})[5] == 120, anchor())

        -- (c2) a low doublewide frame: the park spot would sit on it, so it drops lower.
        local nsB2, _, ahB2 = openAH(files, { ah = { l = 20, b = 220, w = 1880, h = 700 } })
        local prB2 = panelRect()
        check("[6] a low doublewide frame: still BOTTOM, lowered so it is not over the frame",
            nsB2.AuctionPanel.Info().side == "BOTTOM" and prB2 and prB2.bottom >= 0
            and not overlaps(prB2, cornersOf(ahB2)), prB2 and (prB2.bottom .. ".." .. prB2.top))

        -- (d) once dragged, it stops auto-anchoring.
        local nsD, _, ahD = openAH(files, { ah = { l = 100, b = 200, w = 800, h = 600 } })
        local pD = panel()
        local before = #(rawget(pD, "__pts") or {})
        local drag = scriptOf(pD, "OnDragStart")
        -- The strict stub has no StartMoving, so the script throws AFTER it marked
        -- the panel as moved: that mark is what is under test.
        if drag then pcall(drag, pD) end
        rect(ahD, 1000, 200, 800, 600)       -- the AH frame moves: the panel must not follow
        fireEvent("BAG_UPDATE")
        _G.RUN_TIMERS()
        fireEvent("UI_SCALE_CHANGED")
        check("[6] after a drag the panel stays where the player put it",
            nsD.AuctionPanel.Info().moved == true and nsD.AuctionPanel.Info().anchored == "player"
            and nsD.AuctionPanel.Info().side == "RIGHT" and #(rawget(pD, "__pts") or {}) == before
            and has(anchor(), "TOPLEFT"), nsD.AuctionPanel.Info().anchored)

        -- (e) UI_SCALE_CHANGED re-places it, but only while it is shown.
        local nsS, _, ahS = openAH(files, { ah = { l = 100, b = 200, w = 800, h = 600 } })
        check("[6] fixture: on the right", nsS.AuctionPanel.Info().side == "RIGHT")
        rect(ahS, 1000, 200, 800, 600)
        fireEvent("UI_SCALE_CHANGED")
        check("[6] UI_SCALE_CHANGED re-places the shown panel (the AH moved: now LEFT)",
            nsS.AuctionPanel.Info().side == "LEFT", nsS.AuctionPanel.Info().side)
        fireEvent("AUCTION_HOUSE_CLOSED")
        rect(ahS, 100, 200, 800, 600)
        local ptsHidden = #(rawget(panel(), "__pts") or {})
        fireEvent("UI_SCALE_CHANGED")
        check("[6] ...and does nothing while it is hidden", nsS.AuctionPanel.Info().side == "LEFT"
            and #(rawget(panel(), "__pts") or {}) == ptsHidden, nsS.AuctionPanel.Info().side)
    end

    -- ====== 6b the lazy frame: SHOW can beat the layout, a bounded retry settles it
    do
        -- No AuctionHouseFrame at all yet (the client loads it on demand).
        local ns = openAH(files, { ah = false })
        local p = panel()
        check("[6] a frame that does not exist yet still opens the panel, parked at the screen edge",
            p and p:IsShown() == true and ns.AuctionPanel.Info().anchored == "screen"
            and has(anchor(), "TOPRIGHT,") and anchorFrame() == _G.UIParent, anchor())
        local cb = scriptOf(p, "OnUpdate")
        check("[6] ...and arms a bounded retry", cb ~= nil and (ns.AuctionPanel.Info().retryTicks or 0) > 0,
            tostring(ns.AuctionPanel.Info().retryTicks))
        local late = fakeAH({ l = 100, b = 200, w = 800, h = 600 })
        if cb then cb(p, 0.016) end
        check("[6] the retry anchors to the AH frame once it exists",
            ns.AuctionPanel.Info().anchored == "ah" and anchorFrame() == late and has(anchor(), "TOPLEFT"),
            tostring(ns.AuctionPanel.Info().anchored) .. " / " .. tostring(anchorFrame()))
        check("[6] ...and stops retrying once it settled",
            scriptOf(p, "OnUpdate") == nil and ns.AuctionPanel.Info().retryTicks == nil,
            tostring(ns.AuctionPanel.Info().retryTicks))

        -- A zero rectangle is "not laid out yet", exactly like nil.
        local ns0, _, ah0 = openAH(files, { ah = { w = 0, h = 0 } })
        check("[6] a 0x0 AH rect is not a rectangle to anchor to",
            ns0.AuctionPanel.Info().anchored == "screen" and anchorFrame() == _G.UIParent,
            tostring(ns0.AuctionPanel.Info().anchored))
        rect(ah0, 100, 200, 800, 600)
        _G.RUN_TIMERS(60)                      -- the C_Timer.After(0) Open() queued
        check("[6] the next-frame timer places it beside the AH once the rect is real",
            ns0.AuctionPanel.Info().anchored == "ah" and anchorFrame() == ah0, tostring(ns0.AuctionPanel.Info().anchored))

        -- A window that never lays out settles, it does not spin.
        local nsN = openAH(files, { ah = { noRect = true } })
        local pN = panel()
        local ticks = 0
        while true do
            local tick = scriptOf(pN, "OnUpdate")
            if not tick then break end
            tick(pN, 0.016)
            ticks = ticks + 1
            if ticks > 200 then break end
        end
        check("[6] a window that never gives a rect stays at the screen edge and the retry gives up",
            nsN.AuctionPanel.Info().anchored == "screen" and scriptOf(pN, "OnUpdate") == nil, tostring(ticks))
        check("[6] ...after a bounded number of ticks", ticks <= 62, ticks)
    end

    -- ======================================================== 7 combat refuses both
    do
        local ns = openAH(files)
        override("InCombatLockdown", function() return true end)
        said = {}
        local row, dragRow = rowFor(2770), rowFor(8888)
        local rDrag = dragStart(dragRow)
        local rKeep = rightClick(row)
        check("[7] in combat the drag picks nothing up", rDrag == false and #pickups == 0, #pickups)
        check("[7] ...the right-click writes no override", rKeep == false and ns.Judge:OverrideCount() == 0,
            ns.Judge:OverrideCount())
        check("[7] ...and all three rows are still listed", #ahRows() == 3 and ns.AuctionPanel.Info().recat == 0
            and ns.AuctionPanel.Info().picked == 0, ids())
        local info = ns.AuctionPanel.Info()
        check("[7] the counters say why", info.lastBlock == "in combat" and info.refused == 2,
            tostring(info.lastBlock) .. " / " .. tostring(info.refused))
        local lines = 0
        for _, l in ipairs(said) do if has(l, "Not while in combat.") then lines = lines + 1 end end
        check("[7] ...and each refusal said Not while in combat. in chat", lines == 2, lines)
        check("[7] /fac debug names the reason", has(ns.Debug.Build(), "blocked=in combat"))

        -- Positive control, same panel: out of combat the same two gestures work, and
        -- the spot the chip used to occupy still has no verdict on it.
        _G.InCombatLockdown = nil
        local okDrag = dragStart(dragRow)
        check("[7] out of combat the drag works again", okDrag == true and #pickups == 1
            and ns.AuctionPanel.Info().lastBlock == nil, #pickups)
        check("[7] ...and so does the right-click", rightClick(row) == true and overrideOf(ns, 2770) == "keep")
        local rowL = rowFor(2589)
        local beforeL = ns.Judge:OverrideCount()
        local hL = rowL and scriptOf(rowL, "OnClick")
        local resL = hL and hL(rowL, "LeftButton")
        check("[7] ...and a left-click is the sell press (it writes no verdict either)",
            type(resL) == "boolean" and ns.Judge:OverrideCount() == beforeL and overrideOf(ns, 2589) == nil,
            tostring(resL))
    end

    -- ================================================================ 8 /fac debug
    do
        -- Not built yet: the line says so and the dump builds nothing.
        local ns0 = openAH(files, { noShow = true, ah = false })
        local text0 = ns0.Debug.Build()
        check("[8] before any visit the dump has the line and builds nothing",
            has(text0, "\nahpanel    : shown=false side=none rows=0 picked=0 recat=0 blocked=- ahOpen=false")
            and _G.FacteurAuctionPanel == nil, tostring(text0:match("\nahpanel    : ([^\n]*)")))

        local ns = openAH(files)
        dragStart(rowFor(2589))
        rightClick(rowFor(2770))
        local lastBefore = ns.Judge.last
        local function snapshot()
            local st = ns.CallStats()
            local info = ns.AuctionPanel.Info()
            return table.concat({ st.errors, st.missing, st.missingCount, serialize(st.missingNames),
                reads, #pickups, #uses, #frames, info.rows, info.picked, info.recat, info.refused,
                info.clicks, serialize(ns.db.overrides) }, "|")
        end
        local before = snapshot()
        local text = ns.Debug.Build()
        local after = snapshot()
        local line = text:match("\nahpanel    : ([^\n]*)") or ""
        local pv, pa, pm = text:find("\nvendor     :", 1, true), text:find("\nahpanel    :", 1, true),
            text:find("\nmoney      :", 1, true)
        check("[8] the ahpanel header sits between vendor and money, in order",
            pv and pa and pm and pv < pa and pa < pm, tostring(pv) .. "/" .. tostring(pa) .. "/" .. tostring(pm))
        check("[8] ...as one line", text:find("\nahpanel    : [^\n]*\nmoney      :") ~= nil, line)
        check("[8] the line reads shown= / rows= / picked= / recat=",
            has(line, "shown=true") and has(line, "side=RIGHT") and has(line, "rows=2")
            and has(line, "picked=1") and has(line, "recat=1") and has(line, "blocked=-")
            and has(line, "ahOpen=true"), line)
        check("[8] building the dump did not move any other counter (CallStats, bag reads, pickups, frames, overrides)",
            before == after, before .. "  vs  " .. after)
        check("[8] ...and did not re-judge (Judge.last is the same table)", ns.Judge.last == lastBefore)

        -- Absent / hostile module: the section degrades, the dump still has every header.
        local saved = ns.AuctionPanel
        ns.AuctionPanel = nil
        check("[8] no module -> 'no auction panel module'",
            has(ns.Debug.Build(), "\nahpanel    : no auction panel module"))
        ns.AuctionPanel = { Info = function() error("boom") end }
        check("[8] a throwing Info -> 'panel state unreadable'",
            has(ns.Debug.Build(), "\nahpanel    : panel state unreadable"))
        ns.AuctionPanel = saved
        check("[8] the module put back reads normally again", has(ns.Debug.Build(), "ahpanel    : shown=true"))
    end

    -- ================================================ 9 QM-120 content rows
    -- The AH panel's rows take Main.RowBox's CONTENT height (QM-095), the icon
    -- rides the NAME line, the "-> toon" value rides the HINT line and
    -- the "N items" count sits in the header band. Every number here is a
    -- RESOLVED panel-local rect read from the anchors AS WRITTEN, at 1 row,
    -- 2 rows and a scrolling count, at four scales.
    do
        local SC = { 0.50, 0.64, 0.75, 1.00 }
        local HEAD_H, FOOT_H, EDGE, PAD, LIST_MAX, ROW_GAP = 30, 22, 1, 10, 380, 2

        local function openRows(scale, bags, plant)
            local ns = openAH(files, { scale = scale, bags = bags, noShow = true,
                bank = "Coppergate" })
            if plant then plant(ns) end
            fireEvent("AUCTION_HOUSE_SHOW")
            return ns
        end

        local function subOf()
            for _, k in ipairs(rawget(panel(), "__children") or {}) do
                if rawget(k, "__kind") == "FontString" then
                    local t = k:GetText()
                    if type(t) == "string" and t:match("%d+ items?") then return k end
                end
            end
        end

        -- LayoutRow re-anchors every child on every draw; the base stub's
        -- __points accumulate, so a re-draw is measured after clearing them.
        local function clearChildPts(rows)
            for _, r in ipairs(rows) do
                for _, c in ipairs({ r.icon, r.iconBorder,
                    r.label, r.value, r.hint }) do
                    rawset(c, "__points", nil)
                end
            end
        end

        -- (a)-(f) on one drawn state. tag names the fixture in the detail.
        local function checkGeometry(ns, scale, tag)
            geoReset()
            local rows = ahRows()
            local rowH, labelBox, lineGap, hintBox, topPad = ns.Main.RowBox()
            local frame = rectIn(panel())
            for i, r in ipairs(rows) do
                local rr = rectIn(r)
                -- (a) the row is the CONTENT height, and the two-line block
                -- plus two physical px of air fit inside it.
                check(("[9] row height == RowBox at %s (%d, scale %.2f)")
                        :format(tag, i, scale),
                    rr and math.abs(rr.h - rowH) < 0.01,
                    ("row h %.3f vs RowBox h %.3f"):format(rr and rr.h or -1, rowH))
                check(("[9] block fits the row at %s (%d, scale %.2f)")
                        :format(tag, i, scale),
                    rowH >= labelBox + lineGap + hintBox + 2 / scale,
                    ("rowH %.3f < label %d + gap %d + hint %d + 2px %.4f")
                        :format(rowH, labelBox, lineGap, hintBox, 2 / scale))
                -- (b) the block hangs from the row's TOP: the label's top is
                -- topPad below the row's top, the hint's bottom stays inside.
                local lr, hr = rectIn(r.label), rectIn(r.hint)
                check(("[9] block fits the row at %s (%d, scale %.2f) label/hint inside")
                        :format(tag, i, scale),
                    lr and hr and rr and lr.top <= rr.top + 0.01
                        and hr.bottom >= rr.bottom - 0.01,
                    ("label.top %.2f vs row.top %.2f; hint.bottom %.2f vs row.bottom %.2f")
                        :format(lr and lr.top or -999, rr and rr.top or -999,
                            hr and hr.bottom or -999, rr and rr.bottom or -999))
                -- (c) the icon and the quality border are centred on the NAME
                -- line (the label's own resolved mid) and inside the row. QM-142:
                -- the verdict chip that used to ride this line is gone.
                local ir, br = rectIn(r.icon), rectIn(r.iconBorder)
                local labelMid = lr and (lr.top + lr.bottom) / 2 or 0
                local iconMid = ir and (ir.top + ir.bottom) / 2 or 0
                local borderMid = br and (br.top + br.bottom) / 2 or 0
                check(("[9] name line at %s (%d, scale %.2f)")
                        :format(tag, i, scale),
                    math.abs(iconMid - labelMid) < 0.05
                        and math.abs(borderMid - labelMid) < 0.05
                        and insidePt(iconMid, rr),
                    ("icon mid %.2f border mid %.2f vs label mid %.2f")
                        :format(iconMid, borderMid, labelMid))
                -- (d2) QM-142: the name line ends at the row's INNER EDGE (its 2-unit
                -- inset) when the row has no strip, and one STRIP_GAP before the
                -- strip when it has one; the strip itself ends on that same edge.
                local mkR = rawget(r, "__market")
                local lrR, srR = rectIn(r.label), rectIn(r.strip)
                local endOK, endDetail
                if mkR and srR then
                    endOK = lrR and math.abs(lrR.right - (srR.left - 6)) < 0.05
                        and math.abs(srR.right - (rr.right - 2)) < 0.05
                    endDetail = ("label.right %.2f vs strip.left-6 %.2f; strip.right %.2f vs row.right-2 %.2f")
                        :format(lrR and lrR.right or -999, srR.left - 6,
                            srR.right, rr.right - 2)
                else
                    endOK = lrR and math.abs(lrR.right - (rr.right - 2)) < 0.05
                    endDetail = ("label.right %.2f vs row.right-2 %.2f")
                        :format(lrR and lrR.right or -999, rr.right - 2)
                end
                check(("[9] name/strip end on the inner edge at %s (%d, scale %.2f)")
                        :format(tag, i, scale),
                    endOK and true or false, endDetail)
                -- (d) the value shares the HINT line and stays inside the row.
                local vr = rectIn(r.value)
                local hintMid = hr and (hr.top + hr.bottom) / 2 or 0
                local valueMid = vr and (vr.top + vr.bottom) / 2 or 0
                check(("[9] value on the hint line at %s (%d, scale %.2f)")
                        :format(tag, i, scale),
                    vr and math.abs(valueMid - hintMid) < 0.05 and insidePt(valueMid, rr),
                    ("value mid %.2f vs hint mid %.2f; value y %.2f..%.2f in %.2f..%.2f")
                        :format(valueMid, hintMid, vr and vr.top or -999,
                            vr and vr.bottom or -999, rr and rr.top or -999,
                            rr and rr.bottom or -999))
            end
            -- (g2) QM-142: every drawn row is chip-free, in every fixture and at
            -- every scale -- no chip frame, no verdict-tag string.
            local chipped = {}
            for i, r in ipairs(rows) do
                if rawget(r, "chip") ~= nil then chipped[#chipped + 1] = "frame " .. i end
                for _, t in ipairs(rowTexts(r)) do
                    if t == "AH" then chipped[#chipped + 1] = "text " .. i end
                end
            end
            check(("[9] every row is chip-free at %s (scale %.2f)"):format(tag, scale),
                #chipped == 0, table.concat(chipped, ","))
            -- (e) consecutive rows are exactly rowH + ROW_GAP apart, and the
            -- content and the panel carry the same rowH.
            for i = 2, #rows do
                local a, b = rectIn(rows[i - 1]), rectIn(rows[i])
                check(("[9] pitch/viewport at %s (rows %d-%d, scale %.2f)")
                        :format(tag, i - 1, i, scale),
                    a and b and math.abs((a.top - b.top) - (rowH + ROW_GAP)) < 0.01,
                    ("pitch %.3f vs rowH %s + gap %d")
                        :format(a and b and (a.top - b.top) or -1, tostring(rowH), ROW_GAP))
            end
            local content = _G.FacteurAuctionContent
            local n = #rows
            local blocks = (n > 0) and (n * rowH + (n - 1) * ROW_GAP) or 0
            local viewH = math.min(math.max(blocks, rowH), LIST_MAX)
            local _, ch = sizeAs(content)
            check(("[9] pitch/viewport at %s (content, scale %.2f)"):format(tag, scale),
                math.abs((ch or -1) - (blocks + PAD)) < 0.01,
                ("content h %.3f vs blocks %s + pad %d"):format(ch or -1, tostring(blocks), PAD))
            check(("[9] pitch/viewport at %s (panel, scale %.2f)"):format(tag, scale),
                frame and math.abs((frame.h or -1)
                    - (HEAD_H + FOOT_H + 2 * EDGE + 2 * PAD + viewH)) < 0.01,
                ("panel h %.3f vs %d+%d+%d+%d+view %s"):format(frame and frame.h or -1,
                    HEAD_H, FOOT_H, 2 * EDGE, 2 * PAD, tostring(viewH)))
            -- (f) the count lives in the header band, clear of every row.
            local sub = subOf()
            local sr = sub and rectIn(sub) or nil
            local bandOK = sr and sr.top <= 0.01 and sr.bottom >= -HEAD_H - 0.01
                and sr.top >= -HEAD_H - 0.01 and sr.bottom <= 0.01
            local clash = nil
            for _, r in ipairs(rows) do
                local rr, vr = rectIn(r), rectIn(r.value)
                if sr and (rectsOverlap(sr, rr) or rectsOverlap(sr, vr)) then
                    clash = r
                end
            end
            check(("[9] count label in the header at %s (scale %.2f)"):format(tag, scale),
                bandOK and not clash,
                ("sub y %.2f..%.2f band 0..-%d; clash=%s"):format(sr and sr.top or -999,
                    sr and sr.bottom or -999, HEAD_H,
                    clash and tostring(rawget(clash, "__name")) or "no"))
        end

        -- Two rows: the player's own "You set this" and the long reagent
        -- sentence (the screenshot's two defect shapes).
        for _, scale in ipairs(SC) do
            local ns = openRows(scale, { [0] = { 2770, 8888 } }, function(nsp)
                nsp.Judge:SetOverride(2770, "auction", nil)
            end)
            check(("[9] fixture: two rows drawn at scale %.2f"):format(scale),
                #ahRows() == 2, tostring(#ahRows()))
            check(("[9] fixture: row 1 is the player's override at %.2f"):format(scale),
                ahRows()[1] and has(hintOf(ahRows()[1]), "You set this"),
                ahRows()[1] and tostring(hintOf(ahRows()[1])))
            check(("[9] fixture: row 2 is the reagent sentence at %.2f"):format(scale),
                ahRows()[2] and has(hintOf(ahRows()[2]), "reagent -> AH"),
                ahRows()[2] and tostring(hintOf(ahRows()[2])))
            checkGeometry(ns, scale, "2 rows")
        end

        -- One row.
        for _, scale in ipairs(SC) do
            local ns = openRows(scale, { [0] = { 2770 } }, function(nsp)
                nsp.Judge:SetOverride(2770, "auction", nil)
            end)
            check(("[9] fixture: one row drawn at scale %.2f"):format(scale),
                #ahRows() == 1, tostring(#ahRows()))
            checkGeometry(ns, scale, "1 row")
        end

        -- A scrolling count: 13 auction rows -> blocks 414 > LIST_MAX 380, so
        -- the viewport caps and the last row must still be laid out whole.
        local many = { 2589, 8888, 2770 }
        for i = 1, 10 do many[#many + 1] = 2600 + i end
        local nsM = openRows(0.64, { [0] = many }, nil)
        check("[9] fixture: 13 scrolling rows drawn at 0.64", #ahRows() == 13, tostring(#ahRows()))
        checkGeometry(nsM, 0.64, "13 rows")

        -- (g) a uiScale change re-lays the POOLED rows: draw at 0.64, switch
        -- the cvar to 0.5, fire UI_SCALE_CHANGED, and the SAME frames carry
        -- 0.5 geometry (Skin's own watcher refreshed the scale + fonts first).
        local nsG = openRows(0.64, { [0] = { 2770, 8888 } }, function(nsp)
            nsp.Judge:SetOverride(2770, "auction", nil)
        end)
        local pooled = ahRows()
        check("[9] scale change fixture: two pooled rows at 0.64",
            #pooled == 2 and math.abs((select(2, sizeAs(pooled[1]))) - 30) < 0.01,
            ("rows %d, row h %.1f"):format(#pooled, select(2, sizeAs(pooled[1])) or -1))
        override("C_CVar", { GetCVar = function(k)
            if k == "uiScale" then return "0.5" end
            return nil
        end })
        clearChildPts(pooled)
        fireEvent("UI_SCALE_CHANGED")
        local rowH, labelBox = nsG.Main.RowBox()
        check("[9] scale change re-lays the pool (RowBox follows the new scale)",
            math.abs(rowH - 35) < 0.01 and math.abs(labelBox - 16) < 0.01,
            ("RowBox h %.3f label %.3f (want 35 / 16 at 0.5)")
                :format(rowH, labelBox))
        for i, r in ipairs(pooled) do
            geoReset()
            local rr, lr, hr = rectIn(r), rectIn(r.label), rectIn(r.hint)
            local vr = rectIn(r.value)
            local labelMid = lr and (lr.top + lr.bottom) / 2 or 0
            local hintMid = hr and (hr.top + hr.bottom) / 2 or 0
            local valueMid = vr and (vr.top + vr.bottom) / 2 or 0
            check(("[9] scale change re-lays pooled row %d (h, block, name line, hint line)")
                    :format(i),
                rr and math.abs(rr.h - rowH) < 0.01
                    and hr and rr and hr.bottom >= rr.bottom - 0.01
                    and math.abs(valueMid - hintMid) < 0.05,
                ("row h %.2f (want %.2f) hint.bottom %.2f vs %.2f value mid %.2f vs %.2f")
                    :format(rr and rr.h or -1, rowH, hr and hr.bottom or -999,
                        rr and rr.bottom or -999, valueMid, hintMid))
        end
    end

    -- ====================== 10 QM-134: the market strip and the third line
    -- The history is built through Logic/Market.lua's OWN record shape: each scan
    -- is `{ t, auctions, agg = M.AggPack(list) }` exactly as the recorder commits
    -- it, never a hand-written series. The panel reads it through M.Series, so a
    -- pack/record bug shows up here as a wrong bar, not as a passing fixture.
    do
        local NOW = 11800            -- openAH's planted clock (plantPrices)
        local nsM = loadFresh(files)
        check("[10] the market module and its pack path exist",
            type(nsM.Market) == "table" and type(nsM.Market.AggPack) == "function"
                and type(nsM.Market.Series) == "function" and type(nsM.Market.Scans) == "function",
            type(nsM.Market))

        --- Plant `series` = { { t, auctions, items = { [id] = {min,n,units,median,d5} } } }
        --- as the recorder's own scans for the live house, and turn the recorder on.
        local function plant(ns, series, opts)
            opts = opts or {}
            local key = ns.Prices.HouseKey() or "unknown"
            if type(ns.db.flags) ~= "table" then ns.db.flags = {} end
            ns.db.flags.recorder = true
            if opts.panelmarket ~= nil then ns.db.flags.panelmarket = opts.panelmarket end
            local scans = {}
            for i = 1, #series do
                local sc = series[i]
                local agg = {}
                for id, v in pairs(sc.items) do
                    agg[#agg + 1] = { id = tonumber(id), min = v.min, n = v.n,
                        units = v.units, median = v.median, d5 = v.d5 }
                end
                table.sort(agg, function(a, b) return a.id < b.id end)
                scans[#scans + 1] = { t = sc.t, auctions = sc.auctions or 1000,
                    items = #agg, watch = 0, ms = 1, wf = 1, secret = 0, skipped = 0,
                    pass = 1, agg = ns.Market.AggPack(agg), lad = "" }
            end
            ns.db.market = { v = 1, houses = { [key] = { scans = scans } }, watch = {} }
            return key
        end

        --- One scan's aggregate row for item `id`.
        local function at(id, min, units, lots, median, d5)
            return { min = min, n = lots, units = units, median = median or min, d5 = d5 or min }
        end

        --- 9 scans of Copper Ore, rising; the newest four of the fixture below.
        local function rising(count, step, t0)
            local s = {}
            for i = 1, count do
                s[i] = { t = (t0 or NOW) - (count - i) * 900, auctions = 1000 + i,
                    items = { [2770] = at(2770, 100 + (i - 1) * (step or 100), 20 + i, 3) } }
            end
            return s
        end

        local function marketTextOf(row)
            return row and row.market and row.market:GetText() or nil
        end

        --- A re-draw re-anchors every child, and the base stub's FontString
        --- ClearAllPoints is a no-op: the points ACCUMULATE, so a geometry read
        --- after a second draw would mix two scales (the QM-120 lesson, block [9]).
        local function clearPts(rows)
            for _, r in ipairs(rows) do
                for _, c in ipairs({ r.icon, r.iconBorder,
                    r.label, r.value, r.hint, r.market, r.strip }) do
                    rawset(c, "__points", nil)
                end
                for _, b in ipairs(r.bars or {}) do rawset(b, "__points", nil) end
            end
        end

        local function shownBars(row)
            local list = {}
            for i = 1, 7 do
                local b = row and row.bars and row.bars[i]
                if b and b:IsShown() then list[#list + 1] = b end
            end
            return list
        end

        --- QM-154: the price LINE's two pools, read the same way (index order).
        local function shownDots(row)
            local list = {}
            for i = 1, 7 do
                local d = row and row.dots and row.dots[i]
                if d and d:IsShown() then list[#list + 1] = d end
            end
            return list
        end

        --- QM-167: the price LINE's SEGMENTS. One per adjacent pair of samples
        --- (BAR_BARS - 1 at most), each a run of 4 one-pixel columns; a segment
        --- is ON when its FIRST column is shown (the draw shows or hides all
        --- four together, so one column is the segment's state).
        local function shownSegs(row)
            local list = {}
            for i = 1, 6 do
                local seg = row and row.segs and row.segs[i]
                if seg and seg[1] and seg[1]:IsShown() then list[#list + 1] = i end
            end
            return list
        end

        --- QM-171: one segment's drawn pixels in WALK order -- { x, y } in
        --- physical px off the strip's bottom-left corner (uiScale 1 here), y =
        --- the pixel's row (bottom + 1, the same convention pointYs uses for a
        --- dot). The pool is in walk order by construction, so a max-step test
        --- reads consecutive pixels of the CURVE, never a sorted set.
        local function segPixels(row, i)
            local seg = row and row.segs and row.segs[i]
            if not seg then return {} end
            geoReset()
            local s = rectIn(row.strip)
            local out = {}
            for c = 1, #seg do
                local t = seg[c]
                if t and t:IsShown() then
                    local r = rectIn(t)
                    if r and s then
                        out[#out + 1] = { x = math.floor(r.left - s.left + 0.5),
                            y = math.floor(r.bottom - s.bottom + 0.5) + 1 }
                    end
                end
            end
            return out
        end

        --- One segment's pixels as "x/y x/y ...", the diagnostic AND the pin.
        local function pixStr(list)
            local t = {}
            for i = 1, #list do t[i] = list[i].x .. "/" .. list[i].y end
            return table.concat(t, " ")
        end

        --- Every drawn line pixel of the row, segments in index order.
        local function linePixels(row)
            local out = {}
            for i = 1, 6 do
                local px = segPixels(row, i)
                for j = 1, #px do out[#out + 1] = px[j] end
            end
            return out
        end

        --- QM-171 (a): the worst Chebyshev distance from a median VERTEX (the
        --- drawn dot, unchanged from QM-154) to the nearest DRAWN LINE pixel.
        --- The dot does not count as the line: the curve itself must reach every
        --- real value, or it is a fitted shape wearing the data's colour.
        local function worstVertexGap(row)
            local lp = linePixels(row)
            geoReset()
            local s = rectIn(row and row.strip)
            local worst, at, idx = 0, -1, 0
            for i = 1, 7 do
                local d = row and row.dots and row.dots[i]
                if d and d:IsShown() and s then
                    idx = idx + 1
                    local dr = rectIn(d)
                    local vx = math.floor(dr.left - s.left + 0.5)
                    local vy = math.floor(dr.bottom - s.bottom + 0.5) + 1
                    local best = 999
                    for j = 1, #lp do
                        local dx, dy = lp[j].x - vx, lp[j].y - vy
                        if dx < 0 then dx = -dx end
                        if dy < 0 then dy = -dy end
                        local m = (dx > dy) and dx or dy
                        if m < best then best = m end
                    end
                    if best > worst then worst, at = best, idx end
                end
            end
            return worst, at
        end

        --- QM-171 (b): the largest step between two CONSECUTIVE drawn pixels of
        --- one run, on either axis. Adjacent segments join only when their x's
        --- meet; a hidden segment is a HOLE, so its neighbours are different
        --- runs (a gap is not a step). The QM-167 raster drew one texture per
        --- COLUMN, so this read the column's 3-4 px rise; a spline walked one
        --- pixel at a time caps it at 1.
        local function maxStep(row)
            local worst, at, prev = 0, "", nil
            for i = 1, 6 do
                local px = segPixels(row, i)
                if #px == 0 then
                    prev = nil
                else
                    if prev and px[1].x ~= prev.x + 1 then prev = nil end
                    for j = 1, #px do
                        if prev then
                            local dx, dy = px[j].x - prev.x, px[j].y - prev.y
                            if dx < 0 then dx = -dx end
                            if dy < 0 then dy = -dy end
                            local m = (dx > dy) and dx or dy
                            if m > worst then
                                worst, at = m, ("seg %d px %d (%d/%d -> %d/%d)"):format(
                                    i, j, prev.x, prev.y, px[j].x, px[j].y)
                            end
                        end
                        prev = px[j]
                    end
                end
            end
            return worst, at
        end

        --- QM-171 (d): every pixel within 1 px of the straight chord between two
        --- vertices -- the integer cross-product distance over the chord's
        --- length, so no float rasteriser is re-implemented here.
        local function onChord(list, x1, y1, x2, y2)
            local dx, dy = x2 - x1, y2 - y1
            local tol = math.sqrt(dx * dx + dy * dy) + 0.001
            local worst, detail = 0, "empty"
            for i = 1, #list do
                local p = list[i]
                local err = math.abs(dy * (p.x - x1) - dx * (p.y - y1))
                if err > worst then
                    worst, detail = err, ("%d/%d is %.1f from the chord"):format(
                        p.x, p.y, err)
                end
            end
            return #list > 1 and worst <= tol, detail
        end

        --- QM-154: the price LINE's value is its points' POSITION, not their 1 px
        --- box -- read the resolved offset from the strip's bottom edge, plus the
        --- one px the dash itself occupies (it is anchored at (y - LINE_H)).
        local function pointYs(row)
            local list = shownDots(row)
            if not list[1] then return {} end
            geoReset()
            local s = rectIn(row.strip)
            local t = {}
            for i, d in ipairs(list) do
                local dr = rectIn(d)
                t[i] = (dr and s) and ((dr.bottom - s.bottom) + 1) or -1
            end
            return t
        end

        --- The heights of a shown pool, in draw order.
        local function heights(list)
            local t = {}
            for i, w in ipairs(list) do t[i] = select(2, sizeAs(w)) end
            return t
        end

        local function sameList(got, want)
            if #got ~= #want then return false end
            for i = 1, #want do
                if math.abs((got[i] or -1) - want[i]) > 0.01 then return false end
            end
            return true
        end

        -- (a) 1, 3 and 7+ scans: bar count and order ---------------------------
        local nsA = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsA, { { t = NOW - 600, auctions = 1500, items = { [2770] = at(2770, 300, 7, 2) } } })
        nsA.AuctionPanel.Draw()
        local rowA = rowFor(2770)
        check("[10] (a) one scan draws ONE bar", rowA and #shownBars(rowA) == 1,
            rowA and #shownBars(rowA))
        check("[10] (a) ...and the strip is shown at 3 px wide (1 bar, no gaps)",
            rowA and rowA.strip:IsShown() and math.abs((select(1, sizeAs(rowA.strip)) or -1) - 3) < 0.01,
            rowA and rowA.strip and select(1, sizeAs(rowA.strip)))

        local ns3 = openAH(files, { bags = { [0] = { 2770 } } })
        plant(ns3, rising(3))
        ns3.AuctionPanel.Draw()
        local row3 = rowFor(2770)
        check("[10] (a) three scans draw three bars",
            row3 and #shownBars(row3) == 3 and math.abs((select(1, sizeAs(row3.strip)) or -1) - 11) < 0.01,
            row3 and (#shownBars(row3) .. " bars, strip " .. tostring(select(1, sizeAs(row3.strip)))))
        -- QM-167: the LINE between scans is one segment per adjacent pair.
        -- QM-171: each segment is now a Catmull-Rom SPLINE path walked one pixel
        -- at a time. This window's medians are 100/200/300 on its OWN 100..300
        -- range, i.e. rows 1/7/12, so the curve rises 11 rows over the strip's
        -- 8 px and every column carries a vertical run. The literals ARE the
        -- raster -- (x/y) per drawn pixel, in walk order -- not a re-run of the
        -- draw's own helper: segment 1 starts ON vertex 1/1 (row 1) and segment 2
        -- starts ON 5/7 and ends ON 9/12 (the newest median).
        local segs3 = shownSegs(row3)
        check("[10] (a) a 3-scan window draws TWO segments (one per adjacent pair)",
            #segs3 == 2 and segs3[1] == 1 and segs3[2] == 2, table.concat(segs3, ","))
        local p31, p32 = segPixels(row3, 1), segPixels(row3, 2)
        check("[10] (a) QM-171 the spline's pixels follow the curve (literal walk, 1->7->12)",
            pixStr(p31) == "1/1 2/2 2/3 3/4 4/5 4/6"
                and pixStr(p32) == "5/7 6/8 7/9 7/10 8/11 9/12",
            pixStr(p31) .. " | " .. pixStr(p32))
        -- QM-171 (a) THE HONESTY PIN: the curve must pass within 1 px of EVERY
        -- median vertex. Read against the dots (the QM-154 vertex marks, which
        -- this card did not touch), so a fitted curve -- one that smooths the
        -- shape instead of interpolating the data -- fails even though it looks
        -- right. A dot is not a substitute for the line: only drawn LINE pixels
        -- count.
        local gap3, at3 = worstVertexGap(row3)
        check("[10] (a) QM-171 the spline passes within 1 px of every median vertex",
            gap3 <= 1, ("worst gap %d px at vertex %d"):format(gap3, at3))
        -- QM-171 (b) SMOOTHNESS: consecutive drawn pixels of one run are at most
        -- 1 px apart on either axis, so the QM-167 stair (a whole 3-4 px column
        -- byte per step) is gone. The max step is pinned at 1, not merely capped:
        -- the walk always advances a pixel, so 0 would mean nothing was drawn.
        local step3, atStep3 = maxStep(row3)
        check("[10] (b) QM-171 the drawn curve steps 1 px at a time (no stair)",
            step3 == 1, ("max step %d px -- %s"):format(step3, atStep3))

        local ns9 = openAH(files, { bags = { [0] = { 2770 } } })
        -- 9 scans whose NEWEST 7 window ({800..200}) has a different shape from
        -- the OLDEST 7 ({100,900,800..400}), so the height list below can tell
        -- the two windows apart: an "oldest first" window reads 1,12,11,9,8,7,5.
        do
            local mins = { 100, 900, 800, 700, 600, 500, 400, 300, 200 }
            local s = {}
            for i = 1, #mins do
                s[i] = { t = NOW - (#mins - i) * 900, auctions = 1000 + i,
                    items = { [2770] = at(2770, mins[i], 10, 2) } }
            end
            plant(ns9, s)
        end
        ns9.AuctionPanel.Draw()
        local row9 = rowFor(2770)
        local bars9 = shownBars(row9)
        check("[10] (a) 9 scans draw the NEWEST 7 bars", #bars9 == 7
            and math.abs((select(1, sizeAs(row9.strip)) or -1) - 27) < 0.01,
            #bars9 .. " bars, strip " .. tostring(select(1, sizeAs(row9.strip))))
        -- The window is the newest seven ({800,700,600,500,400,300,200}). QM-154:
        -- the PRICE line follows those on its own window min..max -> 12,10,8,7,5,3,1
        -- (oldest-left); the volume bars are all 10 units, i.e. a flat window and
        -- therefore half height on their OWN scale.
        local gotP = pointYs(row9)
        check("[10] (a) ...the price LINE climbs oldest-left on its own median scale (12,10,8,7,5,3,1)",
            sameList(gotP, { 12, 10, 8, 7, 5, 3, 1 }), table.concat(gotP, ","))
        local gotV = heights(shownBars(row9))
        check("[10] (a) ...a flat volume window draws every bar at half height (6)",
            sameList(gotV, { 6, 6, 6, 6, 6, 6, 6 }), table.concat(gotV, ","))
        -- ...and on SCREEN: bar i's left edge is (i-1) * (3 px bar + 1 px gap)
        -- from the strip's own left edge. A reversed draw passes the height list
        -- above (it reads bar INDEX) and fails here.
        geoReset()
        local stripL = rectIn(row9.strip)
        local posOK, posDetail = true, {}
        for i, b in ipairs(bars9) do
            local br = rectIn(b)
            posDetail[i] = br and (br.left - stripL.left) or -999
            if not br or math.abs((br.left - stripL.left) - (i - 1) * 4) > 0.01 then posOK = false end
        end
        check("[10] (a) ...bar i sits (i-1) * 4 px right of the strip's left edge",
            posOK, table.concat(posDetail, ","))
        -- QM-171: seven vertices in one run -- the case the spline exists for.
        -- The same two pins as the 3-scan window, on the full strip: every median
        -- reached (a) and a 1 px walk between pixels (b).
        local gap9, at9 = worstVertexGap(row9)
        check("[10] (a) QM-171 ...and a 7-scan spline still passes within 1 px of all seven medians",
            gap9 <= 1, ("worst gap %d px at vertex %d"):format(gap9, at9))
        local step9, atStep9 = maxStep(row9)
        check("[10] (b) QM-171 ...and its 33 px are walked 1 px at a time",
            step9 == 1, ("max step %d px -- %s"):format(step9, atStep9))


        -- (b) heights against a hand computation ------------------------------
        -- Rising {100,200,300,400}: (v-100)/300*11 + 1, rounded -> 1,5,8,12.
        local nsB = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsB, {
            { t = NOW - 3600, items = { [2770] = at(2770, 100, 10, 2) } },
            { t = NOW - 2700, items = { [2770] = at(2770, 200, 10, 2) } },
            { t = NOW - 1800, items = { [2770] = at(2770, 300, 10, 2) } },
            { t = NOW - 900, items = { [2770] = at(2770, 400, 33, 5, 390, 380) } },
        })
        nsB.AuctionPanel.Draw()
        local rowB = rowFor(2770)
        -- QM-154: this fixture's PRICES rise (100..400) and its VOLUME does not
        -- (10 units a scan, 33 on the last), so it separates the two scales. The
        -- LINE follows the MEDIANS (100, 200, 300, 390 -- the last scan's median
        -- is 390, not its min 400), i.e. 1,5,9,12: a min-scaled line would read
        -- 1,5,8,12 instead.
        local hs = pointYs(rowB)
        check("[10] (b) rising prices: the LINE follows the medians at 1,5,9,12 (not the mins)",
            sameList(hs, { 1, 5, 9, 12 }), table.concat(hs, ","))
        local hv = heights(shownBars(rowB))
        check("[10] (b) ...and the volume bars keep their own scale (1,1,1,12)",
            sameList(hv, { 1, 1, 1, 12 }), table.concat(hv, ","))
        -- The bars wear the volume hue (white at QM-044's top ramp step) and the
        -- line the accent token -- the newest scan is the accent POINT now, not
        -- an accent bar.
        local accB = nsB.Skin.T.accent
        local bv = rowB and rowB.bars and rowB.bars[1] and rowB.bars[1].__vc
        local dv = rowB and rowB.dots and rowB.dots[3] and rowB.dots[3].__vc
        -- QM-167: the bar half of this pin only read the ALPHA, so a bar painted in
        -- the accent at .55 passed a check whose own sentence says it is white.
        -- The RGB is read now (C.text is the white ramp step, 1/1/1).
        check("[10] (b) ...the bars are white at .55 and the line is the accent token",
            bv and bv[4] == 0.55
                and math.abs((bv[1] or -1) - 1) < 1e-6
                and math.abs((bv[2] or -1) - 1) < 1e-6
                and math.abs((bv[3] or -1) - 1) < 1e-6
                and dv and dv[4] == 1
                and math.abs((dv[1] or -1) - accB[1]) < 1e-6
                and math.abs((dv[2] or -1) - accB[2]) < 1e-6
                and math.abs((dv[3] or -1) - accB[3]) < 1e-6,
            tostring(bv and table.concat(bv, ",")) .. " / " .. tostring(dv and table.concat(dv, ",")))

        -- (f) QM-154 redraws the strip's CONTENTS only: the rising-4 row's own
        -- rect, its two text lines, the third line and the strip's frame are the
        -- bytes the QM-134 build drew (literal re-pin; a move here is a finding).
        geoReset()
        local rrF, lrF, hrF, vrF = rectIn(rowB), rectIn(rowB.label), rectIn(rowB.hint), rectIn(rowB.value)
        local mrF, srF = rectIn(rowB.market), rectIn(rowB.strip)
        local sigF = ("%.4f|%.2f|%.2f|%.2f|%.2f|%.2f|%.2f|%.2f|%.2f|%.2f|%.2f"):format(
            rrF and rrF.h or -1, lrF and lrF.left or -1, lrF and lrF.right or -1,
            hrF and hrF.top or -1, hrF and hrF.bottom or -1,
            vrF and vrF.left or -1, vrF and vrF.right or -1,
            mrF and mrF.left or -1, mrF and mrF.right or -1,
            srF and srF.left or -1, srF and srF.right or -1)
        local wantF = "38.0000|44.00|315.60|-57.00|-64.00|336.60|336.60|44.00|336.60|321.60|336.60"
        check("[10] (f) the row, its lines, the third line and the strip's frame did not move",
            sigF == wantF, sigF)
        -- QM-167: one segment per adjacent pair of samples -- the rising-4 row
        -- has three, and the 1 px gap between two columns is now part of a
        -- 4-column diagonal rather than a riser on its own.
        local segsB = shownSegs(rowB)
        check("[10] (b) ...and the row draws one segment per adjacent pair (3)",
            #segsB == 3 and segsB[1] == 1 and segsB[2] == 2 and segsB[3] == 3,
            table.concat(segsB, ","))
        -- QM-171 (a): the rising-4 row's curve reaches all four medians (rows
        -- 1/5/9/12) and is walked a pixel at a time, like the 3- and 7-scan rows.
        local gapB, atB = worstVertexGap(rowB)
        check("[10] (a) QM-171 ...the 4-scan spline passes within 1 px of every median",
            gapB <= 1, ("worst gap %d px at vertex %d"):format(gapB, atB))
        local stepB, atStepB = maxStep(rowB)
        check("[10] (b) QM-171 ...and its pixels step 1 px at a time",
            stepB == 1, ("max step %d px -- %s"):format(stepB, atStepB))
        -- QM-171 (a) THE FITTED-CURVE NEGATIVE: a peak (100 -> 300 -> 100) is
        -- where an APPROXIMATING curve is unmistakable -- a B-spline through
        -- these three medians would sit 4 rows BELOW the peak. The honesty pin
        -- is read on this shape for exactly that reason: a curve that smooths
        -- instead of interpolating cannot pass it.
        local nsPeak = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsPeak, {
            { t = NOW - 1800, items = { [2770] = at(2770, 100, 10, 2) } },
            { t = NOW - 900, items = { [2770] = at(2770, 300, 10, 2) } },
            { t = NOW, items = { [2770] = at(2770, 100, 10, 2) } },
        })
        nsPeak.AuctionPanel.Draw()
        local peakRow = rowFor(2770)
        local gapPk, atPk = worstVertexGap(peakRow)
        check("[10] (a) QM-171 a peak's spline still touches the median at the top (within 1 px)",
            gapPk <= 1 and sameList(pointYs(peakRow), { 1, 12, 1 }),
            ("worst gap %d px at vertex %d; dots %s"):format(gapPk, atPk,
                table.concat(pointYs(peakRow), ",")))
        local stepPk = maxStep(peakRow)
        check("[10] (b) QM-171 ...and the peak is walked 1 px at a time too",
            stepPk == 1, ("max step %d px"):format(stepPk))
        -- ...and the SHAPE is the spline's, not a straightened polyline: past the
        -- peak the curve HANGS HIGH (the tangent at the top is flat), so the
        -- pixels below the peak differ from the chord by a row. Pinned as the
        -- walk itself, so replacing the spline with per-pair chords fails here
        -- even though it would still touch every vertex.
        check("[10] (b) QM-171 ...and past the peak the curve hangs high (the spline's shape)",
            pixStr(segPixels(peakRow, 1)) == "1/1 2/2 2/3 2/4 3/5 3/6 3/7 3/8 4/9 4/10 4/11"
                and pixStr(segPixels(peakRow, 2)) == "5/12 6/11 7/10 7/9 7/8 8/7 8/6 8/5 8/4 9/3 9/2 9/1",
            pixStr(segPixels(peakRow, 1)) .. " | " .. pixStr(segPixels(peakRow, 2)))
        -- (a) QM-154: the bars are scaled to the WINDOW'S OWN VOLUME -- the SAME
        -- 20 units draw a full bar in a 20-max window and a half one in a 40-max
        -- window, with the price held flat so the line cannot answer for them.
        local nsV1 = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsV1, {
            { t = NOW - 900, items = { [2770] = at(2770, 250, 10, 2) } },
            { t = NOW, items = { [2770] = at(2770, 250, 20, 2) } },
        })
        nsV1.AuctionPanel.Draw()
        local hV1 = heights(shownBars(rowFor(2770)))
        check("[10] (a) a 10..20 unit window draws bars 1,12 (its own max)",
            sameList(hV1, { 1, 12 }), table.concat(hV1, ","))
        local nsV2 = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsV2, {
            { t = NOW - 1800, items = { [2770] = at(2770, 250, 10, 2) } },
            { t = NOW - 900, items = { [2770] = at(2770, 250, 20, 2) } },
            { t = NOW, items = { [2770] = at(2770, 250, 40, 2) } },
        })
        nsV2.AuctionPanel.Draw()
        local hV2 = heights(shownBars(rowFor(2770)))
        check("[10] (a) ...the same 20 units in a 10..40 window draw 5, not 12 (a per-window max)",
            sameList(hV2, { 1, 5, 12 }), table.concat(hV2, ","))
        -- Opposite directions: price 100->300 while volume falls 30->10. Bars
        -- scaled from the price window would read 1,7,12 here.
        local nsV3 = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsV3, {
            { t = NOW - 1800, items = { [2770] = at(2770, 100, 30, 2) } },
            { t = NOW - 900, items = { [2770] = at(2770, 200, 20, 2) } },
            { t = NOW, items = { [2770] = at(2770, 300, 10, 2) } },
        })
        nsV3.AuctionPanel.Draw()
        local rowV3 = rowFor(2770)
        local hV3 = heights(shownBars(rowV3))
        local pV3 = pointYs(rowV3)
        check("[10] (a) ...bars follow the VOLUME window (falling 12,7,1) while the line rises 1,7,12",
            sameList(hV3, { 12, 7, 1 }) and sameList(pV3, { 1, 7, 12 }),
            table.concat(hV3, ",") .. " / " .. table.concat(pV3, ","))

        local nsF = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsF, {
            { t = NOW - 1800, items = { [2770] = at(2770, 400, 10, 2) } },
            { t = NOW - 900, items = { [2770] = at(2770, 300, 10, 2) } },
            { t = NOW, items = { [2770] = at(2770, 200, 10, 2) } },
        })
        nsF.AuctionPanel.Draw()
        local fh = pointYs(rowFor(2770))
        check("[10] (b) falling prices are the mirror on the LINE (12,7,1)",
            sameList(fh, { 12, 7, 1 }), table.concat(fh, ","))
        local fallingBars = heights(shownBars(rowFor(2770)))
        check("[10] (b) ...while the volume bars stay flat at 6",
            sameList(fallingBars, { 6, 6, 6 }), table.concat(fallingBars, ","))

        local nsP = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsP, {
            { t = NOW - 1800, items = { [2770] = at(2770, 250, 10, 2) } },
            { t = NOW - 900, items = { [2770] = at(2770, 250, 10, 2) } },
        })
        nsP.AuctionPanel.Draw()
        local rowP = rowFor(2770)
        local flat = pointYs(rowP)
        local flatBars = heights(shownBars(rowP))
        check("[10] (b) a flat window draws flat HALF-height points and bars, never dividing by zero",
            sameList(flat, { 6, 6 }) and sameList(flatBars, { 6, 6 }),
            table.concat(flat, ",") .. " / " .. table.concat(flatBars, ","))
        -- QM-171 (d): a COLLINEAR run renders straight -- here a flat one, which
        -- is the strict case: one pixel per column, all on the same row, from the
        -- first vertex to the last, with no vertical run and no overshoot.
        local flatPix = linePixels(rowP)
        local flatOK, flatDetail = true, {}
        for i = 1, #flatPix do
            if flatPix[i].y ~= 6 then flatOK = false end
            flatDetail[i] = flatPix[i].x .. "/" .. flatPix[i].y
        end
        check("[10] (d) QM-171 a flat run renders a straight 1 px rule (y = 6, x = 1..5)",
            flatOK and #flatPix == 5 and flatPix[1].x == 1 and flatPix[#flatPix].x == 5,
            table.concat(flatDetail, " "))

        -- (e) ONE scan: the line degenerates to a DOT -- drawn, not hidden -----
        local rowA1 = rowA
        local dotA = shownDots(rowA1)
        check("[10] (e) a one-scan window draws its BAR and its DOT (the dot is not hidden)",
            rowA1 and #shownBars(rowA1) == 1 and #dotA == 1
                and math.abs((select(2, sizeAs(dotA[1])) or -1) - 1) < 0.01,
            rowA1 and (#shownBars(rowA1) .. " bars, " .. #dotA .. " dots"))
        check("[10] (e) ...the lone point is a 3 px wide, 1 px tall dash at half height",
            dotA[1] and math.abs((select(1, sizeAs(dotA[1])) or -1) - 3) < 0.01
                and math.abs((select(2, sizeAs(dotA[1])) or -1) - 1) < 0.01,
            dotA[1] and (tostring(select(1, sizeAs(dotA[1]))) .. "x"
                .. tostring(select(2, sizeAs(dotA[1])))))
        check("[10] (e) ...and a lone scan shows NO segment",
            #shownSegs(rowA1) == 0, #shownSegs(rowA1))

        -- (c) a scan with no sample for the item is a HOLE: no bar, no point,
        -- and no segment through it (QM-043's rule -- never an invented zero).
        local nsHole = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsHole, {
            { t = NOW - 1800, items = { [2770] = at(2770, 100, 10, 2) } },
            { t = NOW - 900, items = { [2770] = at(2770, 0, 0, 0, 0, 0) } },
            { t = NOW, items = { [2770] = at(2770, 300, 30, 2) } },
        })
        nsHole.AuctionPanel.Draw()
        local rowHole = rowFor(2770)
        local holeBars = heights(shownBars(rowHole))
        local holeDots = pointYs(rowHole)
        check("[10] (c) a scan with no sample draws NO bar (the hole stays a hole)",
            #holeBars == 2 and sameList(holeBars, { 1, 12 }), table.concat(holeBars, ","))
        check("[10] (c) ...and NO point on the line",
            #holeDots == 2 and sameList(holeDots, { 1, 12 }), table.concat(holeDots, ","))
        check("[10] (c) ...and no segment crosses the hole",
            #shownSegs(rowHole) == 0, #shownSegs(rowHole))
        -- QM-167/QM-171: a hole BREAKS the line but does not end it -- with five
        -- columns and the third one empty, the runs (1,2) and (4,5) still draw
        -- and the pairs that touch the hole do not. A segment spanning the hole
        -- (the MB mutant) is exactly the invented slope the hole rule forbids.
        local nsHole5 = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsHole5, {
            { t = NOW - 3600, items = { [2770] = at(2770, 100, 10, 2) } },
            { t = NOW - 2700, items = { [2770] = at(2770, 200, 10, 2) } },
            { t = NOW - 1800, items = { [2770] = at(2770, 0, 0, 0, 0, 0) } },
            { t = NOW - 900, items = { [2770] = at(2770, 250, 10, 2) } },
            { t = NOW, items = { [2770] = at(2770, 300, 10, 2) } },
        })
        nsHole5.AuctionPanel.Draw()
        local rowHole5 = rowFor(2770)
        local hole5 = shownSegs(rowHole5)
        check("[10] (c) a hole breaks the line and it RESUMES past it (pairs 1 and 4 only)",
            #hole5 == 2 and hole5[1] == 1 and hole5[2] == 4, table.concat(hole5, ","))
        -- QM-171: the gap must stay EMPTY in the drawn set, not merely be two
        -- pools that happen to be drawn: no line pixel may sit between the first
        -- run's LAST vertex column (x = 5, sample 2) and the resumed run's first
        -- one (x = 13, sample 4).
        local holePix = linePixels(rowHole5)
        local gapLo, gapHi = 6, 12
        if #hole5 == 2 then
            local a = segPixels(rowHole5, hole5[1])
            local b = segPixels(rowHole5, hole5[2])
            if #a > 0 then gapLo = a[#a].x + 1 end
            if #b > 0 then gapHi = b[1].x - 1 end
        end
        local inGap = 0
        for i = 1, #holePix do
            local x = holePix[i].x
            if x >= gapLo and x <= gapHi then inGap = inGap + 1 end
        end
        check("[10] (c) QM-171 ...and no drawn pixel crosses the gap (columns 6..12 stay empty)",
            #holePix > 0 and gapLo == 6 and gapHi == 12 and inGap == 0,
            ("%d pixels, %d in the gap %d..%d"):format(#holePix, inGap, gapLo, gapHi))
        local gapHole5 = worstVertexGap(rowHole5)
        check("[10] (c) QM-171 ...while each side's curve still reaches its own medians",
            gapHole5 <= 1, ("worst gap %d px"):format(gapHole5))

        -- QM-171 (d) the DEGENERATES. A 2-scan window is the STRAIGHT chord: with
        -- the run's phantoms reflected the end tangents are the chord's own, so
        -- the curve is the line, walked a pixel at a time (11 rows over 4 px).
        -- Every pixel sits within 1 px of that chord (the cross-product test),
        -- and the literals pin the walk itself.
        local nsSteep = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsSteep, {
            { t = NOW - 900, items = { [2770] = at(2770, 100, 10, 2) } },
            { t = NOW, items = { [2770] = at(2770, 1200, 10, 2) } },
        })
        nsSteep.AuctionPanel.Draw()
        local steepRow = rowFor(2770)
        local steep1 = segPixels(steepRow, 1)
        check("[10] (d) QM-171 a 2-scan window is the straight chord, walked a px at a time",
            pixStr(steep1) == "1/1 2/2 2/3 2/4 3/5 3/6 3/7 4/8 4/9 5/10 5/11 5/12",
            pixStr(steep1))
        local on, onDetail = onChord(steep1, 1, 1, 5, 12)
        check("[10] (d) QM-171 ...and every drawn pixel lies within 1 px of that chord",
            on, onDetail)
        check("[10] (d) QM-171 ...and it starts and ends ON the two medians",
            #steep1 > 1 and steep1[1].x == 1 and steep1[1].y == 1
                and steep1[#steep1].x == 5 and steep1[#steep1].y == 12,
            ("%d/%d .. %d/%d"):format(steep1[1] and steep1[1].x or -1,
                steep1[1] and steep1[1].y or -1, steep1[#steep1].x, steep1[#steep1].y))
        local holeInfo = nsHole.AuctionPanel.Info()
        check("[10] (c) ...and /fac debug counts the 2 drawn bars, not the 3 columns",
            holeInfo.bars == 2 and holeInfo.lines == 1,
            tostring(holeInfo.bars) .. "/" .. tostring(holeInfo.lines))

        -- (c) the third line, byte for byte -----------------------------------
        local want4 = "min 4s 0c - median 3s 90c - 5th unit 3s 80c - 33 in 5 lots - +300% / 4 scans"
        check("[10] (c) the third line of the rising row is the fixed format",
            marketTextOf(rowB) == want4, tostring(marketTextOf(rowB)))
        check("[10] (c) ...and it says +300% over 4 scans", has(marketTextOf(rowB), "+300% / 4 scans"),
            marketTextOf(rowB))

        local one = "min 1g 47s - median 1g 52s - 5th unit 1g 49s - 33 in 5 lots - 1 scan"
        local nsC = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsC, { { t = NOW - 600, items = { [2770] = at(2770, 14700, 33, 5, 15200, 14900) } } })
        nsC.AuctionPanel.Draw()
        check("[10] (c) one scan says '1 scan'", marketTextOf(rowFor(2770)) == one,
            tostring(marketTextOf(rowFor(2770))))

        local nsS = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsS, {
            { t = NOW - 26 * 3600, items = { [2770] = at(2770, 100, 10, 2) } },
            { t = NOW - 26 * 3600 + 900, items = { [2770] = at(2770, 200, 33, 5, 190, 180) } },
        })
        nsS.AuctionPanel.Draw()
        local stale = marketTextOf(rowFor(2770)) or ""
        check("[10] (c) past 24 h the trend is replaced by `stale N h`",
            has(stale, " - stale 25 h") and not has(stale, "%"),
            stale)

        -- (d) an item with no scan: no strip, no third line, same height ------
        local nsD = openAH(files, { bags = { [0] = { 2770, 8888 } } })
        plant(nsD, { { t = NOW - 600, items = { [2770] = at(2770, 300, 7, 2) } } })
        nsD.AuctionPanel.Draw()
        local rowD, silkD = rowFor(2770), rowFor(8888)
        local baseH = nsD.Main.RowBox()
        check("[10] (d) the item with no scan has no strip and no third line",
            silkD and silkD.strip:IsShown() == false and (marketTextOf(silkD) or "") == "",
            silkD and tostring(silkD.strip:IsShown()) .. " / " .. tostring(marketTextOf(silkD)))
        check("[10] (d) ...and keeps the pre-QM-134 row height",
            silkD and math.abs((select(2, sizeAs(silkD)) or -1) - baseH) < 0.01,
            silkD and select(2, sizeAs(silkD)))

        -- (e) the row height with the line = RowBox + ONE hint line, via the shim
        local _, _, gapE, hintE = nsD.Main.RowBox()
        check("[10] (e) the row WITH the line is RowBox + one hint line (the shim's own numbers)",
            rowD and math.abs((select(2, sizeAs(rowD)) or -1) - (baseH + hintE + gapE)) < 0.01,
            rowD and ("row %.3f vs base %.3f + hint %d + gap %d"):format(
                select(2, sizeAs(rowD)) or -1, baseH, hintE, gapE))

        -- (f) a long third line WIDENS the panel; it never overdraws ----------
        -- QM-139: this block used to assert "longer than its box and is clipped
        -- to the row" -- the defect itself, frozen as a rule. The width now
        -- follows the text, so the line FITS its own box and the panel grew.
        local nsL = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsL, { { t = NOW - 600, items = { [2770] = at(2770, 987654321, 4321, 123, 900000000, 800000000) } } })
        nsL.AuctionPanel.Draw()
        geoReset()
        local rowL = rowFor(2770)
        local rrL, mrL = rectIn(rowL), rectIn(rowL.market)
        local ink = rowL.market:GetStringWidth()
        local infoL = nsL.AuctionPanel.Info()
        check("[10] (f) a long third line widens the panel until it fits its box",
            rrL and mrL and mrL.right <= rrL.right + 0.01 and ink <= mrL.w + 0.01
                and infoL.w > 300 and math.abs(infoL.w - infoL.need) < 0.01,
            ("ink %.1f box %.1f w %.1f need %.1f"):format(ink, mrL and mrL.w or -1,
                infoL.w or -1, infoL.need or -1))
        check("[10] (f) ...and it stays a SINGLE line (the box is the line box, not two)",
            math.abs((select(2, sizeAs(rowL.market)) or -1) - 7) < 0.01,
            select(2, sizeAs(rowL.market)))

        -- (g) a uiScale change re-lays the pooled strip and line --------------
        local nsG = openAH(files, { scale = 0.64, bags = { [0] = { 2770, 8888 } } })
        plant(nsG, rising(4, 100, NOW))
        nsG.AuctionPanel.Draw()
        local rowG = rowFor(2770)
        check("[10] (g) at 0.64 the strip is 27 physical px = 42.1875 UI units over 4 bars",
            rowG and math.abs((select(1, sizeAs(rowG.strip)) or -1) - (4 * 3 + 3) / 0.64) < 0.01,
            rowG and select(1, sizeAs(rowG.strip)))
        override("C_CVar", { GetCVar = function(k)
            if k == "uiScale" then return "0.5" end
            return nil
        end })
        -- The pooled children carry the 0.64 draw's points too (FontString
        -- ClearAllPoints is a stub no-op), so clear them BEFORE the re-lay and
        -- measure the ONE draw the event causes.
        clearPts(ahRows())
        fireEvent("UI_SCALE_CHANGED")
        geoReset()
        local rowG2 = rowFor(2770)
        local rrG, mrG, srG = rectIn(rowG2), rectIn(rowG2.market), rectIn(rowG2.strip)
        check("[10] (g) at 0.5 the same pooled strip is 3/0.5 px per bar and capped to the row's top room",
            rowG2 and math.abs((select(1, sizeAs(rowG2.strip)) or -1) - 15 / 0.5) < 0.01
                and math.abs((select(2, sizeAs(rowG2.strip)) or -1) - 9 * 2) < 0.01,
            rowG2 and (tostring(select(1, sizeAs(rowG2.strip))) .. "x"
                .. tostring(select(2, sizeAs(rowG2.strip)))))
        check("[10] (g) ...and the strip and the line both stay inside the row",
            rrG and mrG and srG and mrG.bottom >= rrG.bottom - 0.01
                and mrG.right <= rrG.right + 0.01 and srG.top <= rrG.top + 0.01
                and srG.bottom >= rrG.bottom - 0.01 and srG.right <= rrG.right + 0.01,
            ("strip %.1f..%.1f line %.1f..%.1f row %.1f..%.1f"):format(
                srG and srG.top or -999, srG and srG.bottom or -999,
                mrG and mrG.top or -999, mrG and mrG.bottom or -999,
                rrG and rrG.top or -999, rrG and rrG.bottom or -999))
        -- The grown row still rides QM-120's name/hint lines: the taller box must
        -- not push the value off the line it belongs to. QM-142: the chip is gone,
        -- and the strip ends on the row's inner edge (2 UI units).
        local lrG, vrG = rectIn(rowG2.label), rectIn(rowG2.value)
        local hrG = rectIn(rowG2.hint)
        check("[10] (g) ...the taller row keeps the value on the hint line", 
            lrG and vrG and hrG
                and math.abs((vrG.top + vrG.bottom) / 2 - (hrG.top + hrG.bottom) / 2) < 0.05,
            ("value mid %.2f vs hint %.2f"):format(
                vrG and (vrG.top + vrG.bottom) / 2 or -999, hrG and (hrG.top + hrG.bottom) / 2 or -999))
        check("[10] (g) ...and the strip still ends on the row's inner edge (QM-142)",
            srG and rrG and math.abs(srG.right - (rrG.right - 2)) < 0.05,
            ("strip.right %.2f vs row.right-2 %.2f"):format(
                srG and srG.right or -999, rrG and (rrG.right - 2) or -999))

        -- (h) switch OFF / recorder OFF: the 0.29.7 draw, and no reader at all
        local function signature()
            geoReset()
            local t = {}
            for i, r in ipairs(ahRows()) do
                local rr, lr, hr, vr = rectIn(r), rectIn(r.label), rectIn(r.hint), rectIn(r.value)
                t[#t + 1] = ("%d|h=%.3f|label=%.3f..%.3f|hint=%.3f..%.3f|value=%.3f..%.3f|market=%s|text=%s|strip=%s"):format(
                    i, rr and rr.h or -1, lr and lr.left or -1, lr and lr.right or -1,
                    hr and hr.top or -1, hr and hr.bottom or -1,
                    vr and vr.left or -1, vr and vr.right or -1,
                    tostring(r.market and r.market:IsShown()),
                    tostring(r.market and r.market:GetText() or ""),
                    tostring(r.strip and r.strip:IsShown()))
            end
            return table.concat(t, "\n")
        end
        local nsOff = openAH(files, { bags = { [0] = { 2770, 8888 } } })
        local reference = signature()          -- the view OFF: the pre-0.29.8 panel
        local nsH = openAH(files, { bags = { [0] = { 2770, 8888 } } })
        plant(nsH, rising(4), { panelmarket = false })
        local calls = 0
        local realSeries, realScans = nsH.Market.Series, nsH.Market.Scans
        nsH.Market.Series = function(...) calls = calls + 1; return realSeries(...) end
        nsH.Market.Scans = function(...) calls = calls + 1; return realScans(...) end
        nsH.AuctionPanel.Draw()
        local switchedOff = signature()
        check("[10] (h) the OFF switch draws the pre-market panel, byte for byte",
            reference == switchedOff, "\n" .. reference .. "\n--- vs ---\n" .. switchedOff)
        check("[10] (h) ...and no M.* reader was called", calls == 0, calls)
        check("[10] (h) ...the ahpanel debug line says market=off bars=0 lines=0",
            has(nsH.Debug.Build(), "market=off bars=0 lines=0"), (nsH.Debug.Build():match("ahpanel%s+:[^\n]*")))

        -- QM-166: the RECORDER IS NOT THIS SWITCH. The view reads the STORED
        -- scans, so recording OFF (QM-162's CPU workaround: do not read the AH
        -- list) must still draw every strip and price line the saved history can
        -- fill; the recorder's flag gates recording and nothing else. This is
        -- the pin 0.29.25 was missing -- the panel was blank with 14 scans on
        -- disk and ONE condition (`recorder == true`) explained it, so no check
        -- could tell "the gate is wrong" from "the data never arrived".
        local nsON = openAH(files, { bags = { [0] = { 2770, 8888 } } })
        plant(nsON, rising(4))
        clearPts(ahRows())
        nsON.AuctionPanel.Draw()
        local withHistory = signature()
        check("[10] (h) fixture: recording ON, four stored scans -> strip and line drawn",
            rowFor(2770) ~= nil and rowFor(2770).strip:IsShown() == true
                and #shownBars(rowFor(2770)) == 4
                and (marketTextOf(rowFor(2770)) or "") ~= "",
            ("strip=%s bars=%d text=%q"):format(
                tostring(rowFor(2770) and rowFor(2770).strip:IsShown()),
                #shownBars(rowFor(2770)), tostring(marketTextOf(rowFor(2770)))))

        local nsR = openAH(files, { bags = { [0] = { 2770, 8888 } } })
        plant(nsR, rising(4), { panelmarket = true })
        nsR.db.flags.recorder = false                  -- the player's 0.29.25 state
        clearPts(ahRows())
        nsR.AuctionPanel.Draw()
        local rowR = rowFor(2770)
        check("[10] (h) QM-166 recording OFF: a row with stored scans still DRAWS its strip",
            rowR ~= nil and rowR.strip:IsShown() == true and #shownBars(rowR) == 4,
            ("strip=%s bars=%d"):format(tostring(rowR and rowR.strip:IsShown()), #shownBars(rowR)))
        check("[10] (h) ...and the whole panel is byte-identical to the recorder-ON one",
            withHistory == signature(), "\n" .. withHistory .. "\n--- vs ---\n" .. signature())
        local rowNo = rowFor(8888)
        check("[10] (h) ...a row with no record keeps no strip, no bars and no line",
            rowNo ~= nil and rowNo.strip:IsShown() == false and #shownBars(rowNo) == 0
                and (marketTextOf(rowNo) or "") == "",
            ("strip=%s bars=%d text=%q"):format(
                tostring(rowNo and rowNo.strip:IsShown()), #shownBars(rowNo),
                tostring(marketTextOf(rowNo))))
        check("[10] (h) ...and the debug line counts the drawn bars with the recorder OFF",
            has(nsR.Debug.Build(), "market=on bars=4 lines=1"),
            (nsR.Debug.Build():match("ahpanel%s+:[^\n]*")))

        -- (i) the strip tooltip lists every scan, oldest first -----------------
        local tipLines = {}
        local savedAdd = rawget(_G.GameTooltip, "AddLine")
        _G.GameTooltip.AddLine = function(_, text) tipLines[#tipLines + 1] = tostring(text) end
        local nsI = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsI, {
            { t = NOW - 3600, auctions = 500, items = { [2770] = at(2770, 100, 10, 2) } },
            { t = NOW - 1800, auctions = 700, items = { [2770] = at(2770, 200, 12, 3) } },
            { t = NOW - 600, auctions = 900, items = { [2770] = at(2770, 300, 33, 5) } },
        })
        nsI.AuctionPanel.Draw()
        local enter = scriptOf(rowFor(2770).strip, "OnEnter")
        local okT = pcall(enter, rowFor(2770).strip)
        check("[10] (i) hovering the strip builds a scan list, oldest first",
            okT and #tipLines == 4 and has(tipLines[1], "Scans (oldest first)")
                and has(tipLines[2], "1h ago") and has(tipLines[3], "30m ago")
                and has(tipLines[4], "10m ago"), table.concat(tipLines, " | "))
        -- QM-154: BOTH scales, per scan, byte for byte -- the volume the bars
        -- draw and the median the line draws, plus the low price and the scan's
        -- own size (honest-limit #2).
        local wantTip2 = "1h ago  volume 10 units in 2 lots  median 1s 0c  min 1s 0c  500 auctions"
        local wantTip4 = "10m ago  volume 33 units in 5 lots  median 3s 0c  min 3s 0c  900 auctions"
        check("[10] (i) ...each line names volume + median (both scales) and the scan's auctions",
            tipLines[2] == wantTip2 and tipLines[4] == wantTip4,
            tostring(tipLines[2]) .. " | " .. tostring(tipLines[4]))
        -- ...and a hole says so instead of printing a zero (QM-043).
        tipLines = {}
        local nsI2 = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsI2, {
            { t = NOW - 600, auctions = 100, items = { [2770] = at(2770, 0, 0, 0, 0, 0) } },
        })
        nsI2.AuctionPanel.Draw()
        local enter2 = scriptOf(rowFor(2770).strip, "OnEnter")
        pcall(enter2, rowFor(2770).strip)
        check("[10] (i) ...a scan with no sample says 'no sample', never an invented zero",
            #tipLines >= 2 and has(tipLines[2], "volume no sample")
                and has(tipLines[2], "median no sample")
                and not has(tipLines[2], " 0 units") and not has(tipLines[2], "median 0c"),
            tostring(tipLines[2]))
        if savedAdd then rawset(_G.GameTooltip, "AddLine", savedAdd)
        else rawset(_G.GameTooltip, "AddLine", nil) end

        -- (j) the Diagnostics button toggles the flag and shows its state -----
        local nsJ = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsJ, rising(3))
        check("[10] (j) fixture: the view starts ON with no key at all",
            nsJ.AuctionPanel.MarketOn() == true and rawget(nsJ.db.flags, "panelmarket") == nil)
        local popped = nsJ.DebugMenu.Popup()
        local btn
        for _, child in ipairs(rawget(popped, "__children") or {}) do
            if rawget(child, "__kind") == "Button" then
                local txt = tostring(rawget(child, "__text") or "")
                if txt:find("^Panel market: ") then btn = child end
            end
        end
        check("[10] (j) the Diagnostics menu carries a Panel market button",
            btn ~= nil, btn and btn.__text or "no button")
        if btn then
            check("[10] (j) ...labelled ON by default", tostring(btn.__text) == "Panel market: ON",
                btn.__text)
            btn.__scripts.OnClick(btn)
            check("[10] (j) clicking turns the flag OFF and relabels",
                nsJ.db.flags.panelmarket == false and tostring(btn.__text) == "Panel market: OFF"
                    and nsJ.AuctionPanel.MarketOn() == false,
                tostring(btn.__text) .. " / " .. tostring(nsJ.db.flags.panelmarket))
            check("[10] (j) ...and the open panel repainted without the strip",
                #shownBars(rowFor(2770)) == 0 and (marketTextOf(rowFor(2770)) or "") == "")
            btn.__scripts.OnClick(btn)
            check("[10] (j) clicking again turns it ON and the strip comes back",
                nsJ.db.flags.panelmarket == true and tostring(btn.__text) == "Panel market: ON"
                    and #shownBars(rowFor(2770)) == 3, tostring(btn.__text))
        end

        -- (k) the ahpanel debug line is idempotent ----------------------------
        local nsK = openAH(files, { bags = { [0] = { 2770, 8888 } } })
        plant(nsK, rising(3))
        nsK.AuctionPanel.Draw()
        local lineA = nsK.Debug.Build()
        local lineB = nsK.Debug.Build()
        check("[10] (k) the ahpanel line reports market= bars= lines= and is idempotent",
            lineA == lineB and has(lineA, "market=on bars=3 lines=1"),
            lineA:match("ahpanel%s+:[^\n]*"))
        local info = nsK.AuctionPanel.Info()
        check("[10] (k) ...Info agrees (market/bars/lines)",
            info.market == true and info.bars == 3 and info.lines == 1,
            tostring(info.market) .. "/" .. tostring(info.bars) .. "/" .. tostring(info.lines))

        -- (l) drawing writes nothing to ns.db --------------------------------
        local nsD2 = openAH(files, { bags = { [0] = { 2770, 8888 } } })
        plant(nsD2, rising(4))
        local beforeDB = serialize(nsD2.db)
        nsD2.AuctionPanel.Draw()
        nsD2.AuctionPanel.Draw()
        check("[10] (l) a draw writes nothing to ns.db (two draws, deep compare)",
            serialize(nsD2.db) == beforeDB, serialize(nsD2.db) == beforeDB and "same" or "CHANGED")

        -- (m) the player's own path: a scan arrives WHILE the panel is open ----
        -- The recorder commits 4 s after the list stops moving and fires no event
        -- of its own, so the panel arms a delayed redraw on the list update.
        -- QM-163: the plant happens AFTER the event, because the event also
        -- redraws once on its own (QM-152's rising edge in SyncScan). Planting
        -- first let this check pass on that redraw alone, so the settle path --
        -- the one that lands after the commit -- was untested (mutate-qm134 MI
        -- survived). Now: the event draws the still-empty panel, the planted
        -- commit draws nothing, and ONLY the armed settle redraw paints it.
        local nsZ = openAH(files, { bags = { [0] = { 2770 } } })
        nsZ.db.flags = nsZ.db.flags or {}
        nsZ.db.flags.recorder = true
        _G.RUN_TIMERS(500)   -- drains every timer queued by the earlier scenarios too
        check("[10] (m) before the scan the row has no strip", #shownBars(rowFor(2770)) == 0,
            #shownBars(rowFor(2770)))
        local PZ = nsZ.AuctionPanel
        local draws = 0
        local realDraw = PZ.Draw
        PZ.Draw = function(...) draws = draws + 1 return realDraw(...) end
        fireEvent("REPLICATE_ITEM_LIST_UPDATE")
        check("[10] (m) the scan's rising edge draws the open panel before the commit",
            draws == 1, draws)
        plant(nsZ, rising(3))          -- the recorder's commit, 4 s later
        check("[10] (m) ...and the committed data alone draws nothing",
            #shownBars(rowFor(2770)) == 0, #shownBars(rowFor(2770)))
        draws = 0
        _G.RUN_TIMERS(500)             -- the armed settle redraw
        check("[10] (m) a scan that lands while the panel is open redraws it once, with the strip",
            #shownBars(rowFor(2770)) == 3 and (marketTextOf(rowFor(2770)) or "") ~= ""
                and draws == 1,
            #shownBars(rowFor(2770)) .. " bars, " .. draws .. " draws")
    end

    -- ============ 11 QM-139: the panel's width follows its text (variable, capped)
    -- The player's report: the third market line was cut mid-sentence at the
    -- fixed 300. Every check here reads the panel's OWN numbers (Info.w/need/cap)
    -- and the RESOLVED rects the rows were drawn in, at the width it settled on.
    do
        local NOW = 11800            -- openAH's planted clock (plantPrices)
        local MIN, WIDE, ELL = 300, 560, "..."

        --- Plant `series` as the recorder's own scans for the live house.
        local function plant(ns, series, opts)
            opts = opts or {}
            local key = ns.Prices.HouseKey() or "unknown"
            if type(ns.db.flags) ~= "table" then ns.db.flags = {} end
            ns.db.flags.recorder = true
            if opts.panelmarket ~= nil then ns.db.flags.panelmarket = opts.panelmarket end
            local scans = {}
            for i = 1, #series do
                local sc = series[i]
                local agg = {}
                for id, v in pairs(sc.items) do
                    agg[#agg + 1] = { id = tonumber(id), min = v.min, n = v.n,
                        units = v.units, median = v.median, d5 = v.d5 }
                end
                table.sort(agg, function(a, b) return a.id < b.id end)
                scans[#scans + 1] = { t = sc.t, auctions = sc.auctions or 1000,
                    items = #agg, watch = 0, ms = 1, wf = 1, secret = 0, skipped = 0,
                    pass = 1, agg = ns.Market.AggPack(agg), lad = "" }
            end
            ns.db.market = { v = 1, houses = { [key] = { scans = scans } }, watch = {} }
            return key
        end
        local function at(id, min, units, lots, median, d5)
            return { min = min, n = lots, units = units, median = median or min, d5 = d5 or min }
        end
        local function info(ns) return ns.AuctionPanel.Info() end
        local function marketOf(row)
            return row and row.market and row.market:GetText() or ""
        end
        local function clearPts(rows)
            for _, r in ipairs(rows) do
                for _, c in ipairs({ r.icon, r.iconBorder,
                    r.label, r.value, r.hint, r.market, r.strip }) do
                    rawset(c, "__points", nil)
                end
                for _, b in ipairs(r.bars or {}) do rawset(b, "__points", nil) end
            end
        end
        --- The inks of the three text lines against the boxes they were drawn in.
        local function overflow(rows)
            local bad = {}
            for i, r in ipairs(rows) do
                local tests = { { "label", r.label }, { "hint", r.hint }, { "market", r.market } }
                for _, t in ipairs(tests) do
                    local fs = t[2]
                    if fs and (fs:IsShown() or t[1] == "label") then
                        local box = rectIn(fs)
                        local ink = fs:GetStringWidth()
                        if box and ink > box.w + 0.02 then
                            bad[#bad + 1] = ("row %d %s ink %.1f > box %.1f"):format(i, t[1], ink, box.w)
                        end
                    end
                end
            end
            return bad
        end
        local HUGE = at(2770, 987654321, 4321, 123, 900000000, 800000000)
        local MEDIUM = at(2770, 14700, 33, 5, 15200, 14900)

        -- (a) short text -> PANEL_MIN -------------------------------------
        local nsA = openAH(files, { bags = { [0] = { 8888 } } })
        nsA.AuctionPanel.Draw()
        check("[11] (a) short text stays at PANEL_MIN",
            math.abs(info(nsA).w - MIN) < 0.01 and info(nsA).need <= MIN + 0.01,
            ("w %.2f need %.2f"):format(info(nsA).w, info(nsA).need))

        -- (a2) QM-142: the name line's need lost EXACTLY the chip's old share ----
        -- A NAME longer than its reason makes the name line the binding one, so the
        -- panel's own need moves with the chip's removal (body 8 px beats meta 7 px).
        local nsA2 = openAH(files, { bags = { [0] = { 7001 } }, noShow = true })
        nsA2.Judge:SetOverride(7001, "auction", nil)
        fireEvent("AUCTION_HOUSE_SHOW")
        local rA2 = rowFor(7001)
        local inkName = rA2 and rA2.label:GetStringWidth() or 0
        local inkWhy = rA2 and rA2.hint:GetStringWidth() or 0
        local pads = 2 * 1 + 2 * 10            -- 2*EDGE + 2*PAD
        local oldNeed = 33 + inkName + 6 + 40 + 2 + pads
        check("[11] (a2) fixture: the name line is the binding one",
            rA2 ~= nil and inkName > inkWhy, ("name %.2f reason %.2f"):format(inkName, inkWhy))
        check("[11] (a2) the width need shrank by exactly the chip's old share (40 + 6)",
            rA2 ~= nil and math.abs(info(nsA2).need - (oldNeed - 46)) < 0.01,
            ("ink %.2f pre-QM-142 need %.2f now %.2f delta %.2f")
                :format(inkName, oldNeed, info(nsA2).need, oldNeed - info(nsA2).need))

        -- (b) a longer market line widens to EXACTLY its need, no overdraw ---
        local nsB = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsB, { { t = NOW - 600, items = { [2770] = MEDIUM } } })
        nsB.AuctionPanel.Draw()
        local ib = info(nsB)
        check("[11] (b) a longer market line widens the panel to exactly its need",
            ib.w > MIN and ib.w < ib.cap and math.abs(ib.w - ib.need) < 0.01,
            ("w %.2f need %.2f cap %.2f"):format(ib.w, ib.need, ib.cap))
        clearPts(ahRows())
        geoReset()
        local spill = overflow(ahRows())
        check("[11] (b) ...and no line's measured width exceeds the box it was drawn in",
            #spill == 0, table.concat(spill, "; "))

        -- (c) past the cap: width == PANEL_MAX, "..." on screen, full on hover --
        -- At uiScale 0.5 the same sentence is ~2x the UI units, so it exceeds
        -- the 560 cap -- the cap is in UI units, not characters.
        local nsC = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } } })
        plant(nsC, { { t = NOW - 600, items = { [2770] = HUGE } } })
        nsC.AuctionPanel.Draw()
        local ic = info(nsC)
        local rowC = rowFor(2770)
        local shown = marketOf(rowC)
        check("[11] (c) text past the cap holds the width at PANEL_MAX",
            math.abs(ic.w - WIDE) < 0.01 and ic.w == ic.cap, ("w %.2f cap %.2f"):format(ic.w, ic.cap))
        check("[11] (c) ...the drawn line ends in three dots", shown:sub(-3) == ELL and #shown > 20, shown)
        local full = nsC.AuctionPanel.MarketLine(
            { n = 1, last = HUGE, first = HUGE, lastT = NOW }, NOW)
        local tip = {}
        local savedAdd = rawget(_G.GameTooltip, "AddLine")
        _G.GameTooltip.AddLine = function(_, text) tip[#tip + 1] = tostring(text) end
        local enter = scriptOf(rowC, "OnEnter")
        local okE = enter and pcall(enter, rowC)
        if savedAdd then rawset(_G.GameTooltip, "AddLine", savedAdd)
        else rawset(_G.GameTooltip, "AddLine", nil) end
        local carried = false
        for _, line in ipairs(tip) do if line == full then carried = true end end
        check("[11] (c) ...and the row's hover carries the FULL sentence",
            okE and carried and #full > #shown, ("%d tip lines; full %s"):format(#tip, full:sub(1, 40)))

        -- (d) the cap is 560 on a wide screen, 30% on a narrow one -----------
        local nsD = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } }, noShow = true })
        rect(_G.UIParent, 0, 0, 2560, 1440)
        plant(nsD, { { t = NOW - 600, items = { [2770] = HUGE } } })
        fireEvent("AUCTION_HOUSE_SHOW")
        check("[11] (d) a 2560 screen caps at 560",
            math.abs(info(nsD).cap - WIDE) < 0.01 and math.abs(info(nsD).w - WIDE) < 0.01,
            ("cap %.1f w %.1f"):format(info(nsD).cap, info(nsD).w))

        local nsN = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } },
            ah = { l = 100, b = 200, w = 600, h = 500 }, noShow = true })
        rect(_G.UIParent, 0, 0, 1280, 720)
        plant(nsN, { { t = NOW - 600, items = { [2770] = HUGE } } })
        fireEvent("AUCTION_HOUSE_SHOW")
        check("[11] (d) a 1280 screen caps at 30% = 384",
            math.abs(info(nsN).cap - 384) < 0.01 and math.abs(info(nsN).w - 384) < 0.01
                and info(nsN).side == "RIGHT",
            ("cap %.1f w %.1f side %s"):format(info(nsN).cap, info(nsN).w, tostring(info(nsN).side)))

        -- (e) placement uses the REAL width --------------------------------
        rect(_G.UIParent, 0, 0, 1920, 1080)
        local nsR = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } } })
        plant(nsR, { { t = NOW - 600, items = { [2770] = HUGE } } })
        nsR.AuctionPanel.Draw()
        check("[11] (e) the wanted width fits RIGHT -> RIGHT at the full width",
            info(nsR).side == "RIGHT" and math.abs(info(nsR).w - WIDE) < 0.01,
            ("side %s w %.1f"):format(tostring(info(nsR).side), info(nsR).w))

        local nsL = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } }, ah = { l = 1000, b = 200, w = 700, h = 600 } })
        plant(nsL, { { t = NOW - 600, items = { [2770] = HUGE } } })
        nsL.AuctionPanel.Draw()
        check("[11] (e) only LEFT fits -> LEFT at the full width",
            info(nsL).side == "LEFT" and math.abs(info(nsL).w - WIDE) < 0.01,
            ("side %s w %.1f"):format(tostring(info(nsL).side), info(nsL).w))

        local nsS = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } }, ah = { l = 400, b = 200, w = 1200, h = 600 } })
        plant(nsS, { { t = NOW - 600, items = { [2770] = HUGE } } })
        nsS.AuctionPanel.Draw()
        -- left room = 400 - 8 - 2 = 390; right room = 1918 - (400+1200+8) = 310.
        check("[11] (e) neither side takes it: shrink to the free space on the roomier side",
            info(nsS).side == "LEFT" and math.abs(info(nsS).w - 390) < 0.01 and info(nsS).w >= MIN,
            ("side %s w %.1f"):format(tostring(info(nsS).side), info(nsS).w))

        local nsU = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } }, ah = { l = 100, b = 200, w = 1700, h = 600 } })
        plant(nsU, { { t = NOW - 600, items = { [2770] = HUGE } } })
        nsU.AuctionPanel.Draw()
        check("[11] (e) no side fits even PANEL_MIN -> BOTTOM at the wanted width",
            info(nsU).side == "BOTTOM" and math.abs(info(nsU).w - WIDE) < 0.01,
            ("side %s w %.1f"):format(tostring(info(nsU).side), info(nsU).w))

        -- (f) a dragged panel keeps its corner and grows inward -------------
        local nsF = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } } })
        local pF = panel()
        rawset(pF, "StopMovingOrSizing", function() end)   -- the strict stub has none
        rect(pF, 1500, 300, 300, 240)                     -- where the player dropped it
        local dragS, stopS = scriptOf(pF, "OnDragStart"), scriptOf(pF, "OnDragStop")
        if dragS then pcall(dragS, pF) end
        if stopS then pcall(stopS, pF) end
        plant(nsF, { { t = NOW - 600, items = { [2770] = HUGE } } })
        nsF.AuctionPanel.Draw()
        local prF = panelRect()
        check("[11] (f) a dragged panel keeps its near corner and grows away from that edge",
            info(nsF).moved == true and has(anchor(), "BOTTOMRIGHT")
                and #(rawget(pF, "__pts") or {}) == 1,
            anchor())
        check("[11] (f) ...and it stays on the screen",
            prF and prF.left >= -0.01 and prF.right <= 1920.01
                and prF.bottom >= -0.01 and prF.top <= 1080.01,
            prF and ("%.1f..%.1f"):format(prF.left, prF.right))

        -- (g) a uiScale change recomputes from the new ink ------------------
        local nsG = openAH(files, { scale = 1.0, bags = { [0] = { 2770 } } })
        plant(nsG, { { t = NOW - 600, items = { [2770] = MEDIUM } } })
        nsG.AuctionPanel.Draw()
        local w1 = info(nsG).w
        override("C_CVar", { GetCVar = function(k)
            if k == "uiScale" then return "0.64" end
            return nil
        end })
        clearPts(ahRows())
        fireEvent("UI_SCALE_CHANGED")
        local w2 = info(nsG).w
        check("[11] (g) a uiScale change recomputes the width from the new ink",
            w2 > w1 + 1 and math.abs(w2 - info(nsG).need) < 0.01 and w2 <= info(nsG).cap + 0.01,
            ("w1 %.1f w2 %.1f need %.1f cap %.1f"):format(w1, w2, info(nsG).need, info(nsG).cap))

        -- (h) the width is the WHOLE list's need, never the viewport's ------
        local many = { [0] = { 2589, 7001, 2770, 1234 }, [1] = { 2589, 8888, 4444, 3322 } }
        for i = 1, 10 do many[0][#many[0] + 1] = 2600 + i end
        local nsH = openAH(files, { bags = many })
        plant(nsH, { { t = NOW - 600, items = { [8888] = HUGE } } })
        nsH.AuctionPanel.Draw()
        local wide1 = info(nsH).w
        local scroll = _G.FacteurAuctionScroll
        local range = (scroll and scroll.GetVerticalScrollRange and scroll:GetVerticalScrollRange()) or 0
        if scroll and scroll.SetVerticalScroll then scroll:SetVerticalScroll(range) end
        nsH.AuctionPanel.Draw()
        check("[11] (h) a long line on the LAST row still widens the panel",
            #ahRows() >= 12 and wide1 > MIN + 50,
            ("%d rows, w %.1f"):format(#ahRows(), wide1))
        check("[11] (h) ...and scrolling to the bottom never changes the width",
            math.abs(info(nsH).w - wide1) < 0.01, ("%.2f vs %.2f"):format(info(nsH).w, wide1))

        -- (i) the same data twice -> the same width and text ----------------
        local nsI = openAH(files, { bags = { [0] = { 2770 } } })
        plant(nsI, { { t = NOW - 600, items = { [2770] = MEDIUM } } })
        nsI.AuctionPanel.Draw()
        local iw1, it1 = info(nsI).w, marketOf(rowFor(2770))
        nsI.AuctionPanel.Draw()
        check("[11] (i) the same data draws the same width and the same text",
            math.abs(info(nsI).w - iw1) < 0.001 and marketOf(rowFor(2770)) == it1,
            ("%.2f vs %.2f"):format(info(nsI).w, iw1))

        -- (j) row heights unchanged (the QM-120/QM-134 path) ----------------
        local nsJ = openAH(files, { scale = 0.5, bags = { [0] = { 2770, 8888 } } })
        plant(nsJ, { { t = NOW - 600, items = { [2770] = HUGE } } })
        nsJ.AuctionPanel.Draw()
        local baseJ, _, gapJ, hintJ = nsJ.Main.RowBox()
        local rJ, sJ = rowFor(2770), rowFor(8888)
        check("[11] (j) row heights are still content-derived at the wide width",
            rJ and sJ and math.abs((select(2, sizeAs(rJ)) or -1) - (baseJ + hintJ + gapJ)) < 0.01
                and math.abs((select(2, sizeAs(sJ)) or -1) - baseJ) < 0.01,
            rJ and ("market row %.3f vs %.3f"):format(select(2, sizeAs(rJ)) or -1,
                baseJ + hintJ + gapJ))

        -- (k) the ahpanel debug line carries the width numbers, idempotently -
        local lineA = nsJ.Debug.Build()
        local lineB = nsJ.Debug.Build()
        local mline = lineA:match("ahpanel%s+:[^\n]*") or ""
        check("[11] (k) the ahpanel line reports w= need= cap= clipped= and is idempotent",
            lineA == lineB and has(mline, ("w=%d"):format(math.floor(info(nsJ).w + 0.5)))
                and has(mline, "need=") and has(mline, "cap=") and has(mline, "clipped=1"),
            mline)

        -- (l) recorder OFF / switch OFF: today's panel and today's width ----
        local nsK = openAH(files, { bags = { [0] = { 8888 } } })
        nsK.AuctionPanel.Draw()
        local nsK2 = openAH(files, { bags = { [0] = { 8888 } } })
        plant(nsK2, { { t = NOW - 600, items = { [8888] = HUGE } } }, { panelmarket = false })
        nsK2.AuctionPanel.Draw()
        check("[11] (l) recorder OFF / switch OFF keeps today's panel at width 300",
            math.abs(info(nsK).w - MIN) < 0.01 and info(nsK).clipped == 0 and info(nsK).lines == 0
                and math.abs(info(nsK2).w - MIN) < 0.01 and info(nsK2).lines == 0,
            ("off %.1f clipped %d lines %d; switch-off %.1f lines %d"):format(
                info(nsK).w, info(nsK).clipped, info(nsK).lines,
                info(nsK2).w, info(nsK2).lines))
    end

    -- ============================================ 12 QM-141 the scan spinner
    do
        local function headerString(needle)
            for _, k in ipairs(rawget(panel(), "__children") or {}) do
                local get = type(k) == "table" and k.GetText or nil
                if type(get) == "function" then
                    local okT, t = pcall(get, k)
                    if okT and type(t) == "string" and t:find(needle, 1, true) then return k end
                end
            end
        end
        local function shownText(needle)
            local fs = headerString(needle)
            if not fs or not fs:IsShown() then return nil end
            return fs:GetText()
        end
        --- Any of the four glyph frames is enough: the ticker is advancing them.
        local SCAN_GLYPHS = { "|", "/", "-", "\\" }
        local function glyphShown()
            for _, g in ipairs(SCAN_GLYPHS) do
                local fs = headerString(g)
                if fs and fs:IsShown() then return g end
            end
            return nil
        end
        -- Every row's box, in the order drawn: itemID, width/height, top offset.
        local function shape()
            local list = {}
            for _, r in ipairs(ahRows()) do
                local sz = rawget(r, "__size") or {}
                local pts = rawget(r, "__pts") or {}
                list[#list + 1] = ("%s:%sx%s@%s"):format(tostring(rawget(r, "__itemID")),
                    tostring(sz[1]), tostring(sz[2]), tostring(pts[1] and pts[1][5] or "?"))
            end
            return table.concat(list, "|")
        end
        local function ink(fs) return type(fs) == "table" and rawget(fs, "__col") or nil end
        local function sameInk(a, b)
            return type(a) == "table" and type(b) == "table"
                and a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
        end

        -- (a)(f)(k) the label, the request, the debug line --------------------
        local ns, _, _, scan = openAH(files, { scan = { count = 400 } })
        local S = ns.AuctionPanel
        check("[12] (f) the label reads Scanning... while the request is out",
            S.ScanLabel(true, "waiting", nil) == "Scanning...")
        check("[12] (f) ...Reading 41% when a fraction is known",
            S.ScanLabel(true, "reading", 0.41) == "Reading 41%",
            tostring(S.ScanLabel(true, "reading", 0.41)))
        check("[12] (f) ...Reading... WITHOUT one (never a made-up percent)",
            S.ScanLabel(true, "reading", nil) == "Reading...")
        check("[12] (f) ...Scan stalled for a dead request, nothing when idle",
            S.ScanLabel(false, "stalled") == "Scan stalled" and S.ScanLabel(false, "none") == nil)
        local line0 = (ns.Debug.Build():match("ahpanel%s+:[^\n]*") or "")
        check("[12] (k) the ahpanel line says scanning=no phase=none before any scan",
            has(line0, "scanning=no phase=none"), line0)

        local beforeShape, beforeW = shape(), ns.AuctionPanel.Info().w
        local row0 = ahRows()[1]
        local dimInk = ink(row0 and row0.value)
        -- The ONE ticker is read/driven through the panel's own C_Timer chain.
        local T = {}
        override("C_Timer", { After = function(d, fn) T[#T + 1] = { d = d, fn = fn } end })
        local function pending(delay)
            local n = 0
            for i = 1, #T do if T[i].d == delay then n = n + 1 end end
            return n
        end
        local function ticks(n)
            for _ = 1, n do
                local pick
                for i = 1, #T do if T[i].d == 0.25 then pick = i; break end end
                if not pick then return false end
                local t = table.remove(T, pick)
                t.fn()
            end
            return true
        end

        _G.C_AuctionHouse.ReplicateItems()          -- the player's Scan button
        check("[12] (a) the client's request reached the addon's hook",
            scan.hooked == "ReplicateItems" and scan.requested == 1,
            tostring(scan.hooked) .. "/" .. tostring(scan.requested))
        local a, p = ns.Market.ScanActive()
        check("[12] (a) recorder OFF: the request alone arms the reader",
            a == true and p == "waiting" and ns.Market.Status().session == "none",
            ("%s/%s session=%s"):format(tostring(a), tostring(p), tostring(ns.Market.Status().session)))
        ticks(2)
        check("[12] (a) the header shows the spinner (glyph + label)",
            shownText("Scanning...") ~= nil and glyphShown() ~= nil,
            tostring(shownText("Scanning...")) .. "/" .. tostring(glyphShown()))
        check("[12] (e) the request starts exactly ONE ticker", pending(0.25) == 1, pending(0.25))
        check("[12] (h) the price numbers wear the market line's muted ink while scanning",
            row0 and sameInk(ink(row0.value), ink(row0.market)),
            row0 and tostring(ink(row0.value) and ink(row0.value)[1]))
        check("[12] (h) the rows are the SAME rows at the same heights and tops",
            shape() == beforeShape, beforeShape .. "  vs  " .. shape())
        check("[12] (i) the spinner does not widen the panel",
            math.abs(ns.AuctionPanel.Info().w - beforeW) < 0.01,
            ("%.2f -> %.2f"):format(beforeW, ns.AuctionPanel.Info().w))
        local line1 = (ns.Debug.Build():match("ahpanel%s+:[^\n]*") or "")
        check("[12] (k) the ahpanel line gains scanning=yes phase=waiting",
            has(line1, "scanning=yes phase=waiting"), line1)
        check("[12] (e) the chain keeps ONE pending tick, never a stack",
            pending(0.25) == 1, pending(0.25))
        _G.C_AuctionHouse.ReplicateItems()          -- a second scan in a row
        ticks(4)
        check("[12] (e) a second scan in a row still leaves ONE ticker",
            pending(0.25) == 1, pending(0.25))

        -- (d) the window closes mid-scan ------------------------------------
        fireEvent("AUCTION_HOUSE_CLOSED")
        check("[12] (d) AUCTION_HOUSE_CLOSED hides the reader",
            ns.Market.ScanActive() == false, tostring(select(2, ns.Market.ScanActive())))
        check("[12] (d) ...and the header label goes with it (no stale sentence)",
            shownText("Scanning...") == nil and glyphShown() == nil,
            tostring(shownText("Scanning...")) .. "/" .. tostring(glyphShown()))
        ticks(3)
        check("[12] (d) ...and the ticker chain is CANCELLED (nothing re-arms)",
            pending(0.25) == 0, pending(0.25))
        check("[12] (h) ...and the draw-time ink is back on the rows",
            sameInk(ink(row0.value), dimInk), tostring(ink(row0.value) and ink(row0.value)[1]))
        local line2 = (ns.Debug.Build():match("ahpanel%s+:[^\n]*") or "")
        check("[12] (k) ...and the line reads scanning=no again",
            has(line2, "scanning=no"), line2)

        -- (e) a reload-style rebuild: the superseded module's tick stops itself
        fireEvent("AUCTION_HOUSE_SHOW")
        _G.C_AuctionHouse.ReplicateItems()
        check("[12] (e) fixture: a scan and one ticker are live before the rebuild",
            pending(0.25) == 1 and ns.Market.ScanActive() == true, pending(0.25))
        local nsR = loadFresh(files)               -- a second module = a rebuild
        fireEvent("AUCTION_HOUSE_SHOW")
        _G.C_AuctionHouse.ReplicateItems()
        ticks(6)
        check("[12] (e) a rebuild leaves ONE ticker (the newest panel's)",
            pending(0.25) == 1, pending(0.25))
        check("[12] (e) ...and the newest panel is the one drawn",
            _G.FacteurAuctionPanel ~= nil and nsR.AuctionPanel.Info().shown == true
                and nsR.Market.ScanActive() == true,
            tostring(nsR.AuctionPanel.Info().shown))

        -- (g) stalled: the label says so for its window, then nothing ---------
        local nsG, _, _, scanG = openAH(files, { scan = { count = 4 } })
        local TG = {}
        override("C_Timer", { After = function(d, fn) TG[#TG + 1] = { d = d, fn = fn } end })
        local function pendingG(delay)
            local n = 0
            for i = 1, #TG do if TG[i].d == delay then n = n + 1 end end
            return n
        end
        _G.C_AuctionHouse.ReplicateItems()
        local watchdog
        for i = 1, #TG do if TG[i].d > 1 then watchdog = table.remove(TG, i); break end end
        check("[12] (g) fixture: the request armed the stall watchdog", type(watchdog) == "table",
            watchdog and watchdog.d)
        if watchdog then
            -- the clock moves past K.scanStall (60) and the watchdog fires; the
            -- PANEL reads the stalled window off the reader (no timer of its own)
            local t0 = 1000
            override("time", function() return t0 + 61 end)
            watchdog.fn()
            local s1, sp1 = nsG.Market.ScanActive()
            check("[12] (g) a dead request reads stalled (active=false)",
                s1 == false and sp1 == "stalled", tostring(s1) .. "/" .. tostring(sp1))
            -- the panel's next tick paints the sentence, then hides it 5 s later
            local spin
            for i = 1, #TG do if TG[i].d == 0.25 then spin = table.remove(TG, i); break end end
            if spin then spin.fn() end
            check("[12] (g) the header says Scan stalled", shownText("Scan stalled") ~= nil,
                tostring(shownText("Scan stalled")))
            override("time", function() return t0 + 61 + 6 end)
            -- Drain whatever the chain still has: a tick already in the queue
            -- when the window closed is inert (the token), and the FIRST live
            -- tick after the window is what must stop the chain for good.
            for _ = 1, 4 do
                local nxt
                for i = 1, #TG do if TG[i].d == 0.25 then nxt = table.remove(TG, i); break end end
                if not nxt then break end
                nxt.fn()
            end
            check("[12] (g) ...and it is gone 5 s later (the ticker stops too)",
                shownText("Scan stalled") == nil and pendingG(0.25) == 0,
                ("pending=%s label=%s"):format(tostring(pendingG(0.25)), tostring(shownText("Scan stalled"))))
        end
    end

    -- ==================================== 13 QM-147 the shortfall buy (bank alt)
    -- One row per floored item the account is SHORT of and the client can
    -- quote, on the bank alt only, with ONE press per row. Every purchase is
    -- made by the stub and counted, so "bought nothing" is a number; the press
    -- is driven through the row's own BUY button, never the module function.
    do
        local ITEM = 2601                     -- a reagent no bag in the fixture holds
        local FLOOR = 20
        local CLOCK = 1000 + 3 * 3600         -- plantPrices' clock (age 0)

        -- The roster: the toon playing IS the bank alt (harness UnitName =
        -- Nocturne), it holds `bank` of the item, Cedric is short 3 and
        -- Demetrius short 4 -> demand 7. QM-156: only what it holds ABOVE its own
        -- floor is routable, so `bank` 25 is 5 spare -> want 2, and 20 (at the
        -- floor) is a reserve -> want 7. The fixture's `holding` is therefore
        -- written as held-at-or-above-the-floor, never as spare.
        local function stock(bank)
            return {
                [ITEM] = {
                    { character = "Nocturne", bags = bank, bank = 0, mail = 0 },
                    { character = "Cedric", bags = 17, bank = 0, mail = 0 },
                    { character = "Demetrius", bags = 16, bank = 0, mail = 0 },
                },
            }
        end

        local AH13
        local function installAH13(spec)
            local function key(id) return { itemID = id, itemLevel = 0, itemSuffix = 0 } end
            local function commodities(id) return (spec.commodity or {})[id] or {} end
            local function items(id) return (spec.item or {})[id] or {} end
            override("C_AuctionHouse", {
                SendSearchQuery = function(k)
                    AH13.sent = AH13.sent + 1
                    AH13.asked[#AH13.asked + 1] = k and k.itemID
                    return true
                end,
                IsThrottledMessageSystemReady = function() return true end,
                MakeItemKey = key,
                GetNumCommoditySearchResults = function(id) return #commodities(id) end,
                GetCommoditySearchResultInfo = function(id, i)
                    local r = commodities(id)[i]
                    if not r then return nil end
                    return { itemID = id, auctionID = r[1], quantity = r[2],
                        unitPrice = r[3], owners = {} }
                end,
                GetNumItemSearchResults = function(k) return #items(k and k.itemID or 0) end,
                GetItemSearchResultInfo = function(k, i)
                    local r = items(k and k.itemID or 0)[i]
                    if not r then return nil end
                    return { itemKey = k, auctionID = r[1], quantity = r[2],
                        buyoutAmount = r[3] }
                end,
                HasSearchResults = function(k)
                    return (spec.has or {})[k and k.itemID or 0] == true
                end,
                -- The purchase calls: COUNTED, so a press that buys nothing and
                -- a press that buys everything are different numbers.
                StartCommoditiesPurchase = function(id, qty)
                    AH13.starts[#AH13.starts + 1] = { id = id, qty = qty }
                    return spec.refuse ~= true
                end,
                ConfirmCommoditiesPurchase = function(id, qty)
                    AH13.confirms[#AH13.confirms + 1] = { id = id, qty = qty }
                    return spec.refuse ~= true
                end,
                PlaceBid = function(auctionID, amount)
                    AH13.bids[#AH13.bids + 1] = { auctionID = auctionID, amount = amount }
                    return spec.refuse ~= true
                end,
            })
        end

        --- One recorder scan, so B.MarketLine answers: the cap is 3 x its d5.
        local function market(ns, d5)
            local agg = ns.Market.AggPack({ { id = ITEM, min = d5, n = 2, units = 20,
                median = d5, d5 = d5 } })
            ns.db.market = { houses = { unknown = { scans = { { t = CLOCK, agg = agg,
                auctions = 20 } } } } }
        end

        --- opts: bank ("Nocturne" | another toon | false = nobody), holding, floor,
        --- commodity/item/has/refuse (the AH spec), scale, combat.
        local function world(opts)
            opts = opts or {}
            AH13 = { sent = 0, asked = {}, starts = {}, confirms = {}, bids = {} }
            local bankRole = opts.bank == nil and "Nocturne" or opts.bank
            local ns = openAH(files, { noShow = true, scale = opts.scale,
                bank = bankRole or false, combat = opts.combat })
            -- QM-156: 25 held of a floor of 20 is the fixture's "5 SPARE" (want 2).
            local held = stock(opts.holding or 25)
            override("Syndicator", { API = {
                GetInventoryInfoByItemID = function(id)
                    return { characters = held[id] or {} }
                end,
                GetAllCharacters = function() return { "Nocturne", "Cedric", "Demetrius" } end,
                IsReady = function() return true end,
            } })
            ns.Synd.Invalidate()               -- the stub is planted: re-probe
            ns.Judge:SetMinimum(ITEM, opts.floor or FLOOR)
            -- QM-157: `noline` = the house has never scanned it (no recorder
            -- line at all), the "no live quote yet" shape.
            if not opts.noline then market(ns, opts.d5 or 100) end
            installAH13(opts)
            fireEvent("AUCTION_HOUSE_SHOW")
            return ns
        end

        --- The shortfall rows the last draw laid out, top to bottom (their own
        --- marker: a pile row's `__itemID` must never answer for one of these).
        local function shortRows()
            local list = {}
            local content = _G.FacteurAuctionContent
            if not content then return list end
            for _, k in ipairs(rawget(content, "__children") or {}) do
                if rawget(k, "__shown") and rawget(k, "__buyID") then list[#list + 1] = k end
            end
            table.sort(list, function(a, b)
                local pa, pb = rawget(a, "__pts") or {}, rawget(b, "__pts") or {}
                return (pa[1] and tonumber(pa[1][5]) or 0) > (pb[1] and tonumber(pb[1][5]) or 0)
            end)
            return list
        end

        local function captionText()
            local content = _G.FacteurAuctionContent
            for _, k in ipairs(rawget(content, "__children") or {}) do
                local get = type(k) == "table" and k.GetText or nil
                if type(get) == "function" then
                    local ok, t = pcall(get, k)
                    if ok and type(t) == "string" and t:find("FLOOR SHORTFALL", 1, true) then
                        return t
                    end
                end
            end
            return nil
        end

        --- The player's press: the BUY button's own OnClick, LeftButton.
        local function press(row)
            local h = row and row.buy and scriptOf(row.buy, "OnClick")
            if not h then return nil end
            return h(row.buy, "LeftButton")
        end

        local function lastSaid() return said[#said] or "" end

        -- (a1) the row exists, for the short item, priced at the live quote ----
        local COMMODITY = { [ITEM] = { { 11, 5, 120 } } }   -- 5 units at 1s 20c
        local ns = world({ commodity = COMMODITY })
        local rows = shortRows()
        local info = ns.AuctionPanel.Info()
        check("[13] (a) the bank alt gets ONE shortfall row for the short item",
            #rows == 1 and info.buyRows == 1,
            ("rows=%d buyRows=%s"):format(#rows, tostring(info.buyRows)))
        check("[13] (a) ...named from the client's item cache",
            rows[1] and labelOf(rows[1]) == ITEMS[ITEM].name,
            rows[1] and labelOf(rows[1]) or "-")
        check("[13] (a) ...with the shortfall and the live quote in its sentence",
            rows[1] and hintOf(rows[1]) == "AH 1s 20c ea - 2 for 2s 40c",
            rows[1] and hintOf(rows[1]) or "-")
        check("[13] (a) ...under a caption that counts it",
            captionText() == "FLOOR SHORTFALL " .. "\194\183" .. " 1 item", tostring(captionText()))
        -- The pile is the fixture's own judged bag (three rows); the shortfall
        -- block must not add one to it and the shortfall row must not BE one.
        local pileBank = #ahRows()
        check("[13] (a) ...as its own block: the row is not a pile row",
            rows[1] ~= nil and rawget(rows[1], "__itemID") == nil,
            rows[1] and tostring(rawget(rows[1], "__itemID")) or "-")
        check("[13] (a) ...the row carries exactly one press, and it registers the LEFT button",
            rows[1] and type(scriptOf(rows[1].buy, "OnClick")) == "function"
                and (function()
                    local regs = {}
                    for _, b in ipairs(rawget(rows[1].buy, "__clicks") or {}) do regs[b] = true end
                    return regs.LeftButtonUp == true and regs.RightButtonUp == nil
                end)(),
            rows[1] and table.concat(rawget(rows[1].buy, "__clicks") or {}, ",") or "-")

        -- (a2) the two gates on the row: bank alt, and a SHORTFALL -------------
        ns = world({ bank = "Coppergate", commodity = COMMODITY })
        check("[13] (a) a NON-bank toon draws no shortfall row, asks nothing, and the pile is unchanged",
            #shortRows() == 0 and captionText() == nil and AH13.sent == 0
                and #ahRows() == pileBank,
            ("rows=%d asked=%d pile=%d/bank=%d"):format(#shortRows(), AH13.sent, #ahRows(), pileBank))
        ns = world({ holding = 27, commodity = COMMODITY })
        check("[13] (a) a covered floor (the bank holds 7 SPARE of the 7 wanted) draws no row",
            #shortRows() == 0 and captionText() == nil, ("rows=%d"):format(#shortRows()))
        ns = world({ holding = 20, commodity = COMMODITY })
        check("[13] (a) a bank alt holding exactly its OWN floor is short for the others (QM-156)",
            #shortRows() == 1 and tonumber(rawget(shortRows()[1], "__short").want) == 7,
            shortRows()[1] and ("want=%s"):format(tostring(rawget(shortRows()[1], "__short").want)) or "-")

        -- (a3) QM-157: no live quote is no reason to drop the row -------------
        -- (a3.1) the house has NEVER searched it: "no live quote yet" --------
        ns = world({ noline = true })
        rows = shortRows()
        info = ns.AuctionPanel.Info()
        check("[13] (a) a short item the house has never searched still draws a row",
            #rows == 1 and info.buyRows == 1
                and info.buyRows == #(ns.AuctionPanel.Shortfalls() or {}),
            ("rows=%d buyRows=%s list=%d"):format(#rows, tostring(info.buyRows),
                #(ns.AuctionPanel.Shortfalls() or {})))
        check("[13] (a) ...its sentence says it has no live quote yet",
            rows[1] and hintOf(rows[1]) == "no live quote yet",
            rows[1] and hintOf(rows[1]) or "-")
        check("[13] (a) ...and the panel asks the house for it ONCE",
            AH13.sent == 1 and AH13.asked[1] == ITEM,
            ("sent=%d first=%s"):format(AH13.sent, tostring(AH13.asked[1])))
        check("[13] (a) ...(a draw is not a purchase)", #AH13.starts + #AH13.confirms + #AH13.bids == 0)
        local pressedA3 = press(rows[1])
        check("[13] (a) a planless press buys NOTHING and returns false",
            pressedA3 == false and #AH13.starts + #AH13.confirms + #AH13.bids == 0,
            ("res=%s starts=%d confirms=%d bids=%d"):format(tostring(pressedA3),
                #AH13.starts, #AH13.confirms, #AH13.bids))
        check("[13] (a) ...and the chat line is the row's own gate sentence",
            has(lastSaid(), "Buy refused: no market line for it: the recorder has not scanned it")
                and not has(lastSaid(), "ask the auction house for it first"),
            lastSaid())
        info = ns.AuctionPanel.Info()
        check("[13] (a) ...and the panel remembers it (/fac debug)",
            info.lastBlock == "no market line for it: the recorder has not scanned it"
                and info.lastBuy ~= nil and info.lastBuy.ok == false,
            tostring(info.lastBlock))
        -- (a3.2) searched, came back EMPTY, with the recorder's line ----------
        ns = world({ has = { [ITEM] = true } })
        rows = shortRows()
        info = ns.AuctionPanel.Info()
        check("[13] (a) a search that came back EMPTY still draws its row and asks nothing",
            #rows == 1 and AH13.sent == 0
                and info.buyRows == #(ns.AuctionPanel.Shortfalls() or {}),
            ("rows=%d asked=%d buyRows=%s list=%d"):format(#rows, AH13.sent,
                tostring(info.buyRows), #(ns.AuctionPanel.Shortfalls() or {})))
        check("[13] (a) ...with the last scan in its sentence and no plan",
            rows[1] and hintOf(rows[1]) == "last scan 1s 0c ea \194\183 no live listings"
                and rawget(rows[1], "__short").plan == nil,
            rows[1] and hintOf(rows[1]) or "-")
        pressedA3 = press(rows[1])
        check("[13] (a) its press falls back to today's pre-flight sentence",
            pressedA3 == false and #AH13.starts + #AH13.confirms + #AH13.bids == 0
                and has(lastSaid(), "Buy refused: the market lists none of it right now"),
            ("res=%s said=%s"):format(tostring(pressedA3), lastSaid()))

        -- (b) a refusal buys NOTHING and prints the gate's sentence ------------
        ns = world({ commodity = { [ITEM] = { { 51, 5, 400 } } } })  -- 4s vs a 3s cap
        rows = shortRows()
        check("[13] (b) fixture: the row quotes a lot above the 3x market line", #rows == 1,
            ("rows=%d"):format(#rows))
        local pressed = press(rows[1])
        check("[13] (b) a pre-flight refusal returns false and buys NOTHING",
            pressed == false and #AH13.starts + #AH13.confirms + #AH13.bids == 0,
            ("res=%s starts=%d confirms=%d bids=%d"):format(tostring(pressed),
                #AH13.starts, #AH13.confirms, #AH13.bids))
        check("[13] (b) ...and the chat line IS the gate's own sentence",
            has(lastSaid(), "Buy refused: the cheapest unit 4s 00c is over the 3x cap 3s 00c"),
            lastSaid())
        check("[13] (b) ...and the panel remembers it (/fac debug)",
            ns.AuctionPanel.Info().lastBlock ==
                "the cheapest unit 4s 00c is over the 3x cap 3s 00c (market line 1s 00c)"
                and ns.AuctionPanel.Info().lastBuy and ns.AuctionPanel.Info().lastBuy.ok == false,
            tostring(ns.AuctionPanel.Info().lastBlock))

        -- (c) a GO: exactly the shortfall, cheapest listing first ---------------
        ns = world({ commodity = { [ITEM] = { { 11, 1, 100 }, { 12, 5, 200 } } } })
        rows = shortRows()
        pressed = press(rows[1])
        check("[13] (c) the press returns true", pressed == true, tostring(pressed))
        check("[13] (c) it buys EXACTLY the 2 units, cheapest listing first",
            #AH13.starts == 2 and AH13.starts[1].qty == 1 and AH13.starts[2].qty == 1
                and AH13.starts[2].id == ITEM,
            ("starts=%d q=[%s,%s]"):format(#AH13.starts,
                tostring(AH13.starts[1] and AH13.starts[1].qty),
                tostring(AH13.starts[2] and AH13.starts[2].qty)))
        check("[13] (c) ...each one confirmed by the client's own confirm call",
            #AH13.confirms == 2 and AH13.confirms[1].qty == 1 and AH13.confirms[2].qty == 1,
            ("confirms=%d"):format(#AH13.confirms))
        local name = ITEMS[ITEM].name
        -- The panel's own money voice (Prices.Money, the one every other surface
        -- uses) spells a whole silver as "1s 0c"; the logic layer's internal
        -- formatter zero-pads. Pin the PANEL's voice, not the logic's.
        check("[13] (c) ...one pasteable line per listing bought",
            has(said[#said - 2] or "", "bought " .. name .. " x1 @ 1s 0c = 1s 0c")
                and has(said[#said - 1] or "", "bought " .. name .. " x1 @ 2s 0c = 2s 0c"),
            (said[#said - 2] or "-") .. " | " .. (said[#said - 1] or "-"))
        check("[13] (c) ...then the total, and nothing about a shortfall",
            has(lastSaid(), "bought 2 of the 2 wanted for 3s 0c"), lastSaid())
        check("[13] (c) ...and the row leaves: nothing is still to buy",
            #shortRows() == 0 and (ns.AuctionPanel.Info().bought == 2),
            ("rows=%d bought=%s"):format(#shortRows(), tostring(ns.AuctionPanel.Info().bought)))
        check("[13] (c) ...the press never bid on an item auction", #AH13.bids == 0)

        -- (c2) a whole item stack: one bid for the stack's buyout ---------------
        ns = world({ item = { [ITEM] = { { 41, 5, 600 } } } })
        rows = shortRows()
        -- The row's FULL sentence keeps the overshoot; the fitted line is cut at
        -- the live width (the panel's own rule, the hover shows all of it).
        check("[13] fixture: an item auction draws a row with the overshoot named",
            #rows == 1 and type(rawget(rows[1], "__short")) == "table"
                and has(rawget(rows[1], "__short").text, "a whole stack overshoots")
                and has(hintOf(rows[1]), "AH 1s 20c ea"),
            rows[1] and (tostring(rawget(rows[1], "__short") and rawget(rows[1], "__short").text)
                .. " | fitted: " .. tostring(hintOf(rows[1]))) or "-")
        press(rows[1])
        check("[13] a whole stack is bought as ONE bid for its buyout",
            #AH13.bids == 1 and AH13.bids[1].auctionID == 41 and AH13.bids[1].amount == 600
                and #AH13.starts == 0,
            ("bids=%d amount=%s"):format(#AH13.bids, tostring(AH13.bids[1] and AH13.bids[1].amount)))

        -- (d) a partial market: buy what exists, say what is still short ------
        ns = world({ commodity = { [ITEM] = { { 31, 1, 120 } } } })  -- one unit only
        rows = shortRows()
        check("[13] (d) a market that cannot cover the want still draws a row",
            #rows == 1, ("rows=%d"):format(#rows))
        check("[13] (d) ...its sentence says how many the market has",
            rows[1] and has(hintOf(rows[1]), "the market has 1"), rows[1] and hintOf(rows[1]) or "-")
        press(rows[1])
        check("[13] (d) ...the press buys the ONE unit that exists",
            #AH13.starts == 1 and AH13.starts[1].qty == 1, ("starts=%d"):format(#AH13.starts))
        check("[13] (d) ...and the chat says how much is STILL short",
            has(lastSaid(), "1 still to buy of " .. name)
                and has(lastSaid(), "the market had only 1"),
            lastSaid())
        check("[13] (d) ...and the row stays, showing the unit still to buy",
            #shortRows() == 1 and has(hintOf(shortRows()[1]), "1 bought, in the mail"),
            shortRows()[1] and hintOf(shortRows()[1]) or "-")

        -- (e) combat: the press is inert, and says why on its hover -----------
        ns = world({ commodity = COMMODITY, combat = true })
        rows = shortRows()
        check("[13] (e) fixture: the rows still draw in combat", #rows == 1,
            ("rows=%d"):format(#rows))
        pressed = press(rows[1])
        check("[13] (e) in combat the BUY press buys NOTHING",
            #AH13.starts + #AH13.confirms + #AH13.bids == 0,
            ("starts=%d confirms=%d bids=%d"):format(#AH13.starts, #AH13.confirms, #AH13.bids))
        check("[13] (e) ...says so in chat and remembers it",
            has(lastSaid(), "Not while in combat")
                and ns.AuctionPanel.Info().lastBlock == "in combat",
            lastSaid() .. " / " .. tostring(ns.AuctionPanel.Info().lastBlock))
        local tip = {}
        override("GameTooltip", {
            SetOwner = function() end,
            SetHyperlink = function() end,
            AddLine = function(_, t) tip[#tip + 1] = tostring(t) end,
            Show = function() end,
            Hide = function() end,
        })
        local enter = scriptOf(rows[1].buy, "OnEnter")
        if enter then enter(rows[1].buy) end
        check("[13] (e) ...and the reason is on the press's own hover",
            has(table.concat(tip, "/"), "Disabled in combat"), table.concat(tip, "/"))

        -- (f) the client refuses: its own words, never a silent nothing -------
        ns = world({ commodity = COMMODITY, refuse = true })
        rows = shortRows()
        press(rows[1])
        check("[13] a refused purchase prints the client's own answer",
            has(lastSaid(), "the client refused: the client refused it - 0 of 2 units went through"),
            lastSaid())
        check("[13] ...and the panel holds it as a failed press",
            ns.AuctionPanel.Info().lastBuy and ns.AuctionPanel.Info().lastBuy.ok == false,
            tostring(ns.AuctionPanel.Info().lastBuy and ns.AuctionPanel.Info().lastBuy.why))

        -- (g) geometry: the row and its press, resolved, at four scales --------
        -- The row is RowBox's height, the press ends on the row's inner edge and
        -- stays inside it, and both strings end one BUY_BTN_AIR (8) before the
        -- press -- the QM-139/QM-120 rules, read from the anchors AS WRITTEN.
        local SC = { 0.50, 0.64, 0.75, 1.00 }
        for _, scale in ipairs(SC) do
            local nsG = world({ scale = scale, commodity = COMMODITY })
            geoReset()
            local r = shortRows()[1]
            local rr, br = rectIn(r), rectIn(r and r.buy)
            local lrR, hrR = rectIn(r and r.label), rectIn(r and r.hint)
            local rowH = nsG.Main.RowBox()
            local okRow = rr and math.abs(rr.h - rowH) < 0.01
            check(("[13] geometry at %.2f: the row is RowBox's content height"):format(scale),
                okRow, ("row h %.3f vs RowBox %.3f"):format(rr and rr.h or -1, rowH))
            local okEdge = br and rr and math.abs(br.right - (rr.right - 2)) < 0.05
            check(("[13] geometry at %.2f: the press ends on the row's inner edge"):format(scale),
                okEdge, ("press right %.3f vs row right-2 %.3f")
                    :format(br and br.right or -999, rr and (rr.right - 2) or -999))
            local okIn = br and rr and br.top <= rr.top + 0.01 and br.bottom >= rr.bottom - 0.01
            check(("[13] geometry at %.2f: the press stays inside the row"):format(scale),
                okIn, ("press %.3f..%.3f in row %.3f..%.3f"):format(
                    br and br.top or -999, br and br.bottom or -999,
                    rr and rr.top or -999, rr and rr.bottom or -999))
            local okName = lrR and br and math.abs(lrR.right - (br.left - 8)) < 0.05
            check(("[13] geometry at %.2f: the name ends 8 before the press"):format(scale),
                okName, ("label right %.3f vs press left-8 %.3f")
                    :format(lrR and lrR.right or -999, br and (br.left - 8) or -999))
            local okHint = hrR and br and math.abs(hrR.right - (br.left - 8)) < 0.05
            check(("[13] geometry at %.2f: the sentence shares that room"):format(scale),
                okHint, ("hint right %.3f vs press left-8 %.3f")
                    :format(hrR and hrR.right or -999, br and (br.left - 8) or -999))
        end

        -- (h) wiring: the module exports the pieces the card promises ---------
        local S = (world({})).AuctionPanel
        local missing = {}
        for _, k in ipairs({ "Shortfalls", "BuySentence", "Cover", "OnBank", "BuyRow",
            "HoverBuy", "PumpAsk" }) do
            if type(S[k]) ~= "function" then missing[#missing + 1] = k end
        end
        check("[13] every shortfall entry point is a function", #missing == 0,
            table.concat(missing, ","))
        check("[13] the logic layer still makes no purchase call of its own",
            (function()
                local body = (srcText("Logic/Buy.lua") or ""):gsub("%-%-[^\n]*", "")
                return not body:find("PlaceBid%s*%(")
                    and not body:find("StartCommoditiesPurchase%s*%(")
            end)(), "a purchase call is in Logic/Buy.lua")
        check("[13] ...the one press lives in the panel, and it is the only one",
            (function()
                local body = (srcText("UI/Auction.lua") or ""):gsub("%-%-[^\n]*", "")
                local n = 0
                for _ in body:gmatch("C_AuctionHouse%.PlaceBid") do n = n + 1 end
                for _ in body:gmatch("C_AuctionHouse%.StartCommoditiesPurchase") do n = n + 1 end
                for _ in body:gmatch("C_AuctionHouse%.ConfirmCommoditiesPurchase") do n = n + 1 end
                return n == 3
            end)(), "the press does not spell the three purchase calls exactly once each")

        -- (i) QM-165: the shortfall row's ICON --------------------------------
        -- The player's report: every FLOOR SHORTFALL row drew the "?" while its
        -- name and price were right. On 16001 the icon is a texture FILE ID (a
        -- NUMBER, not a string path) and C_Item.GetItemInfo answers nil until the
        -- id is cached, so a row must: accept the number, keep the "?" ONLY while
        -- the face is in flight, ask for the load ONCE per draw, and redraw when
        -- ITEM_DATA_LOAD_RESULT lands. Every request here is the STUB's count.
        local TEXTURE = 987654          -- a texture fileID: the client's own shape
        local loads = {}
        ns = world({ commodity = COMMODITY })
        local baseFace = _G.C_Item.GetItemInfo
        local function stubLoads()
            loads = {}
            override("C_Item.RequestLoadItemDataByID", function(id)
                loads[#loads + 1] = id
                return true
            end)
        end
        --- The client's own shape: nil for an id it has not cached, otherwise the
        --- 10th return IS the texture file ID (a number).
        local function face(id, tex)
            override("C_Item.GetItemInfo", function(i)
                local it = ITEMS[i]
                if not it or i ~= id then return baseFace(i) end
                if tex == nil then return nil end
                return it.name,
                    ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(i, it.name),
                    it.q, 1, 1, "x", "x", 1, "", tex, it.sell or 1, it.classID, it.sub, 0, 0, 0, false
            end)
        end
        --- The client's own name index: answers while the id's FACE is still cold.
        local function faceName()
            override("C_Item.GetItemNameByID", function(i)
                if i == ITEM then return ITEMS[ITEM].name end
                return nil
            end)
        end
        local WHAT = "AH 1s 20c ea - 2 for 2s 40c"     -- the row's sentence, cold or warm

        -- (a) an UNCACHED item: "?" + exactly ONE load request for the draw -----
        -- A draw may already be queued by the world's open (and by the blocks
        -- above); drain it FIRST, so the redraw (b) proves the event's own
        -- QueueRefresh rather than a timer that was already on its way.
        _G.RUN_TIMERS(80)
        stubLoads()
        faceName()
        face(ITEM, nil)
        ns.AuctionPanel.Draw()
        rows = shortRows()
        info = ns.AuctionPanel.Info()
        check("[13] (i) an uncached item's row draws the '?' placeholder",
            #rows == 1 and rawget(rows[1].icon, "__tex") == 134400,
            ("rows=%d tex=%s"):format(#rows,
                tostring(rows[1] and rawget(rows[1].icon, "__tex"))))
        check("[13] (i) ...and ONE load request per draw names that row's itemID",
            #loads == 1 and loads[1] == ITEM,
            ("loads=%d first=%s"):format(#loads, tostring(loads[1])))
        check("[13] (i) ...the row is never blank: its name and its price sentence still draw",
            rows[1] and labelOf(rows[1]) == ITEMS[ITEM].name and hintOf(rows[1]) == WHAT,
            ("%s | %s"):format(rows[1] and labelOf(rows[1]) or "-",
                rows[1] and hintOf(rows[1]) or "-"))
        check("[13] (i) ...and the panel counts it as waiting",
            info.iconsPending == 1 and info.iconsAsked == 1,
            ("pending=%s asked=%s"):format(tostring(info.iconsPending), tostring(info.iconsAsked)))

        -- (b) the answer lands: the row's icon is the RETURNED texture ----------
        local before = #loads
        face(ITEM, TEXTURE)                        -- the client cached the id
        fireEvent("ITEM_DATA_LOAD_RESULT", ITEM, true)
        -- Walk the timers ONE at a time: the panel's QueueRefresh is what must
        -- draw the row again. Nothing else was queued before the event.
        local drawn = false
        for _ = 1, 20 do
            _G.RUN_TIMERS(1)
            local r = shortRows()[1]
            if r and rawget(r.icon, "__tex") == TEXTURE then drawn = true break end
        end
        rows = shortRows()
        info = ns.AuctionPanel.Info()
        check("[13] (i) ITEM_DATA_LOAD_RESULT redraws the row's icon with the returned texture",
            drawn and rows[1] ~= nil and rawget(rows[1].icon, "__tex") == TEXTURE,
            tostring(rows[1] and rawget(rows[1].icon, "__tex")))
        check("[13] (i) ...and nothing is waiting any more",
            info.iconsPending == 0 and #loads == before,
            ("pending=%s loads=%d/%d"):format(tostring(info.iconsPending), #loads, before))

        -- (c) a CACHED item: the fileID draws, and NOTHING is requested ---------
        stubLoads()
        ns.AuctionPanel.Draw()
        rows = shortRows()
        check("[13] (i) a cached item draws its fileID icon and asks for nothing",
            #loads == 0 and rows[1] ~= nil and rawget(rows[1].icon, "__tex") == TEXTURE,
            ("loads=%d tex=%s"):format(#loads,
                tostring(rows[1] and rawget(rows[1].icon, "__tex"))))

        -- (d) an item the client CANNOT load: "?" is final, the row is not ------
        ns = world({ commodity = COMMODITY })
        baseFace = _G.C_Item.GetItemInfo
        stubLoads()
        faceName()
        face(ITEM, nil)
        ns.AuctionPanel.Draw()                     -- one request, one "?"
        fireEvent("ITEM_DATA_LOAD_RESULT", ITEM, false)   -- the client refuses it
        before = #loads
        ns.AuctionPanel.Draw()                     -- any later draw
        rows = shortRows()
        info = ns.AuctionPanel.Info()
        check("[13] (i) an item that never loads keeps the '?' with its name and price",
            rows[1] ~= nil and rawget(rows[1].icon, "__tex") == 134400
                and labelOf(rows[1]) == ITEMS[ITEM].name and hintOf(rows[1]) == WHAT,
            ("tex=%s name=%s hint=%s"):format(
                tostring(rows[1] and rawget(rows[1].icon, "__tex")),
                tostring(rows[1] and labelOf(rows[1])), tostring(rows[1] and hintOf(rows[1]))))
        check("[13] (i) ...and the refused id is never asked for again (no poll)",
            #loads == before and info.iconsPending == 0,
            ("loads=%d/%d pending=%s"):format(#loads, before, tostring(info.iconsPending)))

        -- (e) /fac debug's buy section: pending= IS the waiting rows ------------
        ns = world({ commodity = COMMODITY })
        baseFace = _G.C_Item.GetItemInfo
        stubLoads()
        faceName()
        face(ITEM, nil)
        ns.AuctionPanel.Draw()
        rows = shortRows()
        local waiting = 0
        for i = 1, #rows do
            if rawget(rows[i].icon, "__tex") == 134400 then waiting = waiting + 1 end
        end
        info = ns.AuctionPanel.Info()
        local dbg = ns.Debug.Build():match("\nahpanel%s*: ([^\n]*)") or ""
        check("[13] (i) /fac debug reports icons pending= for the waiting rows",
            waiting == 1 and info.iconsPending == waiting and info.iconsAsked == #loads
                and has(dbg, "icons pending=1 asked=1"),
            ("waiting=%d pending=%s asked=%s dbg=%s"):format(waiting,
                tostring(info.iconsPending), tostring(info.iconsAsked), dbg:sub(-70)))
        -- The stub fields this block added are not the next block's business.
        rawset(_G.C_Item, "RequestLoadItemDataByID", nil)
        rawset(_G.C_Item, "GetItemNameByID", nil)
    end

    -- ============ 14 QM-152: the price surfaces name the AGE of their data =====
    -- The player's report: mid-scan the panel's numbers read fresh and are the
    -- LAST scan's. The recorder commits ONE record at the very end
    -- (Logic/Market.lua `Finish` -> `Commit`), so while a scan runs the panel can
    -- only be drawing the previous record -- and it has to say so. With no record
    -- at all there is nothing to put a number on: the surface draws the empty
    -- state. Nothing here re-tests the spinner (block [12]) or QM-139's width
    -- rule (block [11]); it pins what the numbers SAY about themselves.
    do
        local NOW = 11800                             -- openAH's planted clock
        local MARK = " \194\183 last scan 10m ago"    -- THE active-scan shape
        local EMPTY = "\226\128\148"                  -- U+2014, the empty state

        --- Plant `series` as the recorder's own scans for the live house (the
        --- same record shape `Commit` stores: block [10]'s helper, unchanged).
        local function plant(ns, series, opts)
            opts = opts or {}
            local key = ns.Prices.HouseKey() or "unknown"
            if type(ns.db.flags) ~= "table" then ns.db.flags = {} end
            ns.db.flags.recorder = true
            if opts.panelmarket ~= nil then ns.db.flags.panelmarket = opts.panelmarket end
            local scans = {}
            for i = 1, #series do
                local sc = series[i]
                local agg = {}
                for id, v in pairs(sc.items) do
                    agg[#agg + 1] = { id = tonumber(id), min = v.min, n = v.n,
                        units = v.units, median = v.median, d5 = v.d5 }
                end
                table.sort(agg, function(a, b) return a.id < b.id end)
                scans[#scans + 1] = { t = sc.t, auctions = sc.auctions or 1000,
                    items = #agg, watch = 0, ms = 1, wf = 1, secret = 0, skipped = 0,
                    pass = 1, agg = ns.Market.AggPack(agg), lad = "" }
            end
            ns.db.market = { v = 1, houses = { [key] = { scans = scans } }, watch = {} }
            return key
        end
        local function at(id, min, units, lots, median, d5)
            return { min = min, n = lots, units = units, median = median or min, d5 = d5 or min }
        end
        --- The record behind one row, read by the SUITE from M.Series: the oracle
        --- the drawn line is compared to, never the panel's private market object.
        local function mkOf(ns, id)
            local series = ns.Market.Series(id, ns.Prices.HouseKey())
            local n = #series
            if n == 0 then return nil end
            return { n = n, first = series[1], last = series[n], lastT = tonumber(series[n].t) or 0 }
        end
        local function marketTextOf(row)
            return row and row.market and row.market:GetText() or ""
        end
        --- The base stub's FontString ClearAllPoints is a no-op, so a re-draw
        --- ACCUMULATES points: a geometry read after a second draw would resolve
        --- the first one (block [9]'s lesson). Clear before the draw to measure.
        local function clearPts(rows)
            for _, r in ipairs(rows) do
                for _, c in ipairs({ r.icon, r.iconBorder, r.label, r.value, r.hint,
                    r.market, r.strip }) do
                    rawset(c, "__points", nil)
                end
                for _, b in ipairs(r.bars or {}) do rawset(b, "__points", nil) end
            end
        end

        --- Every line drawn past the box it is anchored in (QM-139's own rule).
        local function overflow(rows)
            local bad = {}
            for i, r in ipairs(rows) do
                local tests = { { "label", r.label }, { "hint", r.hint }, { "market", r.market } }
                for _, t in ipairs(tests) do
                    local fs = t[2]
                    if fs and (fs:IsShown() or t[1] == "label") then
                        local box, inkW = rectIn(fs), fs:GetStringWidth()
                        if box and inkW > box.w + 0.02 then
                            bad[#bad + 1] = ("row %d %s ink %.1f > box %.1f"):format(i, t[1], inkW, box.w)
                        end
                    end
                end
            end
            return bad
        end
        --- Two committed scans for the two pile items; the newest is 10 min old.
        local function twoRecords()
            return {
                { t = NOW - 3600, auctions = 1000,
                    items = { [2770] = at(2770, 200, 10, 2), [2589] = at(2589, 100, 20, 3) } },
                { t = NOW - 600, auctions = 1200,
                    items = { [2770] = at(2770, 300, 10, 2), [2589] = at(2589, 150, 20, 3) } },
            }
        end

        -- (0) the marker text itself: PURE, one shape, the panel's own wording --
        local ns = openAH(files, { bags = { [0] = { 2770, 2589 } }, scan = { count = 400 } })
        local S = ns.AuctionPanel
        check("[14] (0) the marker is the record's age in the panel's own wording",
            S.ScanMark(NOW, NOW - 600) == MARK,
            ("%q"):format(tostring(S.ScanMark(NOW, NOW - 600))))
        check("[14] (0) ...minutes, hours and days: the bands the tooltip prints",
            S.ScanMark(NOW, NOW - 90) == " \194\183 last scan 1m ago"
                and S.ScanMark(NOW, NOW - 3 * 3600) == " \194\183 last scan 3h ago"
                and S.ScanMark(NOW * 100, NOW * 100 - 50 * 3600) == " \194\183 last scan 2d ago",
            ("%s | %s | %s"):format(tostring(S.ScanMark(NOW, NOW - 90)),
                tostring(S.ScanMark(NOW, NOW - 3 * 3600)),
                tostring(S.ScanMark(NOW * 100, NOW * 100 - 50 * 3600))))
        check("[14] (0) ...and NO marker when no record is behind the number",
            S.ScanMark(NOW, nil) == nil and S.ScanMark(NOW, 0) == nil and S.ScanMark(NOW, "x") == nil,
            tostring(S.ScanMark(NOW, nil)))
        -- The ONE composition point: the sentence plus the marker, once, and only
        -- while a scan asks for it. Nothing else may append the marker.
        local mk0 = { n = 1, first = at(2770, 300, 10, 2), last = at(2770, 300, 10, 2),
            lastT = NOW - 600 }
        check("[14] (0) the price line composes the sentence and the marker, once",
            S.PriceLine(mk0, NOW, true) == S.MarketLine(mk0, NOW) .. MARK,
            ("%q"):format(tostring(S.PriceLine(mk0, NOW, true))))
        check("[14] (0) ...and composes it NOT AT ALL when no scan asks",
            S.PriceLine(mk0, NOW, false) == S.MarketLine(mk0, NOW)
                and S.PriceLine(mk0, NOW, nil) == S.MarketLine(mk0, NOW),
            ("%q"):format(tostring(S.PriceLine(mk0, NOW, false))))

        -- (d) NO scan: the panel is the pre-QM-152 one, byte for byte -------------
        plant(ns, twoRecords())
        clearPts(ahRows())
        ns.AuctionPanel.Draw()
        local rowO = rowFor(2770)
        local idle = marketTextOf(rowO)
        local idleWant = S.MarketLine(mkOf(ns, 2770), NOW)
        check("[14] (d) no scan: the drawn line is MarketLine's own sentence, no marker",
            idle ~= "" and idle == idleWant and not idle:find("last scan", 1, true),
            ("%q vs %q"):format(idle, idleWant))
        check("[14] (d) ...and the row keeps its strip and its bars (a record exists)",
            rowO ~= nil and rowO.strip:IsShown() == true, rowO and rowO.strip:IsShown())
        geoReset()
        local idleSpill = overflow(ahRows())
        check("[14] (d) ...every idle line fits its box", #idleSpill == 0,
            table.concat(idleSpill, "; "))

        -- (a) a scan runs over committed records: EVERY price line is dated ------
        -- The panel's own C_Timer is captured so (c) can drive the observer's
        -- watchdog; the spinner chain lands in the same table and is ignored.
        local T = {}
        override("C_Timer", { After = function(d, fn) T[#T + 1] = { d = d, fn = fn } end })
        clearPts(ahRows())
        _G.C_AuctionHouse.ReplicateItems()            -- the player's Scan button
        check("[14] (a) fixture: the request is live and the panel redrew ITSELF",
            ns.Market.ScanActive() == true and S.Scanning() == true,
            tostring(select(2, ns.Market.ScanActive())))
        local live = marketTextOf(rowFor(2770))
        check("[14] (a) the market line ends with the LAST record's age",
            live == idle .. MARK, ("%q vs %q"):format(live, idle .. MARK))
        check("[14] (a) ...the numbers are still the last scan's (the marker is the change)",
            live:sub(1, #idle) == idle, live:sub(1, #idle))
        local bare, seen = {}, 0
        for _, r in ipairs(ahRows()) do
            local text = marketTextOf(r)
            if text ~= "" then
                seen = seen + 1
                if text:sub(-#MARK) ~= MARK then bare[#bare + 1] = text end
            end
        end
        check("[14] (a) ...EVERY drawn price line carries it (two rows, one age)",
            seen == 2 and #bare == 0,
            ("rows=%d bare=%s"):format(seen, table.concat(bare, " | ")))
        geoReset()
        local scanSpill = overflow(ahRows())
        check("[14] (a) ...and the marked lines still fit their boxes", #scanSpill == 0,
            table.concat(scanSpill, "; "))

        -- (c) the scan ends and the recorder commits: marker gone, NEW numbers ---
        local wd
        for i = 1, #T do if T[i].d > 1 then wd = table.remove(T, i); break end end
        check("[14] (c) fixture: the request armed the observer's own stall watchdog",
            type(wd) == "table", wd and wd.d)
        if wd then
            override("time", function() return NOW + 61 end)
            wd.fn()
            override("time", function() return NOW end)
        end
        check("[14] (c) the request is dead: nothing is scanning any more",
            ns.Market.ScanActive() == false and S.Scanning() == false,
            tostring(select(2, ns.Market.ScanActive())))
        plant(ns, {
            { t = NOW - 3600, auctions = 1000, items = { [2770] = at(2770, 200, 10, 2) } },
            { t = NOW - 600, auctions = 1200, items = { [2770] = at(2770, 300, 10, 2) } },
            { t = NOW + 60, auctions = 1500, items = { [2770] = at(2770, 900, 12, 3) } },
        })
        ns.AuctionPanel.Draw()                        -- what the 6 s settle timer does
        local after = marketTextOf(rowFor(2770))
        check("[14] (c) after the commit the marker is GONE",
            not after:find("last scan", 1, true), after)
        check("[14] (c) ...and the numbers are the NEW record's",
            after == S.MarketLine(mkOf(ns, 2770), NOW) and after ~= idle
                and has(after, ns.Prices.Money(900)),
            ("%q vs %q"):format(after, S.MarketLine(mkOf(ns, 2770), NOW)))

        -- (b) a scan and NO committed record: no number may be drawn --------------
        local nsE = openAH(files, { bags = { [0] = { 2770 } }, scan = { count = 400 } })
        nsE.db.flags = nsE.db.flags or {}
        nsE.db.flags.recorder = true                 -- the view is ON; no record exists
        nsE.AuctionPanel.Draw()
        local rowE = rowFor(2770)
        check("[14] (b) no record and NO scan: no price line at all (today's panel)",
            marketTextOf(rowE) == "" and rowE ~= nil and rowE.strip:IsShown() == false,
            ("%q strip=%s"):format(marketTextOf(rowE), tostring(rowE and rowE.strip:IsShown())))
        _G.C_AuctionHouse.ReplicateItems()
        local empty = marketTextOf(rowFor(2770))
        check("[14] (b) no record + a scan: the empty state, and not one digit",
            empty == EMPTY and not empty:find("%d"), ("%q"):format(empty))
        check("[14] (b) ...and its strip stays hidden (there are no bars to draw)",
            rowFor(2770) ~= nil and rowFor(2770).strip:IsShown() == false,
            rowFor(2770) and rowFor(2770).strip:IsShown())

        -- (f) QM-166: the shell rule survives the RECORDER being OFF -------------
        -- Recording OFF is not "no scan": the observer answers whatever the
        -- recorder thinks (QM-141), and the panel's market view now reads the
        -- STORED scans instead of going blank. So in ONE draw, with the flag
        -- off and a scan live, the row with history keeps its bars AND its age
        -- marker, and the row with no record still draws the empty line with no
        -- strip. Break either half and this is a named FAIL, not a screenshot.
        local nsF = openAH(files, { bags = { [0] = { 2770, 2589 } }, scan = { count = 400 } })
        plant(nsF, { { t = NOW - 600, auctions = 1200,
            items = { [2770] = at(2770, 300, 10, 2) } } })
        nsF.db.flags.recorder = false                 -- the CPU workaround, ON
        _G.C_AuctionHouse.ReplicateItems()            -- the player's Scan button
        check("[14] (f) fixture: a scan is live and the recorder is OFF",
            nsF.Market.ScanActive() == true and nsF.AuctionPanel.Scanning() == true
                and nsF.db.flags.recorder == false,
            ("phase=%s scanning=%s recorder=%s"):format(
                tostring(select(2, nsF.Market.ScanActive())),
                tostring(nsF.AuctionPanel.Scanning()), tostring(nsF.db.flags.recorder)))
        local rowF = rowFor(2770)
        check("[14] (f) recording OFF + a live scan: the row with history keeps its strip",
            rowF ~= nil and rowF.strip:IsShown() == true
                and marketTextOf(rowF) ~= "" and has(marketTextOf(rowF), "last scan"),
            ("%q strip=%s"):format(tostring(marketTextOf(rowF)),
                tostring(rowF and rowF.strip:IsShown())))
        local rowF0 = rowFor(2589)
        check("[14] (f) ...and the row with no record draws the empty line, strip hidden",
            marketTextOf(rowF0) == EMPTY and rowF0 ~= nil
                and rowF0.strip:IsShown() == false,
            ("%q strip=%s"):format(tostring(marketTextOf(rowF0)),
                tostring(rowF0 and rowF0.strip:IsShown())))

        -- (e) the marker obeys QM-139's width rule: cut to fit, never overdraw ---
        local nsW = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } },
            ah = { l = 100, b = 200, w = 600, h = 500 },
            scan = { count = 400 }, noShow = true })
        rect(_G.UIParent, 0, 0, 1280, 720)           -- a narrow screen: cap = 30%
        plant(nsW, { { t = NOW - 600,
            items = { [2770] = at(2770, 987654321, 4321, 123, 900000000, 800000000) } } })
        fireEvent("AUCTION_HOUSE_SHOW")
        clearPts(ahRows())
        _G.C_AuctionHouse.ReplicateItems()
        local iw = nsW.AuctionPanel.Info()
        local cut = marketTextOf(rowFor(2770))
        check("[14] (e) at the cap the panel holds its width, marker and all",
            iw.w == iw.cap and math.abs(iw.w - 384) < 0.01, ("w %.2f cap %.2f"):format(iw.w, iw.cap))
        check("[14] (e) ...the marked line is CUT to fit (three dots), never overdraw",
            cut:sub(-3) == "..." and #cut > 20, cut)
        geoReset()
        local cutSpill = overflow(ahRows())
        check("[14] (e) ...and no line exceeds the box it was anchored in", #cutSpill == 0,
            table.concat(cutSpill, "; "))
    end

    -- ============ 15 QM-164: ONE press on a row sells it at the median ========
    -- The player's request: "sell directly from the AH panel". The press is the
    -- pile row's LEFT release; it plans the row FIRST (P.PostPlan: the recorder's
    -- median, the money floors, the eight gates), then tries the client's post
    -- call ONCE (P.PostAuction -- never a confirm call: the client's dialog is
    -- the player's click), and on ANY refusal fills Blizzard's OWN sell frame
    -- with the same median. No queue, no timer, no loop; a second press while
    -- one is in flight refuses; combat refuses; /fac debug records the outcome.
    do
        local LINEN, ORE = 2589, 2770
        local NOW = 1000 + 3 * 3600           -- openAH's planted clock

        local AH15, SELL15

        --- The client: the two posting calls COUNTED and able to answer, throw
        --- or RE-ENTER (a second press from inside the first one), the commodity
        --- status per item, and a ready throttle. The two Confirm calls are a
        --- BOMB: the press must never confirm on the player's behalf.
        local function installAH15(spec)
            local function post(word)
                return function(...)
                    AH15.posted = AH15.posted + 1
                    AH15.log[#AH15.log + 1] = word
                    AH15.args = { ... }
                    if type(spec.reenter) == "function" then spec.reenter() end
                    if spec.answer == "throw" then error("the client refused the post", 0) end
                    if spec.answer == "nil" then return nil end
                    return spec.answer
                end
            end
            local status = spec.status or {}
            override("C_AuctionHouse", {
                GetItemCommodityStatus = function(loc)
                    local id = type(loc) == "table" and loc.itemID or nil
                    if id == nil then return nil end
                    return status[id] == true and 1 or 0
                end,
                IsThrottledMessageSystemReady = function() return true end,
                -- No deposits: P.Duration falls back to the 2/8/24 set (index 3).
                CalculateCommodityDeposit = function() return nil end,
                CalculateItemDeposit = function() return nil end,
                PostCommodity = post("PostCommodity"),
                PostItem = post("PostItem"),
                ConfirmPostCommodity = function() error("THE PRESS CONFIRMED BY ITSELF", 0) end,
                ConfirmPostItem = function() error("THE PRESS CONFIRMED BY ITSELF", 0) end,
            })
        end

        --- Blizzard's sell frame as the client has it: the dispatcher, the two
        --- sub-frames and their boxes. Every write is recorded, so "the frame
        --- received the item and the price" is a number, not a promise.
        local function installSell15(ah)
            local function frame(which)
                local f = {}
                f.PriceInput = { SetAmount = function(self, v)
                    SELL15.price, SELL15.which = v, which
                end }
                f.QuantityInput = { SetQuantity = function(self, v) SELL15.qty = v end }
                f.Duration = { SetDuration = function(self, v) SELL15.dur = v end }
                f.SetItem = function(self, loc) SELL15.item, SELL15.which = loc, which end
                f.UpdatePostState = function() SELL15.updates = SELL15.updates + 1 end
                return f
            end
            if type(ah) ~= "table" then return end
            ah.SetPostItem = function(self, loc) SELL15.staged = loc; return true end
            ah.CommoditiesSellFrame = frame("commodity")
            ah.ItemSellFrame = frame("item")
        end

        --- opts: status (per-item commodity map), answer, reenter, switch (false =
        --- the posting master switch OFF), recorder (false = the recorder never
        --- ran), combat, median, bags.
        local function world(opts)
            opts = opts or {}
            AH15 = { posted = 0, log = {}, args = nil }
            SELL15 = { updates = 0 }
            local ns, contents, ah = openAH(files, { noShow = true, combat = opts.combat,
                bags = opts.bags })
            -- The row's own ItemLocation, with the item id read back, so the
            -- client stub can answer per item (the real constructor knows it).
            override("ItemLocation", { CreateFromBagAndSlot = function(bag, slot)
                local id = (contents[bag] or {})[slot]
                return { bag = bag, slot = slot, itemID = id }
            end })
            installAH15(opts)
            installSell15(ah)
            ns.db.flags = ns.db.flags or {}
            ns.db.flags.recorder = opts.recorder ~= false
            if opts.scan ~= false then
                local agg = ns.Market.AggPack({
                    { id = LINEN, min = 100, n = 3, units = 20, median = opts.median or 150, d5 = 100 },
                    { id = ORE, min = 200, n = 2, units = 10, median = 240, d5 = 200 },
                })
                ns.db.market = { v = 1, auctions = 1000, items = 2, ms = 1,
                    houses = { [ns.Prices.HouseKey() or "unknown"] = {
                        scans = { { t = NOW, auctions = 1000, items = 2, agg = agg } } } },
                    watch = {} }
            end
            if opts.switch ~= false then ns.Posting.SetOn(true) end
            fireEvent("AUCTION_HOUSE_SHOW")
            return ns
        end

        local function press(row)
            local h = row and scriptOf(row, "OnClick")
            if not h then return nil end
            return h(row, "LeftButton")
        end
        local function lastSaid() return said[#said] or "" end
        local function everSaid(text)
            for _, l in ipairs(said) do if has(l, text) then return true end end
            return false
        end

        -- (a) a PLAN refusal prints the plan's own gate sentence, calls nothing --
        local ns = world({ switch = false, status = { [LINEN] = true } })
        local row = rowFor(LINEN)
        check("[15] (a) fixture: the pile draws the Linen row", row ~= nil, ids())
        local res = press(row)
        check("[15] (a) with the master switch OFF the press posts AND fills nothing",
            res == false and AH15.posted == 0 and SELL15.price == nil,
            ("res=%s posted=%d price=%s"):format(tostring(res), AH15.posted, tostring(SELL15.price)))
        check("[15] (a) ...and prints the PLAN's gate sentence, verbatim",
            has(lastSaid(), "Post refused: posting is off"), lastSaid())
        check("[15] (a) ...and the panel remembers the refusal with its reason",
            ns.AuctionPanel.Info().lastPost ~= nil and ns.AuctionPanel.Info().lastPost.ok == false
                and ns.AuctionPanel.Info().lastPost.why == "posting is off",
            tostring(ns.AuctionPanel.Info().lastPost and ns.AuctionPanel.Info().lastPost.why))

        ns = world({ scan = false, status = { [LINEN] = true } })
        row = rowFor(LINEN)
        res = press(row)
        check("[15] (a) a recorder that never saw the item refuses with ITS sentence",
            res == false and AH15.posted == 0 and SELL15.price == nil
                and has(lastSaid(), "Post refused: median: no scan has seen Linen Cloth"),
            lastSaid())

        -- (b) the GO: exactly one call, the plan's args, then "posting..." ------
        ns = world({ status = { [LINEN] = true }, answer = true })
        row = rowFor(LINEN)
        res = press(row)
        check("[15] (b) the GO makes EXACTLY ONE posting call",
            res == true and AH15.posted == 1,
            ("res=%s posted=%d log=%s"):format(tostring(res), AH15.posted,
                table.concat(AH15.log, ",")))
        check("[15] (b) ...PostCommodity, with the PLAN's duration, quantity and median",
            AH15.log[1] == "PostCommodity" and AH15.args[1] ~= nil
                and AH15.args[2] == 3 and AH15.args[3] == 6 and AH15.args[4] == 150,
            ("log=%s dur=%s q=%s unit=%s"):format(table.concat(AH15.log, ","),
                tostring(AH15.args[2]), tostring(AH15.args[3]), tostring(AH15.args[4])))
        check("[15] (b) ...and NEVER a confirm call (the client's dialog is the player's)",
            not has(table.concat(AH15.log, ","), "Confirm") and SELL15.price == nil,
            table.concat(AH15.log, ","))
        check("[15] (b) ...the chat says what was posted and who confirms",
            has(lastSaid(), "posting Linen Cloth x6 at 1s 50c per unit - confirm it in the client's dialog"),
            lastSaid())
        check("[15] (b) ...and the row says posting... until the client answers",
            hintOf(rowFor(LINEN)) == "posting...", tostring(hintOf(rowFor(LINEN))))
        check("[15] (b) ...the panel holds it as a posted press with no fill",
            ns.AuctionPanel.Info().postPending ~= nil
                and ns.AuctionPanel.Info().lastPost.mode == "posted",
            tostring(ns.AuctionPanel.Info().lastPost and ns.AuctionPanel.Info().lastPost.mode))

        -- ...and an answer of `false` is a post that went through without asking.
        ns = world({ status = { [LINEN] = true }, answer = false })
        res = press(rowFor(LINEN))
        check("[15] (b) a client that posts without asking says so, and no fill happens",
            res == true and AH15.posted == 1 and SELL15.price == nil
                and has(lastSaid(), "the client posted it without asking"),
            lastSaid())

        -- (c) a CALL refusal falls back to the price-filler ----------------------
        ns = world({ status = { [LINEN] = true } })      -- answer nil: no answer
        row = rowFor(LINEN)
        res = press(row)
        check("[15] (c) a refused call falls back to the sell frame, not to silence",
            res == true and AH15.posted == 1 and SELL15.item ~= nil,
            ("res=%s posted=%d staged=%s"):format(tostring(res), AH15.posted,
                tostring(SELL15.item ~= nil)))
        check("[15] (c) ...the frame received the ROW's item and the plan's median",
            SELL15.item ~= nil and SELL15.item.itemID == LINEN and SELL15.item.bag == 0
                and SELL15.item.slot == 1 and SELL15.price == 150 and SELL15.which == "commodity"
                and SELL15.qty == 6 and SELL15.dur == 3,
            ("item=%s price=%s which=%s qty=%s dur=%s"):format(
                tostring(SELL15.item and SELL15.item.itemID), tostring(SELL15.price),
                tostring(SELL15.which), tostring(SELL15.qty), tostring(SELL15.dur)))
        check("[15] (c) ...and the chat names the median it filled",
            has(lastSaid(), "median 1s 50c filled into the sell frame - review and confirm"),
            lastSaid())
        check("[15] (c) ...the panel remembers a FILL, with the call's refusal named",
            ns.AuctionPanel.Info().lastPost.mode == "filled"
                and has(ns.AuctionPanel.Info().lastPost.why, "gave no answer"),
            tostring(ns.AuctionPanel.Info().lastPost and ns.AuctionPanel.Info().lastPost.why))

        -- ...and a NON-commodity fills the ITEM frame with the whole-auction buyout.
        ns = world({ status = {} })                      -- Linen is not a commodity here
        res = press(rowFor(LINEN))
        check("[15] (c) a non-commodity fills the ITEM frame with the whole-auction buyout",
            res == true and SELL15.which == "item" and SELL15.price == 900
                and AH15.log[1] == "PostItem" and AH15.args[5] == 900,
            ("which=%s price=%s log=%s buyout=%s"):format(tostring(SELL15.which),
                tostring(SELL15.price), table.concat(AH15.log, ","),
                tostring(AH15.args[5])))

        -- ...and a fill that cannot land says BOTH halves of the failure.
        ns = world({ status = { [LINEN] = true } })
        local ah = _G.AuctionHouseFrame
        rawset(ah, "CommoditiesSellFrame", nil)
        res = press(rowFor(LINEN))
        check("[15] (c) a client with no sell frame refuses with both sentences",
            res == false and has(lastSaid(), "Post refused: the client's C_AuctionHouse.PostCommodity gave no answer")
                and has(ns.AuctionPanel.Info().lastPost.why, "the sell frame is not built yet"),
            lastSaid() .. " | " .. tostring(ns.AuctionPanel.Info().lastPost.why))

        -- (d) a second press while one is in flight refuses ----------------------
        -- (d1) re-entrant: the client's own call presses again from inside it.
        local inner, rowD
        ns = world({ status = { [LINEN] = true }, answer = true,
            reenter = function() inner = press(rowD) end })
        rowD = rowFor(LINEN)
        res = press(rowD)
        check("[15] (d) a press that re-enters from inside the call DOUBLE-POSTS nothing",
            res == true and AH15.posted == 1 and inner == false,
            ("res=%s inner=%s posted=%d"):format(tostring(res), tostring(inner), AH15.posted))
        check("[15] (d) ...the inner press says already posting",
            everSaid("Post refused: already posting - the first press has not been answered yet."),
            lastSaid())

        -- (d2) the client took the post and has not answered: still in flight.
        ns = world({ status = { [LINEN] = true }, answer = true })
        local rowP = rowFor(LINEN)
        press(rowP)
        local res2 = press(rowP)
        check("[15] (d) a second press while the client's confirmation is up refuses",
            res2 == false and AH15.posted == 1
                and has(lastSaid(), "Post refused: already posting - the client's confirmation is still up"),
            lastSaid())
        fireEvent("AUCTION_HOUSE_AUCTION_CREATED")
        check("[15] (d) ...the client's own answer releases it (row, panel and gate)",
            ns.AuctionPanel.Info().postPending == nil and ns.Posting.Held() == false
                and hintOf(rowFor(LINEN)) ~= "posting...",
            tostring(hintOf(rowFor(LINEN))))
        local res3 = press(rowFor(LINEN))
        check("[15] (d) ...and the next press posts again", res3 == true and AH15.posted == 2,
            AH15.posted)

        -- (e) combat refuses before any call ------------------------------------
        ns = world({ status = { [LINEN] = true }, answer = true, combat = true })
        res = press(rowFor(LINEN))
        check("[15] (e) in combat the press posts AND fills nothing",
            res == false and AH15.posted == 0 and SELL15.price == nil,
            ("res=%s posted=%d price=%s"):format(tostring(res), AH15.posted, tostring(SELL15.price)))
        check("[15] (e) ...says so, and remembers why",
            has(lastSaid(), "Not while in combat: nothing was posted.")
                and ns.AuctionPanel.Info().lastPost.why == "in combat",
            lastSaid() .. " | " .. tostring(ns.AuctionPanel.Info().lastPost.why))

        -- (f) /fac debug's posting section carries the press outcome ------------
        local function block(text)
            local lines = {}
            for line in (tostring(text) .. "\n"):gmatch("([^\n]*)\n") do
                -- The posting section's FIRST line carries the label and every
                -- later one the continuation indent, so the press line is found
                -- by its words, not by a column.
                if line:find("press: ", 1, true) then lines[#lines + 1] = line end
            end
            return table.concat(lines, "\n")
        end
        ns = world({ status = { [LINEN] = true }, answer = true })
        press(rowFor(LINEN))
        local dumped = block(ns.Debug.Build())
        check("[15] (f) a POSTED press is on /fac debug, with its call",
            has(dumped, "press: posted Linen Cloth x6 at 1s 50c per unit via C_AuctionHouse.PostCommodity"),
            dumped)
        check("[15] (f) ...and two dumps carry the same press line", dumped == block(ns.Debug.Build()),
            dumped)
        ns = world({ status = { [LINEN] = true } })
        press(rowFor(LINEN))
        check("[15] (f) a FILLED press reads as a fill",
            has(block(ns.Debug.Build()),
                "press: filled the sell frame with 1s 50c per unit for Linen Cloth x6"),
            block(ns.Debug.Build()))
        ns = world({ switch = false, status = { [LINEN] = true } })
        press(rowFor(LINEN))
        check("[15] (f) a REFUSED press names its reason",
            has(block(ns.Debug.Build()), "press: refused - posting is off"),
            block(ns.Debug.Build()))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("ahpanel failures: " .. failures) end
end
_G.RUN = run
