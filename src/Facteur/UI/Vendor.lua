-- UI/Vendor.lua
-- QM-019: the vendor side panel. While a merchant is open, Facteur
-- opens a small panel beside the vendor's own window and lists ONLY what the
-- scan classifies as `vendor`: one row per item (stacks grouped, like /fac),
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
--   * Nothing is sold without the player's click: no timer, no auto-sell and no
--     unattended "sell everything" path. A bulk sale exists only as an explicit
--     two-step: SELL ALL opens a confirmation, and CONFIRM is the consent.
--     Cancel means zero sales, and the offer dies with the vendor's window.
--   * VEND rows only, by definition: a keep / quest / soulbound-upgrade item
--     is not in this list, so it can never be clicked here.
--   * One click, one stack. The slot is re-read and re-judged just before the
--     sale, so a stack that moved or was reclassified is left alone.
--   * The bulk sale never trusts the rows the confirmation was drawn from: each
--     sale re-runs the eligible pass, verifies the slot, and stops at the first
--     stack (or guard) that no longer holds -- reporting what it sold.
--   * Draws through UI/Skin.lua only (QM-013 tokens); it writes nothing to
--     another addon and nothing to SavedVariables.
--
-- QM-024 -- the "only opens on the second try" report. Two client facts:
--   * an item's data lives in the CLIENT's cache, not in the bags. On the first
--     MERCHANT_SHOW that cache is still cold: C_Item.GetItemInfo answers nil for
--     most of the bags (the player's dump: 38 of 46), so the first draw had no
--     sell prices and the panel opened with zero rows -- read as "it did not
--     open"; the second open drew a warm cache. ITEM_DATA_LOAD_RESULT (payload
--     itemID, success -- wow_api_event_search, flavor forever) is the client
--     saying an item just landed; the boot frame below coalesces those into ONE
--     rescan + redraw, for this panel and for /fac.
--   * MERCHANT_SHOW can arrive before the client has laid the merchant window
--     out, so its rectangle is nil or 0x0 for a frame or two. The panel parks at
--     the screen edge then and a bounded OnUpdate retry re-places it the moment
--     the real rectangle exists (zero counts as "not laid out yet", like nil).

local _, ns = ...

local Vendor = {}
ns.VendorPanel = Vendor

local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"

-- Colour tokens: the live skin, with Main's literal set only as a fallback if
-- UI/Skin.lua were ever absent.
local C = {
    bg        = { 0.069, 0.058, 0.047, 0.94 },   -- QM-115: the warm ground
    panel     = { 0.097, 0.086, 0.076, 1.00 },
    footer    = { 0.048, 0.041, 0.033, 1.00 },
    text      = { 0.974, 0.974, 0.974, 1.00 },
    textDim   = { 0.793, 0.801, 0.813, 1.00 },
    textMuted = { 0.635, 0.646, 0.663, 1.00 },
    border    = { 1.000, 1.000, 1.000, 0.05 },
    hover     = { 1.000, 1.000, 1.000, 0.07 },
}
if ns.Skin and type(ns.Skin.T) == "table" then
    for k, v in pairs(ns.Skin.T) do C[k] = v end
end

local PANEL_W = 300
local ROW_H = 30               -- name line + the subtext line (same as /fac)
local ROW_GAP = 2
local HEAD_H = 30
local FOOT_H = 22
local LIST_MAX = 380           -- the list scrolls past this height
local PAD = 10                 -- inset of the list from the panel edge (UI units)
local EDGE = 1                 -- the scroll's own border inset inside the panel
local GAP = 8                  -- between the vendor's window and this panel
local QUEUE_DELAY = 0.25       -- BAG_UPDATE bursts collapse into one redraw
local COUNT_HEX = "|cffa2a5a9" -- the dim tone /fac uses after a name
local SELLALL_W = 74           -- the footer's one bulk control
local SELLALL_H = 18
local CONFIRM_BTN_H = 18
local ACCENT = C.accent or { 0.345, 0.651, 1.000, 0.90 }

-- QM-078: ONE inset, one home. A row's box is EDGE + PAD from the panel's
-- border on the left and on the right, because `content` is inset by PAD inside
-- the scroll (which sits EDGE inside the panel) and a row fills `content`
-- exactly. The player's report -- "the list is missing some padding" -- was a
-- width-only pad: PANEL_W - 2 * PAD with the content still at the scroll's
-- top-left, so the left edge fell on the border (1 unit) and the right edge sat
-- 19 units in. The fix is in the POSITION; this is the only arithmetic left.
local function ListW()
    return PANEL_W - 2 * EDGE - 2 * PAD
end

--- QM-127: a row's height is CONTENT (QM-095's Main.RowBox), read at DRAW time
--- through ns.Main -- this file loads BEFORE UI/Main.lua in Facteur.toc, so
--- ns.Main does not exist at file scope. A Main without RowBox (or none at
--- all) keeps the old literal as the floor. Same five returns as Main.RowBox:
--- height, labelBox, gap, hintBox, topPad.
--- DEFINED HERE, ABOVE Build(): the scroll's OnMouseWheel closure calls
--- RowBox, and a local named below its caller is a GLOBAL (nil) at that
--- closure -- QM-120's lint pass caught exactly that shape on the AH panel.
local function RowBox()
    local Main = ns.Main
    if type(Main) == "table" and type(Main.RowBox) == "function" then
        local ok, h, label, gap, hint, topPad = pcall(Main.RowBox)
        if ok and type(h) == "number" and h > 0 and type(label) == "number"
            and type(gap) == "number" and type(hint) == "number"
            and type(topPad) == "number" then
            return h, label, gap, hint, topPad
        end
    end
    -- The old literal, and a two-line block that fits inside it (body 8 px /
    -- meta 7 px at uiScale 1: 13 + 1 + 11 with 2.5 of air on both sides).
    return ROW_H, 13, 1, 11, 2.5
end

