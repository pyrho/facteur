-- UI/Vendor.lua
-- QM-019: the vendor side panel. While a merchant is open, Quartermaster
-- opens a small panel beside the vendor's own window and lists ONLY what the
-- scan classifies as `vendor`: one row per item (stacks grouped, like /qm),
-- what the whole pile is worth to the vendor, and the reason it was judged.
--
-- Clicking a row sells ONE stack to the vendor.
--
-- The sale on this client: Forever 16001 has no `SellItem` global
-- (wow_api_search, flavor forever). An open merchant turns
-- C_Container.UseContainerItem(bag, slot) into a SELL -- that is the client's
-- own behaviour, and both EllesmereUIQoL (its auto-open pauses while a
-- merchant is up, "an open merchant turns UseContainerItem into a SELL") and
-- Polestar/QoL/Vendor.lua sell exactly that way on 16001. So the click calls
-- UseContainerItem, only ever from the row's OnClick, only while the vendor's
-- window is really on screen, and only for the one stack that slot holds.
--
-- Rules this file keeps:
--   * Nothing is sold without the player's click: no timer, no auto-sell, no
--     "sell everything" path.
--   * VEND rows only, by definition: a keep / quest / soulbound-upgrade item
--     is not in this list, so it can never be clicked here.
--   * One click, one stack. The slot is re-read and re-judged just before the
--     sale, so a stack that moved or was reclassified is left alone.
--   * Draws through UI/Skin.lua only (QM-013 tokens); it writes nothing to
--     another addon and nothing to SavedVariables.

local _, ns = ...

local Vendor = {}
ns.VendorPanel = Vendor

local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"

-- Colour tokens: the live skin, with Main's literal set only as a fallback if
-- UI/Skin.lua were ever absent.
local C = {
    bg        = { 0.131, 0.137, 0.146, 0.94 },
    panel     = { 0.150, 0.156, 0.165, 0.98 },
    footer    = { 0.113, 0.118, 0.125, 1.00 },
    text      = { 0.974, 0.974, 0.974, 1.00 },
    textDim   = { 0.793, 0.801, 0.813, 1.00 },
    textMuted = { 0.635, 0.646, 0.663, 1.00 },
    border    = { 1.000, 1.000, 1.000, 0.10 },
    hover     = { 1.000, 1.000, 1.000, 0.07 },
}
if ns.Skin and type(ns.Skin.T) == "table" then
    for k, v in pairs(ns.Skin.T) do C[k] = v end
end

local PANEL_W = 300
local ROW_H = 30               -- name line + the subtext line (same as /qm)
local ROW_GAP = 2
local HEAD_H = 30
local FOOT_H = 22
local LIST_MAX = 380           -- the list scrolls past this height
local PAD = 10                 -- inset of a row from the panel edge
local GAP = 8                  -- between the vendor's window and this panel
local QUEUE_DELAY = 0.25       -- BAG_UPDATE bursts collapse into one redraw
local COUNT_HEX = "|cffa2a5a9" -- the dim tone /qm uses after a name

local frame, scroll, content, titleFS, subFS, hintFS, emptyFS
local pool = {}                -- row buttons, reused
local panelH = 240
local refreshQueued = false

-- What the panel last drew, and what the last sale did. Read-only, for
-- /qm debug: a paste has to say what the panel thinks it is doing.
local state = { rows = {}, shown = false, side = nil, lastSale = nil, sold = 0 }

local function Solid(parent, layer, sublevel, col, alpha)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, math.max(-8, math.min(7, sublevel or 0)))
    t:SetTexture(WHITE8X8)
    t:SetVertexColor(col[1], col[2], col[3], alpha or col[4] or 1)
    return t
end

local function InCombat()
    local fn = rawget(_G, "InCombatLockdown")
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn)
    return ok and v and true or false
end

--- The vendor's window, as a frame (nil when the client has none).
local function Merchant()
    return rawget(_G, "MerchantFrame")
end

