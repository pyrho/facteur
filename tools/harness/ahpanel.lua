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
--   [10] [12] [14] RETIRED (QM-174): the market strip / spinner / scan-age marker
--       blocks died with the recorder; [10] and [12] now pin their absence, [14]
--       is a tombstone. [11] (the width rules) is driven by the row's own text.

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

local function unwrappedWidget(widget, key)
    local mt = getmetatable(widget)
    local index = mt and rawget(mt, "__index")
    if type(index) == "function" then return index(widget, key) end
    return type(index) == "table" and index[key] or nil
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

--- The widget surface the real frame has: `IsShown` and friends come from the
--- frame's METATABLE on 16001, never from an own field. A stub that stores them
--- as own fields certifies a `rawget` that finds nothing in game (QM-192: the
--- BUY handoff refused every press with "state is unavailable").
local FRAME_METHODS = {
    IsShown = function(self) return rawget(self, "shown") and true or false end,
}

--- A stand-in for Blizzard's lazy AuctionHouseFrame: a plain table with the
--- rectangle the panel measures, `shown` state, and its methods inherited.
local function fakeAH(spec)
    spec = spec or {}
    local f = setmetatable({ shown = spec.shown ~= false }, { __index = FRAME_METHODS })
    if not spec.noRect then rect(f, spec.l or 100, spec.b or 200, spec.w or 800, spec.h or 600) end
    -- QM-182: the client's OWN buy dialog, a field of its auction frame. The
    -- press asks it whether the client is waiting for the player.
    if spec.dialog then
        local dlg = setmetatable({ shown = spec.dialog == "open" }, { __index = FRAME_METHODS })
        f.BuyDialog = dlg
    end
    override("AuctionHouseFrame", f)
    return f
end

--- The world a fixture runs in: a clean global state plus the stubs the panel
--- reads (bags, prices, the AH frame, the scale). Split out of openAH for QM-198:
--- a /reload rebuilds the world but keeps the SAVED VARIABLES table.
local function stage(opts)
    opts = opts or {}
    -- QM-182: a purchase timer left armed by the previous scenario belongs to
    -- that scenario's module: drain it against the OLD world before the reset,
    -- or it settles inside the next one and prints there.
    if _G.RUN_TIMERS then _G.RUN_TIMERS(50) end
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
    return contents, ah, scanApi
end

--- Load the addon into a staged world and open the AH house. `saved` is the
--- SAVED VARIABLES table the client restored: nil = a fresh install (no save).
local function enter(files, opts, saved)
    local contents, ah, scanApi = stage(opts)
    if saved ~= nil then _G.FacteurDB = saved end
    local ns = loadFresh(files)
    if opts.bank then ns.Alts:Set("bank", opts.bank) end
    if opts.combat then override("InCombatLockdown", function() return true end) end
    if not opts.noShow then fireEvent("AUCTION_HOUSE_SHOW") end
    return ns, contents, ah, scanApi
end

--- A fresh addon + world. opts: { bags, ah = spec | false, bank = "toon",
--- combat = true, noShow = true, scan = { count = n } }.
--- QM-141: `scan` installs the client's own scan request (hooked exactly as on
--- 16001: the addon's hooksecurefunc wraps it and the original still runs) so
--- the spinner can be driven the way the player drives it. Returns the scan
--- stub too (its `requested` counter is the client's, never the addon's).
local function openAH(files, opts)
    return enter(files, opts or {}, nil)
end