--- QM-127: a row's geometry, applied on EVERY call -- the pool outlives a
--- uiScale change, and the height is content. The shape is Main.lua's QM-095
--- layout (QM-120 put it in UI/Auction.lua first): the two-line block hangs
--- from the row's TOP (topPad), so nothing can drop below the row, and the
--- icon and its quality border are centred on the NAME line. The vendor row
--- has no chip and no "-> toon": its value STAYS on the NAME line,
--- right-aligned (its role is the label's, so its line box is the label's and
--- its mid lands on the name line's centre), and the label's right bound is
--- the value's box so a long name cannot run under the value.
local function LayoutRow(row)
    local rowH, labelBox, lineGap, hintBox, topPad = RowBox()
    row:SetSize(ListW(), rowH)
    local nameY = rowH / 2 - topPad - labelBox / 2   -- name line centre, above the row's middle
    row.iconBorder:ClearAllPoints()
    row.iconBorder:SetPoint("LEFT", row, "LEFT", PAD - 2, nameY)
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", row, "LEFT", PAD - 1, nameY)
    row.value:ClearAllPoints()
    -- TOPRIGHT names the box's top edge: its top sits topPad below the row's
    -- top, exactly on the name line's top.
    row.value:SetPoint("TOPRIGHT", row, "TOPRIGHT", -2, -topPad)
    row.label:ClearAllPoints()
    -- 33 = the icon's column: LEFT 9 (PAD - 1) + 16 wide + 8 of air. The
    -- RIGHT bound is the value's box, 6 units of air in between.
    row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 33, -topPad)
    row.label:SetPoint("RIGHT", row.value, "LEFT", -6, 0)
    row.hint:ClearAllPoints()
    row.hint:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -lineGap)
    -- Nothing rides the hint line on this panel (no chip, no value), so the
    -- hint keeps the full row width.
    row.hint:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    return row
end

local frame, scroll, content, titleFS, subFS, hintFS, emptyFS
local sellAllBtn, confirmFrame, confirmText, confirmHint, confirmYes, confirmNo
local pool = {}                -- row buttons, reused
local panelH = 240
local refreshQueued = false
-- QM-215: the confirmed SELL ALL is a timer chain, not a loop, so the panel's
-- hide (and MERCHANT_CLOSED) has to be able to end it. Declared here because
-- Build()'s OnHide closure below needs it; assigned in the sell-all section.
local StopSellAll

-- QM-061: every string on this panel states its size in PHYSICAL pixels. The
-- template name only picks the face and its flags; the DESIGN size is the role
-- (Skin.PX), and Skin.TextPx divides it by the live uiScale. The template's own
-- 10 UI px rendered 6.4 device px at the player's 0.64 -- fractional, so the
-- client snapped the glyph quad and dropped the bottom row of the glyph.
local function FS(parent, template, role)
    local fs = ns.FontString(parent, nil, "OVERLAY", template)
    if fs and ns.Skin and type(ns.Skin.TextPx) == "function" then
        local PX = ns.Skin.PX or {}
        ns.Skin.TextPx(fs, PX[role or "body"] or 8)
    end
    return fs
end
local RETRY_TICKS = 60         -- QM-024: ~1s of frames to wait for the merchant's real rect

-- What the panel last drew, and what the last sale did. Read-only, for
-- /fac debug: a paste has to say what the panel thinks it is doing.
-- QM-186: `pending` is the offer the confirmation is showing (nil = no popup),
-- `selling` guards a re-entrant press, `lastSellAll` is what the run actually
-- did -- the numbers the chat line and the debug line both quote.
local state = { rows = {}, shown = false, side = nil, lastSale = nil, sold = 0,
    lastKeep = nil, kept = 0,
    pending = nil, selling = false, lastSellAll = nil }

local function Solid(parent, layer, sublevel, col, alpha)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, math.max(-8, math.min(7, sublevel or 0)))
    t:SetTexture(WHITE8X8)
    ns.PaintTex(t, col, alpha)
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
    -- QM-024: a frame the client has not laid out yet answers 0x0, not nil
    -- (MERCHANT_SHOW arrives before the merchant window is placed). A zero
    -- rectangle is "no geometry yet", exactly like nil: anchoring a 300px panel
    -- to it drops the panel in the screen's bottom-left corner instead of beside
    -- the vendor, which the player reports as "it did not open".
    if w <= 0 or h <= 0 then return nil end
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

--- QM-183: a set item is never staged for sale here. The verdict already
--- answers `equip`, so this can only fire for a row judged before the item
--- joined a set (a stale row keeps its old verdict until the next scan) -- and
--- that is exactly the row that would otherwise be sold by mistake.
local function SetItem(itemID)
    local equip = ns.Equip
    if type(equip) ~= "table" or type(equip.IsSetItem) ~= "function" then return false end
    local ok, yes = pcall(equip.IsSetItem, itemID)
    return ok and yes == true
end

--- Everything the scan classifies `vendor`, one row per itemID with its stacks
--- summed -- the same rows /fac draws in its Vendor section. A keep, quest or
--- soulbound-upgrade row is not here: the verdict decides, never this file.
function Vendor.Collect()
    local out, byID = {}, {}
    if type(ns.Judge) ~= "table" or type(ns.Judge.Verdicts) ~= "function" then return out end
    local ok, judged = pcall(ns.Judge.Verdicts, ns.Judge)
    if not ok or type(judged) ~= "table" then return out end
    for _, r in ipairs(judged) do
        local e = type(r) == "table" and type(r.entry) == "table" and r.entry or nil
        if e and r.verdict == "vendor" and not r.questItem and e.itemID
            and not SetItem(e.itemID) then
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

-- ------------------------------------------------- QM-186: the bulk sale list

--- Every bag slot the panel may sell RIGHT NOW: one record per SLOT, never one
--- per display row -- Collect groups the stacks of one item into a single row,
--- and a grouped row is a summary, not a sale unit. The list is read fresh on
--- every call: the confirmation's offer is a snapshot, the sale never is.
--- Same eligibility as Collect (vendor verdict, not quest, not an equipment
--- set), plus one more fact: the slot must still HOLD the item.
function Vendor.Stacks()
    local out = {}
    if type(ns.Judge) ~= "table" or type(ns.Judge.Verdicts) ~= "function" then return out end
    local ok, judged = pcall(ns.Judge.Verdicts, ns.Judge)
    if not ok or type(judged) ~= "table" then return out end
    for _, r in ipairs(judged) do
        local e = type(r) == "table" and type(r.entry) == "table" and r.entry or nil
        if e and r.verdict == "vendor" and not r.questItem and e.itemID
            and not SetItem(e.itemID)
            and type(e.bag) == "number" and type(e.slot) == "number" then
            local info = ns.Call({ "C_Container.GetContainerItemInfo" }, e.bag, e.slot)
            if type(info) == "table" and info.itemID == e.itemID then
                out[#out + 1] = {
                    bag = e.bag, slot = e.slot, itemID = e.itemID,
                    name = e.name, count = tonumber(e.count) or 1,
                    sellPrice = tonumber(e.sellPrice) or 0,
                }
            end
        end
    end
    return out
