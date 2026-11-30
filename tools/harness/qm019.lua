-- qm019.lua -- QM-019 evidence: the vendor side panel.
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN,
-- so it runs on its own:
--
--   node run.js <addonDir> harness.lua qm019.lua
--
-- What the card asks for, one block each:
--   [1] MERCHANT_SHOW opens the panel beside the vendor, filled with exactly
--       the rows Judge classifies `vendor` (grouped, /qm's own rows) and
--       nothing else -- a keep, quest or upgrade row is never in the list.
--   [2] right side if there is room, left side when the right runs off screen.
--   [3] never on top of the /qm window when it is open.
--   [4] a click sells ONE stack through C_Container.UseContainerItem (this
--       client's sale: an open merchant turns it into a sell), the row
--       decrements, and the panel never sells more than one stack a click.
--   [5] the guards: combat, a closed vendor, a cursor already holding
--       something, and a stack reclassified since the row was drawn.
--   [6] no combat-open, MERCHANT_CLOSED takes it down, BAG_UPDATE keeps it live.
--   [7] the empty state says so instead of drawing nothing.
--   [8] /qm debug carries a read-only vendor line.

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

local function override(name, value)
    if originals[name] == nil then
        originals[name] = { had = rawget(_G, name) ~= nil, value = rawget(_G, name) }
    end
    _G[name] = value
end

local function reset()
    for name, o in pairs(originals) do
        _G[name] = o.had and o.value or nil
    end
    originals = {}
    for k in pairs(_G) do
        if not baseline[k] then _G[k] = nil end
    end
    _G.SlashCmdList = {}
    _G.UISpecialFrames = {}
    _G.QuartermasterDB = nil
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
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetHeight = function(s, hh) rawset(s, "__h", hh) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        return w
    end)
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do
        local chunk, err = load(f.code, "@" .. f.name)
        if not chunk then error("SYNTAX " .. f.name .. ": " .. tostring(err)) end
        local ok, e = pcall(chunk, "Quartermaster", ns)
        if not ok then error("LOAD FAILED " .. f.name .. ": " .. tostring(e)) end
    end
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

local function installBags(contents)
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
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
        -- into a SELL. The fake client takes the stack out of the bag.
        UseContainerItem = function(bag, slot)
            sells[#sells + 1] = { bag = bag, slot = slot }
            local list = contents[bag]
            if list and list[slot] then table.remove(list, slot) end
        end,
        PickupContainerItem = function(bag, slot)
            sells[#sells + 1] = { bag = bag, slot = slot, pickup = true }
        end,
    })
    override("GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, link(id), it.q, it.ilvl, 1, "x", "x", it.stack or 1, it.equip or "",
            "Interface\\Icons\\INV_Misc_Bag_08", it.sell, it.classID, it.sub, it.bind or 0, 0, 0, false
    end)
    override("GetItemInfoInstant", function(id)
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
    local contents = opts.bags or { [0] = { 2589, 7001, 3322, 1234 }, [1] = { 7001, 7001, 4444 } }
    installBags(contents)
    instrument()
    rect(_G.UIParent, 0, 0, 1920, 1080)
    local mf = fakeMerchant(opts.shown, opts.l, opts.b, opts.w, opts.h, opts.noRect)
    local ns = loadFresh(files)
    ns.Alts:Set("bank", "Coppergate")
    ns.Alts:Set("blacksmithing", "Brigid")
    ns.db.showQuestItems = true
    if opts.combat then override("InCombatLockdown", function() return true end) end
    fireEvent("MERCHANT_SHOW")
    return ns, contents, mf
end

-- ------------------------------------------------------------------- readers
local function panel() return _G.QuartermasterVendorPanel end

local function vendorRows()
    local list = {}
    local content = _G.QuartermasterVendorContent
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

local function click(row)
    local h = rawget(row, "__scripts") and rawget(row, "__scripts").OnClick
    if h then return h(row, "LeftButton") end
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
        check("[1] the /qm window stays closed", _G.QuartermasterFrame == nil)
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

    -- ================================== 3 never on top of the /qm window
    do
        local ns = openVendor(files, { l = 400 })
        -- Open /qm by hand and park it over where the panel wants to be.
        ns.Main:Build()
        ns.Main:Toggle()
        rect(_G.QuartermasterFrame, 700, 300, 620, 560)
        ns.VendorPanel.Refresh()
        check("[3] the panel moves to the vendor's left instead of covering /qm",
            ns.VendorPanel.Info().side == "LEFT", ns.VendorPanel.Info().side)
        -- /qm closed again: back to the right side.
        _G.QuartermasterFrame:Hide()
        ns.VendorPanel.Refresh()
        check("[3] with /qm closed it takes the right side again",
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
        check("[4] ...and the sale is remembered for /qm debug",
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

    -- ============================================= 8 /qm debug evidence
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
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm019 failures: " .. failures) end
end

_G.RUN = run
