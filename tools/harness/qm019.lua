-- qm019.lua -- QM-019 evidence: the vendor side panel.
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN,
-- so it runs on its own:
--
--   node run.js <addonDir> harness.lua qm019.lua
--
-- What the card asks for, one block each:
--   [1] MERCHANT_SHOW opens the panel beside the vendor, filled with exactly
--       the rows Judge classifies `vendor` (grouped, /fac's own rows) and
--       nothing else -- a keep, quest or upgrade row is never in the list.
--   [2] right side if there is room, left side when the right runs off screen.
--   [3] never on top of the /fac window when it is open.
--   [4] a click sells ONE stack through C_Container.UseContainerItem (this
--       client's sale: an open merchant turns it into a sell), the row
--       decrements, and the panel never sells more than one stack a click.
--   [5] the guards: combat, a closed vendor, a cursor already holding
--       something, and a stack reclassified since the row was drawn.
--   [6] no combat-open, MERCHANT_CLOSED takes it down, BAG_UPDATE keeps it live.
--   [7] the empty state says so instead of drawing nothing.
--   [8] /fac debug carries a read-only vendor line.
--   [9] QM-024: a COLD item cache still opens the panel; ITEM_DATA_LOAD_RESULT
--       fills it in without a second open, and a burst costs one rescan.
--  [10] QM-024: /fac settles the same way, without being reopened.
--  [11] QM-024: MERCHANT_SHOW before the layout -> a bounded retry anchors the
--       panel to the merchant frame once its real rectangle exists.
--  [12] QM-024: a 0x0 merchant rect counts as "not laid out yet".
--  [13] QM-024: a merchant that never lays out settles at the edge, no spinning.
--  [14] QM-025: right-click keeps an item (writes the override, drops the row
--       now, never sells); left-click still sells; the tooltip says both.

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
local DOT = "\194\183"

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
-- wrapper records the anchors/sizes/colours the strict stub otherwise forgets.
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
        -- QM-186: mouse input is part of a popup's contract -- a frame that
        -- never enabled it cannot be clicked, whatever its scripts say.
        w.EnableMouse = function(s, on) rawset(s, "__mouse", on and true or false) end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetHeight = function(s, hh) rawset(s, "__h", hh) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        -- QM-025: the client only delivers an OnClick for a button the frame
        -- registered, so WHAT a row registers is part of the feature. The strict
        -- stub has RegisterForClicks as a no-op; record the names.
        w.RegisterForClicks = function(s, ...)
            local list = rawget(s, "__clicks") or {}
            for i = 1, select("#", ...) do list[#list + 1] = tostring((select(i, ...))) end
            rawset(s, "__clicks", list)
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

-- Cloth: 6 per stack, mail. Rag: 5 per stack, vendor. Plate: bound, not
-- wearable by a hunter -> vendor. MacGuffin: quest -> keep. Band: an upgrade
-- on an empty finger -> keep. Ore: trade good -> mail.
local ITEMS = {
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 6 },
    [7001] = { name = "Tattered Rag", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 40, stack = 5 },
    [3322] = { name = "Soulbound Plate", classID = 4, sub = 4, ilvl = 40, q = 2, sell = 90, bind = 1,
        equip = "INVTYPE_CHEST" },
    [1234] = { name = "Quest MacGuffin", classID = 12, sub = 0, ilvl = 1, q = 1, sell = 0 },
    [4444] = { name = "Copper Band", classID = 4, sub = 0, ilvl = 15, q = 1, sell = 5,
        equip = "INVTYPE_FINGER" },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
}

local sells = {}          -- every UseContainerItem call the fake client saw

--- QM-215: the client's own bag TIMING. "sync" applies a sale inside the call
--- (the fixture every older block uses); "delayed" applies it on the NEXT frame
--- -- after a merchant sale the bags answer the OLD stack until then, which is
--- exactly the player's report -- and "silent" never applies it (a stalled
--- client). The bulk sale's whole point is that it cannot tell the first two
--- apart inside one call.
local clientMode = "sync"
local clientQueue = {}    -- sales the client accepted but has not shown yet
local clientApply = nil   -- set by installBags: apply one accepted sale
local pendingTimers = 0   -- C_Timer callbacks scheduled and not yet run (the spy)
local timerGen = 0        -- the scenario a callback belongs to

--- QM-215: count the chain's callbacks. "No ticker survives a stop" is only
--- checkable with a pending count: a stop leaves at most the ONE callback that
--- was already in flight, and nothing may re-arm it. A callback scheduled by a
--- PREVIOUS scenario belongs to a dead addon instance: it is skipped, never
--- run against the new world.
local function instrumentTimers()
    local base = _G.C_Timer and _G.C_Timer.After
    if type(base) ~= "function" then return end
    timerGen = timerGen + 1
    local gen = timerGen
    pendingTimers = 0
    override("C_Timer.After", function(delay, fn)
        pendingTimers = pendingTimers + 1
        base(delay, function()
            if gen ~= timerGen then return end
            pendingTimers = pendingTimers - 1
            return fn()
        end)
    end)
    -- Drain what the previous scenarios left queued: with the generation guard
    -- they are already inert, this only clears the FIFO so a pump's first pass
    -- is a live callback.
    _G.RUN_TIMERS(2000)
end

--- QM-215: one frame of the fake client. It applies ONE sale it accepted
--- earlier and fires the bag event the client fires with it -- a "silent"
--- client accepts the call and never shows it.
local function clientFrame()
    if clientMode == "silent" or #clientQueue == 0 then return false end
    local sale = table.remove(clientQueue, 1)
    if clientApply then clientApply(sale) end
    fireEvent("BAG_UPDATE")
    return true
end

--- QM-215: drive the client frame by frame. A bulk sale only advances on a
--- frame, so a press is never "done" until this has run dry. Returns the
--- pending-timer count, so "no ticker survives a stop" is one comparison.
local function pump(limit)
    for _ = 1, limit or 600 do
        clientFrame()
        if pendingTimers <= 0 then return pendingTimers end
        _G.RUN_TIMERS(1)
    end
    return pendingTimers
end


--- QM-024: model the client's COLD item cache. While this is true the client
--- answers C_Item.GetItemInfo with nil (the player's dump: 38 of 46 items
--- unknown on the first open). GetItemInfoInstant keeps answering, exactly like
--- the real client -- it is the call that works without the cache.
local cacheCold = false

local function installBags(contents)
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
    end
    --- QM-215: apply ONE accepted sale to the bags. A "delayed" client does this
    --- on its next frame, not inside the call, which is the whole defect.
    clientApply = function(sale)
        local list = contents[sale.bag]
        if list and list[sale.slot] then table.remove(list, sale.slot) end
    end
    override("C_Container", {
        GetContainerNumSlots = function(bag) return #(contents[bag] or {}) end,
        GetContainerItemLink = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.stack or 1, quality = it.q,
                isBound = (it.bind == 1), hasNoValue = (it.sell == 0),
                questID = (it.classID == 12) and 1 or nil,
                hyperlink = link(id) }
        end,
        -- The sale on this client: an open merchant turns UseContainerItem
        -- into a SELL. The fake client takes the stack out of the bag -- on
        -- THIS call when it is synchronous, on its next frame when it is
        -- delayed (QM-215), never when it is silent.
        UseContainerItem = function(bag, slot)
            sells[#sells + 1] = { bag = bag, slot = slot }
            if clientMode == "sync" then
                if clientApply then clientApply({ bag = bag, slot = slot }) end
            else
                clientQueue[#clientQueue + 1] = { bag = bag, slot = slot }
            end
        end,
        PickupContainerItem = function(bag, slot)
            sells[#sells + 1] = { bag = bag, slot = slot, pickup = true }
        end,
    })
    override("C_Item.GetItemInfo", function(id)
        if cacheCold then return nil end   -- QM-024: the client's cache is still cold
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
    -- A hunter: plate is not wearable, so the bound plate chest is vendor
    -- trash (QM-016), and every worn slot reads empty so the ring is an upgrade.
    override("UnitClass", function() return "Hunter", "HUNTER" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
end

local function fakeMerchant(shown, l, b, w, h, noRect)
    local mf = { shop = true, selectedTab = 1, shown = shown ~= false }
    mf.IsShown = function(self) return rawget(self, "shown") and true or false end
    if not noRect then rect(mf, l or 400, b or 300, w or 308, h or 400) end
    override("MerchantFrame", mf)
    return mf
end

--- A fresh addon + world. `opts` : { bags = ..., shown = ..., l = ..., ... }
local function openVendor(files, opts)
    opts = opts or {}
    reset()
    frames = {}
    sells = {}
    clientMode = opts.client or "sync"
    clientQueue = {}
    pendingTimers = 0
    local contents = opts.bags or { [0] = { 2589, 7001, 3322, 1234 }, [1] = { 7001, 7001, 4444 } }
    installBags(contents)
    instrument()
    instrumentTimers()
    rect(_G.UIParent, 0, 0, 1920, 1080)
    local mf = fakeMerchant(opts.shown, opts.l, opts.b, opts.w, opts.h, opts.noRect)
    local ns = loadFresh(files)
    -- QM-031: the profession roles are gone; a mail row in this fixture comes
    -- from the player's own classification, not from a blacksmith box. (The
    -- panel's rule -- mail rows are never listed -- is what [1] checks.)
    ns.Alts:Set("bank", "Coppergate")
    if opts.combat then override("InCombatLockdown", function() return true end) end
    fireEvent("MERCHANT_SHOW")
    return ns, contents, mf
end

-- ------------------------------------------------------------------- readers
local function panel() return _G.FacteurVendorPanel end

local function vendorRows()
    local list = {}
    local content = _G.FacteurVendorContent
    for _, k in ipairs(rawget(content, "__children") or {}) do
        if rawget(k, "__shown") and rawget(k, "__itemID") then list[#list + 1] = k end
    end
    table.sort(list, function(a, b) return (rawget(a, "__itemID") or 0) < (rawget(b, "__itemID") or 0) end)
    return list
end

local function rowFor(itemID)
    for _, r in ipairs(vendorRows()) do
        if rawget(r, "__itemID") == itemID then return r end
    end
end

local function labelOf(row) return row and row.label and row.label:GetText() or nil end
local function hintOf(row) return row and row.hint and row.hint:GetText() or nil end
local function valueOf(row) return row and row.value and row.value:GetText() or nil end

--- Every text the panel draws on itself (its own FontStrings).
local function panelTexts()
    local list = {}
    local p = panel()
    for _, k in ipairs(rawget(p, "__children") or {}) do
        if rawget(k, "__kind") == "FontString" then
            local t = k:GetText()
            if type(t) == "string" and t ~= "" then list[#list + 1] = t end
        end
    end
    return list
end

local function anyText(needle)
    for _, t in ipairs(panelTexts()) do
        if has(t, needle) then return t end
    end
end

local function anchor()
    local p = panel()
    local pts = rawget(p, "__pts") or {}
    local first = pts[1]
    if not first then return "" end
    local parts = {}
    for i = 1, #first do parts[i] = tostring(first[i]) end
    return table.concat(parts, ",")
end

--- The frame the panel's first anchor point hangs off (UIParent = the fallback
--- spot; MerchantFrame = beside the vendor).
local function anchorFrame()
    local p = panel()
    local pts = rawget(p, "__pts") or {}
    local first = pts[1]
    return first and first[2] or nil
end

local function click(row)
    local h = rawget(row, "__scripts") and rawget(row, "__scripts").OnClick
    if h then return h(row, "LeftButton") end
end

--- QM-025: the same OnClick script, with the button the client would pass.
local function rightClick(row)
    local h = rawget(row, "__scripts") and rawget(row, "__scripts").OnClick
    if h then return h(row, "RightButton") end
end

--- A sale empties a bag slot, so the CLIENT fires BAG_UPDATE and the panel redraws
--- on that event. 0.19.5 removed the inline Vendor.Draw() (it re-ran the whole
--- scan); this models the event the client actually sends.
local function clickAndRefresh(row)
    local r = click(row)
    fireEvent("BAG_UPDATE")
    if _G.RUN_TIMERS then _G.RUN_TIMERS() end
    return r
end

-- --------------------------------------------- QM-186: the sell-all controls

--- Drive a button the way the client does: its own OnClick script, with the
--- button name a real click carries.
local function pressButton(b)
    local h = b and rawget(b, "__scripts") and rawget(b, "__scripts").OnClick
    if h then return h(b, "LeftButton") end
end

--- The confirmation's own buttons, by their label.
local function confirmButton(label)
    local pop = _G.FacteurVendorConfirm
    for _, k in ipairs(rawget(pop, "__children") or {}) do
        local lab = rawget(k, "label")
        if lab and lab:GetText() == label then return k end
    end
end

--- Every text the confirmation draws.
local function confirmTexts()
    local out = {}
    for _, k in ipairs(rawget(_G.FacteurVendorConfirm, "__children") or {}) do
        if rawget(k, "__kind") == "FontString" then
            local t = k:GetText()
            if type(t) == "string" and t ~= "" then out[#out + 1] = t end
        end
    end
    return table.concat(out, " | ")
end

--- Capture what the panel says in chat, the way block [14] does.
local function captureChat()
    local said = {}
    override("print", function(...)
        local p = {}
        for i = 1, select("#", ...) do p[#p + 1] = tostring((select(i, ...))) end
        said[#said + 1] = table.concat(p, " ")
    end)
    return said
end

local function saidLine(list, needle)
    for _, line in ipairs(list) do
        if has(line, needle) then return line end
    end
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- =========================================== 1 VENDOR_SHOW -> the panel
    do
        local ns = openVendor(files)
        local p = panel()
        check("[1] MERCHANT_SHOW built the panel", p ~= nil, type(p))
        check("[1] ...and it is on screen", p and p:IsShown() == true)
        check("[1] ...beside the vendor, on its right (room there)",
            has(anchor(), "TOPRIGHT,8,0"), anchor())
        check("[1] ...and it says which side it took", ns.VendorPanel.Info().side == "RIGHT",
            ns.VendorPanel.Info().side)

        -- 0.19.4: the header hit-area must be a HEAD_H band on the frame's TOP
        -- edge. Anchored to the frame's BOTTOM it was the whole panel plus 30px at
        -- frame level +10, so it ate every row click and the panel could never
        -- sell anything -- while every suite stayed green (the stub cannot model
        -- occlusion; it can model the anchor, so pin the anchor).
        -- Identified by its own two top anchors (the scroll child also anchors to
        -- the panel's bottom legitimately, so "no bottom-to-bottom child" would be
        -- a false alarm on correct code).
        local band
        for _, w in ipairs(frames) do
            local pts = rawget(w, "__pts") or {}
            local topL, topR = pts[1], pts[2]
            if topL and topR and topL[1] == "TOPLEFT" and topL[2] == p
                and topR[1] == "TOPRIGHT" and topR[2] == p and #pts == 3 then
                local bottom = pts[3]
                band = (bottom[1] == "BOTTOMLEFT" and bottom[2] == p
                    and bottom[3] == "TOPLEFT" and bottom[5] == -30)
                    and "band" or ("%s against %s"):format(tostring(bottom[1]), tostring(bottom[3]))
            end
        end
        check("[1] the header hit-area is a 30px band on the panel's top edge", band == "band",
            tostring(band))

        local rows = vendorRows()
        check("[1] only the vendor rows are listed (Rag + Plate)", #rows == 2, #rows)
        local rag, plate = rowFor(7001), rowFor(3322)
        check("[1] ...with the rag's three stacks summed", rag and has(labelOf(rag), "Tattered Rag")
            and has(labelOf(rag), "x15"), rag and labelOf(rag))
        check("[1] ...and the stack split on the reason line",
            rag and has(hintOf(rag), "15 in 3 stacks") and has(hintOf(rag), "Vendor"), rag and hintOf(rag))
        check("[1] ...worth what the vendor pays for the pile", rag and has(valueOf(rag), "6s"),
            rag and valueOf(rag))
        check("[1] ...and the bound plate, not a keep (hunter can't wear plate)",
            plate and has(labelOf(plate), "Soulbound Plate") and has(hintOf(plate), "1 stack"), plate and labelOf(plate))
        -- The keep / quest / mail rows are NOT in this panel, by definition.
        local names = {}
        for _, r in ipairs(rows) do names[rawget(r, "__itemID")] = true end
        check("[1] the quest item is never listed", names[1234] == nil)
        check("[1] an upgrade-to-keep is never listed", names[4444] == nil)
        check("[1] a mail item is never listed", names[2589] == nil and names[2770] == nil)
        check("[1] the header counts the rows and the pile's coin",
            anyText("2 items") ~= nil and anyText("6s 90c") ~= nil, table.concat(panelTexts(), " | "))
        -- The main window was NOT opened by the vendor: this panel is its own.
        check("[1] the /fac window stays closed", _G.FacteurFrame == nil)
    end

    -- ======================================== 2 the side: right, else left
    do
        -- Merchant near the right edge: 1500 + 308 = 1808, so a 300 panel on
        -- the right would end at 2116, past the 1920 screen.
        local ns = openVendor(files, { l = 1500 })
        check("[2] no room on the right -> the panel takes the left",
            ns.VendorPanel.Info().side == "LEFT", ns.VendorPanel.Info().side)
        check("[2] ...anchored to the vendor's left edge", has(anchor(), "TOPLEFT,-8,0"), anchor())

        -- A vendor frame whose rectangle cannot be read (a reskin that hides
        -- it, or a client that has not laid it out): still on screen.
        local wide = openVendor(files, { noRect = true })
        check("[2] an unreadable merchant rectangle still lands on screen",
            wide ~= nil and panel() ~= nil and wide.VendorPanel.Info().side == "RIGHT"
            and has(anchor(), "TOPRIGHT,-4,-140"), anchor())
    end

    -- ================================== 3 never on top of the /fac window
    do
        local ns = openVendor(files, { l = 400 })
        -- Open /fac by hand and park it over where the panel wants to be.
        ns.Main:Build()
        ns.Main:Toggle()
        rect(_G.FacteurFrame, 700, 300, 620, 560)
        ns.VendorPanel.Refresh()
        check("[3] the panel moves to the vendor's left instead of covering /fac",
            ns.VendorPanel.Info().side == "LEFT", ns.VendorPanel.Info().side)
        -- /fac closed again: back to the right side.
        _G.FacteurFrame:Hide()
        ns.VendorPanel.Refresh()
        check("[3] with /fac closed it takes the right side again",
            ns.VendorPanel.Info().side == "RIGHT", ns.VendorPanel.Info().side)
    end

    -- =========================================== 4 a click sells ONE stack
    do
        local ns, contents = openVendor(files)
        local rag = rowFor(7001)
        clickAndRefresh(rag)
        check("[4] one click = one sale call", #sells == 1, #sells)
        check("[4] ...on the first stack of that item (bag 0, slot 2)",
            sells[1] and sells[1].bag == 0 and sells[1].slot == 2,
            sells[1] and (tostring(sells[1].bag) .. "/" .. tostring(sells[1].slot)))
        check("[4] ...through UseContainerItem (this client's sell at a vendor)",
            sells[1] and not sells[1].pickup, sells[1] and tostring(sells[1].pickup))
        rag = rowFor(7001)
        check("[4] the row decrements (15 -> 10)",
            rag and has(labelOf(rag), "x10"), rag and labelOf(rag))
        check("[4] ...and says what is left", rag and has(hintOf(rag), "10 in 2 stacks"),
            rag and hintOf(rag))
        check("[4] ...and the sale is remembered for /fac debug",
            ns.VendorPanel.Info().lastSale and ns.VendorPanel.Info().lastSale.count == 5
            and ns.VendorPanel.Info().sold == 5, ns.VendorPanel.Info().sold)

        clickAndRefresh(rowFor(7001))
        check("[4] a second click sells the next stack only", #sells == 2 and ns.VendorPanel.Info().sold == 10,
            #sells)
        clickAndRefresh(rowFor(7001))
        check("[4] the third click sells the last rag stack", #sells == 3 and rowFor(7001) == nil, #sells)
        check("[4] ...and the panel keeps the other vendor row", rowFor(3322) ~= nil
            and #vendorRows() == 1, #vendorRows())
        -- One stack per click, always: never two sales from one click.
        check("[4] never more than one stack a click", #sells == 3, #sells)
        check("[4] the plate is untouched until it is clicked",
            #vendorRows() == 1 and rowFor(3322) ~= nil)
        -- Clicking it sells its own one stack and the panel empties.
        clickAndRefresh(rowFor(3322))
        check("[4] the last vend row sells and the list is empty",
            #sells == 4 and #vendorRows() == 0, #vendorRows())
        check("[4] ...and the header says 0 items",
            ns.VendorPanel.Info().rows == 0)
    end

    -- ================================================ 5 the guards
    do
        -- (a) combat: the click does nothing.
        local ns = openVendor(files)
        override("InCombatLockdown", function() return true end)
        local ok = ns.VendorPanel:SellRow(rowFor(7001))
        check("[5] in combat a click sells nothing", ok == false and #sells == 0, #sells)
        _G.InCombatLockdown = nil

        -- (b) the vendor closed: no sale even though the row is on screen.
        local mf = _G.MerchantFrame
        mf.shown = false
        local ok2 = ns.VendorPanel:SellRow(rowFor(7001))
        check("[5] no vendor window -> no sale", ok2 == false and #sells == 0, #sells)
        mf.shown = true

        -- (c) a cursor already holding something.
        override("GetCursorInfo", function() return "item", nil end)
        local ok3 = ns.VendorPanel:SellRow(rowFor(7001))
        check("[5] a full cursor blocks the sale", ok3 == false and #sells == 0, #sells)
        _G.GetCursorInfo = nil

        -- (d) the stack was reclassified after the row was drawn.
        ns.Judge:SetOverride(7001, "keep")
        local ok4 = ns.VendorPanel:SellRow(rowFor(7001))
        check("[5] a stack re-judged keep is not sold", ok4 == false and #sells == 0, #sells)
        check("[5] ...and the panel drops it on the redraw", rowFor(7001) == nil, #vendorRows())
        ns.Judge:ClearOverride(7001)

        -- (e) the row survives its own bag going away.
        local ghost = { __itemID = 9999 }
        check("[5] a row whose item is gone sells nothing",
            ns.VendorPanel:SellRow(ghost) == false and #sells == 0)
    end

    -- ================== 6 no combat-open, closed hides, BAG_UPDATE is live
    do
        local ns, contents = openVendor(files, { combat = true })
        check("[6] opening a vendor in combat leaves the panel shut",
            panel() == nil or panel():IsShown() == false)

        local ns2, contents2 = openVendor(files)
        check("[6] out of combat it opens", panel() and panel():IsShown() == true)
        check("[6] the list follows the bags (2 rows)", #vendorRows() == 2, #vendorRows())
        table.insert(contents2[0], 7001)          -- a fourth rag stack appears
        fireEvent("BAG_UPDATE")
        _G.RUN_TIMERS()
        local rag = rowFor(7001)
        check("[6] BAG_UPDATE redraws the open panel (15 -> 20)",
            rag and has(labelOf(rag), "x20"), rag and labelOf(rag))
        check("[6] ...and the stack split follows", rag and has(hintOf(rag), "20 in 4 stacks"),
            rag and hintOf(rag))

        _G.MerchantFrame.shown = false
        fireEvent("MERCHANT_CLOSED")
        check("[6] MERCHANT_CLOSED takes the panel down", panel() and panel():IsShown() == false)
        table.insert(contents2[0], 7001)
        fireEvent("BAG_UPDATE")
        _G.RUN_TIMERS()
        check("[6] ...and a closed panel does not redraw", ns2.VendorPanel.Info().shown == false)
    end

    -- ============================================= 7 nothing to sell
    do
        local ns = openVendor(files, { bags = { [0] = { 2589, 1234 } } })
        check("[7] a bag with no vend items still opens the panel",
            panel() and panel():IsShown() == true)
        check("[7] ...with no rows", #vendorRows() == 0, #vendorRows())
        check("[7] ...and it says so", ns.VendorPanel.Info().rows == 0)
    end

    -- ============================================= 8 /fac debug evidence
    do
        local ns = openVendor(files)
        clickAndRefresh(rowFor(7001))
        local text = ns.Debug and ns.Debug.Build and ns.Debug.Build() or ""
        check("[8] the dump has a vendor line", has(text, "vendor     :"), type(text))
        check("[8] ...saying the panel is up, which side, and how many rows",
            has(text, "shown=true") and has(text, "side=RIGHT") and has(text, "vendRows=2"), text)
        check("[8] ...and what the last click sold",
            has(text, "lastSale: Tattered Rag x5"), text)
        check("[8] ...and the rows it is showing",
            has(text, "rows: Soulbound Plate x1, Tattered Rag x10"), text)
        -- QM-024: the retry outcome is visible, and the cache counters say whether
        -- the client ever told the panel anything.
        check("[8] ...and where it ended up anchored (QM-024)",
            has(text, "anchored=merchant") and has(text, "cache="), text)
    end

    -- ================================ 9 the cold item cache (QM-024)
    -- The client's item cache is COLD when MERCHANT_SHOW arrives: the player's own
    -- dump (0.20.0, client 1.60.1) showed the panel up and anchored with
    -- vendRows=0 while 38 of 46 bag items had no cache record. The rows appeared
    -- on a SECOND open, once C_Item.GetItemInfo had been populated -- "only opens
    -- on the second try". ITEM_DATA_LOAD_RESULT is the client saying an item
    -- landed in that cache.
    do
        cacheCold = true
        local ns = openVendor(files)
        check("[9] a cold cache still opens the panel", panel() and panel():IsShown() == true)
        check("[9] ...with no vend rows yet: nothing could be classified",
            #vendorRows() == 0 and ns.VendorPanel.Info().rows == 0, #vendorRows())
        check("[9] ...still anchored to the vendor, not hidden in a corner",
            ns.VendorPanel.Info().anchored == "merchant", tostring(ns.VendorPanel.Info().anchored))

        -- The cache fills; the client fires one event per item that landed.
        cacheCold = false
        local scans = ns.VendorPanel.Info().cacheScans
        fireEvent("ITEM_DATA_LOAD_RESULT", 7001, true)
        _G.RUN_TIMERS()
        check("[9] the vend rows appear WITHOUT reopening the vendor",
            #vendorRows() == 2 and rowFor(7001) ~= nil and rowFor(3322) ~= nil, #vendorRows())
        check("[9] ...through one rescan", ns.VendorPanel.Info().cacheScans == scans + 1,
            ns.VendorPanel.Info().cacheScans)
        check("[9] ...with the count and price the warm cache gives",
            rowFor(7001) and has(labelOf(rowFor(7001)), "x15")
            and has(valueOf(rowFor(7001)), "6s"), rowFor(7001) and labelOf(rowFor(7001)))

        -- A burst is ONE rescan, not one per item: the client fires these in
        -- batches while a vendor's first page loads.
        scans = ns.VendorPanel.Info().cacheScans
        local hits = ns.VendorPanel.Info().cacheHits
        for i = 1, 10 do fireEvent("ITEM_DATA_LOAD_RESULT", 5000 + i, true) end
        check("[9] a burst is queued, not scanned per event",
            ns.VendorPanel.Info().cacheScans == scans, ns.VendorPanel.Info().cacheScans)
        _G.RUN_TIMERS()
        check("[9] ...and lands as exactly ONE rescan",
            ns.VendorPanel.Info().cacheScans == scans + 1, ns.VendorPanel.Info().cacheScans)
        check("[9] ...counting every event", ns.VendorPanel.Info().cacheHits == hits + 10,
            ns.VendorPanel.Info().cacheHits)

        -- A failed load is not a warm cache: no rescan, no hit.
        scans = ns.VendorPanel.Info().cacheScans
        fireEvent("ITEM_DATA_LOAD_RESULT", 7001, false)
        _G.RUN_TIMERS()
        check("[9] a failed load queues no rescan", ns.VendorPanel.Info().cacheScans == scans,
            ns.VendorPanel.Info().cacheScans)
        check("[9] ...and is not counted as a hit",
            ns.VendorPanel.Info().cacheHits == hits + 10, ns.VendorPanel.Info().cacheHits)
    end

    -- ====================== 10 /fac settles without a second open (QM-024)
    do
        cacheCold = true
        local ns = openVendor(files, { bags = { [0] = { 7001, 3322 } } })
        ns.Main:Build()
        ns.Main:Toggle()
        local function vendorSection()
            local info = ns.Main.LayoutInfo() or {}
            for _, s in ipairs(info.sections or {}) do
                if type(s) == "table" and s.verdict == "vendor" then return s end
            end
        end
        check("[10] a cold /fac window has no vendor section yet", vendorSection() == nil,
            tostring(ns.Main.LayoutInfo() and ns.Main.LayoutInfo().rowsShown))
        cacheCold = false
        fireEvent("ITEM_DATA_LOAD_RESULT", 7001, true)
        _G.RUN_TIMERS()
        local s = vendorSection()
        check("[10] the cache filling redraws /fac by itself", s ~= nil, s and s.label)
        check("[10] ...with both vend stacks in the section", s and s.count == 2, s and s.count)
        check("[10] ...and the window was never reopened", panel() ~= nil and ns.Main.LayoutInfo() ~= nil)
    end

    -- ================== 11 the merchant frame is not laid out yet (QM-024)
    do
        -- MERCHANT_SHOW beats the client's layout of the merchant window: Rect()
        -- reads nil for a frame or two and the panel parks at the screen edge.
        local ns = openVendor(files, { noRect = true })
        local p = panel()
        check("[11] no merchant rect yet -> the panel parks at the screen edge",
            ns.VendorPanel.Info().anchored == "screen" and has(anchor(), "TOPRIGHT,-4,-140"),
            anchor())
        local cb = rawget(p, "__scripts") and rawget(p, "__scripts").OnUpdate
        check("[11] ...and arms a bounded retry",
            cb ~= nil and (ns.VendorPanel.Info().retryTicks or 0) > 0,
            tostring(ns.VendorPanel.Info().retryTicks))

        rect(_G.MerchantFrame, 400, 300, 308, 400)   -- the client lays it out
        cb(p, 0.016)
        check("[11] the retry anchors the panel to the MERCHANT frame, not UIParent",
            ns.VendorPanel.Info().anchored == "merchant" and anchorFrame() == _G.MerchantFrame,
            tostring(ns.VendorPanel.Info().anchored) .. " / " .. tostring(anchorFrame()))
        check("[11] ...on the vendor's right edge", has(anchor(), "TOPRIGHT,8,0"), anchor())
        check("[11] ...and stops retrying once it settled",
            rawget(p, "__scripts").OnUpdate == nil and ns.VendorPanel.Info().retryTicks == nil,
            tostring(ns.VendorPanel.Info().retryTicks))
    end

    -- ================ 12 a ZERO merchant rect means "not laid out yet" (QM-024)
    do
        local ns = openVendor(files, { w = 0, h = 0 })
        check("[12] a 0x0 merchant rect is not a rectangle to anchor to",
            ns.VendorPanel.Info().anchored == "screen" and anchorFrame() == _G.UIParent,
            tostring(ns.VendorPanel.Info().anchored) .. " / " .. tostring(anchorFrame()))
        local p = panel()
        rect(_G.MerchantFrame, 400, 300, 308, 400)
        local cb = rawget(p, "__scripts") and rawget(p, "__scripts").OnUpdate
        if cb then cb(p, 0.016) end
        check("[12] the retry moves it beside the vendor once the rect is real",
            ns.VendorPanel.Info().anchored == "merchant" and anchorFrame() == _G.MerchantFrame,
            tostring(ns.VendorPanel.Info().anchored))
        check("[12] ...on the vendor's right edge (room there)", has(anchor(), "TOPRIGHT,8,0"), anchor())
    end

    -- ============ 13 a merchant that never lays out settles, it does not spin
    do
        local ns = openVendor(files, { noRect = true })
        local p = panel()
        local ticks = 0
        while true do
            local cb = rawget(p, "__scripts") and rawget(p, "__scripts").OnUpdate
            if not cb then break end
            cb(p, 0.016)
            ticks = ticks + 1
            if ticks > 200 then break end
        end
        check("[13] a merchant that never gives a rect stays at the screen edge",
            ns.VendorPanel.Info().anchored == "screen" and has(anchor(), "TOPRIGHT,-4,-140"), anchor())
        check("[13] ...and the retry gives up instead of spinning",
            rawget(p, "__scripts").OnUpdate == nil, tostring(ns.VendorPanel.Info().retryTicks))
        check("[13] ...after a bounded number of ticks", ticks <= 62, ticks)
    end

    -- ================================= 14 right-click keeps (QM-025)
    -- The row click is the only place the addon acts on the bags. QM-025 splits
    -- it by button: left sells one stack (unchanged), right writes the player's
    -- own `keep` override and drops the row at once -- a client-side override
    -- fires no BAG_UPDATE, so nothing else would ever redraw it away.
    do
        local ns = openVendor(files, { bags = { [0] = { 7001, 3322 } } })
        local said, tips = {}, {}
        override("print", function(...)
            local p = {}
            for i = 1, select("#", ...) do p[#p + 1] = tostring((select(i, ...))) end
            said[#said + 1] = table.concat(p, " ")
        end)
        -- The tooltip is the only place the player learns the two buttons, and
        -- the stub's GameTooltip throws its lines away: record them at the source.
        override("GameTooltip.AddLine", function(self, text) tips[#tips + 1] = tostring(text) end)
        local function textOf(list) return table.concat(list, " | ") end
        local function hasLine(list, needle)
            for _, line in ipairs(list) do
                if has(line, needle) then return line end
            end
        end

        local rag, plate = rowFor(7001), rowFor(3322)
        check("[14] two vend rows to work with", rag ~= nil and plate ~= nil, #vendorRows())

        -- Spec 1: the client only delivers OnClick for a button the row
        -- registered. Registering LeftButtonUp alone is a dead feature in game,
        -- and calling OnClick by hand here would never notice -- so pin it.
        local seen = {}
        for _, b in ipairs(rawget(rag, "__clicks") or {}) do seen[b] = true end
        check("[14] the row registers BOTH buttons (else the client never sends the right-click)",
            seen["LeftButtonUp"] == true and seen["RightButtonUp"] == true,
            table.concat(rawget(rag, "__clicks") or {}, ","))

        -- Spec 4: the tooltip says what each button does.
        local enter = rawget(rag, "__scripts") and rawget(rag, "__scripts").OnEnter
        if enter then enter(rag) end
        check("[14] the tooltip offers the sale", has(textOf(tips), "Click: sell one stack"), textOf(tips))
        check("[14] ...the keep", has(textOf(tips), "Right-click: keep it (stop offering it here)"),
            textOf(tips))
        check("[14] ...and that keeping works in combat (SavedVariables only)",
            has(textOf(tips), "Works in combat"), textOf(tips))
        check("[14] ...and no longer claims the sale needs this vendor",
            has(textOf(tips), "to this vendor") == false, textOf(tips))

        -- The right-click. NO BAG_UPDATE and NO timer run before the asserts:
        -- the row must leave on the keep's own redraw.
        local before = ns.Judge:OverrideCount()
        local okKeep, keptRes = pcall(function() return rightClick(rag) end)
        check("[14] a right-click is handled, not sold", okKeep and keptRes == true,
            tostring(keptRes))
        check("[14] it wrote exactly one override", ns.Judge:OverrideCount() == before + 1,
            ns.Judge:OverrideCount())
        check("[14] ...and sold nothing", #sells == 0, #sells)
        check("[14] ...the kept row left the panel on the spot (no bag event waited for)",
            rowFor(7001) == nil, #vendorRows())
        check("[14] ...without taking the other row with it",
            rowFor(3322) ~= nil and #vendorRows() == 1, #vendorRows())
        check("[14] ...and one chat line said so",
            hasLine(said, "Kept Tattered Rag - it will not be offered to a vendor") ~= nil,
            textOf(said))
        local over = type(ns.db.overrides) == "table" and ns.db.overrides[7001] or nil
        check("[14] the stored override is keep on the item id",
            type(over) == "table" and over.verdict == "keep",
            type(over) == "table" and tostring(over.verdict) or "none")
        -- The judge itself, from scratch: not just the panel's row list.
        local fresh
        for _, r in ipairs(ns.Judge:Verdicts()) do
            if type(r.entry) == "table" and r.entry.itemID == 7001 then fresh = r end
        end
        check("[14] a fresh verdict for that item is keep", fresh and fresh.verdict == "keep",
            fresh and tostring(fresh.verdict))

        -- Spec 5: diagnostics, next to the sale ones.
        check("[14] the panel counts what it kept", ns.VendorPanel.Info().kept == 1,
            ns.VendorPanel.Info().kept)
        local lastKeep = ns.VendorPanel.Info().lastKeep
        check("[14] ...and remembers the last keep",
            type(lastKeep) == "table" and lastKeep.itemID == 7001 and lastKeep.name == "Tattered Rag",
            type(lastKeep) == "table" and tostring(lastKeep.name) or "none")
        local text = ns.Debug and ns.Debug.Build and ns.Debug.Build() or ""
        check("[14] /fac debug carries kept=N next to clicks=",
            has(text, "kept=1") and has(text, "clicks="), text)
        check("[14] ...and the last keep by name", has(text, "lastKeep: Tattered Rag #7001"), text)

        -- Both buttons still land in the click counter.
        local counted = ns.VendorPanel.Info().clicks
        local down = rawget(rowFor(3322), "__scripts") and rawget(rowFor(3322), "__scripts").OnMouseDown
        if down then
            down(rowFor(3322), "RightButton")
            down(rowFor(3322), "LeftButton")
        end
        check("[14] the click diagnostic counts both buttons",
            ns.VendorPanel.Info().clicks == counted + 2, ns.VendorPanel.Info().clicks)

        -- Positive control in the same panel: the LEFT button still sells.
        local soldBefore = ns.VendorPanel.Info().sold
        clickAndRefresh(rowFor(3322))
        check("[14] left-click still sells one stack",
            #sells == 1 and ns.VendorPanel.Info().sold == soldBefore + 1, #sells)
        check("[14] ...and drops only that row", rowFor(3322) == nil and #vendorRows() == 0,
            #vendorRows())
        check("[14] ...while the kept item stays out of the panel", rowFor(7001) == nil)

        -- A row with no item id: nothing written, nothing thrown.
        said = {}
        local beforeNil = ns.Judge:OverrideCount()
        local okNil, resNil = pcall(function() return rightClick({ __name = "Ghost" }) end)
        check("[14] a right-click on a row with no item id does not throw", okNil == true, resNil)
        check("[14] ...writes nothing", ns.Judge:OverrideCount() == beforeNil,
            ns.Judge:OverrideCount())
        check("[14] ...and claims nothing in chat", hasLine(said, "Kept ") == nil, textOf(said))

        -- Spec 3: in combat keeping still works -- it never calls the client.
        local ns2 = openVendor(files, { bags = { [0] = { 7001, 3322 } } })
        override("InCombatLockdown", function() return true end)
        local okC, keptC = pcall(function() return rightClick(rowFor(7001)) end)
        check("[14] a right-click in combat still keeps", okC and keptC == true, tostring(keptC))
        check("[14] ...writes the override", ns2.Judge:OverrideCount() == 1, ns2.Judge:OverrideCount())
        check("[14] ...drops the row", rowFor(7001) == nil, #vendorRows())
        check("[14] ...and sells nothing", #sells == 0, #sells)
        _G.InCombatLockdown = nil
    end

    -- ============================= 15 SELL ALL: offer, confirm, verified run
    -- QM-186. The bulk sale is TWO presses: the first never sells, it freezes
    -- what it would sell and asks; the second is the consent and re-verifies
    -- every stack against the bags and the vendor before each call.
    do
        local ns, contents = openVendor(files)
        local said = captureChat()
        local trigger = _G.FacteurVendorSellAll
        local pop = _G.FacteurVendorConfirm
        local p = panel()

        check("[15] the panel carries a SELL ALL button",
            trigger ~= nil and rawget(trigger, "__kind") == "Button",
            trigger and rawget(trigger, "__kind") or "none")
        local registered = {}
        for _, b in ipairs(rawget(trigger, "__clicks") or {}) do registered[b] = true end
        check("[15] ...that registers the left click (else the client never sends it)",
            registered["LeftButtonUp"] == true,
            table.concat(rawget(trigger, "__clicks") or {}, ","))

        -- Geometry: the control lives INSIDE the footer band, on the panel's own
        -- right inset, and the footer note's right bound is the button's box.
        local pts = rawget(trigger, "__pts") or {}
        local pa, size = pts[1] or {}, rawget(trigger, "__size") or {}
        check("[15] ...on the footer's right edge, (EDGE + PAD) in from the border",
            pa[1] == "BOTTOMRIGHT" and pa[2] == p and pa[3] == "BOTTOMRIGHT"
            and pa[4] == -(1 + 10) and pa[5] == 2,
            ("%s,%s,%s,%s,%s"):format(tostring(pa[1]), tostring(pa[2]), tostring(pa[3]),
                tostring(pa[4]), tostring(pa[5])))
        check("[15] ...no taller than the 22-unit footer band", size[2] == 18 and size[2] <= 22,
            tostring(size[2]))
        local hint, hintBound
        for _, k in ipairs(rawget(p, "__children") or {}) do
            if rawget(k, "__kind") == "FontString" and has(k:GetText(), "Click a row to sell") then
                hint = k
                -- FontStrings are not CreateFrame widgets: their points are the
                -- strict stub's own records { pt, rel, rpt, x, y }.
                for _, pt in ipairs(rawget(k, "__points") or {}) do
                    if pt.pt == "RIGHT" and pt.rel == trigger then hintBound = true end
                end
            end
        end
        local panelW = (rawget(p, "__size") or {})[1] or 0
        local avail = panelW - 2 * (1 + 10) - size[1] - 6
        check("[15] ...and the footer note is bounded by it, so it cannot run under",
            hint ~= nil and hintBound == true
            and (hint:GetStringWidth() or 0) <= avail + 0.01,
            hint and ("ink %.1f of %.1f UI"):format(hint:GetStringWidth() or 0, avail) or "no hint")

        check("[15] the confirmation exists and starts hidden",
            pop ~= nil and pop:IsShown() == false, pop and tostring(pop:IsShown()) or "none")
        check("[15] ...on the DIALOG strata above the panel's header band (+10)",
            rawget(pop, "__strata") == "DIALOG"
            and pop:GetFrameLevel() > p:GetFrameLevel() + 10,
            tostring(rawget(pop, "__strata")) .. " level " .. tostring(pop:GetFrameLevel()))
        check("[15] ...and takes mouse input, or it could never be pressed",
            rawget(pop, "__mouse") == true, tostring(rawget(pop, "__mouse")))

        -- (a) the FIRST press sells nothing and names the offer.
        local offered = pressButton(trigger)
        check("[15] the first press opens the confirmation", offered == true and pop:IsShown() == true,
            tostring(offered) .. " / " .. tostring(pop and pop:IsShown()))
        check("[15] ...and sells NOTHING (zero UseContainerItem calls)", #sells == 0, #sells)
        check("[15] ...naming the stacks and the pile's worth",
            has(confirmTexts(), "Sell 4 stacks for ~6s 90c?"), confirmTexts())
        check("[15] ...and the panel's own state says an offer is open",
            ns.VendorPanel.Info().pending == 4 and ns.VendorPanel.Info().pendingValue == 690,
            tostring(ns.VendorPanel.Info().pending))

        -- (b) cancel: zero sales, the offer gone.
        pressButton(confirmButton("CANCEL"))
        check("[15] cancel sells nothing and closes the offer",
            #sells == 0 and pop:IsShown() == false and ns.VendorPanel.Info().pending == nil,
            ("sales=%d shown=%s pending=%s"):format(#sells, tostring(pop:IsShown()),
                tostring(ns.VendorPanel.Info().pending)))
        check("[15] ...and says so", saidLine(said, "Sell all cancelled - nothing was sold.") ~= nil,
            table.concat(said, " | "))

        -- (c) confirm: one API call per verified stack, the vendor slots only.
        -- QM-215: the run is a timer chain, so the fake client has to take its
        -- frames before there is a tally to read.
        pressButton(trigger)
        local started = pressButton(confirmButton("CONFIRM"))
        local left = pump()
        check("[15] confirm starts a run and the client sells the offered stacks",
            started == true and #sells == 4 and left == 0,
            ("%d sales, %s, %d timers left"):format(#sells, tostring(started), left))
        local pickups = 0
        for _, s in ipairs(sells) do
            if s.pickup then pickups = pickups + 1 end
        end
        check("[15] ...all through UseContainerItem, never a pickup", pickups == 0, pickups)
        -- The slots SHIFT after each sale, so the sale names a different slot
        -- each time; what must hold is one well-formed call per stack offered.
        local badCall = 0
        for _, s in ipairs(sells) do
            if type(s.bag) ~= "number" or type(s.slot) ~= "number" then badCall = badCall + 1 end
        end
        check("[15] ...one well-formed call per offered stack, and no more",
            badCall == 0 and #sells == 4, ("%d calls, %d malformed"):format(#sells, badCall))
        check("[15] the non-vendor rows are untouched",
            contents[0][1] == 2589 and contents[0][2] == 1234 and contents[1][1] == 4444,
            table.concat(contents[0], ",") .. " | " .. table.concat(contents[1], ","))
        local run = ns.VendorPanel.Info().lastSellAll or {}
        check("[15] ...and the tally is what the vendor paid",
            run.sold == 4 and run.value == 690 and run.skipped == 0 and run.stopped == nil,
            ("sold=%s value=%s skipped=%s stopped=%s"):format(tostring(run.sold),
                tostring(run.value), tostring(run.skipped), tostring(run.stopped)))
        check("[15] ...and the chat line says exactly that",
            saidLine(said, "Sold 4 stacks for 6s 90c.") ~= nil, table.concat(said, " | "))
        check("[15] the confirmation closes on confirm", pop:IsShown() == false, tostring(pop:IsShown()))
        fireEvent("BAG_UPDATE")
        _G.RUN_TIMERS()
        check("[15] the panel empties after the batch", ns.VendorPanel.Info().rows == 0
            and #vendorRows() == 0, #vendorRows())

        -- The bulk run is visible in /fac debug next to the single-sale lines.
        local text = ns.Debug and ns.Debug.Build and ns.Debug.Build() or ""
        check("[15] /fac debug carries the batch tally and why it stopped",
            has(text, "sellAll: sold 4 of 4 worth 6s 90c") and has(text, "stopped=-"),
            text)
    end

    -- ================= 16 SELL ALL: a stale offer is never a to-do list
    -- The confirmation is a SNAPSHOT. Every one of these changes the world after
    -- the offer was opened; the run must notice, stop, and report the exact
    -- partial tally -- never sell what the snapshot said.
    do
        -- (a) a stack moved out of the bags after the offer.
        local ns, contents, mf = openVendor(files)
        local said = captureChat()
        pressButton(_G.FacteurVendorSellAll)
        table.remove(contents[1], 2)             -- one rag stack is gone
        pressButton(confirmButton("CONFIRM"))
        pump()
        local run = ns.VendorPanel.Info().lastSellAll or {}
        check("[16] a stack that moved is not sold (the offer said 4)", #sells == 3,
            #sells)
        check("[16] ...the tally is the honest partial",
            run.asked == 4 and run.sold == 3 and run.skipped == 1
            and run.stopped == "no stack still verifies",
            ("asked=%s sold=%s skipped=%s stopped=%s"):format(tostring(run.asked),
                tostring(run.sold), tostring(run.skipped), tostring(run.stopped)))
        check("[16] ...and the player is told both numbers",
            saidLine(said, "Sold 3 of 4 stacks") ~= nil, table.concat(said, " | "))
        check("[16] ...and the items that are not vendor rows are still there",
            contents[0][1] == 2589 and contents[0][2] == 1234 and contents[1][1] == 4444,
            table.concat(contents[0], ",") .. " | " .. table.concat(contents[1], ","))

        -- (b) an item re-judged after the offer (a keep override).
        ns = openVendor(files)
        said = captureChat()
        pressButton(_G.FacteurVendorSellAll)
        ns.Judge:SetOverride(7001, "keep")
        pressButton(confirmButton("CONFIRM"))
        pump()
        run = ns.VendorPanel.Info().lastSellAll or {}
        check("[16] a stack re-judged keep after the offer is not sold",
            #sells == 1 and run.sold == 1 and run.skipped == 3,
            ("%d sales, sold=%s"):format(#sells, tostring(run.sold)))
        check("[16] ...and the sale was the plate, not a rag",
            sells[1] and sells[1].bag == 0 and sells[1].slot == 3,
            sells[1] and (tostring(sells[1].bag) .. "/" .. tostring(sells[1].slot)))

        -- (c) the merchant closed after the offer.
        ns, contents, mf = openVendor(files)
        said = captureChat()
        pressButton(_G.FacteurVendorSellAll)
        mf.shown = false
        local completed = pressButton(confirmButton("CONFIRM"))
        pump()
        run = ns.VendorPanel.Info().lastSellAll or {}
        check("[16] a vendor closed after the offer sells nothing",
            completed == false and #sells == 0 and run.stopped == "the vendor closed",
            ("%d sales, stopped=%s"):format(#sells, tostring(run.stopped)))
        check("[16] ...and says 0 of 4, not 'done'",
            saidLine(said, "Sold 0 of 4 stacks") ~= nil, table.concat(said, " | "))

        -- (d) the tab switched to BUYBACK after the offer.
        ns, contents, mf = openVendor(files)
        said = captureChat()
        pressButton(_G.FacteurVendorSellAll)
        mf.selectedTab = 2
        completed = pressButton(confirmButton("CONFIRM"))
        run = ns.VendorPanel.Info().lastSellAll or {}
        check("[16] the buyback tab after the offer sells nothing",
            completed == false and #sells == 0 and run.stopped == "the buyback tab",
            ("%d sales, stopped=%s"):format(#sells, tostring(run.stopped)))

        -- (e) combat started after the offer.
        ns, contents, mf = openVendor(files)
        pressButton(_G.FacteurVendorSellAll)
        override("InCombatLockdown", function() return true end)
        completed = pressButton(confirmButton("CONFIRM"))
        run = ns.VendorPanel.Info().lastSellAll or {}
        check("[16] combat after the offer sells nothing",
            completed == false and #sells == 0 and run.stopped == "in combat",
            ("%d sales, stopped=%s"):format(#sells, tostring(run.stopped)))
        _G.InCombatLockdown = nil

        -- (f) the cursor picked something up after the offer.
        ns, contents, mf = openVendor(files)
        pressButton(_G.FacteurVendorSellAll)
        override("GetCursorInfo", function() return "item", nil end)
        completed = pressButton(confirmButton("CONFIRM"))
        run = ns.VendorPanel.Info().lastSellAll or {}
        check("[16] a held cursor after the offer sells nothing",
            completed == false and #sells == 0 and run.stopped == "cursor holding",
            ("%d sales, stopped=%s"):format(#sells, tostring(run.stopped)))
        _G.GetCursorInfo = nil
    end

    -- =================== 17 SELL ALL: one run per offer, and nothing to sell
    do
        -- (a) a second CONFIRM press cannot start a second run, even when the
        -- bags grew after the first one: the offer is consumed before the run
        -- and `selling` refuses anything while it is in flight (QM-215).
        local ns, contents = openVendor(files)
        pressButton(_G.FacteurVendorSellAll)
        table.insert(contents[0], 7001)          -- a fifth vendor stack appears
        local started = pressButton(confirmButton("CONFIRM"))
        local live = ns.VendorPanel.Info().selling == true
        local again = pressButton(confirmButton("CONFIRM"))
        local left = pump()
        check("[17] the first confirm starts a run and sells the four it offered",
            started == true and live and #sells == 4, ("%d sales, %d timers"):format(#sells, left))
        check("[17] a second confirm on the same popup sells nothing",
            again == false and #sells == 4 and left == 0,
            ("%d sales, returned %s"):format(#sells, tostring(again)))
        check("[17] ...and the stack it did not offer is still in the bag",
            rowFor(7001) ~= nil, #vendorRows())

        -- (b) nothing eligible: the button refuses before any confirmation.
        ns = openVendor(files, { bags = { [0] = { 2589, 1234 } } })
        local said = captureChat()
        local offered = pressButton(_G.FacteurVendorSellAll)
        check("[17] with no vendor rows the press opens no confirmation",
            offered == false and (_G.FacteurVendorConfirm == nil or _G.FacteurVendorConfirm:IsShown() == false),
            tostring(offered))
        check("[17] ...says there is nothing to sell, and sells nothing",
            #sells == 0 and saidLine(said, "Nothing to sell.") ~= nil, table.concat(said, " | "))

        -- (c) MERCHANT_CLOSED drops an open offer with the panel.
        ns = openVendor(files)
        pressButton(_G.FacteurVendorSellAll)
        check("[17] the offer is up before the vendor closes",
            _G.FacteurVendorConfirm:IsShown() == true)
        _G.MerchantFrame.shown = false
        fireEvent("MERCHANT_CLOSED")
        check("[17] MERCHANT_CLOSED takes the confirmation down with the panel",
            _G.FacteurVendorConfirm:IsShown() == false and ns.VendorPanel.Info().pending == nil,
            tostring(_G.FacteurVendorConfirm:IsShown()))
        check("[17] ...and the closed offer cannot sell afterwards",
            pressButton(confirmButton("CONFIRM")) == false and #sells == 0, #sells)
    end

    -- ============ 18 QM-215: the client that updates on its NEXT frame
    -- The player's report ("SELL ALL only sells one item at a time"). After a
    -- merchant sale C_Container.GetContainerItemInfo keeps answering the OLD
    -- stack until the next bag-update frame, so a re-read inside the call sees
    -- no change. The old loop read that as "the vendor did not take it" and
    -- stopped at one stack; this fixture IS that client.
    do
        local ns = openVendor(files, { client = "delayed" })
        local said = captureChat()
        pressButton(_G.FacteurVendorSellAll)
        local started = pressButton(confirmButton("CONFIRM"))
        local left = pump()
        local run = ns.VendorPanel.Info().lastSellAll or {}
        check("[18] the delayed client presses once and sells all 4 stacks",
            started == true and #sells == 4 and run.sold == 4,
            ("%d calls, sold=%s, stopped=%s"):format(#sells, tostring(run.sold),
                tostring(run.stopped)))
        check("[18] ...with no stop and nothing skipped (the offer was the whole pile)",
            run.stopped == nil and run.skipped == 0 and run.value == 690,
            ("stopped=%s skipped=%s value=%s"):format(tostring(run.stopped),
                tostring(run.skipped), tostring(run.value)))
        check("[18] ...one call per stack, never a duplicate on the same slot",
            #sells == 4 and run.sold == #sells, ("%d calls for %s sold"):format(#sells, tostring(run.sold)))
        check("[18] ...the bags are empty of vend rows afterwards",
            #vendorRows() == 0 and ns.VendorPanel.Info().rows == 0, #vendorRows())
        check("[18] ...the offer is closed and nothing is still running",
            _G.FacteurVendorConfirm:IsShown() == false
            and ns.VendorPanel.Info().selling == false and left == 0,
            ("shown=%s selling=%s timers=%d"):format(
                tostring(_G.FacteurVendorConfirm:IsShown()),
                tostring(ns.VendorPanel.Info().selling), left))
        check("[18] ...and the chat line reports the whole batch",
            saidLine(said, "Sold 4 stacks for 6s 90c.") ~= nil, table.concat(said, " | "))
    end

    -- ============ 19 QM-215: a client that NEVER shows the sale (the budget)
    -- A stalled client must be distinguishable from a refusal: the run credits
    -- the one call it made, NAMES the stall, and prints ONE line -- never one
    -- per poll, and never an endless chain.
    do
        local ns = openVendor(files, { client = "silent" })
        local said = captureChat()
        pressButton(_G.FacteurVendorSellAll)
        pressButton(confirmButton("CONFIRM"))
        local left = pump()
        local run = ns.VendorPanel.Info().lastSellAll or {}
        check("[19] a client that never updates stops after the first stack with the budget reason",
            run.stopped == "the bags did not update in time" and run.sold == 1 and #sells == 1,
            ("stopped=%s sold=%s calls=%d"):format(tostring(run.stopped),
                tostring(run.sold), #sells))
        check("[19] ...the tally is the honest partial",
            run.asked == 4 and run.skipped == 3 and run.value == 200,
            ("asked=%s skipped=%s value=%s"):format(tostring(run.asked),
                tostring(run.skipped), tostring(run.value)))
        local stopLines = 0
        for _, line in ipairs(said) do
            if has(line, "Stopped:") then stopLines = stopLines + 1 end
        end
        check("[19] ...and ONE chat line says it, not one per tick", stopLines == 1,
            table.concat(said, " | "))
        check("[19] ...and the /fac debug sellAll line carries the new reason",
            has(ns.Debug.Build(), "sellAll: sold 1 of 4 worth 2s 0c pending=- stopped=the bags did not update in time"),
            ns.Debug.Build())
        check("[19] ...and no ticker survives it",
            left == 0 and pendingTimers == 0 and ns.VendorPanel.Info().selling == false,
            ("%d timers, selling=%s"):format(left, tostring(ns.VendorPanel.Info().selling)))

        -- The bag it could not read still holds the stack: nothing was invented
        -- in the WORLD, only in the tally the player is told.
        check("[19] ...the stalled client's bag still shows the stack",
            rowFor(7001) ~= nil and #vendorRows() == 2, #vendorRows())
    end

    -- ============ 20 QM-215: mid-run guards, re-entrance, and the stop paths
    do
        local run, left, live

        -- (a) a second press while the run is in flight: `selling` refuses it,
        -- and no second chain exists to stack onto the first.
        local ns = openVendor(files, { client = "delayed" })
        pressButton(_G.FacteurVendorSellAll)
        pressButton(confirmButton("CONFIRM"))
        live = ns.VendorPanel.Info().selling == true
        local second = pressButton(confirmButton("CONFIRM"))
        left = pump()
        run = ns.VendorPanel.Info().lastSellAll or {}
        check("[20] a second press during the run is refused by `selling` and starts no second loop",
            live and second == false and #sells == 4 and run.sold == 4,
            ("live=%s second=%s calls=%d sold=%s"):format(tostring(live), tostring(second),
                #sells, tostring(run.sold)))
        check("[20] ...and no ticker survives the stop",
            left == 0 and pendingTimers == 0 and ns.VendorPanel.Info().selling == false,
            ("%d timers, selling=%s"):format(left, tostring(ns.VendorPanel.Info().selling)))

        -- (b) combat mid-run, while the client is still catching up.
        ns = openVendor(files, { client = "delayed" })
        pressButton(_G.FacteurVendorSellAll)
        pressButton(confirmButton("CONFIRM"))
        override("InCombatLockdown", function() return true end)
        left = pump()
        run = ns.VendorPanel.Info().lastSellAll or {}
        check("[20] combat mid-run stops with `in combat`", run.stopped == "in combat",
            tostring(run.stopped))
        check("[20] ...sells nothing after the stack already in flight",
            #sells == 1 and run.sold == 1, ("%d calls, sold=%s"):format(#sells, tostring(run.sold)))
        check("[20] ...and no ticker survives it",
            left == 0 and pendingTimers == 0 and ns.VendorPanel.Info().selling == false,
            ("%d timers, selling=%s"):format(left, tostring(ns.VendorPanel.Info().selling)))
        _G.InCombatLockdown = nil

        -- (c) MERCHANT_CLOSED while the run waits on the bags.
        ns = openVendor(files, { client = "delayed" })
        local before = #sells
        pressButton(_G.FacteurVendorSellAll)
        pressButton(confirmButton("CONFIRM"))
        _G.MerchantFrame.shown = false
        fireEvent("MERCHANT_CLOSED")
        run = ns.VendorPanel.Info().lastSellAll or {}
        check("[20] MERCHANT_CLOSED during the wait stops the run",
            run.stopped == "the vendor closed" and ns.VendorPanel.Info().selling == false,
            ("stopped=%s selling=%s"):format(tostring(run.stopped),
                tostring(ns.VendorPanel.Info().selling)))
        check("[20] ...sells nothing further", #sells == before + 1, #sells)
        left = pump()
        check("[20] ...and leaves no ticker that could sell again",
            left == 0 and pendingTimers == 0 and #sells == before + 1,
            ("%d timers, %d calls"):format(left, #sells))
        check("[20] ...the tally describes what happened",
            run.asked == 4 and run.sold == 1 and run.skipped == 3,
            ("asked=%s sold=%s skipped=%s"):format(tostring(run.asked),
                tostring(run.sold), tostring(run.skipped)))

        -- (d) the panel's own hide is the same stop (the window can go away
        -- without MERCHANT_CLOSED reaching us first).
        ns = openVendor(files, { client = "delayed" })
        pressButton(_G.FacteurVendorSellAll)
        pressButton(confirmButton("CONFIRM"))
        panel():Hide()
        run = ns.VendorPanel.Info().lastSellAll or {}
        left = pump()
        check("[20] hiding the panel stops the run too",
            run.stopped == "the vendor closed" and left == 0 and pendingTimers == 0
            and ns.VendorPanel.Info().selling == false,
            ("stopped=%s timers=%d"):format(tostring(run.stopped), left))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm019 failures: " .. failures) end
end
_G.RUN = run