end

--- What a sell-all would do, without doing any of it: the stacks it would sell
--- (one per slot) and what the pile pays. The confirmation quotes both.
function Vendor.Preview()
    local stacks = Vendor.Stacks()
    local value = 0
    for _, s in ipairs(stacks) do value = value + s.sellPrice * s.count end
    return stacks, value
end

-- ---------------------------------------------------------------- the drawing

-- ------------------------------------------------- QM-186: the two controls

--- One small control: a ground, the house hairline, a centred label. `accent`
--- paints the border with the live accent -- the primary action's job on this
--- panel (SELL ALL, and the confirmation's yes).
local function MakeButton(parent, name, label, width, height, accent, onClick)
    local b = CreateFrame("Button", name, parent)
    b:SetSize(width, height)
    local bg = Solid(b, "BACKGROUND", -4, C.panel)
    bg:SetAllPoints(b)
    if ns.Skin and type(ns.Skin.Border) == "function" then
        -- No px argument: Skin.Border asks Skin.Px for the nearest DEVICE pixel,
        -- so the hairline is one physical pixel at the player's 0.64 too (a
        -- literal 1 UI unit is 1.56 device px and rasterises as 1/2 alternating).
        ns.Skin.Border(b, accent and ACCENT or C.border)
    end
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    ns.PaintTex(hl, C.hover)
    hl:SetAllPoints(b)
    local fs = FS(b, "GameFontNormalSmall", "body")
    fs:SetPoint("CENTER", b, "CENTER", 0, 0)
    fs:SetJustifyH("CENTER")
    fs:SetWordWrap(false)
    fs:SetNonSpaceWrap(false)
    ns.PaintText(fs, accent and C.text or C.textDim)
    fs:SetText(label)
    b.label = fs
    -- The client only delivers an OnClick for a button that registered it.
    b:RegisterForClicks("LeftButtonUp")
    b:SetScript("OnClick", function(self, button)
        if button == "RightButton" then return false end
        if onClick then return onClick(self) end
        return false
    end)
    return b
end

--- QM-186: the confirmation. A child of the panel, on the DIALOG strata one
--- level above the panel's own header hit-area (which sits at level + 10), so
--- nothing of the panel can eat its clicks. It starts hidden; the panel's
--- OnHide puts it away, so an offer can never outlive its vendor.
local function BuildConfirm()
    if confirmFrame then return confirmFrame end
    local W = PANEL_W - 2 * PAD
    confirmFrame = CreateFrame("Frame", "FacteurVendorConfirm", frame)
    confirmFrame:SetFrameStrata("DIALOG")
    confirmFrame:SetFrameLevel(frame:GetFrameLevel() + 20)
    confirmFrame:EnableMouse(true)
    if ns.Skin and type(ns.Skin.Popup) == "function" then ns.Skin.Popup(confirmFrame) end

    confirmText = FS(confirmFrame, "GameFontNormalSmall", "body")
    confirmText:SetPoint("TOPLEFT", confirmFrame, "TOPLEFT", PAD, -PAD)
    confirmText:SetWidth(W - 2 * PAD)
    confirmText:SetJustifyH("LEFT")
    confirmText:SetWordWrap(true)
    confirmText:SetNonSpaceWrap(false)
    ns.PaintText(confirmText, C.text)
    confirmText:SetText("Sell these stacks?")

    confirmHint = FS(confirmFrame, "GameFontNormalSmall", "meta")
    confirmHint:SetPoint("TOPLEFT", confirmText, "BOTTOMLEFT", 0, -4)
    confirmHint:SetWidth(W - 2 * PAD)
    confirmHint:SetJustifyH("LEFT")
    confirmHint:SetWordWrap(true)
    confirmHint:SetNonSpaceWrap(false)
    ns.PaintText(confirmHint, C.textMuted)
    confirmHint:SetText("Only the rows listed here. Cancel sells nothing.")

    -- The band's height comes from its two strings, never from a literal.
    local textH, hintH = 12, 10
    if ns.Skin and type(ns.Skin.TextBox) == "function" then
        textH = ns.Skin.TextBox(confirmText, 8)
        hintH = ns.Skin.TextBox(confirmHint, 7)
    end
    confirmFrame:SetSize(W, PAD + textH + 4 + hintH + 8 + CONFIRM_BTN_H + PAD)
    confirmFrame:SetPoint("CENTER", frame, "CENTER", 0, 0)

    confirmNo = MakeButton(confirmFrame, "FacteurVendorConfirmNo", "CANCEL", 70, CONFIRM_BTN_H, false, function()
        return Vendor:CancelSellAll()
    end)
    confirmNo:SetPoint("BOTTOMLEFT", confirmFrame, "BOTTOMLEFT", PAD, PAD)
    confirmYes = MakeButton(confirmFrame, "FacteurVendorConfirmYes", "CONFIRM", 86, CONFIRM_BTN_H, true, function()
        return Vendor:ConfirmSellAll()
    end)
    confirmYes:SetPoint("BOTTOMRIGHT", confirmFrame, "BOTTOMRIGHT", -PAD, PAD)
    confirmFrame:Hide()
    return confirmFrame
end

--- Show the confirmation and every part of it. The strict stub never re-shows
--- a hidden parent's children; on the client the frame's children follow it.
local function ShowConfirm()
    if not confirmFrame then return false end
    confirmFrame:Show()
    for _, w in ipairs({ confirmText, confirmHint, confirmYes, confirmNo }) do
        if w and type(w.Show) == "function" then w:Show() end
    end
    for _, b in ipairs({ confirmYes, confirmNo }) do
        local lab = b and rawget(b, "label") or nil
        if lab and type(lab.Show) == "function" then lab:Show() end
    end
    return true
end

--- QM-198: the same parking rule the AH panel got in QM-139 -- anchor on the
--- corner NEAREST the screen edge the drag ended against, so a wider draw grows
--- INWARD -- plus the save, both from ONE helper (ns.PanelPos, Core). The
--- vendor had no corner rule before this; this is the equivalent single-anchor
--- save the card asked for, keyed by this panel's own id.
local function ParkCorner(f)
    local pos = ns.PanelPos
    if type(pos) == "table" and type(pos.Park) == "function" then
        return pos.Park("vendor", f)
    end
    return nil