--- Is a vendor's window open? `strict` (asked just before a sale) also wants
--- the window actually on screen; the MERCHANT_SHOW event itself may arrive
--- before the client has shown it, so opening does not ask that.
local function VendorOpen(strict)
    local mf = Merchant()
    if type(mf) ~= "table" or type(mf.IsShown) ~= "function" then
        return strict and false or true
    end
    local ok, shown = pcall(mf.IsShown, mf)
    if not ok then return false end
    if shown ~= true then return false end
    if strict then
        -- The buyback tab is not a selling screen: the client refuses there too.
        local tab = mf.selectedTab
        if tab == 2 then return false, "buyback" end
    end
    return true
end
Vendor.VendorOpen = VendorOpen

--- A frame's rectangle in UI units, or nil when the client cannot say yet.
local function Rect(f)
    if type(f) ~= "table" then return nil end
    local l = type(f.GetLeft) == "function" and f:GetLeft() or nil
    local b = type(f.GetBottom) == "function" and f:GetBottom() or nil
    local w = type(f.GetWidth) == "function" and f:GetWidth() or nil
    local h = type(f.GetHeight) == "function" and f:GetHeight() or nil
    if type(l) ~= "number" or type(b) ~= "number"
        or type(w) ~= "number" or type(h) ~= "number" then return nil end
    return { frame = f, left = l, bottom = b, width = w, height = h,
        right = l + w, top = b + h }
end

local function Overlaps(a, b)
    if not a or not b then return false end
    return a.left < b.right and b.left < a.right
        and a.bottom < b.top and b.bottom < a.top
end