--- QM-198: a /reload exactly as the client performs it -- every chunk runs
--- again (a NEW namespace, new frames, Core's file scope re-read), and the
--- SAVED VARIABLES table is the one the client restored from disk. `opts.db`
--- plants a specific table (a corrupt one, for the fallback test); without it
--- the table the previous world left in _G.FacteurDB is carried over -- that is
--- the same table the real client would hand back.
local function reloadAH(files, opts)
    opts = opts or {}
    local saved = opts.db
    if saved == nil then saved = _G.FacteurDB end
    return enter(files, opts, saved)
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
        local chip = ns.Main.filterChips and ns.Main.filterChips.mail
        local click = scriptOf(chip, "OnClick")
        if click then pcall(click, chip) end
        check("[2] muting BANK in /fac is visible through Main.IsMuted (the route covers auction)",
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

        -- The row's own children: no child string reads the verdict tag the chip
        -- used to paint. QM-174: the market strip was the only Button a row
        -- carried besides itself and is retired, so a row has NO child Button now.
        local buttons, tags = rowButtons(row), {}
        for _, t in ipairs(rowTexts(row)) do
            if t == "AH" then tags[#tags + 1] = t end
        end
        check("[4] ...no child string repeats the verdict", #tags == 0, table.concat(tags, ","))
        check("[4] ...and it carries no child Button (the market strip is retired)",
            #buttons == 0 and rawget(row, "strip") == nil, #buttons)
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
            if c:find("AuctionHouseFrame", 1, true)
                and not c:find('rawget(_G, "AuctionHouseFrame")', 1, true)
                and not c:find('rawget(_G, "AuctionHouseFrameDisplayMode")', 1, true)
                and not c:find('rawget(_G, "AuctionHouseFrameMixin")', 1, true) then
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

    -- ====== 6c QM-198: a parked panel is remembered across /reload ===========
    do
        local function info(ns) return ns.AuctionPanel.Info() end
        local function bookOf(db, id)
            local book = type(db) == "table" and db.panelPos or nil
            return type(book) == "table" and book[id] or nil
        end
        local function headerOf(p)
            for _, ch in ipairs(rawget(p, "__children") or {}) do
                local dr = rawget(ch, "__drags") or {}
                if scriptOf(ch, "OnDragStop") and dr[1] == "LeftButton"
                    and rawget(ch, "__itemID") == nil then
                    return ch
                end
            end
        end
        local spec = { l = 100, b = 200, w = 800, h = 600 }

        -- (a) the BODY drag saves exactly the anchor the park rule wrote.
        local nsA = openAH(files, { ah = spec })
        local pA = panel()
        rawset(pA, "StopMovingOrSizing", function() end)     -- the strict stub has none
        rect(pA, 1500, 300, 300, 240)                        -- where the player dropped it
        local dragA, stopA = scriptOf(pA, "OnDragStart"), scriptOf(pA, "OnDragStop")
        if dragA then pcall(dragA, pA) end
        if stopA then pcall(stopA, pA) end
        local savedA = bookOf(_G.FacteurDB, "ah")
        check("[6c] a body drag saves ONE corner anchor under panelPos.ah",
            type(savedA) == "table" and savedA.point == "BOTTOMRIGHT"
                and savedA.x == -120 and savedA.y == 300,
            savedA and ("%s,%s,%s"):format(tostring(savedA.point),
                tostring(savedA.x), tostring(savedA.y)))
        check("[6c] ...the anchor written and the anchor saved are the SAME one",
            has(anchor(), "BOTTOMRIGHT,-120,300") and anchorFrame() == _G.UIParent, anchor())
        check("[6c] ...and the live word says the drag owns the spot",
            info(nsA).moved == true and info(nsA).anchored == "player"
                and info(nsA).posFrom == "player",
            tostring(info(nsA).anchored) .. "/" .. tostring(info(nsA).posFrom))

        -- (b) the HEADER hit-area saves too (its own drag pair, same call).
        local hdrA = headerOf(pA)
        check("[6c] fixture: the panel has a header drag hit-area", hdrA ~= nil)
        rect(pA, 40, 800, 300, 240)                          -- dropped at the top-left
        if hdrA then
            local d, s = scriptOf(hdrA, "OnDragStart"), scriptOf(hdrA, "OnDragStop")
            if d then pcall(d, hdrA) end
            if s then pcall(s, hdrA) end
        end
        local savedH = bookOf(_G.FacteurDB, "ah")
        check("[6c] a HEADER drag rewrites the same entry (TOPLEFT, near corner)",
            type(savedH) == "table" and savedH.point == "TOPLEFT"
                and savedH.x == 40 and savedH.y == -40,
            savedH and ("%s,%s,%s"):format(tostring(savedH.point),
                tostring(savedH.x), tostring(savedH.y)))
        check("[6c] ...and the panel follows it", has(anchor(), "TOPLEFT,40,-40"), anchor())

        -- (c) /reload: the same saved table, a fresh chunk -- the panel opens on
        -- the saved corner and the auto-placer never gets a say.
        local savedDB = _G.FacteurDB
        local nsB = reloadAH(files, { ah = spec })
        check("[6c] a /reload opens the panel at the SAVED corner/offsets",
            info(nsB).moved == true and info(nsB).anchored == "saved"
                and info(nsB).posFrom == "saved" and info(nsB).posWhy == nil
                and has(anchor(), "TOPLEFT,40,-40") and anchorFrame() == _G.UIParent,
            tostring(info(nsB).anchored) .. " " .. anchor())
        check("[6c] ...the auto-placer never ran (it anchors to the AH frame, not UIParent)",
            anchorFrame() ~= _G.AuctionHouseFrame and info(nsB).side == "LEFT",
            tostring(info(nsB).side) .. " / " .. tostring(anchorFrame()))
        fireEvent("UI_SCALE_CHANGED")
        check("[6c] a uiScale change re-derives from the SAVED spot, not from auto-placement",
            has(anchor(), "TOPLEFT,40,-40") and anchorFrame() == _G.UIParent
                and info(nsB).anchored == "saved", anchor())
        local okDumpB, dumpB = pcall(nsB.Debug.Build, "ahpanel")
        check("[6c] ...and the ahpanel: dump says where the spot came from (pos=saved)",
            okDumpB and type(dumpB) == "string" and has(dumpB, "pos=saved"),
            okDumpB and dumpB or tostring(dumpB))

        -- (d) each panel owns its key: a vendor entry beside it neither disturbs
        -- the AH restore nor gets overwritten by an AH drag.
        local dbG = { panelPos = {
            ah = { point = "TOPLEFT", x = 40, y = -40 },
            vendor = { point = "TOPLEFT", x = 7, y = 9 } } }
        local nsG = reloadAH(files, { ah = spec, db = dbG })
        check("[6c] two panels keep their own entries (the AH panel restores only its own)",
            has(anchor(), "TOPLEFT,40,-40") and info(nsG).anchored == "saved"
                and dbG.panelPos.vendor.point == "TOPLEFT" and dbG.panelPos.vendor.x == 7
                and dbG.panelPos.vendor.y == 9, anchor())
        local pG = panel()
        rawset(pG, "StopMovingOrSizing", function() end)
        rect(pG, 1500, 300, 300, 240)
        local stopG = scriptOf(pG, "OnDragStop")
        if stopG then pcall(stopG, pG) end
        local ahG = type(dbG.panelPos) == "table" and dbG.panelPos.ah or {}
        local vG = type(dbG.panelPos) == "table" and dbG.panelPos.vendor or {}
        check("[6c] ...and a later AH drag rewrites only its own key",
            ahG.point == "BOTTOMRIGHT" and ahG.x == -120
                and vG.point == "TOPLEFT" and vG.x == 7,
            tostring(ahG.point) .. " / " .. tostring(vG.point))

        -- (e) a fresh save (no panelPos key) behaves exactly as before this card:
        -- auto-placement, the auto word, and the reason named in the dump.
        local nsC = openAH(files, { ah = spec })
        check("[6c] no saved key -> today's auto-placement, with the reason named",
            info(nsC).moved == false and info(nsC).anchored == "ah"
                and info(nsC).posFrom == nil and info(nsC).posWhy == "no saved key",
            tostring(info(nsC).anchored) .. " " .. tostring(info(nsC).posWhy))
        local okDbg, dump = pcall(nsC.Debug.Build, "ahpanel")
        check("[6c] ...and the debug line names it (pos=auto why=no saved key)",
            okDbg and type(dump) == "string" and has(dump, "pos=auto why=no saved key"),
            okDbg and dump or tostring(dump))

        -- (f) invalid saved shapes: a NO-OP with a named reason, never an error
        -- and never an off-screen panel.
        local function fallsBack(book, want, tag)
            local ns = reloadAH(files, { ah = spec, db = { panelPos = { ah = book } } })
            local i = info(ns)
            check("[6c] " .. tag .. " fails closed to auto-placement with a named reason",
                i.moved == false and i.anchored == "ah" and i.posFrom == nil
                    and i.posWhy == want,
                tostring(i.anchored) .. " / " .. tostring(i.posWhy))
        end
        fallsBack("not a table", "saved entry is not a table", "a string entry")
        fallsBack({ point = "MIDDLE", x = 0, y = 0 }, "saved entry has no usable corner",
            "an unknown corner")
        fallsBack({ point = "TOPLEFT", x = "far", y = 0 }, "saved entry has no usable offsets",
            "a non-numeric offset")
        fallsBack({ point = "TOPLEFT", x = 0, y = nil }, "saved entry has no usable offsets",
            "a missing offset")
        fallsBack({ point = "TOPLEFT", x = 0 / 0, y = 0 }, "saved entry has no usable offsets",
            "a NaN offset")
        fallsBack({ point = "TOPLEFT", x = 1e9, y = 0 }, "saved entry has no usable offsets",
            "an absurd offset")
        local nsX = reloadAH(files, { ah = spec, db = { panelPos = "junk" } })
        check("[6c] a non-table panelPos is not a table of saved spots",
            info(nsX).anchored == "ah" and info(nsX).posWhy == "saved table is not a table",
            tostring(info(nsX).posWhy))
        local nsY = reloadAH(files, { ah = spec, db = "junk" })
        check("[6c] a FacteurDB that is not a table fails closed by name",
            info(nsY).anchored == "ah"
                and (info(nsY).posWhy == "no saved database"
                    or info(nsY).posWhy == "FacteurDB is not a table"),
            tostring(info(nsY).posWhy))

        -- (g) ONE clear: the saved table goes AND the live panels drop the
        -- session flag, so the next draw auto-places instead of holding the spot.
        local dbH = { panelPos = { ah = { point = "TOPLEFT", x = 40, y = -40 } } }
        local nsH = reloadAH(files, { ah = spec, db = dbH })
        local savedN, liveN = nsH.PanelPos.Clear()
        check("[6c] clearing forgets the save and every live panel's session flag",
            dbH.panelPos == nil and savedN == 1 and liveN == 2
                and info(nsH).moved == false and info(nsH).anchored == nil,
            ("saved=%s live=%s moved=%s"):format(tostring(savedN), tostring(liveN),
                tostring(info(nsH).moved)))
        check("[6c] ...and one sentence says what the click did",
            has(nsH.PanelPos.Summary(savedN, liveN), "forgot 1 saved panel position"),
            nsH.PanelPos.Summary(savedN, liveN))
        check("[6c] ...a second clear says there was nothing left",
            has(nsH.PanelPos.Summary(0, liveN), "no saved panel positions to clear"),
            nsH.PanelPos.Summary(0, liveN))
        nsH.AuctionPanel.Draw()
        check("[6c] ...and the panel auto-places again on its next draw",
            info(nsH).anchored == "ah" and anchorFrame() == _G.AuctionHouseFrame,
            tostring(info(nsH).anchored))
        -- (h) the reset button on the Diagnostics popup drives that same clear
        -- (the label is pinned in tools/harness/debug.lua; here it must clear).
        local pp = nsH.DebugMenu and nsH.DebugMenu.Popup and nsH.DebugMenu.Popup()
        local resetBtn
        for _, ch in ipairs(rawget(pp, "__children") or {}) do
            if rawget(ch, "__kind") == "Button" and tostring(rawget(ch, "__text")) == "Reset panels" then
                resetBtn = ch
            end
        end
        check("[6c] the Diagnostics popup carries the Reset panels button", resetBtn ~= nil)
        dbH.panelPos = { ah = { point = "TOPLEFT", x = 1, y = 2 } }
        if resetBtn and resetBtn.__scripts and resetBtn.__scripts.OnClick then
            pcall(resetBtn.__scripts.OnClick, resetBtn)
        end
        check("[6c] ...and pressing it clears the saved table",
            dbH.panelPos == nil, tostring(dbH.panelPos))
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
                    r.label, r.value, r.price, r.hint }) do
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
                -- (c2) QM-218: the quality ring is ONE DEVICE pixel on every
                -- side (Skin.IconRing). The plate was a flat 18 behind a 16px
                -- icon = 1 UI UNIT, which is 0.64 device px at uiScale 0.64 --
                -- it vanished on one edge and read 1 px on the other. Measured
                -- from the resolved rects, so a re-anchor that moves the plate
                -- off the icon cannot pass either.
                local ringW = (br and ir) and ((br.w - ir.w) / 2) * scale or nil
                local ringL = (br and ir) and (ir.left - br.left) * scale or nil
                check(("[9] ring is one DEVICE pixel a side at %s (%d, scale %.2f)")
                        :format(tag, i, scale),
                    type(ringW) == "number" and math.abs(ringW - 1) < 1e-6
                        and type(ringL) == "number" and math.abs(ringL - 1) < 1e-6,
                    ("ring %.4f / left %.4f device px (border %.3f, icon %.3f)")
                        :format(ringW or -1, ringL or -1, br and br.w or -1, ir and ir.w or -1))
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
            -- QM-213: a drawn pile carries its own caption above the first row,
            -- so the block's height is the rows PLUS (CaptionBox + BUY_TITLE_GAP)
            -- whenever there is a pile. Derived here from the two design numbers
            -- (Skin.PX.meta = 7 physical px, BUY_TITLE_GAP = 4), not from the
            -- module's own helper: a shared bug must not satisfy the check.
            local capBand = (n > 0) and (math.ceil(7 / scale - 1e-9) + 4) or 0
            local blocks = (n > 0) and (n * rowH + (n - 1) * ROW_GAP + capBand) or 0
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

    -- ====================== 10 QM-134 RETIRED (QM-174): the market strip and the third line
    -- REMOVED, with the strip / bars / spline / third market line they pinned
    -- (QM-134, QM-154, QM-166, QM-167, QM-171): [10] (a)-(k), the strip's tooltip,
    -- the volume bars and price line, the Catmull-Rom raster, the stale suffix and
    -- the `panelmarket` switch. Midas stores, charts and syncs market history now,
    -- so the panel draws no history at all; nothing here can still be asked. What
    -- survives of the block is pinned below in [10]: the panel never reads the
    -- market module's readers and carries no strip, bars or market line.
    do
        local nsO = openAH(files, { bags = { [0] = { 2770 } } })
        local calls = 0
        for name, fn in pairs(nsO.Market) do
            if type(fn) == "function" then
                nsO.Market[name] = function(...) calls = calls + 1; return fn(...) end
            end
        end
        nsO.db.flags = { recorder = true, panelmarket = true }
        nsO.AuctionPanel.Draw()
        local row = rowFor(2770)
        check("[10] a row draws without the market view: no strip, no bars, no line",
            row ~= nil and rawget(row, "strip") == nil and rawget(row, "bars") == nil
                and rawget(row, "market") == nil, row and tostring(rawget(row, "strip")))
        check("[10] ...and the panel's market API is gone",
            nsO.AuctionPanel.MarketOn == nil and nsO.AuctionPanel.SetPanelMarket == nil
                and nsO.AuctionPanel.PriceLine == nil and nsO.AuctionPanel.ScanSizes == nil)
        check("[10] ...and drawing asks the market module nothing", calls == 0, calls)
    end


    -- ============ 11 QM-139: the panel's width follows its text (variable, capped)
    -- QM-174: this block used to drive the width with the THIRD MARKET LINE (a
    -- planted scan series -> the strip's sentence). That line is retired with the
    -- market view, so the SAME width rules are driven by the row's own text now:
    -- a long item NAME on the name line (the binding line). Every check still
    -- reads the panel's OWN numbers (Info.w/need/cap) and the RESOLVED rects the
    -- rows were drawn in. REMOVED with the market line: the "third line cut
    -- mid-sentence" wording of (b)/(c), (l)'s recorder/switch-OFF gate and (j)'s
    -- extra hint line on a market row. The widths, caps, placements, corner
    -- rules, scale recompute and idempotence pins are unchanged in what they pin.
    do
        local MIN, WIDE, ELL = 300, 560, "..."

        -- A long NAME for one item (the fixture's own table, restored below):
        -- ink is #text * (size * 0.55 + spacing) in the stub, so a length picks
        -- a width. 70 chars needs ~365 at uiScale 1; 100 chars past the cap at 0.5.
        local ORIG = {}
        local function longName(id, n)
            if not ORIG[id] then ORIG[id] = ITEMS[id].name end
            ITEMS[id].name = ORIG[id] .. " " .. ("w"):rep(n - #ORIG[id] - 1)
        end
        local function shortNames()
            for id, name in pairs(ORIG) do ITEMS[id].name = name end
            ORIG = {}
        end
        local function info(ns) return ns.AuctionPanel.Info() end
        local function labelOf(row)
            return row and row.label and row.label:GetText() or ""
        end
        local function clearPts(rows)
            for _, r in ipairs(rows) do
                for _, c in ipairs({ r.icon, r.iconBorder, r.label, r.value, r.price, r.hint }) do
                    rawset(c, "__points", nil)
                end
            end
        end
        --- The inks of the two text lines against the boxes they were drawn in.
        local function overflow(rows)
            local bad = {}
            for i, r in ipairs(rows) do
                local tests = { { "label", r.label }, { "hint", r.hint } }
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

        -- (b) a longer name widens to EXACTLY its need, no overdraw ---------
        longName(2770, 70)
        local nsB = openAH(files, { bags = { [0] = { 2770 } } })
        nsB.AuctionPanel.Draw()
        local ib = info(nsB)
        check("[11] (b) a longer name widens the panel to exactly its need",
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
        shortNames()
        longName(2770, 100)
        local nsC = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } } })
        nsC.AuctionPanel.Draw()
        local ic = info(nsC)
        local rowC = rowFor(2770)
        local shown = labelOf(rowC)
        check("[11] (c) text past the cap holds the width at PANEL_MAX",
            math.abs(ic.w - WIDE) < 0.01 and ic.w == ic.cap, ("w %.2f cap %.2f"):format(ic.w, ic.cap))
        check("[11] (c) ...the drawn line ends in three dots", shown:sub(-3) == ELL and #shown > 20, shown)
        local full = ITEMS[2770].name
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
        fireEvent("AUCTION_HOUSE_SHOW")
        check("[11] (d) a 2560 screen caps at 560",
            math.abs(info(nsD).cap - WIDE) < 0.01 and math.abs(info(nsD).w - WIDE) < 0.01,
            ("cap %.1f w %.1f"):format(info(nsD).cap, info(nsD).w))

        local nsN = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } },
            ah = { l = 100, b = 200, w = 600, h = 500 }, noShow = true })
        rect(_G.UIParent, 0, 0, 1280, 720)
        fireEvent("AUCTION_HOUSE_SHOW")
        check("[11] (d) a 1280 screen caps at 30% = 384",
            math.abs(info(nsN).cap - 384) < 0.01 and math.abs(info(nsN).w - 384) < 0.01
                and info(nsN).side == "RIGHT",
            ("cap %.1f w %.1f side %s"):format(info(nsN).cap, info(nsN).w, tostring(info(nsN).side)))

        -- (e) placement uses the REAL width --------------------------------
        rect(_G.UIParent, 0, 0, 1920, 1080)
        local nsR = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } } })
        nsR.AuctionPanel.Draw()
        check("[11] (e) the wanted width fits RIGHT -> RIGHT at the full width",
            info(nsR).side == "RIGHT" and math.abs(info(nsR).w - WIDE) < 0.01,
            ("side %s w %.1f"):format(tostring(info(nsR).side), info(nsR).w))

        local nsL = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } }, ah = { l = 1000, b = 200, w = 700, h = 600 } })
        nsL.AuctionPanel.Draw()
        check("[11] (e) only LEFT fits -> LEFT at the full width",
            info(nsL).side == "LEFT" and math.abs(info(nsL).w - WIDE) < 0.01,
            ("side %s w %.1f"):format(tostring(info(nsL).side), info(nsL).w))

        local nsS = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } }, ah = { l = 400, b = 200, w = 1200, h = 600 } })
        nsS.AuctionPanel.Draw()
        -- left room = 400 - 8 - 2 = 390; right room = 1918 - (400+1200+8) = 310.
        check("[11] (e) neither side takes it: shrink to the free space on the roomier side",
            info(nsS).side == "LEFT" and math.abs(info(nsS).w - 390) < 0.01 and info(nsS).w >= MIN,
            ("side %s w %.1f"):format(tostring(info(nsS).side), info(nsS).w))

        local nsU = openAH(files, { scale = 0.5, bags = { [0] = { 2770 } }, ah = { l = 100, b = 200, w = 1700, h = 600 } })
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
        shortNames()
        longName(2770, 70)
        local nsG = openAH(files, { scale = 1.0, bags = { [0] = { 2770 } } })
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
        shortNames()
        longName(8888, 100)
        local many = { [0] = { 2589, 7001, 2770, 1234 }, [1] = { 2589, 8888, 4444, 3322 } }
        for i = 1, 10 do many[0][#many[0] + 1] = 2600 + i end
        local nsH = openAH(files, { bags = many })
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
        shortNames()
        longName(2770, 70)
        local nsI = openAH(files, { bags = { [0] = { 2770 } } })
        nsI.AuctionPanel.Draw()
        local iw1, it1 = info(nsI).w, labelOf(rowFor(2770))
        nsI.AuctionPanel.Draw()
        check("[11] (i) the same data draws the same width and the same text",
            math.abs(info(nsI).w - iw1) < 0.001 and labelOf(rowFor(2770)) == it1,
            ("%.2f vs %.2f"):format(info(nsI).w, iw1))

        -- (j) row heights: ONE content height for every row (QM-174) --------
        shortNames()
        longName(2770, 100)
        local nsJ = openAH(files, { scale = 0.5, bags = { [0] = { 2770, 8888 } } })
        nsJ.AuctionPanel.Draw()
        local baseJ = nsJ.Main.RowBox()
        local rJ, sJ = rowFor(2770), rowFor(8888)
        check("[11] (j) row heights are still content-derived at the wide width",
            rJ and sJ and math.abs((select(2, sizeAs(rJ)) or -1) - baseJ) < 0.01
                and math.abs((select(2, sizeAs(sJ)) or -1) - baseJ) < 0.01,
            rJ and ("long row %.3f vs %.3f"):format(select(2, sizeAs(rJ)) or -1, baseJ))

        -- (k) the ahpanel debug line carries the width numbers, idempotently -
        local lineA = nsJ.Debug.Build()
        local lineB = nsJ.Debug.Build()
        local mline = lineA:match("ahpanel%s+:[^\n]*") or ""
        check("[11] (k) the ahpanel line reports w= need= cap= clipped= and is idempotent",
            lineA == lineB and has(mline, ("w=%d"):format(math.floor(info(nsJ).w + 0.5)))
                and has(mline, "need=") and has(mline, "cap=") and has(mline, "clipped=1"),
            mline)

        -- (l) QM-174: no market/scan fields are left on the panel or its line --
        shortNames()
        local nsK = openAH(files, { bags = { [0] = { 8888 } } })
        nsK.AuctionPanel.Draw()
        local ik = info(nsK)
        local kline = nsK.Debug.Build():match("ahpanel%s+:[^\n]*") or ""
        check("[11] (l) a short row keeps today's width 300 and no market/scan state exists",
            math.abs(ik.w - MIN) < 0.01 and ik.clipped == 0 and ik.lines == nil
                and ik.market == nil and ik.bars == nil and ik.scanning == nil
                and not has(kline, "market=") and not has(kline, "scanning=")
                and not has(kline, "bars="),
            ("w %.1f clipped %d :: %s"):format(ik.w, ik.clipped, kline))
        shortNames()
    end

    -- ============================================ 12 QM-141 RETIRED (QM-174): the scan spinner
    -- REMOVED: [12] the header glyph/label frames, "Scanning..."/"Reading N%"/
    -- "Scan stalled", the one ticker and its cancel path, the fraction, the muted
    -- ink while a scan runs. The scan OBSERVER (the ReplicateItems hook and
    -- Market.ScanActive/SetScanWatch) died with the recorder, so there is no
    -- scan state left to show. Pinned instead: the header holds only the title
    -- and the count, and no ticker is ever started.
    do
        local nsS = openAH(files, { bags = { [0] = { 2770 } } })
        local kids = rawget(panel(), "__children") or {}
        local glyph = false
        for _, k in ipairs(kids) do
            local t = tostring(rawget(k, "__text") or "")
            if t == "|" or t == "/" or t == "-" or t:find("^Scan") or t:find("^Reading") then
                glyph = true
            end
        end
        check("[12] the header carries no scan glyph or label", glyph == false)
        check("[12] ...Info() has no scan fields",
            nsS.AuctionPanel.Info().scanning == nil and nsS.AuctionPanel.Info().scanphase == nil
                and nsS.AuctionPanel.Info().scantext == nil)
        check("[12] ...the observer API is gone from the market module",
            nsS.Market.ScanActive == nil and nsS.Market.SetScanWatch == nil)
    end


    -- ================================== 13 QM-184 player-driven buy handoff
    -- BUY may stage the native Blizzard UI, but cannot make a purchase. The
    -- player submits search, reviews/selects the listing, and clicks the native
    -- Buy/confirmation controls. The press always leaves visible row feedback.
    do
        local ITEM = 2601                     -- a reagent no bag in the fixture holds
        local FLOOR = 20
        local CLOCK = 1000 + 3 * 3600         -- plantPrices' clock (age 0)

        -- The roster: the toon playing IS the bank alt (harness UnitName =
        -- Nocturne) and holds `bank` of the item; Cedric and Demetrius each want
        -- FLOOR and hold 19 (QM-199: the floor is PER TOON now) -> 1 + 1 = 2
        -- wanted. `holding` is the bank alt's own stock: it is what FILL MAIL
        -- moves, never a share subtracted from the buy.
        local function stock(bank, opts)
            opts = opts or {}
            return {
                [ITEM] = {
                    { character = "Nocturne", bags = bank, bank = 0, mail = 0 },
                    { character = "Cedric", bags = opts.cedric or 19, bank = 0, mail = 0 },
                    { character = "Demetrius", bags = opts.demetrius or 19, bank = 0, mail = 0 },
                },
            }
        end

        local AH13
        --- QM-182: the client's own price for `qty` of a commodity: cheapest
        --- listing first, which is what the server walks. Returns cost, covered.
        local function commodityCost(list, qty)
            local rows = {}
            list = list or {}
            for i = 1, #list do rows[#rows + 1] = list[i] end
            table.sort(rows, function(a, b) return a[3] < b[3] end)
            local left, cost = qty, 0
            for i = 1, #rows do
                if left <= 0 then break end
                local take = math.min(left, rows[i][2])
                cost = cost + take * rows[i][3]
                left = left - take
            end
            return cost, left <= 0
        end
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
                -- QM-184 can observe these sentinels. Any accidental call is
                -- counted and treated as a forbidden transaction in assertions.
                -- QM-182: the purchase calls. A REFUSED purchase on this client
                -- raises no Lua error and answers nothing (`nil`) while the purse
                -- does not move -- exactly the FORCE-TAINT capture from the field
                -- -- so `spec.silent` models the real refusal, not a throw and not
                -- a `false`. `spec.async` answers later (the event books it), and
                -- `spec.partial` spends LESS than the plan's cost (a client that
                -- took fewer units than asked: still not proof of the plan).
                StartCommoditiesPurchase = function(id, qty)
                    AH13.starts[#AH13.starts + 1] = { id = id, qty = qty }
                    return false
                end,
                -- QM-182: NEVER called by the press any more -- the confirm is the
                -- player's click in the client's own dialog. A press that reaches
                -- it is a regression, and the count says so.
                ConfirmCommoditiesPurchase = function(id, qty)
                    AH13.confirms[#AH13.confirms + 1] = { id = id, qty = qty }
                    return true
                end,
                PlaceBid = function(auctionID, amount)
                    AH13.bids[#AH13.bids + 1] = { auctionID = auctionID, amount = amount }
                    return false
                end,
            })
            override("GetMoney", function() return AH13.purse end)
        end

        --- One recorder scan, so B.MarketLine answers: the cap is 3 x its d5.
        local function market(ns, d5)
            local agg = ns.Market.AggPack({ { id = ITEM, min = d5, n = 2, units = 20,
                median = d5, d5 = d5 } })
            ns.db.market = { houses = { unknown = { scans = { { t = CLOCK, agg = agg,
                auctions = 20 } } } } }
        end

        --- opts: bank ("Nocturne" | another toon | false = nobody), holding, floor,
        --- commodity/item/has/refuse/silent/async/partial (the AH spec), purse,
        --- dialog ("open"), scale, combat.
        local function world(opts)
            opts = opts or {}
            AH13 = { sent = 0, asked = {}, starts = {}, confirms = {}, bids = {},
                purse = tonumber(opts.purse) or 10000, spent = 0,
                searchText = nil, mode = nil, stagedID = nil, stagedUnit = nil, quantity = nil }
            local bankRole = opts.bank == nil and "Nocturne" or opts.bank
            local ns, contents, ah = openAH(files, { noShow = true, scale = opts.scale,
                bank = bankRole or false, combat = opts.combat,
                ah = { dialog = opts.dialog } })
            AH13.frame = ah
            override("C_AuctionHouse.MakeItemKey", key)
            if ah then
                ah.SetDisplayMode = function(_, mode)
                    AH13.nativeDisplayMode = mode
                    AH13.mode = mode == "buy" and "native_buy" or mode
                end
                ah.SelectBrowseResult = function(_, browseResult)
                    local itemKey = browseResult and browseResult.itemKey
                    if type(itemKey) ~= "table" then error("missing native item key") end
                    AH13.browseResult = browseResult
                    local commodityRows = (opts.commodity or {})[itemKey.itemID] or {}
                    if #commodityRows > 0 then
                        AH13.mode = "commodity_buy"
                        AH13.stagedID = itemKey.itemID
                    else
                        AH13.mode = "item_buy"
                        AH13.itemKey = itemKey
                        AH13.itemDisplayKey = itemKey
                    end
                end
                ah.TriggerEvent = function(_, event, qty)
                    if event == "CommoditiesQuantitySelectionChanged" then AH13.quantity = qty end
                end
                -- QM-192: the window is up. `IsShown` is deliberately NOT set
                -- here: the frame inherits it from its metatable (fakeAH's
                -- FRAME_METHODS), exactly as 16001's real frame does. Storing it
                -- as an own field is what made a `rawget` staging check pass in
                -- the fake and fail on the player's client.
                ah.shown = true
            end
            override("AuctionHouseFrame", ah)
            override("AuctionHouseFrameDisplayMode", { Buy = "buy" })
            override("AuctionHouseFrameMixin", { Event = {
                CommoditiesQuantitySelectionChanged = "CommoditiesQuantitySelectionChanged",
            } })
            -- QM-199: the floor is the PER-TOON book (`db.stock[toon][item].hold`),
            -- not the retired account-wide `SetMinimum`. Cedric and Demetrius each
            -- want FLOOR and hold 19 -> 2 wanted; the bank alt asks for nothing
            -- (its stock is FILL MAIL's business, not the BUY's).
            local held = stock(opts.holding or 25, opts)
            override("Syndicator", { API = {
                GetInventoryInfoByItemID = function(id)
                    return { characters = held[id] or {} }
                end,
                GetAllCharacters = function() return { "Nocturne", "Cedric", "Demetrius" } end,
                IsReady = function() return true end,
            } })
            ns.Synd.Invalidate()               -- the stub is planted: re-probe
            local floorHold = opts.floor or FLOOR
            ns.db.stock = {
                cedric = { [tostring(ITEM)] = { hold = floorHold, toon = "Cedric" } },
                demetrius = { [tostring(ITEM)] = { hold = floorHold, toon = "Demetrius" } },
            }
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
                    if ok and type(t) == "string" and t:find("FLOOR FILL", 1, true) then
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
        local function nativeFeedback(row)
            return hintOf(row) or ""
        end
        local function noPurchases()
            return #AH13.starts + #AH13.confirms + #AH13.bids == 0
                and AH13.spent == 0
        end
        local function hasFeedback(row, needle)
            local text = nativeFeedback(row)
            return has(text, needle)
        end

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
            captionText() == "FLOOR FILL " .. "\194\183" .. " 1 item", tostring(captionText()))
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
        ns = world({ cedric = 20, demetrius = 20, commodity = COMMODITY })
        check("[13] (a) every floored toon covered: no row, no caption",
            #shortRows() == 0 and captionText() == nil, ("rows=%d"):format(#shortRows()))
        ns = world({ holding = 20, commodity = COMMODITY })
        check("[13] (a) the bank alt's own 20 do not net the others' gaps (QM-199: still 2)",
            #shortRows() == 1 and tonumber(rawget(shortRows()[1], "__short").want) == 2,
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
        check("[13] (a) a planless press spends nothing, sends no protected call, and returns false",
            pressedA3 == false and noPurchases(), tostring(pressedA3))
        check("[13] (a) ...and the row visibly names the failed pre-flight",
            hasFeedback(rows[1], "Not staged") and hasFeedback(rows[1], "no market line"),
            nativeFeedback(rows[1]))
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
        check("[13] (a) its press falls back to today's pre-flight sentence without spending",
            pressedA3 == false and noPurchases(),
            ("res=%s said=%s"):format(tostring(pressedA3), lastSaid()))

        -- (a4) QM-179: the cached listings DIE between the draw and the press --
        -- The player's report: a row that quoted fine, then a BUY press that
        -- "does nothing except make the row disappear". The pre-flight re-quotes,
        -- the cache answers nothing, and the refusal's own sentence ("ask the
        -- auction house for it first") is a PROMISE: the press must issue that
        -- ONE query, keep the row, and say which item is short. A press that only
        -- refuses is the silent no-op QM-150 outlawed.
        ns = world({ commodity = COMMODITY })
        -- A readable clock, so B.Ask's own per-item gap is exercised (a 0 clock
        -- deliberately answers "one attempt per open").
        override("GetTime", function() return 500 end)
        rows = shortRows()
        check("[13] (a4) fixture: the row opens with a live quote and no query sent",
            #rows == 1 and type(rawget(rows[1], "__short").plan) == "table"
                and AH13.sent == 0,
            ("rows=%d sent=%d"):format(#rows, AH13.sent))
        -- The client's cache is gone (the window was re-opened, the house
        -- answered nothing): the SAME item, no rows and no search history.
        installAH13({})
        local pressedA4 = press(rows[1])
        check("[13] (a4) a press whose listings vanished buys NOTHING",
            pressedA4 == false and #AH13.starts + #AH13.confirms + #AH13.bids == 0,
            ("res=%s starts=%d confirms=%d bids=%d"):format(tostring(pressedA4),
                #AH13.starts, #AH13.confirms, #AH13.bids))
        -- QM-206: `AH13.sent == 1` alone is CONFOUNDED -- with the press's ask
        -- deleted the redraw BuyFeedback triggers asks the planless row itself
        -- (PumpAsk), so the count reads 1 either way and mutate-qm179 MB
        -- survived. `lastBuy.asked` is the PRESS's own record: only BuyRow sets
        -- it, so the check now proves the press issued the query.
        check("[13] (a4) ...but it SENDS the search the refusal promised",
            AH13.sent == 1 and AH13.asked[1] == ITEM
                and ns.Buy.Status().asked == 1
                and ns.AuctionPanel.Info().lastBuy.asked == true,
            ("sent=%d first=%s asked=%s pressAsked=%s"):format(AH13.sent, tostring(AH13.asked[1]),
                tostring(ns.Buy.Status().asked),
                tostring(ns.AuctionPanel.Info().lastBuy and ns.AuctionPanel.Info().lastBuy.asked)))
        check("[13] (a4) ...shows its pre-flight failure in the row",
            hasFeedback(shortRows()[1], "live quote") and hasFeedback(shortRows()[1], "search AH"),
            nativeFeedback(shortRows()[1]))
        check("[13] (a4) ...and KEEPS the row (the ask, not a silent removal)",
            #shortRows() == 1 and rawget(shortRows()[1], "__buyID") == ITEM,
            ("rows=%d"):format(#shortRows()))
        check("[13] (a4) ...and the panel remembers the ask with the refusal",
            type(ns.AuctionPanel.Info().lastBuy) == "table"
                and ns.AuctionPanel.Info().lastBuy.ok == false
                and ns.AuctionPanel.Info().lastBuy.asked == true,
            tostring(ns.AuctionPanel.Info().lastBuy
                and ns.AuctionPanel.Info().lastBuy.asked))
        -- The client's results event redraws: the planless row still draws
        -- (QM-157) and the draw does NOT send a second query for the item the
        -- press just asked about (the panel's one pacing table).
        ns.AuctionPanel.Draw()
        check("[13] (a4) the redraw keeps the row and asks nothing twice",
            #shortRows() == 1 and AH13.sent == 1,
            ("rows=%d sent=%d"):format(#shortRows(), AH13.sent))
        -- A second press inside B.Ask's own gap sends nothing and still SPEAKS
        -- (the gate sentence, never silence).
        local pressedA4b = press(shortRows()[1])
        check("[13] (a4) a second press inside the gap sends nothing and leaves feedback",
            pressedA4b == false and AH13.sent == 1 and hasFeedback(shortRows()[1], "Not staged")
                and hasFeedback(shortRows()[1], "no live listings"),
            nativeFeedback(shortRows()[1]))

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
        check("[13] (b) ...and the price gate causes no purchase",
            noPurchases(), nativeFeedback(rows[1]))
        check("[13] (b) ...and the panel remembers it (/fac debug)",
            ns.AuctionPanel.Info().lastBlock ==
                "the cheapest unit 4s 00c is over the 3x cap 3s 00c (market line 1s 00c)"
                and ns.AuctionPanel.Info().lastBuy and ns.AuctionPanel.Info().lastBuy.ok == false,
            tostring(ns.AuctionPanel.Info().lastBlock))

        -- (c) a commodity quote stages native item + quantity without buying ---
        ns = world({ commodity = { [ITEM] = { { 11, 1, 100 }, { 12, 5, 200 } } }, purse = 10000 })
        rows = shortRows()
        pressed = press(rows[1])
        check("[13] (c) the press stages the commodity handoff and returns true",
            pressed == true, tostring(pressed))
        check("[13] (c) commodity selects its native detail page and exact quantity",
            AH13.mode == "commodity_buy" and AH13.stagedID == ITEM and AH13.quantity == 2
                and AH13.browseResult and AH13.browseResult.minPrice == 0
                and AH13.browseResult.itemKey.itemID == ITEM,
            ("mode=%s id=%s qty=%s"):format(tostring(AH13.mode), tostring(AH13.stagedID), tostring(AH13.quantity)))
        check("[13] (c) visible row names expected cost and human purchase action",
            hasFeedback(rows[1], "Staged x2") and hasFeedback(rows[1], "3s 0c"), nativeFeedback(rows[1]))
        check("[13] (c) no protected call, no money movement, no booking, row remains",
            noPurchases() and #shortRows() == 1 and ns.AuctionPanel.Info().bought == 0,
            ("starts=%d confirms=%d bids=%d spent=%d rows=%d"):format(#AH13.starts,
                #AH13.confirms, #AH13.bids, AH13.spent, #shortRows()))

        -- (c2) an item auction stages its own native Buy detail page --------------
        ns = world({ item = { [ITEM] = { { 41, 5, 600 } } }, purse = 10000 })
        rows = shortRows()
        -- The row's FULL sentence keeps the overshoot; the fitted line is cut at
        -- the live width (the panel's own rule, the hover shows all of it).
        check("[13] fixture: an item auction draws a row with the overshoot named",
            #rows == 1 and type(rawget(rows[1], "__short")) == "table"
                and has(rawget(rows[1], "__short").text, "a whole stack overshoots")
                and has(hintOf(rows[1]), "AH 1s 20c ea"),
            rows[1] and (tostring(rawget(rows[1], "__short") and rawget(rows[1], "__short").text)
                .. " | fitted: " .. tostring(hintOf(rows[1]))) or "-")
        pressed = press(rows[1])
        check("[13] (c2) item plan stages its native Buy detail page without purchasing",
            pressed == true and AH13.mode == "item_buy"
                and type(AH13.itemKey) == "table" and AH13.itemKey.itemID == ITEM
                and type(AH13.itemDisplayKey) == "table" and AH13.itemDisplayKey.itemID == ITEM
                and AH13.browseResult and AH13.browseResult.minPrice == 0
                and noPurchases(),
            ("res=%s mode=%s key=%s why=%s"):format(tostring(pressed), tostring(AH13.mode),
                tostring(AH13.itemKey and AH13.itemKey.itemID), tostring(ns.AuctionPanel.Info().lastBuy and ns.AuctionPanel.Info().lastBuy.why)))
        check("[13] (c2) row directs player to select exact auction and review whole-stack price",
            hasFeedback(rows[1], "select exact auction"), nativeFeedback(rows[1]))

        -- (c3) the frame's own surface: IsShown is INHERITED, never an own field
        -- (QM-192: a `rawget` for it answers nil on the live client, so every
        -- press refused with "the Blizzard auction house state is unavailable").
        ns = world({ commodity = { [ITEM] = { { 11, 1, 100 }, { 12, 5, 200 } } }, purse = 10000 })
        rows = shortRows()
        check("[13] (c3) fixture: the AH frame inherits IsShown from its metatable",
            type(AH13.frame) == "table" and rawget(AH13.frame, "IsShown") == nil
                and type(AH13.frame.IsShown) == "function"
                and AH13.frame:IsShown() == true,
            ("own=%s indexed=%s"):format(tostring(rawget(AH13.frame, "IsShown")),
                tostring(type(AH13.frame.IsShown))))
        pressed = press(rows[1])
        check("[13] (c3) the BUY staging resolves that inherited IsShown and stages",
            pressed == true and AH13.mode == "commodity_buy" and noPurchases()
                and ns.AuctionPanel.Info().bought == 0,
            ("res=%s mode=%s why=%s"):format(tostring(pressed), tostring(AH13.mode),
                tostring(ns.AuctionPanel.Info().lastBuy and ns.AuctionPanel.Info().lastBuy.why)))
        -- A frame whose metatable does not supply IsShown at all: Facteur cannot
        -- tell whether the window is open, so the press refuses honestly (the
        -- pre-flight's own sentence) and stages nothing.
        override("AuctionHouseFrame", setmetatable({ shown = true }, {}))
        rows = shortRows()
        pressed = press(rows[1])
        local bareWhy = ns.AuctionPanel.Info().lastBuy and ns.AuctionPanel.Info().lastBuy.why
        check("[13] (c3) a frame with no IsShown anywhere still refuses honestly",
            pressed == false and bareWhy == "cannot tell whether the auction house is open"
                and noPurchases() and ns.AuctionPanel.Info().bought == 0,
            ("res=%s why=%s"):format(tostring(pressed), tostring(bareWhy)))
        override("AuctionHouseFrame", AH13.frame)

        -- (d) a partial market: buy what exists, say what is still short ------
        ns = world({ commodity = { [ITEM] = { { 31, 1, 120 } } }, purse = 10000 })  -- one unit only
        rows = shortRows()
        check("[13] (d) a market that cannot cover the want still draws a row",
            #rows == 1, ("rows=%d"):format(#rows))
        check("[13] (d) ...its sentence says how many the market has",
            rows[1] and has(hintOf(rows[1]), "the market has 1"), rows[1] and hintOf(rows[1]) or "-")
        pressed = press(rows[1])
        check("[13] (d) ...the partial quote is staged, no unit is bought, row stays",
            pressed == true and AH13.quantity == 1 and noPurchases()
                and #shortRows() == 1 and ns.AuctionPanel.Info().bought == 0,
            ("qty=%s starts=%d spent=%d rows=%d"):format(tostring(AH13.quantity), #AH13.starts,
                AH13.spent, #shortRows()))
        check("[13] (d) ...and the row names the one-unit cap and lot availability",
            hasFeedback(rows[1], "Staged x1") and hasFeedback(rows[1], "1s 20c"), nativeFeedback(rows[1]))

        -- (e) combat: the press is inert, and says why on its hover -----------
        ns = world({ commodity = COMMODITY, combat = true })
        rows = shortRows()
        check("[13] (e) fixture: the rows still draw in combat", #rows == 1,
            ("rows=%d"):format(#rows))
        pressed = press(rows[1])
        check("[13] (e) in combat the BUY press makes no native handoff and spends nothing",
            noPurchases() and AH13.searchText == nil,
            ("search=%s"):format(tostring(AH13.searchText)))
        check("[13] (e) ...the row remains visible and remembers the combat block",
            #shortRows() == 1
                and ns.AuctionPanel.Info().lastBlock == "in combat",
            nativeFeedback(rows[1]) .. " / " .. tostring(ns.AuctionPanel.Info().lastBlock))
        -- QM-206: the panel's OWN sentence, not the pre-flight's "in combat" --
        -- with the panel gate deleted the pre-flight still refuses with the same
        -- lastBlock, so the row/lastBlock checks read identical and mutate-qm147
        -- MF survived. The CHAT line is the surface that still differs.
        check("[13] (e) ...in the panel's own words, not the pre-flight's",
            has(lastSaid(), "Not while in combat: no purchase was made."), lastSaid())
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
            has(table.concat(tip, "/"), "Disabled in combat")
                and has(table.concat(tip, "/"), "leave combat, then press BUY again"), table.concat(tip, "/"))

        -- (f) repeated presses after the old blocked path now stage again -------
        ns = world({ commodity = COMMODITY, purse = 10000 })
        rows = shortRows()
        -- QM-184 retired QM-182's buyPending/buyBlocked state: /fac debug no
        -- longer reports either, so no stale "already refused" flag can exist
        -- to suppress a press.
        local dbg = ns.AuctionPanel.Info()
        check("[13] (f) fixture: the retired QM-182 buy state is gone from /fac debug",
            dbg.buyBlocked == nil and dbg.buyPending == nil,
            ("buyBlocked=%s buyPending=%s"):format(tostring(dbg.buyBlocked), tostring(dbg.buyPending)))
        local first = press(rows[1])
        local afterFirst = #AH13.starts + #AH13.confirms + #AH13.bids
        local second = press(rows[1])
        local stage = ns.AuctionPanel.Info().buyStage
        local stageText = type(stage) == "table" and stage.text or ""
        check("[13] (f) first and repeated presses stage; nothing can suppress the row press",
            first == true and second == true and afterFirst == 0 and noPurchases()
                and AH13.nativeDisplayMode == "buy" and AH13.quantity == 2
                and hasFeedback(shortRows()[1], "Staged x2"),
            ("first=%s second=%s calls=%d spent=%d display=%s qty=%s visible=%s feedback=%s state=%s"):format(tostring(first),
                tostring(second), afterFirst, AH13.spent, tostring(AH13.nativeDisplayMode), tostring(AH13.quantity),
                tostring(#shortRows()), nativeFeedback(shortRows()[1]), stageText))
        check("[13] (f) the row remains useful and bought stays zero after repeats",
            #shortRows() == 1 and ns.AuctionPanel.Info().bought == 0, tostring(#shortRows()))

        -- (f3) player purchases in Blizzard's native dialog never become ours -
        ns = world({ commodity = COMMODITY, async = true, purse = 10000, dialog = "open" })
        rows = shortRows()
        pressed = press(rows[1])
        fireEvent("COMMODITY_PURCHASE_SUCCEEDED", ITEM)
        AH13.purse = 9760
        fireEvent("PLAYER_MONEY")
        check("[13] (f3) native success/money events are not booked by Facteur",
            pressed == true and ns.AuctionPanel.Info().bought == 0
                and ns.AuctionPanel.Info().lastBuy.staged == true,
            tostring(ns.AuctionPanel.Info().bought))
        check("[13] (f3) the staged row stays visible after the outside purchase",
            #shortRows() == 1 and has(type(ns.AuctionPanel.Info().buyStage) == "table"
                and ns.AuctionPanel.Info().buyStage.text or "", "Staged"),
            tostring(ns.AuctionPanel.Info().buyStage and ns.AuctionPanel.Info().buyStage.text))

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
                local raw = srcText("UI/Auction.lua") or ""
                local body = raw:gsub("%-%-[^\n]*", "")
                local n = 0
                for _ in body:gmatch("PlaceBid%s*%(") do n = n + 1 end
                for _ in body:gmatch("StartCommoditiesPurchase%s*%(") do n = n + 1 end
                for _ in body:gmatch("ConfirmCommoditiesPurchase%s*%(") do n = n + 1 end
                return n == 0 and not body:find('"C_AuctionHouse.PlaceBid"', 1, true)
                    and not body:find('"C_AuctionHouse.StartCommoditiesPurchase"', 1, true)
                    and not body:find('"C_AuctionHouse.ConfirmCommoditiesPurchase"', 1, true)
            end)(), "no purchase API call or named dynamic protected path is present in UI/Auction.lua")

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

    -- ============ 14 QM-152 RETIRED (QM-174): the price surfaces name the AGE of their data
    -- REMOVED: [14] (a)-(e), the " . last scan 3h ago" marker a price line wore
    -- while a scan ran, the empty-state dash, and the no-line-exceeds-its-box pin
    -- over the market line. The market line and the scan state they described are
    -- gone (QM-174); the BUY sentence's own "last scan N ea" wording
    -- (Panel.BuySentence) is block [13]'s and is unchanged.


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

    -- ====== 16 QM-181: the row shows the price the press would post at ========
    -- The player's request: "The AH panel should show at which price the sell
    -- will occur." The row's money column prints the SAME quote answer the press
    -- hands the post plan (Posting.Price), so the row's number and the plan's
    -- unitPrice agree TO THE COPPER; a stale record names its age; a row with no
    -- quote is labelled as an estimate (never a copper number); and with the post
    -- switch off the row is byte-identical to the pre-QM-181 one.
    do
        local LINEN, ORE, SILK = 2589, 2770, 8888
        -- QM-152's trap: an age is only an age on a clock big enough to hold it
        -- (a record stamped before 1970 has no positive t, and the plan rightly
        -- answers nil). openAH plants a small clock; this block uses a real one.
        local T16 = 1796000000

        --- The client: deposits answer nothing (P.Duration falls back to 2/8/24,
        --- index 3), commodity status answers per item, the throttle is ready.
        local function installAH16()
            override("C_AuctionHouse", {
                GetItemCommodityStatus = function() return 1 end,
                IsThrottledMessageSystemReady = function() return true end,
                CalculateCommodityDeposit = function() return nil end,
                CalculateItemDeposit = function() return nil end,
            })
        end

        --- The recorder's one record: LINEN at `median` copper a unit, stamped
        --- `age` seconds before this block's clock; Copper Ore at 240 for the
        --- second priced row.
        local function market16(ns, median, age)
            local agg = ns.Market.AggPack({
                { id = LINEN, min = 100, n = 3, units = 20, median = median, d5 = 100 },
                { id = ORE, min = 200, n = 2, units = 10, median = 240, d5 = 200 },
            })
            ns.db.market = { v = 1, auctions = 1000, items = 2, ms = 1,
                houses = { [ns.Prices.HouseKey() or "unknown"] = {
                    scans = { { t = T16 - (age or 0), auctions = 1000, items = 2, agg = agg } } } },
                watch = {} }
        end

        --- opts: switch (false = posting OFF), noline (no recorder record at all),
        --- median, age (seconds), bank (a bank alt, so the row carries -> toon).
        local function world(opts)
            opts = opts or {}
            local ns, contents = openAH(files, { noShow = true, bank = opts.bank })
            override("time", function() return T16 end)
            override("ItemLocation", { CreateFromBagAndSlot = function(bag, slot)
                local id = (contents[bag] or {})[slot]
                return { bag = bag, slot = slot, itemID = id }
            end })
            installAH16()
            ns.db.flags = ns.db.flags or {}
            ns.db.flags.recorder = true
            if not opts.noline then market16(ns, opts.median or 150, opts.age) end
            if opts.switch ~= false then ns.Posting.SetOn(true) end
            fireEvent("AUCTION_HOUSE_SHOW")
            return ns
        end

        --- The plan's input for a DRAWN row, exactly as UI/Auction.lua's PlanRow
        --- builds it (the press's own adapter).
        local function planRowOf(row)
            return { itemID = rawget(row, "__itemID"), entry = rawget(row, "__entry"),
                bag = rawget(row, "__bag"), slot = rawget(row, "__slot"),
                name = rawget(row, "__name") }
        end
        local function priceOf(row) return row and rawget(row, "__price") end
        local function priceText(row) return row and row.price and row.price:GetText() or nil end

        --- Re-measure ONE row from scratch: the stub's FontString points ACCUMULATE
        --- across draws, so they are cleared and the panel redraws before a read.
        local function remeasure(ns)
            for _, r in ipairs(ahRows()) do
                for _, c in ipairs({ r.icon, r.iconBorder, r.label, r.value, r.price, r.hint }) do
                    rawset(c, "__points", nil)
                end
            end
            ns.AuctionPanel.Draw()
            geoReset()
        end

        -- (a) ONE source of truth: the row's number IS the plan's unitPrice ------
        local ns = world({})
        local linen, ore, silk = rowFor(LINEN), rowFor(ORE), rowFor(SILK)
        check("[16] (a) fixture: the pile draws Linen, Ore and Silkweave",
            linen ~= nil and ore ~= nil and silk ~= nil, ids())
        local lp = priceOf(linen)
        check("[16] (a) the Linen row carries a PRICE answer (Posting.Price)",
            type(lp) == "table" and lp.ok == true and lp.unit == 150,
            type(lp) == "table" and tostring(lp.unit) or tostring(lp))
        local plan = ns.Posting.PostPlan(planRowOf(linen))
        check("[16] (a) ...and it equals the press's plan price TO THE COPPER",
            type(plan) == "table" and type(lp) == "table" and lp.unit == plan.unitPrice
                and lp.priceSource == plan.priceSource,
            ("row %s vs plan %s"):format(tostring(lp and lp.unit),
                tostring(plan and plan.unitPrice)))
        check("[16] (a) every row with a price agrees with ITS plan to the copper",
            (function()
                for _, id in ipairs({ LINEN, ORE, SILK }) do
                    local r = rowFor(id)
                    local p = priceOf(r)
                    if type(p) == "table" and p.ok == true then
                        local pl = ns.Posting.PostPlan(planRowOf(r))
                        if type(pl) ~= "table" or pl.unitPrice ~= p.unit then return false end
                    end
                end
                return true
            end)(), "a row and its plan disagree")
        check("[16] (a) ...and the row prints that number in the money formatter",
            priceText(linen) == "1s 50c ea", tostring(priceText(linen)))
        check("[16] (a) ...so no second calculation exists to drift (the row's text is PriceText of the answer)",
            priceText(linen) == ns.AuctionPanel.PriceText(lp, false), tostring(priceText(linen)))
        check("[16] (a) Info() counts the priced rows", ns.AuctionPanel.Info().priced == 2,
            ns.AuctionPanel.Info().priced)

        -- (b) the plan's own price line carries the same number ----------------
        check("[16] (b) the plan LINE carries the row's number (one fact, two surfaces)",
            type(plan) == "table" and has(table.concat(plan.gates, " | "),
                ns.Prices.Money(lp.unit)),
            type(plan) == "table" and table.concat(plan.gates, " | ") or "-")

        -- (c) a STALE record names its age on the row (QM-152's rule) -----------
        local nsOld = world({ age = 30 * 3600 })
        local oldRow = rowFor(LINEN)
        local oldPrice = priceOf(oldRow)
        local oldPlan = nsOld.Posting.PostPlan(planRowOf(oldRow))
        check("[16] (c) a 30 h-old record is stained stale on the row",
            type(oldPrice) == "table" and oldPrice.staleH == 30
                and has(priceText(oldRow), "stale 30h"), tostring(priceText(oldRow)))
        check("[16] (c) ...and the plan says the same 30 h",
            type(oldPlan) == "table" and oldPlan.staleH == 30
                and has(table.concat(oldPlan.gates, " | "), "stale 30 h"),
            type(oldPlan) == "table" and table.concat(oldPlan.gates, " | ") or "-")
        check("[16] (c) ...and the row still carries the NUMBER (dated, not hidden)",
            has(priceText(oldRow), "1s 50c ea"), tostring(priceText(oldRow)))

        -- (d) NO quote: an estimate is LABELLED, never dressed as a price ------
        local nsNone = world({ noline = true })
        local oreNone = rowFor(ORE)
        local silkNone = rowFor(SILK)
        check("[16] (d) no recorder record: the Ore row has no price at all",
            (function()
                local p = priceOf(oreNone)
                return type(p) == "table" and p.ok == false and type(p.why) == "string"
            end)(), tostring(priceOf(oreNone) and priceOf(oreNone).why))
        check("[16] (d) ...its money column says `est. only`, never a copper number",
            priceText(oreNone) == "est. only" and not priceText(oreNone):find("%d"),
            tostring(priceText(oreNone)))
        check("[16] (d) ...and the row still shows today's estimate in its sentence",
            has(hintOf(oreNone), "15s 0c ea"), tostring(hintOf(oreNone)))
        check("[16] (d) a row with no estimate anywhere says `no quote`",
            priceText(silkNone) == "no quote", tostring(priceText(silkNone)))
        check("[16] (d) ...and no press would have a number to post",
            (function()
                local p = nsNone.Posting.PostPlan(planRowOf(oreNone))
                return p == nil
            end)(), "the plan answered a price with no record behind it")
        -- The hover says WHY there is no number (it must not stay silent).
        local tipNone = {}
        do
            local savedAdd = rawget(_G.GameTooltip, "AddLine")
            _G.GameTooltip.AddLine = function(_, text) tipNone[#tipNone + 1] = tostring(text) end
            local enter = scriptOf(oreNone, "OnEnter")
            pcall(enter, oreNone)
            if savedAdd then rawset(_G.GameTooltip, "AddLine", savedAdd)
            else rawset(_G.GameTooltip, "AddLine", nil) end
        end
        check("[16] (d) ...and the hover says the press would refuse, and why",
            has(table.concat(tipNone, "\n"), "no quote - the press would refuse: "),
            table.concat(tipNone, "\n"))

        -- (e) the post switch OFF draws no price column at all ------------------
        local nsOff = world({ switch = false })
        local offRow = rowFor(LINEN)
        check("[16] (e) with posting OFF the row carries no price answer",
            rawget(offRow, "__price") == nil, tostring(rawget(offRow, "__price")))
        check("[16] (e) ...and its money column is empty (the pre-QM-181 row)",
            (priceText(offRow) or "") == "", tostring(priceText(offRow)))
        check("[16] (e) ...and Info() counts no priced rows",
            nsOff.AuctionPanel.Info().priced == 0, nsOff.AuctionPanel.Info().priced)

        -- (f) the money column's geometry: the row's right edge, on the hint's
        --     line, with the price measured into the width the row needs --------
        local nsG = world({ bank = "Brinwen" })
        local geoRow = rowFor(LINEN)
        remeasure(nsG)
        local rr, pr, vr, hr = rectIn(geoRow), rectIn(geoRow.price),
            rectIn(geoRow.value), rectIn(geoRow.hint)
        check("[16] (f) fixture: the bank alt gives the row a destination tag",
            geoRow ~= nil and has(tostring(geoRow.value:GetText()), "Brinwen"),
            geoRow and tostring(geoRow.value:GetText()))
        check("[16] (f) the price is the row's RIGHTMOST column, inset by 2",
            pr and rr and math.abs(pr.right - (rr.right - 2)) < 0.01,
            pr and rr and ("price.right %.2f row.right %.2f"):format(pr.right, rr.right))
        check("[16] (f) ...on the hint line (its centre, not the name's)",
            pr and hr and math.abs((pr.top + pr.bottom) / 2 - (hr.top + hr.bottom) / 2) < 0.05,
            pr and hr and ("price mid %.2f hint mid %.2f")
                :format((pr.top + pr.bottom) / 2, (hr.top + hr.bottom) / 2))
        check("[16] (f) ...and the destination sits LEFT of it, never over it",
            vr and pr and vr.right <= pr.left - 5.9,
            vr and pr and ("value.right %.2f price.left %.2f"):format(vr.right, pr.left))
        -- The SAME world with the switch off, so the ONLY difference is the
        -- money column (a different fixture would confound the destination tag).
        local nsGOff = world({ bank = "Brinwen", switch = false })
        check("[16] (f) ...and the price is measured into the row's width need",
            nsG.AuctionPanel.Info().need > nsGOff.AuctionPanel.Info().need + 20,
            ("need %.2f vs %.2f"):format(nsG.AuctionPanel.Info().need,
                nsGOff.AuctionPanel.Info().need))

        -- (g) the pure wording, one branch each -------------------------------
        local PT = ns.AuctionPanel.PriceText
        check("[16] (g) PriceText: a price is `money ea`", PT({ ok = true, unit = 150 }, false) == "1s 50c ea",
            tostring(PT({ ok = true, unit = 150 }, false)))
        check("[16] (g) ...a stale one adds the SAME `stale Nh` the plan says",
            PT({ ok = true, unit = 150, staleH = 26 }, false) == "1s 50c ea \194\183 stale 26h",
            tostring(PT({ ok = true, unit = 150, staleH = 26 }, false)))
        check("[16] (g) ...no answer + an estimate -> `est. only`",
            PT({ ok = false, why = "no" }, true) == "est. only",
            tostring(PT({ ok = false }, true)))
        check("[16] (g) ...no answer + no estimate -> `no quote`",
            PT({ ok = false }, false) == "no quote" and PT(nil, false) == "no quote",
            tostring(PT(nil, false)))

        -- (h) the hover says the price, or why there is none -------------------
        local function tipLines(target)
            local tip = {}
            local savedAdd = rawget(_G.GameTooltip, "AddLine")
            _G.GameTooltip.AddLine = function(_, text) tip[#tip + 1] = tostring(text) end
            local enter = scriptOf(target, "OnEnter")
            pcall(enter, target)
            if savedAdd then rawset(_G.GameTooltip, "AddLine", savedAdd)
            else rawset(_G.GameTooltip, "AddLine", nil) end
            return tip
        end
        local tip = table.concat(tipLines(geoRow), "\n")
        check("[16] (h) the hover names the price AND its source",
            has(tip, "post this stack at 1s 50c ea (the recorder's median)"), tip)
    end

    -- ========== 17 QM-213: two labelled sections -- FLOOR FILL / SELL THIS ===
    -- The player's request (2026-12-11): "visually separate the floor fill items
    -- and the 'Sell this' items -- maybe two sections within the panel would
    -- suffice." Before this only the shortfall block had a caption, so past the
    -- first screen both kinds of row read as one list. Now each block names and
    -- counts its own rows; an empty block hides its caption (never `0 items`),
    -- and with no caption the panel is the pre-QM-213 one, row for row.
    do
        local DOT = "\194\183"
        local FLOOR = 20                       -- the per-toon hold [13] uses
        local ITEM_A, ITEM_B = 2601, 2602      -- floored reagents no bag holds
        local LINEN = 2589
        local CLOCK = 1000 + 3 * 3600          -- openAH's planted clock

        -- ------------------------------------------------------------ readers
        local function kids()
            local content = _G.FacteurAuctionContent
            return content and (rawget(content, "__children") or {}) or {}
        end

        --- A caption's drawn top, in px below the list's inner top edge: the LAST
        --- point it was given (the base stub accumulates points and its
        --- ClearAllPoints is a no-op), resolved as the anchor's own point. Both
        --- captions are TOPLEFT on the content, so that anchor's y IS the edge.
        local function capTop(fs)
            local pts = rawget(fs, "__points") or {}
            local p = pts[#pts]
            if not p then return nil end
            local _, rel, rpt, x, y = ptAs(p)
            local rr = rectIn(rel)
            local c = rectIn(_G.FacteurAuctionContent)
            if not (rr and c) then return nil end
            local _, ay = anchXY(rr, rpt, x, y)
            return c.top - ay
        end

        --- The box a caption was GIVEN: SetWidth(Wr) plus the TOPLEFT anchor at
        --- x = 0, so a value that did not come from SetWidth (a nil __w) is nil
        --- rather than the measured ink answering by accident.
        local function capBox(fs)
            local w = rawget(fs, "__w")
            local c = rectIn(_G.FacteurAuctionContent)
            if type(w) ~= "number" or not c then return nil end
            return { left = c.left, right = c.left + w, top = capTop(fs), w = w,
                h = fs:GetHeight() }
        end

        --- The section captions the last draw SHOWED, top to bottom.
        local function captions()
            local list = {}
            for _, k in ipairs(kids()) do
                if rawget(k, "__kind") == "FontString" and rawget(k, "__shown") then
                    local t = type(k.GetText) == "function" and k:GetText() or ""
                    if has(t, "FLOOR FILL") or has(t, "SELL THIS") then
                        list[#list + 1] = { fs = k, text = t, box = capBox(k) }
                    end
                end
            end
            table.sort(list, function(a, b)
                return (a.box and a.box.top or 0) < (b.box and b.box.top or 0)
            end)
            return list
        end

        --- How far a widget's drawn top sits below the list's inner top edge, in
        --- px. Resolved rects on BOTH sides, so an anchor's own shape cannot lie.
        local function down(widget)
            local r = rectIn(widget)
            local c = rectIn(_G.FacteurAuctionContent)
            if not (r and c) then return nil end
            return c.top - r.top
        end

        local function shortRows()
            local list = {}
            for _, k in ipairs(kids()) do
                if rawget(k, "__shown") and rawget(k, "__buyID") then list[#list + 1] = k end
            end
            table.sort(list, function(a, b) return (down(a) or 0) < (down(b) or 0) end)
            return list
        end

        local function capText(n)
            local list = captions()
            return list[n] and list[n].text or nil
        end

        local function panelHeight()
            local pr = panelRect()
            return pr and pr.h or nil
        end

        -- ----------------------------------------------------------- fixtures
        -- QM-254: `starts` / `confirms` are the purchase API's own counters. The
        -- BUY press stages Blizzard's quantity control and never spends, so an
        -- entry here is a regression made VISIBLE (block [13] proves the absence);
        -- without the stubs a purchase call in this scenario was a nil-call that
        -- killed the suite before its end line.
        local AH17 = { posted = 0, starts = {}, confirms = {} }
        local contents, held

        --- The client's own search cache and the two post calls. `commodity` is
        --- the per-item listing list; the post calls COUNT (a press must reach
        --- one) and answer `posted`.
        local function installClient(spec)
            spec = spec or {}
            override("C_AuctionHouse", {
                SendSearchQuery = function() return true end,
                IsThrottledMessageSystemReady = function() return true end,
                MakeItemKey = function(id)
                    return { itemID = id, itemLevel = 0, itemSuffix = 0 }
                end,
                GetNumCommoditySearchResults = function(id)
                    local rows = (spec.commodity or {})[id]
                    return rows and #rows or 0
                end,
                GetCommoditySearchResultInfo = function(id, i)
                    local r = ((spec.commodity or {})[id] or {})[i]
                    if not r then return nil end
                    return { itemID = id, auctionID = r[1], quantity = r[2],
                        unitPrice = r[3], owners = {} }
                end,
                GetNumItemSearchResults = function() return 0 end,
                HasSearchResults = function() return false end,
                GetItemCommodityStatus = function(loc)
                    local id = type(loc) == "table" and loc.itemID or nil
                    return (id ~= nil and (spec.commodity or {})[id] ~= nil) and 1 or 0
                end,
                CalculateCommodityDeposit = function() return nil end,
                CalculateItemDeposit = function() return nil end,
                PostCommodity = function() AH17.posted = AH17.posted + 1; return true end,
                PostItem = function() AH17.posted = AH17.posted + 1; return true end,
                -- QM-254: the BUY press's own handoff is the client's native
                -- quantity control, so these two are counted, never expected. A
                -- non-empty counter means something spent gold behind the player's
                -- back -- exactly what block [13] pins as absent, and what the
                -- purchase mutant injects. Same shape as installAH13's pairs.
                StartCommoditiesPurchase = function(id, qty)
                    AH17.starts[#AH17.starts + 1] = { id = id, qty = qty }
                    return false
                end,
                ConfirmCommoditiesPurchase = function(id, qty)
                    AH17.confirms[#AH17.confirms + 1] = { id = id, qty = qty }
                    return true
                end,
            })
        end

        --- opts: short = { ids } (per-toon floor FLOOR, toons hold `hold`, 19 by
        --- default -> one short each), line = extra recorder rows, market = false,
        --- bags, bank, switch (posting + the recorder's median ON), commodity,
        --- scale (the uiScale the geometry reads).
        local function world(opts)
            opts = opts or {}
            AH17 = { posted = 0, starts = {}, confirms = {} }
            local ns, bags, ah = openAH(files, { noShow = true, scale = opts.scale,
                bags = opts.bags, bank = opts.bank })
            installClient({ commodity = opts.commodity })
            if ah then
                ah.SetDisplayMode = function(_, mode) AH17.mode = mode end
                ah.SelectBrowseResult = function() return true end
                ah.TriggerEvent = function(_, event, qty) AH17.qty = qty end
            end
            override("AuctionHouseFrameDisplayMode", { Buy = "buy" })
            override("AuctionHouseFrameMixin", { Event = {
                CommoditiesQuantitySelectionChanged = "CommoditiesQuantitySelectionChanged" } })
            override("ItemLocation", { CreateFromBagAndSlot = function(bag, slot)
                local id = (bags[bag] or {})[slot]
                return { bag = bag, slot = slot, itemID = id }
            end })
            -- the account: tables the test can MUTATE to land a purchase
            local stock = {}
            for _, id in ipairs(opts.short or {}) do
                stock[id] = {
                    { character = "Nocturne", bags = opts.hold or 19, bank = 0, mail = 0 },
                    { character = "Cedric", bags = opts.hold or 19, bank = 0, mail = 0 },
                    { character = "Demetrius", bags = opts.hold or 19, bank = 0, mail = 0 },
                }
            end
            override("Syndicator", { API = {
                GetInventoryInfoByItemID = function(id) return { characters = stock[id] or {} } end,
                GetAllCharacters = function() return { "Nocturne", "Cedric", "Demetrius" } end,
                IsReady = function() return true end,
            } })
            ns.Synd.Invalidate()
            ns.db.stock = { cedric = {}, demetrius = {} }
            for _, id in ipairs(opts.short or {}) do
                ns.db.stock.cedric[tostring(id)] = { hold = FLOOR, toon = "Cedric" }
                ns.db.stock.demetrius[tostring(id)] = { hold = FLOOR, toon = "Demetrius" }
            end
            -- the recorder: one line per floored item (so the row carries a plan)
            local rows = {}
            for _, id in ipairs(opts.short or {}) do
                rows[#rows + 1] = { id = id, min = 100, n = 2, units = 20,
                    median = 100, d5 = 100 }
            end
            for _, r in ipairs(opts.line or {}) do
                rows[#rows + 1] = { id = r.id, min = r.min or 100, n = 2, units = 20,
                    median = r.median or 150, d5 = r.d5 or 100 }
            end
            if opts.market ~= false and #rows > 0 then
                local key = ns.Prices.HouseKey() or "unknown"
                ns.db.market = { v = 1, auctions = 20, items = #rows, ms = 1,
                    houses = { [key] = { scans = { { t = CLOCK,
                        agg = ns.Market.AggPack(rows), auctions = 20 } } } },
                    watch = {} }
            end
            if opts.switch then
                ns.db.flags = ns.db.flags or {}
                ns.db.flags.recorder = true
                ns.Posting.SetOn(true)
            end
            fireEvent("AUCTION_HOUSE_SHOW")
            return ns, bags, stock
        end

        local function buy(row)
            local h = row and row.buy and scriptOf(row.buy, "OnClick")
            if not h then return nil end
            return h(row.buy, "LeftButton")
        end
        local function sell(row)
            local h = row and scriptOf(row, "OnClick")
            if not h then return nil end
            return h(row, "LeftButton")
        end

        -- (a) BOTH blocks: two captions, in order, each above its own rows -----
        local ns = world({ bank = "Nocturne", short = { ITEM_A, ITEM_B } })
        geoReset()
        local caps = captions()
        local shorts, pile = shortRows(), ahRows()
        local short1, shortN = shorts[1], shorts[#shorts]
        check("[17] (a) fixture: two floored items, both blocks drawn",
            #shorts == 2 and #pile == 3,
            ("short=%d pile=%d"):format(#shorts, #pile))
        check("[17] (a) two captions, FLOOR FILL above SELL THIS",
            #caps == 2 and has(capText(1), "FLOOR FILL") and has(capText(2), "SELL THIS"),
            ("%s | %s"):format(tostring(capText(1)), tostring(capText(2))))
        check("[17] (a) the floor caption counts its block",
            capText(1) == "FLOOR FILL " .. DOT .. " 2 items", tostring(capText(1)))
        check("[17] (a) ...and the pile caption counts its own",
            capText(2) == "SELL THIS " .. DOT .. " 3 items", tostring(capText(2)))
        check("[17] (a) the floor caption sits above the FIRST shortfall row",
            caps[1] ~= nil and short1 ~= nil
                and (caps[1].box and caps[1].box.top or 0) < (down(short1) or 0),
            ("cap %s row %s"):format(tostring(caps[1] and caps[1].box and caps[1].box.top),
                tostring(down(short1))))
        check("[17] (a) the sell caption sits above the FIRST pile row",
            caps[2] ~= nil and pile[1] ~= nil
                and (caps[2].box and caps[2].box.top or 0) < (down(pile[1]) or 0),
            ("cap %s row %s"):format(tostring(caps[2] and caps[2].box and caps[2].box.top),
                tostring(down(pile[1]))))
        local lastBox = shortN and rectIn(shortN)
        local lastBottom = (down(shortN) or 0) + (lastBox and lastBox.h or 0)
        check("[17] (a) ...under the shortfall block with ONE 10px gap above it",
            caps[2] ~= nil and math.abs((caps[2].box and caps[2].box.top or -1)
                - (lastBottom + 10)) < 0.01,
            ("cap %s lastBottom %.2f"):format(tostring(caps[2] and caps[2].box
                and caps[2].box.top), lastBottom))

        -- (b) SHORTFALL ONLY: one caption, and the SAME panel today's tree drew -
        ns = world({ bank = "Nocturne", short = { ITEM_A }, bags = { [0] = { 4444 } } })
        geoReset()
        caps = captions()
        shorts = shortRows()
        local hShort = panelHeight()
        local yShort = down(shorts[1])
        check("[17] (b) shortfall only: ONE caption, the floor's",
            #caps == 1 and capText(1) == "FLOOR FILL " .. DOT .. " 1 item",
            ("%d: %s | %s"):format(#caps, tostring(capText(1)), tostring(capText(2))))
        check("[17] (b) ...no sell caption and no pile row",
            capText(2) == nil and #ahRows() == 0, tostring(capText(2)))
        check("[17] (b) the panel height is the pre-QM-213 one",
            hShort ~= nil and math.abs(hShort - 125) < 0.01, tostring(hShort))
        check("[17] (b) ...and the shortfall row keeps its pre-QM-213 Y",
            shorts[1] ~= nil and math.abs((yShort or 0) - 11) < 0.01, tostring(yShort))

        -- (c) PILE ONLY: the caption is the first thing in the list -----------
        ns = world({})
        geoReset()
        caps = captions()
        pile = ahRows()
        local yPile = down(pile[1])
        local capTopPile = caps[1] and caps[1].box and caps[1].box.top or nil
        check("[17] (c) pile only: ONE caption, the pile's",
            #caps == 1 and capText(1) == "SELL THIS " .. DOT .. " 3 items",
            ("%d: %s | %s"):format(#caps, tostring(capText(1)), tostring(capText(2))))
        check("[17] (c) ...no floor caption, no shortfall row, no empty band",
            capText(2) == nil and #shortRows() == 0
                and math.abs((capTopPile or -1)) < 0.01,
            ("floor=%s short=%d capTop=%s"):format(tostring(capText(2)), #shortRows(),
                tostring(capTopPile)))
        check("[17] (c) ...the first pile row sits under it at CaptionBox + 4",
            yPile ~= nil and math.abs(yPile - 11) < 0.01, tostring(yPile))

        -- (d) NOTHING TO SHOW: no caption at all, the pre-caption height ------
        ns = world({ bags = { [0] = { 4444 } } })
        geoReset()
        check("[17] (d) an empty panel draws no caption",
            #captions() == 0 and #ahRows() == 0 and #shortRows() == 0,
            ("caps=%d rows=%d"):format(#captions(), #ahRows()))
        check("[17] (d) ...at the pre-QM-213 height",
            panelHeight() ~= nil and math.abs(panelHeight() - 104) < 0.01,
            tostring(panelHeight()))
        local hEmpty = panelHeight()

        -- (e) the counts are LIVE: a purchase lands, an auction is posted -----
        ns, contents, held = world({ bank = "Nocturne", short = { ITEM_A, ITEM_B },
            commodity = { [ITEM_A] = { { 11, 5, 120 } } } })
        geoReset()
        local pressed = buy(shortRows()[1])
        check("[17] (e) fixture: a quoted shortfall row takes a BUY press",
            pressed == true, tostring(pressed))
        ns.AuctionPanel.Draw()
        geoReset()
        check("[17] (e) the press alone does not move N (Facteur buys nothing)",
            capText(1) == "FLOOR FILL " .. DOT .. " 2 items", tostring(capText(1)))
        -- QM-254: the press's own client calls, from installClient's counters. A
        -- stub that swallowed a purchase silently would let this scenario pass
        -- while gold moved; the count is what makes that a FAIL instead.
        check("[17] (e) ...and the BUY press made no purchase API call",
            #AH17.starts + #AH17.confirms == 0,
            ("starts=%d confirms=%d"):format(#AH17.starts, #AH17.confirms))
        -- the purchase lands: every floored toon now holds above its floor
        for i = 1, #held[ITEM_A] do held[ITEM_A][i].bags = 25 end
        ns.Synd.Invalidate()
        ns.AuctionPanel.Draw()
        geoReset()
        check("[17] (e) ...and N follows the LIVE shortfall list",
            capText(1) == "FLOOR FILL " .. DOT .. " 1 item", tostring(capText(1)))
        -- the last one lands too: the floor block empties and its caption goes
        for i = 1, #held[ITEM_B] do held[ITEM_B][i].bags = 25 end
        ns.Synd.Invalidate()
        ns.AuctionPanel.Draw()
        geoReset()
        caps = captions()
        check("[17] (e) a block that empties hides its own caption (no 0 items)",
            #caps == 1 and capText(1) == "SELL THIS " .. DOT .. " 3 items"
                and capText(2) == nil,
            ("%d: %s | %s"):format(#caps, tostring(capText(1)), tostring(capText(2))))

        -- ...and the same on the pile side, after a SELL ----------------------
        ns, contents, held = world({ line = { { id = LINEN, median = 150 } },
            commodity = { [LINEN] = { { 11, 5, 120 } } }, switch = true })
        geoReset()
        local rowL = rowFor(LINEN)
        check("[17] (e) fixture: the pile draws with posting ON",
            rowL ~= nil and #ahRows() == 3
                and capText(1) == "SELL THIS " .. DOT .. " 3 items",
            ("row=%s pile=%d cap=%s"):format(tostring(rowL ~= nil), #ahRows(),
                tostring(capText(1))))
        local sold = sell(rowL)
        check("[17] (e) a SELL press posts the stack, one call",
            sold == true and AH17.posted == 1,
            ("sold=%s posted=%d"):format(tostring(sold), AH17.posted))
        ns.AuctionPanel.Draw()
        geoReset()
        check("[17] (e) the posted row stays listed until the client answers",
            capText(1) == "SELL THIS " .. DOT .. " 3 items", tostring(capText(1)))
        -- the stack leaves the bags as the auction posts: M follows (Linen is in
        -- TWO stacks in this fixture's bags -- a row folds both)
        contents[0][1] = nil
        contents[1][1] = nil
        ns.AuctionPanel.Draw()
        geoReset()
        check("[17] (e) ...M drops when the stack leaves the bags",
            capText(1) == "SELL THIS " .. DOT .. " 2 items", tostring(capText(1)))
        contents[0] = { 4444 }
        contents[1] = {}
        ns.AuctionPanel.Draw()
        geoReset()
        check("[17] (e) an emptied pile hides its caption (never 0 items)",
            #captions() == 0, tostring(capText(1)))

        -- (f) WIDTH: both captions are cut to the live width, never rewritten -
        ns = world({ bank = "Nocturne", short = { ITEM_A }, bags = { [0] = { 2589 } } })
        geoReset()
        caps = captions()
        local Wr = ns.AuctionPanel.Info().w - 2 * 1 - 2 * 10
        local cr = rectIn(_G.FacteurAuctionContent)
        check("[17] (f) fixture: both captions are drawn",
            #caps == 2, tostring(#caps))
        local widthOK, rightOK, fullOK = true, true, true
        for i = 1, #caps do
            local b = caps[i].box
            if not b or math.abs(b.w - Wr) > 0.01 then widthOK = false end
            if not (b and cr) or math.abs(b.right - cr.right) > 0.01 then rightOK = false end
            if not has(caps[i].text, "items") and not has(caps[i].text, "item") then
                fullOK = false
            end
        end
        check("[17] (f) both captions are SetWidth(Wr) at the live width", widthOK,
            caps[1] and caps[1].box and ("%s/%s vs %.2f"):format(tostring(caps[1].box.w),
                tostring(caps[2] and caps[2].box and caps[2].box.w), Wr) or "-")
        check("[17] (f) ...clipped at the list's inner edge, never past it", rightOK,
            caps[1] and caps[1].box and ("right %.2f content %.2f"):format(caps[1].box.right,
                cr and cr.right or -1) or "-")
        check("[17] (f) ...and the full sentence is kept (never a truncated copy)", fullOK,
            tostring(caps[1] and caps[1].text))
        -- the same at the player's 0.64 scale: the box follows the live width
        ns = world({ bank = "Nocturne", short = { ITEM_A }, bags = { [0] = { 2589 } },
            scale = 0.64 })
        geoReset()
        caps = captions()
        local Wr2 = ns.AuctionPanel.Info().w - 2 * 1 - 2 * 10
        local cr2 = rectIn(_G.FacteurAuctionContent)
        local ok2 = #caps == 2
        for i = 1, #caps do
            local b = caps[i].box
            if not b or math.abs(b.w - Wr2) > 0.01 or not cr2
                or math.abs(b.right - cr2.right) > 0.01 then ok2 = false end
        end
        check("[17] (f) at uiScale 0.64 both boxes still follow the live width", ok2,
            ("%s/%s vs %.2f"):format(tostring(caps[1] and caps[1].box and caps[1].box.w),
                tostring(caps[2] and caps[2].box and caps[2].box.w), Wr2))
    end

    -- ========== 18 QM-241: CAP WATCH -- the open orders below their cap =======
    -- The player-approved block: while the AH is open, the open orders whose own
    -- quote is BELOW the cap they carry -- "buy it now, it is cheap" -- ordered
    -- by (cap - quote) / cap, biggest first, at most five rows, and ABSENT (no
    -- caption, no frames) when nothing qualifies.
    --
    -- What is pinned here, in the card's order:
    --   (a) two qualifying + one over-cap -> exactly two rows, gap order, one header
    --   (b) nothing qualifies -> the block does not EXIST (frames, not visibility)
    --   (c) quote == cap is NOT listed -- strictly below, never equal (mutant a)
    --   (d) an order without a cap is never listed, whatever the quote -- and a
    --       SAVE carrying the refused 0 is no cap either (O.Cap's own rule)
    --   (e) six qualifying -> five rows, the sixth's name absent (mutant b)
    --   (f) the block is a READER: no click, no drag, no press on any row
    --   (g) refreshed on the events the panel already listens to -- a price that
    --       moves the order under the cap makes the row appear, no OnUpdate poll
    --   (h) geometry: the panel never covers the AH's buy button, at 1280x720
    --       and 2560x1440, at the player's 0.64 and at 1.0
    do
        local A, B, C = 9101, 9102, 9103

        local function def(id, name)
            ITEMS[id] = { name = name, classID = 7, sub = 1, ilvl = 1, q = 1,
                sell = 0, stack = 200 }
        end
        def(A, "Enchanted Water")
        def(B, "Mageweave Cloth")
        def(C, "Runecloth")

        local function kids()
            local c = _G.FacteurAuctionContent
            return c and (rawget(c, "__children") or {}) or {}
        end

        --- The CAP WATCH caption, when the last draw SHOWED one (and how many).
        local function capHeader()
            local n = 0
            local found = nil
            for _, k in ipairs(kids()) do
                if rawget(k, "__kind") == "FontString" and rawget(k, "__shown")
                    and (k:GetText() or "") == "CAP WATCH" then
                    n = n + 1
                    found = found or k
                end
            end
            return found, n
        end

        --- The shown CAP WATCH rows, top to bottom (the order they are drawn in).
        local function capRows()
            local list = {}
            for _, k in ipairs(kids()) do
                if rawget(k, "__shown") and rawget(k, "__cap") then list[#list + 1] = k end
            end
            local function top(r) local b = rectIn(r); return b and b.top or -999 end
            table.sort(list, function(a, b) return top(a) > top(b) end)
            return list
        end

        local function texts(field)
            local out = {}
            for i, r in ipairs(capRows()) do
                out[i] = r[field] and r[field]:GetText() or ""
            end
            return table.concat(out, "|")
        end
        local function names() return texts("label") end
        local function sentences() return texts("detail") end

        --- The panel's own "Nothing to put up" line, and whether it is shown.
        local function emptyShown()
            local p = panel()
            for _, f in ipairs(p and (rawget(p, "__children") or {}) or {}) do
                local t = type(f.GetText) == "function" and f:GetText() or nil
                if type(t) == "string" and t:find("Nothing to put up", 1, true) then
                    return rawget(f, "__shown") and true or false
                end
            end
            return nil
        end

        --- A fresh world. `screen` is UIParent's size in UI units (the client's
        --- own: pixels / uiScale), `ah` the fake AuctionHouseFrame's rect.
        local function world(opts)
            opts = opts or {}
            local ns = openAH(files, { bags = opts.bags or { [0] = { 4444 } },
                noShow = true, scale = opts.scale, ah = opts.ah })
            if opts.screen then rect(_G.UIParent, 0, 0, opts.screen[1], opts.screen[2]) end
            ns.db.flags = ns.db.flags or {}
            ns.db.flags.orders = true
            if opts.prices then
                override("Auctionator", InstallAuctionator({ prices = opts.prices }))
            end
            for i = 1, #(opts.orders or {}) do
                local o = opts.orders[i]
                ns.Orders.Add(o[1], o[2], o[3], o[4])
            end
            fireEvent("AUCTION_HOUSE_SHOW")
            return ns
        end

        -- (a) two qualifying and one over-cap ----------------------------------
        local ns = world({
            prices = { ["9101"] = 630, ["9102"] = 105, ["9103"] = 300 },
            orders = {
                { "Brinwen", A, 20, 1200 },   -- 6s 30c <= 12s   gap 47.5%
                { "Brinwen", B, 40, 400 },    -- 1s 5c  <= 4s    gap 73.75%
                { "Brinwen", C, 10, 200 },    -- 3s over a 2s cap -> never listed
            },
        })
        local rows = capRows()
        check("[18] (a) fixture: two orders below their cap and one over -> exactly two rows",
            #rows == 2, ("rows=%d"):format(#rows))
        check("[18] (a) ...ordered by the gap as a fraction of the cap, biggest first",
            names() == "Mageweave Cloth|Enchanted Water", names())
        check("[18] (a) ...each row prints the quote, its own cap and the order's NEED",
            sentences() == "1s 5c <= 4s  (need 40)|6s 30c <= 12s  (need 20)", sentences())
        local hdr, hcount = capHeader()
        check("[18] (a) ...the header appears ONCE, above the first row",
            hdr ~= nil and hcount == 1
                and rectIn(hdr) ~= nil and rectIn(rows[1]) ~= nil
                and rectIn(hdr).top >= rectIn(rows[1]).top,
            ("headers=%d"):format(hcount))
        check("[18] (a) ...and the empty state is NOT shown while the block is",
            emptyShown() == false, tostring(emptyShown()))

        -- (b) nothing qualifies -> the block does not EXIST -------------------
        ns = world({
            prices = { ["9101"] = 1200, ["9102"] = 300 },
            orders = {
                { "Brinwen", A, 5, 1200 },    -- quote == cap: not below
                { "Brinwen", B, 5, 100 },     -- over cap
            },
        })
        check("[18] (b) nothing qualifies -> the block does not exist (no frame, no header)",
            _G.FacteurCapWatch1 == nil and _G.FacteurCapWatch2 == nil
                and capHeader() == nil and #capRows() == 0,
            ("row1=%s rows=%d"):format(tostring(_G.FacteurCapWatch1), #capRows()))

        -- (c) quote == cap is NOT listed --------------------------------------
        ns = world({
            prices = { ["9101"] = 1200, ["9102"] = 105 },
            orders = {
                { "Brinwen", A, 5, 1200 },    -- exactly at the cap: NOT below
                { "Brinwen", B, 5, 400 },     -- below: listed (the control)
            },
        })
        check("[18] (c) quote == cap is NOT listed -- strictly below, never equal",
            #capRows() == 1 and names() == "Mageweave Cloth", names())
        local function readerNames()
            local out = {}
            for i, r in ipairs(ns.AuctionPanel.CapWatchRows()) do out[i] = r.name end
            return table.concat(out, "|")
        end
        check("[18] (c) ...the reader agrees: one row, the one BELOW its cap",
            readerNames() == "Mageweave Cloth", readerNames())

        -- (d) an order without a cap is never listed --------------------------
        ns = world({
            prices = { ["9101"] = 1, ["9102"] = 10 },
            orders = {
                { "Brinwen", A, 5 },          -- no cap at all
                { "Brinwen", B, 5, 400 },     -- below its cap: listed
            },
        })
        check("[18] (d) an order without a cap is never listed, whatever the quote",
            #capRows() == 1 and names() == "Mageweave Cloth", names())
        -- ...and a SAVE that carries the box's refused 0 (written by an older
        -- build or a hand edit) is no cap either: O.Cap is the one rule.
        local key = ns.Orders.Key("Brinwen")
        local book = type(ns.db.stock) == "table" and ns.db.stock[key] or nil
        local rowA = type(book) == "table" and book[tostring(A)] or nil
        if type(rowA) == "table" then rowA.maxUnit = 0 end
        ns.AuctionPanel.Draw()
        check("[18] (d) ...and a saved cap of 0 is not a cap (the + ORDER box's own rule)",
            type(rowA) == "table" and rowA.maxUnit == 0
                and #capRows() == 1 and names() == "Mageweave Cloth",
            ("stored=%s rows=%d"):format(tostring(type(rowA) == "table" and rowA.maxUnit),
                #capRows()))

        -- (e) six qualifying -> five rows -------------------------------------
        local sixIDs = { 9201, 9202, 9203, 9204, 9205, 9206 }
        -- the biggest gap first: 90% down to 40% (the sixth, cut)
        local sixNames = { "Sixth Away", "Fiveth Away", "Fourth Away",
            "Third Away", "Second Away", "Closest To Cap" }
        local sixPrices, sixOrders = {}, {}
        for i = 1, 6 do
            def(sixIDs[i], sixNames[i])
            sixPrices[tostring(sixIDs[i])] = i * 100
            sixOrders[i] = { "Brinwen", sixIDs[i], 10, 1000 }
        end
        ns = world({ prices = sixPrices, orders = sixOrders })
        rows = capRows()
        check("[18] (e) six qualifying orders -> five rows",
            #rows == 5, ("rows=%d"):format(#rows))
        check("[18] (e) ...the sixth's name is absent (the smallest gap is cut)",
            has(names(), "Sixth Away") and not has(names(), "Closest To Cap"), names())
        check("[18] (e) ...and the last drawn row is the fifth by gap",
            names() == "Sixth Away|Fiveth Away|Fourth Away|Third Away|Second Away", names())

        -- (f) the block is a READER: nothing to press ------------------------
        local presses = 0
        for _, r in ipairs(rows) do
            if scriptOf(r, "OnClick") then presses = presses + 1 end
            if rawget(r, "__clicks") then presses = presses + 1 end
            if rawget(r, "__drags") then presses = presses + 1 end
            if rawget(r, "__kind") ~= "Frame" then presses = presses + 1 end
        end
        check("[18] (f) no CAP WATCH row is a button, a click or a drag -- it lists, you buy",
            presses == 0, ("presses=%d"):format(presses))

        -- (g) refreshed on the panel's own events -----------------------------
        ns = world({
            prices = { ["9101"] = 5000 },
            orders = { { "Brinwen", A, 5, 1200 } },
        })
        check("[18] (g) fixture: the one order is ABOVE its cap, so no row",
            #capRows() == 0 and _G.FacteurCapWatch1 == nil
                and ns.AuctionPanel.Info().caps == 0,
            ("rows=%d"):format(#capRows()))
        override("Auctionator", InstallAuctionator({ prices = { ["9101"] = 630 } }))
        fireEvent("COMMODITY_SEARCH_RESULTS_RECEIVED", 9101)
        _G.RUN_TIMERS(50)
        check("[18] (g) a scan-arrival event redraws it: the now-cheap order appears",
            #capRows() == 1 and names() == "Enchanted Water"
                and ns.AuctionPanel.Info().caps == 1,
            ("rows=%d caps=%s"):format(#capRows(), tostring(ns.AuctionPanel.Info().caps)))
        -- ...and the SAME event takes it away again when the price climbs back
        -- over the cap: a block that stops qualifying leaves nothing on screen
        -- (its frames may exist hidden -- that is a panel that once qualified --
        -- but a shown header or a shown row would be the last draw's leftovers).
        override("Auctionator", InstallAuctionator({ prices = { ["9101"] = 5000 } }))
        fireEvent("COMMODITY_SEARCH_RESULTS_RECEIVED", 9101)
        _G.RUN_TIMERS(50)
        local ghostHeader = capHeader()
        local ghostRow = _G.FacteurCapWatch1
        check("[18] (g) ...and the same event removes it when the quote climbs back over the cap",
            #capRows() == 0 and ghostHeader == nil
                and ghostRow ~= nil and not rawget(ghostRow, "__shown")
                and ns.AuctionPanel.Info().caps == 0,
            ("rows=%d header=%s caps=%s"):format(#capRows(), tostring(ghostHeader),
                tostring(ns.AuctionPanel.Info().caps)))

        -- (h) geometry: the panel never covers the AH's buy button -----------
        --- The client's BUY button: AuctionHouseBuyoutFrameTemplate's 110x22
        --- "Buyout" button, anchored RIGHT in the buyout frame, which sits at the
        --- item buy frame's BOTTOMRIGHT (Blizzard_AuctionHouseSharedTemplates.xml:150,
        --- Blizzard_AuctionHouseItemBuyFrame.xml:34). The 10/8 insets are the buy
        --- frame's own edges inside the 800x538 window
        --- (Blizzard_AuctionHouseFrame.xml:5).
        local function buyButton()
            local ah = _G.AuctionHouseFrame
            return { left = ah:GetRight() - 120, right = ah:GetRight() - 10,
                bottom = ah:GetBottom() + 8, top = ah:GetBottom() + 30 }
        end
        --- The screen in UI units (the client's own: pixels / uiScale) and the
        --- 800x538 window CENTERED in it -- both from the client's FrameXML.
        local function geometry(wpx, hpx, scale)
            local upw, uph = wpx / scale, hpx / scale
            return {
                screen = { upw, uph },
                ah = { l = (upw - 800) / 2, b = (uph - 538) / 2, w = 800, h = 538 },
            }
        end
        local cases = {
            { "1280x720 at 1.0", 1280, 720, 1.0 },
            { "1280x720 at the player's 0.64", 1280, 720, 0.64 },
            { "2560x1440 at 1.0", 2560, 1440, 1.0 },
            { "2560x1440 at the player's 0.64", 2560, 1440, 0.64 },
        }
        for _, case in ipairs(cases) do
            local tag, wpx, hpx, scale = case[1], case[2], case[3], case[4]
            local g = geometry(wpx, hpx, scale)
            ns = world({
                scale = scale, screen = g.screen, ah = g.ah,
                prices = { ["9101"] = 630 },
                orders = { { "Brinwen", A, 20, 1200 } },
            })
            geoReset()
            local pr = panelRect()
            local btn = buyButton()
            local side = ns.AuctionPanel.Info().side
            check(("[18] (h) %s: the block is drawn (%s)"):format(tag, tostring(side)),
                #capRows() == 1 and pr ~= nil and side ~= nil,
                ("rows=%d side=%s"):format(#capRows(), tostring(side)))
            check(("[18] (h) %s: the panel does not overlap the AH's buy button"):format(tag),
                pr ~= nil and not rectsOverlap(pr, btn),
                pr and ("panel %.0f..%.0f x %.0f..%.0f vs button %.0f..%.0f x %.0f..%.0f")
                    :format(pr.left, pr.right, pr.bottom, pr.top,
                        btn.left, btn.right, btn.bottom, btn.top) or "no panel rect")
            check(("[18] (h) %s: ...and stays on the screen"):format(tag),
                pr ~= nil and pr.left >= -0.01 and pr.right <= g.screen[1] + 0.01
                    and pr.bottom >= -0.01 and pr.top <= g.screen[2] + 0.01,
                pr and ("%.0f..%.0f x %.0f..%.0f of %.0fx%.0f"):format(pr.left, pr.right,
                    pr.bottom, pr.top, g.screen[1], g.screen[2]) or "no panel rect")
        end
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("ahpanel failures: " .. failures) end
end
_G.RUN = run