end

--- QM-198: open where the player parked this panel, if the save says. A missing
--- or unusable entry is a normal answer -- auto-placement -- with the reason
--- named in /fac debug.
local function RestorePos()
    if state.moved then return false end   -- this session's own park wins
    local pos = ns.PanelPos
    if type(pos) ~= "table" or type(pos.Restore) ~= "function" then
        state.posWhy = "no position module"
        return false
    end
    local ok, recOrWhy = pos.Restore("vendor", frame)
    if not ok then
        state.posWhy = tostring(recOrWhy or "unknown")
        return false
    end
    state.moved = true
    state.posFrom = "saved"
    state.anchored = "saved"
    state.posWhy = nil
    state.side = (type(recOrWhy) == "table" and type(recOrWhy.point) == "string"
        and recOrWhy.point:find("RIGHT")) and "RIGHT" or "LEFT"
    return true
end

local function Build()
    if frame then return frame end
    frame = CreateFrame("Frame", "FacteurVendorPanel", UIParent)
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
        state.posFrom = "player"     -- QM-198: the drag owns the spot now
        state.anchored = "player"    -- ...and the dump says so before the next draw
        this:StartMoving()
    end)
    frame:SetScript("OnDragStop", function(this)
        this:StopMovingOrSizing()
        ParkCorner(this)          -- QM-198: nearest corner + remember it
    end)
    -- QM-243: the panel fades with the window -- ONE value (ns.Fade), so a panel
    -- standing beside a 60 % window can never draw at 100 %.
    if ns.Fade and type(ns.Fade.Watch) == "function" then ns.Fade.Watch(frame) end
    -- QM-186: hiding the panel puts the confirmation away with it, and an offer
    -- cannot survive its vendor (MERCHANT_CLOSED calls Close(), which hides the
    -- frame). Registered on the window alone: UISpecialFrames hides every shown
    -- entry, so the popup must never be registered on its own.
    frame:SetScript("OnHide", function()
        state.shown = false
        state.pending = nil
        if confirmFrame and confirmFrame:IsShown() then confirmFrame:Hide() end
        -- QM-215: a timer chain outliving its window would keep selling into
        -- the next vendor. A hidden panel stops the run like MERCHANT_CLOSED.
        if StopSellAll then StopSellAll("the vendor closed") end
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
        state.posFrom = "player"     -- QM-198: the drag owns the spot now
        state.anchored = "player"    -- ...and the dump says so before the next draw
        frame:StartMoving()
    end)
    hdr:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        ParkCorner(frame)         -- QM-198: same corner rule as the body drag
    end)

    if ns.Skin then
        ns.Skin.Ground(frame, nil, C.bg)
        ns.Skin.HeaderBar(frame, HEAD_H)
        ns.Skin.AccentRule(frame, HEAD_H)
        ns.Skin.FooterBar(frame, FOOT_H)
    end

    titleFS = FS(frame, "GameFontNormalSmall", "header")
    titleFS:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -10)
    titleFS:SetWordWrap(false)
    titleFS:SetNonSpaceWrap(false)
    ns.PaintText(titleFS, C.text)

    subFS = FS(frame, "GameFontNormalSmall", "meta")
    -- QM-127: RIGHT anchors the frame's vertical MIDDLE, so the count sat in
    -- the middle of the LIST (on the last row). The header band is 0..-HEAD_H;
    -- titleFS beside it hangs from TOPLEFT -10.
    subFS:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -10)
    subFS:SetWordWrap(false)
    subFS:SetNonSpaceWrap(false)
    ns.PaintText(subFS, C.textMuted)

    scroll = CreateFrame("ScrollFrame", "FacteurVendorScroll", frame)
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", EDGE, -(HEAD_H + EDGE))
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -EDGE, FOOT_H + EDGE)
    scroll:EnableMouseWheel(true)
    -- Wheel scrolling over the list: the panel is small, a long vend pile is
    -- not. Clamped to what is actually drawn.
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local view = self:GetHeight() or 0
        local range = (self:GetVerticalScrollRange() or 0)
        local rowH = RowBox()      -- QM-127: the step is the content height, read at scroll time
        local at = (self:GetVerticalScroll() or 0) - (delta or 0) * (rowH + ROW_GAP) * 2
        if at < 0 then at = 0 end
        if range > 0 and at > range then at = range end
        if view <= 0 and range <= 0 then at = 0 end
        self:SetVerticalScroll(at)
    end)

    content = CreateFrame("Frame", "FacteurVendorContent", scroll)
    -- QM-078: the padding is the POSITION here, not just the width. PAD inside
    -- the scroll on all four sides; the rows then anchor at this frame's own
    -- top-left with 0, so the inset has exactly one home. The width is the row
    -- box's width (ListW): the panel, minus the scroll's EDGE on both sides,
    -- minus PAD on both sides -- which is why the right inset now equals the
    -- left one instead of carrying the whole 20 in the width.
    content:SetPoint("TOPLEFT", scroll, "TOPLEFT", PAD, -PAD)
    content:SetSize(ListW(), 1)
    scroll:SetScrollChild(content)

    emptyFS = FS(frame, "GameFontNormalSmall", "meta")
    -- QM-078: the empty state sits where the LIST sits -- the same EDGE + PAD
    -- from the panel border as a row box, and the same top offset as row one
    -- (the scroll's top less PAD), so it no longer reads as flush to the border.
    emptyFS:SetPoint("TOPLEFT", frame, "TOPLEFT", EDGE + PAD, -(HEAD_H + EDGE + PAD))
    emptyFS:SetWidth(ListW())
    emptyFS:SetJustifyH("LEFT")
    emptyFS:SetWordWrap(true)
    ns.PaintText(emptyFS, C.textMuted)
    emptyFS:SetText("Nothing to sell. Every stack in your bags is judged keep, "
        .. "mail, AH or look.")
    emptyFS:Hide()

    -- QM-186: the panel's ONE bulk control, on the footer's right edge. It never
    -- sells on this press -- it freezes what it would sell and asks.
    sellAllBtn = MakeButton(frame, "FacteurVendorSellAll", "SELL ALL", SELLALL_W, SELLALL_H, true, function()
        return Vendor:OfferSellAll()
    end)
    sellAllBtn:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(EDGE + PAD), 2)
    sellAllBtn:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Sell all vendor stacks", ns.Shade(C.text))
        GameTooltip:AddLine("Opens a confirmation first - nothing is sold until you confirm.",
            ns.Shade(C.textDim))
        GameTooltip:Show()
    end)
    sellAllBtn:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)

    hintFS = FS(frame, "GameFontNormalSmall", "meta")
    -- QM-078: same left inset as the rows (EDGE + PAD), so the footer note lines
    -- up with the list instead of sitting PAD from the panel border. QM-186: its
    -- right bound is the button's box, so the note can never run under it.
    hintFS:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", EDGE + PAD, 7)
    hintFS:SetPoint("RIGHT", sellAllBtn, "LEFT", -6, 0)
    hintFS:SetWordWrap(false)
    hintFS:SetNonSpaceWrap(false)
    ns.PaintText(hintFS, C.textMuted)
    hintFS:SetText("Click a row to sell one stack")

    BuildConfirm()
    return frame
