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
--   [4] the chip walks the shipped chip order and only ever writes a known verdict.
--   [5] drag = exactly one C_Container.PickupContainerItem on the row's own
--       stack; the static proof that the file posts nothing.
--   [6] placement: right when it fits, left when it does not, parked above the
--       bottom edge when neither fits; never over the AH frame; drag / scale /
--       lazy-frame / retry rules.
--   [7] combat: drag, right-click and chip all refuse, and the counters say why.
--   [8] /fac debug: the `ahpanel:` line, in order, read-only.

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
        return it.name, link(id), it.q, it.ilvl, 1, "x", "x", it.stack or 1, it.equip or "",
            "Interface\\Icons\\INV_Misc_Bag_08", it.sell, it.classID, it.sub, it.bind or 0, 0, 0, false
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
    override("CraftersJournalDB", { track = {
        ["gm1-Alliance"] = { time = 1000, packed = ";2589:6:1800:sig=1;2770:1:1500:sig=1;" },
    } })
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
--- combat = true, noShow = true }.
local function openAH(files, opts)
    opts = opts or {}
    reset()
    frames, pickups, uses, said, reads = {}, {}, {}, {}, 0
    local contents = opts.bags or defaultBags()
    installBags(contents)
    plantPrices()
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
    return ns, contents, ah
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
local function chipOf(row)
    local t = row and row.chip and row.chip.label and row.chip.label:GetText() or nil
    if type(t) ~= "string" then return nil end
    return (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function scriptOf(w, name)
    return type(w) == "table" and rawget(w, "__scripts") and rawget(w, "__scripts")[name] or nil
end

local function rightClick(row)
    local h = scriptOf(row, "OnClick")
    if h then return h(row, "RightButton") end
end

--- The chip's own OnClick, with the button (and shift state) the client would pass.
local function chipClick(row, button, shift)
    local chip = row and row.chip
    local h = scriptOf(chip, "OnClick")
    if not h then return nil end
    if shift ~= nil then override("IsShiftKeyDown", function() return shift end) end
    return h(chip, button or "LeftButton")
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
        check("[2] ...in the card's shape (AH <net> (<unit> ea, <age>))",
            ore and (hintOf(ore) or ""):match("^AH 14s 25c %(15s 0c ea, ") ~= nil, ore and hintOf(ore))
        check("[2] ...an unpriced reagent keeps its reagent sentence",
            silk and has(hintOf(silk), "reagent -> AH (no price yet)"), silk and hintOf(silk))
        check("[2] the chip says AH", linen and chipOf(linen) == "AH", linen and tostring(chipOf(linen)))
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

        -- The chip takes the right-click on its own area too: one gesture.
        local silk = rowFor(8888)
        local okC, resC = pcall(function() return chipClick(silk, "RightButton") end)
        check("[3] a right-click on the chip is the same keep", okC and resC == true
            and overrideOf(ns, 8888) == "keep" and rowFor(8888) == nil, tostring(resC))

        -- A row with no item id: nothing written, nothing thrown.
        local beforeNil = ns.Judge:OverrideCount()
        local okN, resN = pcall(function() return rightClick({ __name = "Ghost" }) end)
        check("[3] a right-click on a row with no item id does not throw and writes nothing",
            okN == true and ns.Judge:OverrideCount() == beforeNil and ns.AuctionPanel:KeepRow({ __name = "Ghost" }) == false,
            tostring(resN))
        check("[3] ...and says why", has(ns.AuctionPanel.Info().lastBlock, "row lost its item id"),
            tostring(ns.AuctionPanel.Info().lastBlock))
    end

    -- ==================== 4 the chip walks the shipped chip order, never unknown
    do
        local ns = openAH(files, { bags = { [0] = { 2770 } } })
        local known = { keep = true, mail = true, auction = true, disenchant = true, vendor = true, look = true }
        local wrote = {}
        local origApply = ns.ApplyVerdict
        ns.ApplyVerdict = function(idsList, verdict, to, label)
            wrote[#wrote + 1] = verdict
            return origApply(idsList, verdict, to, label)
        end
        local row = rowFor(2770)
        check("[4] one AH row to walk", row ~= nil and #ahRows() == 1 and chipOf(row) == "AH", ids())
        local seen = {}
        for _, b in ipairs(rawget(row.chip, "__clicks") or {}) do seen[b] = true end
        check("[4] the chip registers both buttons", seen.LeftButtonUp == true and seen.RightButtonUp == true,
            table.concat(rawget(row.chip, "__clicks") or {}, ","))

        -- Derive the walk from Main.NextVerdict itself (the shipped order).
        local steps, cur = {}, "auction"
        for _ = 1, 4 do
            local v = ns.Main.NextVerdict(row.__entry, cur, false)
            steps[#steps + 1] = v
            cur = v
        end
        local reached = {}
        for _, v in ipairs(steps) do reached[v] = true end
        check("[4] the shipped order reaches vendor, look and keep from AH",
            reached.vendor and reached.look and reached.keep and not reached.auction, table.concat(steps, ">"))

        local firstDraw = true
        for i, want in ipairs(steps) do
            local ok = chipClick(row, "LeftButton", false)
            check("[4] chip click " .. i .. " writes the next verdict (" .. want .. ")",
                ok == true and overrideOf(ns, 2770) == want, tostring(overrideOf(ns, 2770)) .. " / " .. tostring(ok))
            if firstDraw then
                check("[4] ...and the item left the panel in the same frame",
                    rowFor(2770) == nil and #ahRows() == 0 and ns.AuctionPanel.Info().rows == 0, ids())
                firstDraw = false
            end
        end
        check("[4] the walk ended on KEEP, one override on the item", overrideOf(ns, 2770) == "keep"
            and ns.Judge:OverrideCount() == 1, tostring(overrideOf(ns, 2770)))
        check("[4] the panel counted four recategorizations", ns.AuctionPanel.Info().recat == 4,
            ns.AuctionPanel.Info().recat)
        local allKnown = true
        for _, v in ipairs(wrote) do if not known[v] then allKnown = false end end
        check("[4] every verdict it wrote is a shipped one", allKnown and #wrote == 4, table.concat(wrote, ","))

        -- Shift walks backwards from the same starting point.
        local ns2 = openAH(files, { bags = { [0] = { 2770 } } })
        local row2 = rowFor(2770)
        local back = ns2.Main.NextVerdict(row2.__entry, "auction", true)
        chipClick(row2, "LeftButton", true)
        check("[4] shift-click walks backwards (the previous category)",
            back ~= nil and overrideOf(ns2, 2770) == back, tostring(back) .. " / " .. tostring(overrideOf(ns2, 2770)))

        -- A verdict the chip order does not know is never written.
        local ns3 = openAH(files, { bags = { [0] = { 2770 } } })
        local count = 0
        local origApply3 = ns3.ApplyVerdict
        ns3.ApplyVerdict = function(...) count = count + 1; return origApply3(...) end
        ns3.Main.NextVerdict = function() return "bogus" end
        local row3 = rowFor(2770)
        local resB = chipClick(row3, "LeftButton", false)
        check("[4] an unknown verdict from the cycle is refused: nothing written, nothing applied",
            resB == false and count == 0 and ns3.Judge:OverrideCount() == 0 and rowFor(2770) ~= nil,
            tostring(resB) .. " / " .. count)
        check("[4] ...and the counters say which verdict",
            has(ns3.AuctionPanel.Info().lastBlock, "unknown verdict bogus"), tostring(ns3.AuctionPanel.Info().lastBlock))
        ns3.Main.NextVerdict = function() return nil end
        local resN = chipClick(row3, "LeftButton", false)
        check("[4] a cycle with nowhere to go writes nothing", resN == false and count == 0
            and ns3.Judge:OverrideCount() == 0, tostring(resN))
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

        -- The static proof: this file never posts. Read the shipped text itself.
        local code = srcText("UI/Auction.lua")
        check("[5] the file under test is the shipped UI/Auction.lua", type(code) == "string" and #code > 1000,
            type(code))
        code = code or ""
        local needles = { "PostItem", "PostButton:Click", "Click(" }
        local found = {}
        for _, n in ipairs(needles) do
            local at = code:find(n, 1, true)
            if at then
                local line = select(2, code:sub(1, at):gsub("\n", ""))
                found[#found + 1] = n .. " @line " .. (line + 1)
            end
        end
        out(("      grep UI/Auction.lua (%d bytes): PostItem=%s PostButton:Click=%s Click(=%s  -> %s"):format(
            #code, tostring(code:find("PostItem", 1, true) ~= nil),
            tostring(code:find("PostButton:Click", 1, true) ~= nil),
            tostring(code:find("Click(", 1, true) ~= nil),
            #found == 0 and "none found" or table.concat(found, "; ")))
        check("[5] the file contains no PostItem, no PostButton:Click and no Click( at all",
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

    -- ======================================================== 7 combat refuses all three
    do
        local ns = openAH(files)
        override("InCombatLockdown", function() return true end)
        said = {}
        local row, chipRow, dragRow = rowFor(2770), rowFor(2589), rowFor(8888)
        local rDrag = dragStart(dragRow)
        local rKeep = rightClick(row)
        local rChip = chipClick(chipRow, "LeftButton", false)
        check("[7] in combat the drag picks nothing up", rDrag == false and #pickups == 0, #pickups)
        check("[7] ...the right-click writes no override", rKeep == false and ns.Judge:OverrideCount() == 0,
            ns.Judge:OverrideCount())
        check("[7] ...the chip writes no override", rChip == false and ns.Judge:OverrideCount() == 0)
        check("[7] ...and all three rows are still listed", #ahRows() == 3 and ns.AuctionPanel.Info().recat == 0
            and ns.AuctionPanel.Info().picked == 0, ids())
        local info = ns.AuctionPanel.Info()
        check("[7] the counters say why", info.lastBlock == "in combat" and info.refused == 3,
            tostring(info.lastBlock) .. " / " .. tostring(info.refused))
        local lines = 0
        for _, l in ipairs(said) do if has(l, "Not while in combat.") then lines = lines + 1 end end
        check("[7] ...and each refusal said Not while in combat. in chat", lines == 3, lines)
        check("[7] /fac debug names the reason", has(ns.Debug.Build(), "blocked=in combat"))

        -- Positive control, same panel: out of combat the same three gestures work.
        _G.InCombatLockdown = nil
        local okDrag = dragStart(dragRow)
        check("[7] out of combat the drag works again", okDrag == true and #pickups == 1
            and ns.AuctionPanel.Info().lastBlock == nil, #pickups)
        check("[7] ...and so does the right-click", rightClick(row) == true and overrideOf(ns, 2770) == "keep")
        check("[7] ...and so does the chip", chipClick(chipRow, "LeftButton", false) == true
            and overrideOf(ns, 2589) ~= nil)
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

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("ahpanel failures: " .. failures) end
end
_G.RUN = run