--- The screen, in the same units the frames use (UIParent's own rectangle).
local function ScreenRect()
    return Rect(rawget(_G, "UIParent"))
end

local function Money(copper)
    local n = tonumber(copper) or 0
    if ns.Prices and type(ns.Prices.Money) == "function" then
        local ok, text = pcall(ns.Prices.Money, n)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return ("%d"):format(n) .. "c"
end

-- ------------------------------------------------------------------ the list

--- Everything the scan classifies `vendor`, one row per itemID with its stacks
--- summed -- the same rows /qm draws in its Vendor section. A keep, quest or
--- soulbound-upgrade row is not here: the verdict decides, never this file.
function Vendor.Collect()
    local out, byID = {}, {}
    if type(ns.Judge) ~= "table" or type(ns.Judge.Verdicts) ~= "function" then return out end
    local ok, judged = pcall(ns.Judge.Verdicts, ns.Judge)
    if not ok or type(judged) ~= "table" then return out end
    for _, r in ipairs(judged) do
        local e = type(r) == "table" and type(r.entry) == "table" and r.entry or nil
        if e and r.verdict == "vendor" and not r.questItem and e.itemID then
            local group = byID[e.itemID]
            local count = tonumber(e.count) or 1
            if group then
                group.stacks = group.stacks + 1
                group.total = group.total + count
                group.value = group.value + (tonumber(e.sellPrice) or 0) * count
            else
                group = {
                    itemID = e.itemID, entry = e,
                    name = e.name or ("item " .. tostring(e.itemID)),
                    reason = r.reason, stacks = 1, total = count,
                    value = (tonumber(e.sellPrice) or 0) * count,
                }
                byID[e.itemID] = group
                out[#out + 1] = group
            end
        end
    end
    table.sort(out, function(a, b)
        local an, bn = tostring(a.name):lower(), tostring(b.name):lower()
        if an ~= bn then return an < bn end
        return a.itemID < b.itemID
    end)
    return out
end

-- ---------------------------------------------------------------- the drawing

local function Build()
    if frame then return frame end
    frame = CreateFrame("Frame", "QuartermasterVendorPanel", UIParent)
    frame:SetSize(PANEL_W, panelH)
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    -- The player can park the panel (the same drag Blizzard's ContainerFrame
    -- wires): the parked spot survives the rest of the session, and
    -- Vendor.Place() stops auto-anchoring once it has been dragged.
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(this)
        state.moved = true
        this:StartMoving()
    end)
    frame:SetScript("OnDragStop", function(this)
        this:StopMovingOrSizing()
    end)

    -- A dedicated header hit-area: dragging by the title band works even
    -- where row content sits below; the band ends where the scroll starts.
    local hdr = CreateFrame("Frame", nil, frame)
    hdr:SetFrameLevel(frame:GetFrameLevel() + 10)
    hdr:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    hdr:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    hdr:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, -HEAD_H)
    hdr:EnableMouse(true)
    hdr:RegisterForDrag("LeftButton")
    hdr:SetScript("OnDragStart", function()
        state.moved = true
        frame:StartMoving()
    end)
    hdr:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
    end)

    if ns.Skin then
        ns.Skin.Ground(frame, nil, C.bg)
        ns.Skin.HeaderBar(frame, HEAD_H)
        ns.Skin.AccentRule(frame, HEAD_H)
        ns.Skin.FooterBar(frame, FOOT_H)
    end

    titleFS = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    titleFS:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -10)
    titleFS:SetWordWrap(false)
    titleFS:SetNonSpaceWrap(false)
    titleFS:SetTextColor(C.text[1], C.text[2], C.text[3])

    subFS = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    subFS:SetPoint("RIGHT", frame, "RIGHT", -PAD, -10)
    subFS:SetWordWrap(false)
    subFS:SetNonSpaceWrap(false)
    subFS:SetTextColor(C.textMuted[1], C.textMuted[2], C.textMuted[3])

    scroll = CreateFrame("ScrollFrame", "QuartermasterVendorScroll", frame)
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -(HEAD_H + 1))
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, FOOT_H + 1)
    scroll:EnableMouseWheel(true)
    -- Wheel scrolling over the list: the panel is small, a long vend pile is
    -- not. Clamped to what is actually drawn.
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local view = self:GetHeight() or 0
        local range = (self:GetVerticalScrollRange() or 0)
        local at = (self:GetVerticalScroll() or 0) - (delta or 0) * (ROW_H + ROW_GAP) * 2
        if at < 0 then at = 0 end
        if range > 0 and at > range then at = range end
        if view <= 0 and range <= 0 then at = 0 end
        self:SetVerticalScroll(at)
    end)

    content = CreateFrame("Frame", "QuartermasterVendorContent", scroll)
    content:SetSize(PANEL_W - 2 * PAD, 1)
    scroll:SetScrollChild(content)

    emptyFS = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    emptyFS:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -(HEAD_H + 12))
    emptyFS:SetWidth(PANEL_W - 2 * PAD)
    emptyFS:SetJustifyH("LEFT")
    emptyFS:SetWordWrap(true)
    emptyFS:SetTextColor(C.textMuted[1], C.textMuted[2], C.textMuted[3])
    emptyFS:SetText("Nothing to sell. Every stack in your bags is judged keep, "
        .. "mail, AH or look.")
    emptyFS:Hide()

    hintFS = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hintFS:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 7)
    hintFS:SetWordWrap(false)
    hintFS:SetNonSpaceWrap(false)
    hintFS:SetTextColor(C.textMuted[1], C.textMuted[2], C.textMuted[3])
    hintFS:SetText("Click a row to sell one stack")

    return frame
end