end

--- One reusable row: 16px icon (quality border) | name xTOTAL | price, and the
--- reason with the stack split underneath. Clicking sells one stack.
local function RowAt(i)
    local row = pool[i]
    if row then return row end
    row = CreateFrame("Button", nil, content)
    -- QM-078: a row fills `content` exactly, so its left and right inset are the
    -- same number (EDGE + PAD from the panel border). The wash, the quality
    -- border and the icon below all sit inside this box and move with it.
    -- QM-127: sized AND anchored by LayoutRow on every draw -- the height is
    -- content (Main.RowBox), not the old literal 30.
    -- QM-025: right-click keeps the item (writes the player's override). The
    -- client only delivers an OnClick for a button registered here, so both
    -- entries are the feature: drop "RightButtonUp" and the click never arrives.
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    ns.PaintTex(hl, C.hover)
    hl:SetAllPoints(row)

    -- QM-127: icon, border, label, value and hint are ANCHORED by LayoutRow on
    -- every draw (the pool outlives a scale change); only their sizes, flags
    -- and colours are fixed here.
    row.iconBorder = Solid(row, "BORDER", 0, { 1, 1, 1, 1 })
    row.iconBorder:SetSize(18, 18)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.label = FS(row, "GameFontNormalSmall", "body")
    row.label:SetJustifyH("LEFT")
    row.label:SetWordWrap(false)
    row.label:SetNonSpaceWrap(false)
    ns.PaintText(row.label, C.text)

    row.value = FS(row, "GameFontNormalSmall", "body")
    row.value:SetJustifyH("RIGHT")
    row.value:SetWordWrap(false)
    row.value:SetNonSpaceWrap(false)
    ns.PaintText(row.value, C.textDim)

    row.hint = FS(row, "GameFontNormalSmall", "meta")
    row.hint:SetJustifyH("LEFT")
    row.hint:SetWordWrap(false)
    row.hint:SetNonSpaceWrap(false)
    ns.PaintText(row.hint, C.textMuted)

    row:SetScript("OnEnter", function(self)
        local e = self.__entry
        if not e or not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if type(e.link) == "string" then
            GameTooltip:SetHyperlink(e.link)
        else
            GameTooltip:AddLine(tostring(self.__name or "?"), 1, 1, 1)
        end
        -- QM-025: the right-click is the fast undo of an automatic verdict.
        GameTooltip:AddLine("Click: sell one stack",
            ns.Shade(C.textDim))
        GameTooltip:AddLine("Right-click: keep it (stop offering it here)",
            ns.Shade(C.textDim))
        -- Keeping writes SavedVariables only: no client call, so it is the one
        -- row action that works mid-fight.
        GameTooltip:AddLine("Works in combat (it never touches the vendor)",
            ns.Shade(C.textMuted))
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
    -- The only place the addon ever sells: the player's click, on this row.
    row:SetScript("OnMouseDown", function()
        -- Diagnostic: fires before any game logic, so a dead click is visible
        -- in /fac debug even if OnClick itself never runs. Both buttons count.
        state.clicks = (state.clicks or 0) + 1
    end)
    -- QM-025: the button decides. Right = keep (a player override, SavedVariables
    -- only), left = sell one stack, exactly as before. Anything that is not a
    -- right-click keeps the old behaviour, so a nil button cannot switch paths.
    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            return Vendor:KeepRow(self)
        end
        return Vendor:SellRow(self)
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

--- Where the panel goes, right now: beside the vendor's own window -- right if
--- there is room on screen, else left -- clamped to the screen, and moved to the
--- other side when the chosen one would sit on top of the /fac window. It never
--- overlaps the vendor's item list, because it is anchored outside its frame.
--- Idempotent and cheap: Draw() calls it, and so does the retry tick.
local function PlaceNow()
    if not frame then return nil end

    -- Once the player has dragged the panel somewhere (or a /reload restored
    -- where he parked it), keep the parked spot: "moved" wins over the automatic
    -- side choice for the whole session. QM-198: the word says which it was.
    if state.moved then
        state.anchored = (state.posFrom == "saved") and "saved" or "player"
        return state.side
    end

    -- QM-198: a remembered spot wins over auto-placement.
    if RestorePos() then return state.side end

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

    -- Never cover /fac when it is open: take the other side if it is free.
    local mainFrame = rawget(_G, "FacteurFrame")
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

-- QM-024: the retry. MERCHANT_SHOW can beat the client's layout of the merchant
-- window, so PlaceNow() parks the panel at the screen edge and this loop asks
-- again on every frame -- stopping the moment it anchors to the merchant, the
-- moment the player drags it, or after RETRY_TICKS (~1s), whichever comes first.
-- Bounded on purpose: a client that never hands over a rectangle (a reskin that
-- hides the merchant frame) must settle, not spin.
local retryTicks = nil         -- nil = no retry armed

local function StopRetry()
    retryTicks = nil
    if frame and type(frame.SetScript) == "function" then frame:SetScript("OnUpdate", nil) end
end

local function RetryTick()
    if not frame then return StopRetry() end
    retryTicks = (retryTicks or 0) - 1
    PlaceNow()
    if state.anchored ~= "screen" or (retryTicks or 0) <= 0 then StopRetry() end
end

local function ArmRetry()
    if retryTicks ~= nil or not frame then return end
    retryTicks = RETRY_TICKS
    frame:SetScript("OnUpdate", RetryTick)
end

--- Place the panel, and keep trying while it sits on the fallback spot.
function Vendor.Place()
    local side = PlaceNow()
    if state.anchored == "screen" and not state.moved then ArmRetry() end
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

    local rowH = RowBox()          -- QM-127: content-derived height, once per draw
    local shownCount = 0
    for i = 1, n do
        local d = list[i]
        local row = RowAt(i)
        LayoutRow(row)             -- QM-127: geometry on every draw (the pool outlives a scale change)
        row:Show()
        -- The strict stub never re-shows a hidden parent's children; on the
        -- client Show() does this for us. Same for a pooled row coming back.
        row.icon:Show()
        row.iconBorder:Show()
        row.label:Show()
        row.value:Show()
        row.hint:Show()
        row:ClearAllPoints()
        -- QM-078: 0 from `content`'s top-left: the PAD above the first row is
        -- content's own offset inside the scroll, so it is not repeated here.
        -- QM-127: the pitch is the content height, not the old literal.
        row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * (rowH + ROW_GAP))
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

    -- QM-078: the window height carries the list's pads too. The scroll's
    -- viewport is panelH - HEAD_H - FOOT_H - 2 * EDGE and the content's own
    -- footprint is PAD + blocks + PAD, so a short list must reserve both pads --
    -- otherwise it arrives with an 8-unit scroll range and the first row can be
    -- dragged up under the divider. LIST_MAX still caps the visible window.
    local blocks = 0
    if shownCount > 0 then
        blocks = shownCount * rowH + (shownCount - 1) * ROW_GAP   -- QM-127: content height
    end
    local viewH = math.min(math.max(blocks, rowH), LIST_MAX)
    content:SetHeight(math.max(blocks + PAD, 1))
    panelH = HEAD_H + FOOT_H + 2 * EDGE + 2 * PAD + viewH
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

-- ------------------------------------------------------- the item cache (QM-024)

-- The bags carry ids; the client's item CACHE carries names, prices, quality.
-- MERCHANT_SHOW arrives while that cache is cold (C_Item.GetItemInfo answers nil
-- for most stacks), so the first draw cannot classify them and the panel opens
-- with zero rows. ITEM_DATA_LOAD_RESULT(itemID, success) is the client saying an
-- item just landed: coalesce the burst into ONE rescan + redraw.
local CACHE_DELAY = 0.2        -- one rescan per cache-fill burst, not per item
local cacheQueued = false
local cacheHits, cacheScans = 0, 0

local function CacheRun()
    cacheQueued = false
    cacheScans = cacheScans + 1
    if frame and frame:IsShown() then Vendor.Draw() end
    local Main = ns.Main
    -- Main.Refresh re-scans and redraws only when its own window is up, so a
    -- cold cache settles in /fac without a second open and without a cost when
    -- the window is closed.
    if type(Main) == "table" and type(Main.Refresh) == "function" then Main.Refresh() end
end

--- An item just became readable. Debounced: a burst costs one rescan.
function Vendor.ItemLoaded(itemID, success)
    if success == false then return false end   -- a failed load is not a warm cache
    cacheHits = cacheHits + 1
    if cacheQueued then return false end
    cacheQueued = true
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(CACHE_DELAY, CacheRun)
    else
        CacheRun()
    end
    return true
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

-- ------------------------------------------------- QM-186: the confirmed batch

--- Put the confirmation away without selling anything. Safe to call twice; the
--- offer is dropped either way, so Cancel can never be followed by a stale yes.
function Vendor.HideConfirm()
    if confirmFrame and confirmFrame:IsShown() then confirmFrame:Hide() end
    return true
end

--- The FIRST press on SELL ALL: it never sells. It freezes what it would sell
--- RIGHT NOW (stack count and the pile's worth), shows the confirmation, and
--- waits for the player. An impossible run (combat, no vendor, buyback tab, a
--- held cursor) is refused here, before anything is offered.
function Vendor:OfferSellAll()
    Build()
    if state.selling then return false end
    if InCombat() then
        state.lastBlock = "in combat (sell all)"
        ns.Print("Not while in combat.")
        return false
    end
    local open, whyNot = VendorOpen(true)
    if not open then
        if whyNot == "buyback" then
            state.lastBlock = "the buyback tab (sell all)"
            ns.Print("Switch off the buyback tab to sell.")
        else
            state.lastBlock = "vendor probe failed (sell all)"
            ns.Print("No vendor open.")
        end
        return false
    end
    if ns.Call("GetCursorInfo") then
        state.lastBlock = "cursor holding (sell all)"
        ns.Print("Your cursor is holding something. Put it down first.")
        return false
    end
    local stacks, value = Vendor.Preview()
    if #stacks == 0 then
        state.lastBlock = "nothing to sell (sell all)"
        ns.Print("Nothing to sell.")
        Vendor.HideConfirm()
        return false
    end
    -- The OFFER: a snapshot, and only an offer. It carries the numbers so the
    -- confirmation says what the player is agreeing to; the sale below never
    -- reads it back as a to-do list.
    state.pending = { count = #stacks, value = value,
        at = (type(time) == "function") and time() or true }
    state.lastBlock = nil
    confirmText:SetText(("Sell %d %s for ~%s?"):format(#stacks,
        #stacks == 1 and "stack" or "stacks", Money(value)))
    ShowConfirm()
    return true
end

--- The CANCEL press: the offer is dropped and nothing is sold. Zero client
--- calls, by construction.
function Vendor:CancelSellAll()
    state.pending = nil
    Vendor.HideConfirm()
    state.lastBlock = nil
    ns.Print("Sell all cancelled - nothing was sold.")
    return true
end

-- ------------------------------------------- QM-215: the confirmed batch
-- The batch is a STATE MACHINE, not a loop. One step = one stack: the guards
-- re-run, the slot is re-verified, ONE UseContainerItem is called -- and then
-- the CLIENT is given time to show the sale. After a merchant sale the bags keep
-- answering the OLD stack until the next bag-update frame, so the old
-- synchronous re-read concluded "the vendor did not take it" and stopped after
-- one stack (the player's report: "SELL ALL only sells one item at a time").
-- The chain follows the mail fill's shape (C_Timer.After + a token checked at
-- the top of every callback, never an OnUpdate frame). At most ONE callback is
-- ever pending, and a stop clears the token FIRST, so a queued callback can
-- never restart the run and a second press cannot stack a second chain.
local SELL_STEP = 0.05      -- one poll of the client's own bags
local SELL_POLLS = 40       -- x 0.05 = ~2s; exhausted means the CLIENT stalled
local sellRun = nil         -- the run in flight (nil = idle): the chain's token

--- The eligible pile's units. The progress test is the whole pile, not this
--- slot: when a sold stack's slot is refilled by its neighbour the ITEM is the
--- same and the count can be the same, only the pile got smaller.
local function PileUnits(list)
    local n = 0
    for _, s in ipairs(list) do n = n + (tonumber(s.count) or 0) end
    return n
end

--- One sale call is made; the bags never showed it. Credit it -- the client was
--- asked and a merchant takes the stack (a genuine refusal comes back through
--- the status bar, which reads 0 and names the reason).
local function Settle(run)
    local u = run.unsettled
    if not u then return end
    run.unsettled = nil
    run.sold = run.sold + 1
    run.value = run.value + u.sellPrice * u.count
end

--- End the run and say exactly what happened. Idempotent: the token is cleared
--- first, so a stop can never run twice or be restarted by a queued callback.
local function SellFinish(run, stopped)
    if sellRun ~= run then return false end
    sellRun = nil
    state.selling = false
    Settle(run)                       -- a call still in flight was still made
    run.stopped = stopped
    if stopped then run.skipped = run.asked - run.sold end
    state.lastSellAll = run
    state.sold = (state.sold or 0) + run.sold
    if run.sold > 0 then state.lastBlock = nil end
    Vendor.HideConfirm()
    -- Exactly what happened, including a partial run and WHY it stopped.
    if stopped then
        ns.Print(("Sold %d of %d stacks (%s). Stopped: %s."):format(
            run.sold, run.asked, Money(run.value), stopped))
    else
        ns.Print(("Sold %d %s for %s."):format(run.sold,
            run.sold == 1 and "stack" or "stacks", Money(run.value)))
    end
    return true
end

--- MERCHANT_CLOSED / the panel's hide / any external stop: drop the chain.
StopSellAll = function(why)
    if not sellRun then return false end
    return SellFinish(sellRun, why or "the vendor closed")
end

local SellStep, SellWait

--- The client was asked to sell: WAIT for it to show that it did. The first
--- sample is taken at once (a synchronous client costs no latency), and a
--- stale answer only means "poll again" -- never "the vendor refused". The
--- budget is what separates a client stall from a refusal.
SellWait = function(run, before, waited)
    if sellRun ~= run then return end
    -- Combat can start while the bags are catching up: stop before asking again.
    if InCombat() then return SellFinish(run, "in combat") end
    if PileUnits(Vendor.Stacks()) < before then
        Settle(run)
        -- Next stack on the next frame, not on this call stack: the chain stays
        -- flat however many stacks the offer holds.
        C_Timer.After(0, function() SellStep(run) end)
        return
    end
    waited = waited + 1
    if waited >= SELL_POLLS then
        -- Exhausted: the client never showed the sale. Credit the one call that
        -- was made -- the bags are the thing that could not be read -- and NAME
        -- the stall, so it reads differently from a vendor refusal.
        Settle(run)
        return SellFinish(run, "the bags did not update in time")
    end
    C_Timer.After(SELL_STEP, function() SellWait(run, before, waited) end)
end

--- One stack per step: every guard and the slot itself are re-checked, exactly
--- as the old loop did -- only the verification of the SALE is now the wait.
SellStep = function(run)
    if sellRun ~= run then return end
    if run.sold >= run.asked then return SellFinish(run, nil) end
    run.steps = (run.steps or 0) + 1
    if run.steps > run.asked + 1 then
        return SellFinish(run, "the bags stopped changing")
    end
    if InCombat() then return SellFinish(run, "in combat") end
    local open, whyNot = VendorOpen(true)
    if not open then
        return SellFinish(run, (whyNot == "buyback") and "the buyback tab" or "the vendor closed")
    end
    if ns.Call("GetCursorInfo") then return SellFinish(run, "cursor holding") end
    local stacks = Vendor.Stacks()
    local target = stacks[1]
    if not target then return SellFinish(run, "no stack still verifies") end
    -- The target has to still be the stack the scan named: same item AND the
    -- same count, or this is a different stack wearing the same slot.
    local info = ns.Call({ "C_Container.GetContainerItemInfo" }, target.bag, target.slot)
    if type(info) ~= "table" or info.itemID ~= target.itemID
        or tonumber(info.stackCount) ~= target.count then
        return SellFinish(run, "a stack moved")
    end
    local before = PileUnits(stacks)
    local okCall, err = ns.PCall({ "C_Container.UseContainerItem", "UseContainerItem" },
        target.bag, target.slot)
    if not okCall then
        return SellFinish(run, "the vendor did not take it: " .. tostring(err))
    end
    run.unsettled = { sellPrice = target.sellPrice, count = target.count }
    SellWait(run, before, 0)
end

--- The CONFIRM press: sell what is eligible NOW, one verified stack at a time.
--- Guards re-run before every sale (merchant open and not on buyback, combat,
--- cursor, the verdict pass, the slot itself), and the first stack that fails
--- one stops the run -- the player is told the exact tally, never a blanket
--- "done". Returns true when a run is under way (or sold the whole offer), false
--- when nothing was started.
function Vendor:ConfirmSellAll()
    -- QM-215: a run in flight owns the bags. Checked BEFORE the offer, so a
    -- second press on the same popup is refused by `selling`, not by a missing
    -- offer.
    if state.selling then
        state.lastBlock = "a sell all is already running"
        return false
    end
    local offer = state.pending
    if type(offer) ~= "table" then
        state.lastBlock = "confirm with no offer on screen"
        return false
    end
    -- CONSUMED FIRST: the offer is spent before the run starts, so a second
    -- press on the same popup cannot start a second run.
    state.pending = nil
    local run = { asked = tonumber(offer.count) or 0, sold = 0, value = 0,
        skipped = 0, stopped = nil, steps = 0 }
    sellRun = run
    state.selling = true
    SellStep(run)
    return (sellRun == run) or run.stopped == nil
end

--- Right-click: stop offering one item to a vendor. This is the player's own
--- override (`keep`), so the automatic judge leaves it alone from now on; the
--- row has to leave the panel NOW, because a client-side override fires no
--- BAG_UPDATE and nothing else would redraw. No client call at all -- it only
--- writes SavedVariables, so it is safe in combat (the tooltip says so).
--- Undo: /fac -> the row's menu -> "Automatic again".
function Vendor:KeepRow(row)
    local itemID = type(row) == "table" and rawget(row, "__itemID") or nil
    if not itemID then
        state.lastBlock = "row lost its item id"
        return false
    end
    local judge = ns.Judge
    local ok, why = false, "no judge"
    if type(judge) == "table" and type(judge.SetOverride) == "function" then
        ok, why = judge:SetOverride(itemID, "keep")
    end
    if not ok then
        state.lastBlock = "keep refused: " .. tostring(why)
        ns.Print("Could not keep that item: " .. tostring(why))
        return false
    end
    local name = rawget(row, "__name")
    if type(name) ~= "string" or name == "" then name = "item " .. tostring(itemID) end
    state.kept = (state.kept or 0) + 1
    state.lastKeep = {
        itemID = itemID, name = name,
        at = (type(time) == "function") and time() or true,
    }
    state.lastBlock = nil          -- this attempt worked: no stale block to report
    ns.Print("Kept " .. name .. " - it will not be offered to a vendor")
    -- No event will fire for this: draw now, or the row sits there contradicting
    -- the verdict it just wrote.
    Vendor.Draw()
    return true
end

-- ------------------------------------------------------------------ the panel

--- MERCHANT_SHOW: open beside the vendor and fill with the VEND rows. Never in
--- combat (the same guard the mailbox auto-open uses).
function Vendor:Open()
    if InCombat() then return false end
    Build()
    -- QM-198: a remembered park is applied before the first draw, so the panel
    -- opens where the player left it on the previous session.
    RestorePos()
    Vendor.Draw()
    frame:Show()
    state.shown = true
    -- QM-024: the client lays the merchant window out on the frame AFTER this
    -- event, so ask again once it has run one (the OnUpdate retry covers a
    -- slower client). Cheap and idempotent.
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(0, function()
            if frame and frame:IsShown() then Vendor.Place() end
        end)
    end
    return true
end

--- MERCHANT_CLOSED: put it away. The frame is kept for the next vendor.
function Vendor:Close()
    state.shown = false
    -- QM-186: an offer cannot outlive its vendor. The frame's OnHide does this
    -- too; doing it here as well covers the panel that was already down.
    state.pending = nil
    -- QM-215: neither can a sale that is still waiting on the client.
    if StopSellAll then StopSellAll("the vendor closed") end
    Vendor.HideConfirm()
    if frame and frame:IsShown() then frame:Hide() end
    StopRetry()            -- a hidden panel gets no OnUpdate; drop the loop anyway
    return true
end

--- Read-only, for /fac debug.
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
        -- QM-025: the right-click path, side by side with the sale one.
        kept = state.kept or 0,
        lastKeep = state.lastKeep,
        moved = state.moved and true or false,
        -- QM-198: "saved" (the account-wide ns.db.panelPos entry), "player"
        -- (this session's drag), or absent = auto-placement; `posWhy` names why
        -- a saved entry was not used.
        posFrom = state.posFrom,
        posWhy = state.posWhy,
        clicks = state.clicks or 0,
        lastBlock = state.lastBlock,
        -- QM-186: the sell-all offer and what the last run actually did.
        pending = (type(state.pending) == "table") and state.pending.count or nil,
        pendingValue = (type(state.pending) == "table") and state.pending.value or nil,
        selling = state.selling and true or false,
        lastSellAll = state.lastSellAll,
        -- QM-024: the placement retry and the item-cache watcher, so a paste
        -- says whether the panel settled beside the vendor and whether the
        -- cache ever told us anything.
        retryTicks = retryTicks,
        cacheHits = cacheHits,
        cacheScans = cacheScans,
        merchantOpen = VendorOpen(false),
    }
end

Vendor.IsShown = function() return (frame and frame:IsShown()) and true or false end

-- The panel follows the vendor's window. MERCHANT_SHOW / MERCHANT_CLOSED are
-- the event pair on this client (wow_api_event_search: VENDOR_SHOW does not
-- exist on Forever); BAG_UPDATE keeps the list live while it is up, the same
-- pipeline the main window uses. ITEM_DATA_LOAD_RESULT (QM-024) is the cold
-- cache filling: without it the first draw of a vendor is all `look` rows and
-- the player has to open the vendor a second time.
local boot = CreateFrame("Frame")
boot:RegisterEvent("MERCHANT_SHOW")
pcall(boot.RegisterEvent, boot, "MERCHANT_CLOSED")
pcall(boot.RegisterEvent, boot, "BAG_UPDATE")
pcall(boot.RegisterEvent, boot, "ITEM_DATA_LOAD_RESULT")
pcall(boot.RegisterEvent, boot, "UI_SCALE_CHANGED")
boot:SetScript("OnEvent", function(_, event, a, b)
    if event == "MERCHANT_SHOW" then
        Vendor:Open()
        return
    end
    if event == "MERCHANT_CLOSED" then
        Vendor:Close()
        return
    end
    if event == "UI_SCALE_CHANGED" then
        -- QM-127: the pooled rows carry the OLD scale's geometry; re-lay them.
        -- Skin's own UI_SCALE_CHANGED watcher has already refreshed the scale
        -- and every sized string (Skin.lua loads first), so RowBox() reads the
        -- new scale here. Draw() ends in Place(), so the placement follows too.
        if frame and frame:IsShown() then Vendor.Draw() end
        return
    end
    if event == "BAG_UPDATE" then Vendor.QueueRefresh() end
    if event == "ITEM_DATA_LOAD_RESULT" then Vendor.ItemLoaded(a, b) end
end)

--- QM-198: the Diagnostics "Reset panel positions" button asks each panel to drop
--- its session flags too, so the clear bites now and not at the next /reload.
function Vendor.ForgetPos()
    state.moved = false
    state.posFrom = nil
    state.posWhy = nil
    state.anchored = nil
    return true
end

if type(ns.PanelPos) == "table" and type(ns.PanelPos.Register) == "function" then
    ns.PanelPos.Register("vendor", Vendor.ForgetPos)
end