--- One reusable row: 16px icon (quality border) | name xTOTAL | price, and the
--- reason with the stack split underneath. Clicking sells one stack.
local function RowAt(i)
    local row = pool[i]
    if row then return row end
    row = CreateFrame("Button", nil, content)
    row:SetSize(PANEL_W - 2 * PAD, ROW_H)
    row:RegisterForClicks("LeftButtonUp")

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    hl:SetVertexColor(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
    hl:SetAllPoints(row)

    row.iconBorder = Solid(row, "BORDER", 0, { 1, 1, 1, 1 })
    row.iconBorder:SetSize(18, 18)
    row.iconBorder:SetPoint("LEFT", row, "LEFT", PAD - 2, 0)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", row, "LEFT", PAD - 1, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.label = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.label:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, -4)
    row.label:SetJustifyH("LEFT")
    row.label:SetWordWrap(false)
    row.label:SetNonSpaceWrap(false)
    row.label:SetTextColor(C.text[1], C.text[2], C.text[3])

    row.value = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.value:SetPoint("TOPRIGHT", row, "TOPRIGHT", -2, -4)
    row.value:SetJustifyH("RIGHT")
    row.value:SetWordWrap(false)
    row.value:SetNonSpaceWrap(false)
    row.value:SetTextColor(C.textDim[1], C.textDim[2], C.textDim[3])

    row.hint = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.hint:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -1)
    row.hint:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row.hint:SetJustifyH("LEFT")
    row.hint:SetWordWrap(false)
    row.hint:SetNonSpaceWrap(false)
    row.hint:SetTextColor(C.textMuted[1], C.textMuted[2], C.textMuted[3])

    row:SetScript("OnEnter", function(self)
        local e = self.__entry
        if not e or not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if type(e.link) == "string" then
            GameTooltip:SetHyperlink(e.link)
        else
            GameTooltip:AddLine(tostring(self.__name or "?"), 1, 1, 1)
        end
        GameTooltip:AddLine("Click: sell one stack to this vendor",
            C.textDim[1], C.textDim[2], C.textDim[3])
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
    -- The only place the addon ever sells: the player's click, on this row.
    row:SetScript("OnMouseDown", function()
        -- Diagnostic: fires before any game logic, so a dead click is visible
        -- in /qm debug even if OnClick itself never runs.
        state.clicks = (state.clicks or 0) + 1
    end)
    row:SetScript("OnClick", function(self)
        Vendor:SellRow(self)
    end)

    pool[i] = row
    return row
end

local function QualityColor(quality)
    local q = tonumber(quality)
    if q == 2 then return { 0.118, 1.000, 0.000 } end
    if q == 3 then return { 0.000, 0.439, 0.867 } end
    if q == 4 then return { 0.639, 0.208, 0.933 } end
    if q == 5 then return { 1.000, 0.502, 0.000 } end
    return nil
end

--- Where the panel goes: beside the vendor's own window -- right if there is
--- room on screen, else left -- clamped to the screen, and moved to the other
--- side when the chosen one would sit on top of the /qm window. It never
--- overlaps the vendor's item list, because it is anchored outside its frame.
function Vendor.Place()
    if not frame then return nil end

    -- Once the player has dragged the panel somewhere, keep the parked spot:
    -- "moved" wins over the automatic side choice for the whole session.
    if state.moved then
        state.anchored = "player"
        return state.side
    end

    frame:ClearAllPoints()
    local m = Rect(Merchant())
    local screen = ScreenRect()
    if not m or not screen then
        -- No merchant rectangle to read (a reskin that hides the frame, or a
        -- client that has not laid it out yet): park it at the right edge.
        frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -4, -140)
        state.side = "RIGHT"
        state.anchored = "screen"
        return state.side
    end

    local function fits(side)
        local left
        if side == "RIGHT" then left = m.right + GAP else left = m.left - GAP - PANEL_W end
        return left >= screen.left + 2 and left + PANEL_W <= screen.right - 2
    end
    local function rect(side)
        local left
        if side == "RIGHT" then left = m.right + GAP else left = m.left - GAP - PANEL_W end
        local bottom = m.top - panelH   -- the panel tops out level with the vendor's top
        return { left = left, bottom = bottom, width = PANEL_W, height = panelH,
            right = left + PANEL_W, top = bottom + panelH }
    end

    local side = fits("RIGHT") and "RIGHT" or (fits("LEFT") and "LEFT" or "RIGHT")
    local other = (side == "RIGHT") and "LEFT" or "RIGHT"

    -- Never cover /qm when it is open: take the other side if it is free.
    local mainFrame = rawget(_G, "QuartermasterFrame")
    local main = nil
    if mainFrame and (type(mainFrame.IsShown) ~= "function" or mainFrame:IsShown()) then
        main = Rect(mainFrame)
    end
    if main and Overlaps(rect(side), main)
        and fits(other) and not Overlaps(rect(other), main) then
        side = other
    end

    if side == "RIGHT" then
        frame:SetPoint("TOPLEFT", m.frame, "TOPRIGHT", GAP, 0)
    else
        frame:SetPoint("TOPRIGHT", m.frame, "TOPLEFT", -GAP, 0)
    end
    frame:SetClampedToScreen(true)
    state.side = side
    state.anchored = "merchant"
    return side
end

--- Re-scan, then draw. The panel is display + click only: nothing here reads
--- or writes another addon, and nothing here sells.
function Vendor.Draw()
    Build()
    local list = Vendor.Collect()
    local n = #list
    state.rows = list
    state.value = 0
    for _, d in ipairs(list) do state.value = state.value + d.value end

    local shownCount = 0
    for i = 1, n do
        local d = list[i]
        local row = RowAt(i)
        row:Show()
        -- The strict stub never re-shows a hidden parent's children; on the
        -- client Show() does this for us. Same for a pooled row coming back.
        row.icon:Show()
        row.iconBorder:Show()
        row.label:Show()
        row.value:Show()
        row.hint:Show()
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * (ROW_H + ROW_GAP))
        row.__itemID = d.itemID
        row.__entry = d.entry
        row.__name = d.name
        local q = QualityColor(d.entry.quality)
        row.iconBorder:SetVertexColor(q and q[1] or 1, q and q[2] or 1, q and q[3] or 1,
            q and 1 or 0.18)
        if type(d.entry.icon) == "string" and d.entry.icon ~= "" then
            row.icon:SetTexture(d.entry.icon)
        else
            row.icon:SetTexture(tonumber(d.entry.icon) or 134400)
        end
        local count = (d.total > 1) and (" " .. COUNT_HEX .. "x" .. d.total .. "|r") or ""
        row.label:SetText(d.name .. count)
        row.value:SetText(Money(d.value))
        local split = (d.stacks > 1)
            and (("%d in %d stacks"):format(d.total, d.stacks)) or "1 stack"
        row.hint:SetText(split .. " · " .. tostring(d.reason or ""))
        if ns.Skin then ns.Skin.RowStripe(row, i) end
        shownCount = shownCount + 1
    end
    for i = n + 1, #pool do pool[i]:Hide() end

    content:SetHeight(math.max(shownCount * (ROW_H + ROW_GAP), 1))
    panelH = HEAD_H + 1 + math.min(math.max(shownCount, 1) * (ROW_H + ROW_GAP), LIST_MAX) + FOOT_H + 1
    frame:SetHeight(panelH)

    titleFS:SetText("VENDOR")
    if n > 0 then
        subFS:SetText(("%d %s · ~%s"):format(n, n == 1 and "item" or "items", Money(state.value)))
    else
        subFS:SetText("0 items")
    end
    emptyFS:SetShown(n == 0)
    Vendor.Place()
    return n
end
Vendor.Refresh = Vendor.Draw

--- BAG_UPDATE fires in bursts while selling; collapse them into one redraw.
function Vendor.QueueRefresh()
    if refreshQueued or not frame or not frame:IsShown() then return end
    refreshQueued = true
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(QUEUE_DELAY, function()
            refreshQueued = false
            if frame and frame:IsShown() then Vendor.Draw() end
        end)
    else
        refreshQueued = false
        Vendor.Draw()
    end
end

-- ------------------------------------------------------------------ the click

--- Sell exactly one stack: the first stack of this item that is STILL judged
--- `vendor` and still in its slot. Nil-safe, click-only, never in combat, never
--- without the vendor's window on screen.
function Vendor:SellRow(row)
    local itemID = type(row) == "table" and rawget(row, "__itemID") or nil
    if not itemID then
        state.lastBlock = "row lost its item id"
        return false
    end
        if InCombat() then
        state.lastBlock = "in combat"
        ns.Print("Not while in combat.")
        return false
    end
    local open, whyNot = VendorOpen(true)
    if not open then
        -- The strict probe refuses the buyback tab too; blaming a closed vendor
        -- sent every report in the wrong direction (0.19.5).
        if whyNot == "buyback" then
            state.lastBlock = "the buyback tab"
            ns.Print("Switch off the buyback tab to sell.")
        else
            state.lastBlock = "vendor probe failed"
            ns.Print("No vendor open.")
        end
        return false
    end
    -- A cursor already holding something would be swapped, not sold.
    if ns.Call("GetCursorInfo") then
        state.lastBlock = "cursor holding: " .. tostring((ns.Call("GetCursorInfo")))
        ns.Print("Your cursor is holding something. Put it down first.")
        return false
    end

    -- Judge again, now: the stack may have moved, been used, or been
    -- reclassified since the row was drawn.
    local target
    local ok, judged = pcall(ns.Judge.Verdicts, ns.Judge)
    if ok and type(judged) == "table" then
        for _, r in ipairs(judged) do
            local e = type(r.entry) == "table" and r.entry or nil
            if e and e.itemID == itemID and r.verdict == "vendor" and not r.questItem then
                local info = ns.Call({ "C_Container.GetContainerItemInfo" }, e.bag, e.slot)
                if type(info) == "table" and info.itemID == itemID then
                    target = e
                    break
                end
            end
        end
    end
    if not target then
        state.lastBlock = "no matching stack after re-judge (itemID=" .. tostring(itemID) .. ")"
        ns.Print("That stack is no longer in your bags.")
        Vendor.Draw()
        return false
    end

    -- The sale. An open merchant turns UseContainerItem into a SELL.
    local okCall, err = ns.PCall({ "C_Container.UseContainerItem", "UseContainerItem" },
        target.bag, target.slot)
    local count = tonumber(target.count) or 1
    state.lastSale = {
        itemID = itemID, name = target.name, bag = target.bag, slot = target.slot,
        count = count, worth = (tonumber(target.sellPrice) or 0) * count,
        took = okCall and true or false,
    }
    if not okCall then
        ns.Print("The vendor did not take it: " .. tostring(err))
        return false
    end
    state.sold = (state.sold or 0) + count
    state.lastBlock = nil          -- this attempt worked: no stale block to report
    -- No Draw() here: the sale fires BAG_UPDATE, whose queued refresh redraws the
    -- list. Drawing inline re-ran the whole scan a second time (0.19.5).
    return true
end

-- ------------------------------------------------------------------ the panel

--- MERCHANT_SHOW: open beside the vendor and fill with the VEND rows. Never in
--- combat (the same guard the mailbox auto-open uses).
function Vendor:Open()
    if InCombat() then return false end
    Build()
    Vendor.Draw()
    frame:Show()
    state.shown = true
    return true
end

--- MERCHANT_CLOSED: put it away. The frame is kept for the next vendor.
function Vendor:Close()
    state.shown = false
    if frame and frame:IsShown() then frame:Hide() end
    return true
end

--- Read-only, for /qm debug.
function Vendor.Info()
    return {
        shown = (frame and frame:IsShown()) and true or false,
        built = frame ~= nil,
        side = state.side,
        anchored = state.anchored,
        rows = #state.rows,
        list = state.rows,
        value = state.value or 0,
        sold = state.sold or 0,
        lastSale = state.lastSale,
        moved = state.moved and true or false,
        clicks = state.clicks or 0,
        lastBlock = state.lastBlock,
        merchantOpen = VendorOpen(false),
    }
end

Vendor.IsShown = function() return (frame and frame:IsShown()) and true or false end

-- The panel follows the vendor's window. MERCHANT_SHOW / MERCHANT_CLOSED are
-- the event pair on this client (wow_api_event_search: VENDOR_SHOW does not
-- exist on Forever); BAG_UPDATE keeps the list live while it is up, the same
-- pipeline the main window uses.
local boot = CreateFrame("Frame")
boot:RegisterEvent("MERCHANT_SHOW")
pcall(boot.RegisterEvent, boot, "MERCHANT_CLOSED")
pcall(boot.RegisterEvent, boot, "BAG_UPDATE")
boot:SetScript("OnEvent", function(_, event)
    if event == "MERCHANT_SHOW" then
        Vendor:Open()
        return
    end
    if event == "MERCHANT_CLOSED" then
        Vendor:Close()
        return
    end
    if event == "BAG_UPDATE" then Vendor.QueueRefresh() end
end)
