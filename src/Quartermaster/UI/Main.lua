-- UI/Main.lua
-- The Quartermaster window: scans the current toon's bags and lists one
-- verdict per item (icon, Keep / Mail to <toon> / AH / Vendor / Look, plus the
-- reason). "Fill mail" pre-fills the game's Send-Mail page for the items that
-- go to one toon. /qm opens it; /qm mail fills the first toon's mail at a
-- mailbox.
--
-- Rows are frames, not bare font strings: each has its own item icon, a
-- single-line name column and a right-aligned reason column, all with word
-- wrap OFF, so a long item can never push into the row below.
--
-- Note: CreateFrame is a global, never a frame method. Templates that use
-- $parent (UIPanelScrollFrameTemplate) require a named parent frame.

local _, ns = ...
local Judge, Scan, Alts, Mail = ns.Judge, ns.Scan, ns.Alts, ns.Mail

local Main = {}

-- Polestar Graphite flat palette (Blizzard WHITE8X8 only, no external TGAs).
local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"
local C = {
    bg        = { 0.131, 0.137, 0.146, 0.94 }, -- #212325 @ 0.94
    panel     = { 0.150, 0.156, 0.165, 0.98 }, -- #26282A @ 0.98
    panelAlt  = { 0.182, 0.190, 0.202, 1.00 }, -- #2E3034 @ 1.00
    footer    = { 0.113, 0.118, 0.125, 1.00 }, -- #1D1E20 @ 1.00
    text      = { 0.974, 0.974, 0.974, 1.00 }, -- #F8F8F8
    textDim   = { 0.793, 0.801, 0.813, 1.00 }, -- #CACCCF
    textMuted = { 0.635, 0.646, 0.663, 1.00 }, -- #A2A5A9
    border    = { 1.000, 1.000, 1.000, 0.10 }, -- 1px hairline
    hover     = { 1.000, 1.000, 1.000, 0.07 }, -- row / button hover wash
    catch     = { 1.000, 1.000, 1.000, 0.07 }, -- 1px inner top catch-light
    thumb     = { 1.000, 1.000, 1.000, 0.22 }, -- resting scrollbar thumb
    thumbHi   = { 1.000, 1.000, 1.000, 0.35 }, -- hovered scrollbar thumb
}

local WIN_W, WIN_H = 440, 470
local HEAD_H = 38
local FOOT_H = 56
local ROW_H = 28
local CONTENT_W = 412               -- scroll frame minus slim scrollbar gutter
local REASON_W = 138

local frame, scroll, content, titleFS, mailButton
local rowPool = {}
local menu, menuRows, OpenMenu, HideMenu, Refresh, OpenKeepPrompt
local menuRows = {}
local COLOR = {
    keep    = "ff4dd44d",
    mail    = "ffffd200",
    auction = "ff6bd999",
    vendor  = "ffa2a5a9",
    look    = "ff7a7d82",
}
local TAG = {
    keep    = "KEEP",
    mail    = "MAIL",
    auction = "AH",
    vendor  = "VEND",
    look    = "LOOK",
}
local FALLBACK_ICON = 134400        -- INV_Misc_QuestionMark

local function Pixel(region)
    local util = rawget(_G, "PixelUtil")
    if util and type(util.GetNearestPixelSize) == "function"
        and region and region.GetEffectiveScale then
        local ok, v = pcall(util.GetNearestPixelSize, 1, region:GetEffectiveScale() or 1, 1)
        if ok and type(v) == "number" and v > 0 then return v end
    end
    return 1
end

local function Solid(parent, layer, sublevel, col, alphaOverride)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sublevel or 0)
    t:SetTexture(WHITE8X8)
    t:SetVertexColor(col[1], col[2], col[3], alphaOverride or col[4] or 1)
    return t
end

local function AddBorder(target, col, px)
    px = px or Pixel(target)
    local top = Solid(target, "BORDER", 7, col)
    top:SetPoint("TOPLEFT", target, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", target, "TOPRIGHT", 0, 0)
    top:SetHeight(px)

    local bottom = Solid(target, "BORDER", 7, col)
    bottom:SetPoint("BOTTOMLEFT", target, "BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", target, "BOTTOMRIGHT", 0, 0)
    bottom:SetHeight(px)

    local left = Solid(target, "BORDER", 7, col)
    left:SetPoint("TOPLEFT", top, "BOTTOMLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", bottom, "TOPLEFT", 0, 0)
    left:SetWidth(px)

    local right = Solid(target, "BORDER", 7, col)
    right:SetPoint("TOPRIGHT", top, "BOTTOMRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", bottom, "TOPRIGHT", 0, 0)
    right:SetWidth(px)
end

local function Shadow(fs)
    fs:SetShadowOffset(1, -1)
    fs:SetShadowColor(0, 0, 0, 0.6)
end

local function SetTitle(text)
    if titleFS then titleFS:SetText(text or "Quartermaster") end
end

local function Name_of(entry)
    if entry.name and entry.name ~= "" then return entry.name end
    local link = entry.link
    if type(link) == "string" then
        local n = link:match("%[(.-)%]")
        if n then return n end
    end
    return "item " .. tostring(entry.itemID or "?")
end
Main.NameOf = Name_of

local function Truncate(s, max)
    if #s <= max then return s end
    return s:sub(1, max - 1) .. "..."
end

--- One reusable row: 16px icon at x=8 | 8px gap | single-line name | right-aligned reason.
local function RowAt(i)
    local row = rowPool[i]
    if not row then
        row = CreateFrame("Frame", nil, content)
        row:SetSize(CONTENT_W, ROW_H)
        row:EnableMouse(true)

        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(WHITE8X8)
        hl:SetVertexColor(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
        hl:SetAllPoints(row)

        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(16, 16)
        row.icon:SetPoint("LEFT", row, "LEFT", 8, 0)
        row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

        row.reason = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.reason:SetPoint("RIGHT", row, "RIGHT", -8, 0)
        row.reason:SetWidth(REASON_W)
        row.reason:SetJustifyH("RIGHT")
        row.reason:SetWordWrap(false)
        row.reason:SetNonSpaceWrap(false)
        row.reason:SetTextColor(C.textMuted[1], C.textMuted[2], C.textMuted[3])
        Shadow(row.reason)

        row.label = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.label:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
        row.label:SetPoint("RIGHT", row.reason, "LEFT", -8, 0)
        row.label:SetJustifyH("LEFT")
        row.label:SetWordWrap(false)
        row.label:SetNonSpaceWrap(false)
        row.label:SetTextColor(C.text[1], C.text[2], C.text[3])
        Shadow(row.label)

        row:SetScript("OnEnter", function(self)
            local e = self.__entry
            if not e or not GameTooltip then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if type(e.link) == "string" then
                GameTooltip:SetHyperlink(e.link)
            else
                GameTooltip:AddLine(Name_of(e), 1, 1, 1)
            end
            GameTooltip:AddLine(tostring(self.__reason or ""), C.textDim[1], C.textDim[2], C.textDim[3])
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        row:SetScript("OnMouseUp", function(self, button)
            if button == "RightButton" and OpenMenu then
                OpenMenu(self)
            elseif button == "LeftButton" and HideMenu then
                HideMenu()
            end
        end)

        rowPool[i] = row
    end
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * ROW_H)
    return row
end

-- Mail-bearing rows first (that is what the window is for), then AH-worthy
-- items, then keeps, then vendorable items, then the left-overs.
local function Order(rows)
    local groups = { mail = {}, auction = {}, keep = {}, vendor = {}, look = {} }
    for _, r in ipairs(rows) do
        local g = groups[r.verdict] or groups.look
        g[#g + 1] = r
    end
    local out = {}
    for _, key in ipairs({ "mail", "auction", "keep", "vendor", "look" }) do
        for _, r in ipairs(groups[key]) do out[#out + 1] = r end
    end
    return out
end

-- --------------------------------------------------------------------- menu
-- Right-click a row to overrule the automatic verdict. The menu is a CHILD of
-- the window (a top-level frame survived its owner once already).

local MENU_ROW_H = 22

HideMenu = function()
    if menu then menu:Hide() end
end

local function EnsureMenu()
    if menu then return menu end
    menu = CreateFrame("Frame", "QuartermasterMenu", frame, "BackdropTemplate")
    menu:SetSize(210, 10)
    menu:SetFrameLevel((frame:GetFrameLevel() or 1) + 30)
    menu:EnableMouse(true)

    local mbg = Solid(menu, "BACKGROUND", -6, C.panel)
    mbg:SetAllPoints(menu)
    AddBorder(menu, C.border, Pixel(menu))

    menu:Hide()
    -- Registered after the window, so ESC closes the menu before the window.
    ns.EscClose("QuartermasterMenu")
    return menu
end

local function MenuRow(i)
    local row = menuRows[i]
    if not row then
        row = CreateFrame("Button", nil, menu)
        row:SetHeight(MENU_ROW_H)
        row:SetPoint("TOPLEFT", 4, -(i - 1) * MENU_ROW_H - 4)
        row:SetPoint("TOPRIGHT", -4, -(i - 1) * MENU_ROW_H - 4)
        row.label = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.label:SetPoint("LEFT", 6, 0)
        row.label:SetWidth(190)
        row.label:SetJustifyH("LEFT")
        row.label:SetWordWrap(false)
        row.label:SetTextColor(C.text[1], C.text[2], C.text[3])
        Shadow(row.label)
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(row)
        hl:SetTexture(WHITE8X8)
        hl:SetVertexColor(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
        menuRows[i] = row
    end
    return row
end

local keepPrompt

OpenKeepPrompt = function(row)
    local entry = row.__entry
    if not entry or not entry.itemID then return end
    if not keepPrompt then
        keepPrompt = CreateFrame("Frame", "QuartermasterKeepPrompt", frame, "BackdropTemplate")
        keepPrompt:SetSize(236, 104)
        keepPrompt:SetFrameLevel((frame:GetFrameLevel() or 1) + 40)
        keepPrompt:EnableMouse(true)
        keepPrompt:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 8, edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        keepPrompt:SetBackdropColor(0, 0, 0, 0.96)

        local label = keepPrompt:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        label:SetPoint("TOPLEFT", 10, -10)
        label:SetText("Keep how many on this character?")

        local hint = keepPrompt:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        hint:SetPoint("TOPLEFT", 10, -26)
        hint:SetText("the rest goes to the bank alt")
        hint:SetTextColor(0.55, 0.55, 0.55)

        local box = CreateFrame("EditBox", "QuartermasterKeepCountBox", keepPrompt, "InputBoxTemplate")
        box:SetSize(70, 20)
        box:SetPoint("TOPLEFT", 10, -46)
        box:SetAutoFocus(false)
        box:SetMaxLetters(4)
        keepPrompt.box = box

        local keepBtn = CreateFrame("Button", nil, keepPrompt, "UIPanelButtonTemplate")
        keepBtn:SetSize(70, 20)
        keepBtn:SetPoint("BOTTOMRIGHT", -84, 10)
        keepBtn:SetText("Keep")

        local autoBtn = CreateFrame("Button", nil, keepPrompt, "UIPanelButtonTemplate")
        autoBtn:SetSize(78, 20)
        autoBtn:SetPoint("BOTTOMRIGHT", -6, 10)
        autoBtn:SetText("Automatic")

        local function Apply()
            local target = keepPrompt.__entry
            if not target then keepPrompt:Hide() return end
            local n = tonumber(keepPrompt.box:GetText())
            if n and n > 0 then
                Judge:SetKeepCount(target.itemID, n)
                ns.Print(("keeping %d %s here - the rest goes to the bank alt")
                    :format(math.floor(n), Name_of(target)))
            else
                Judge:ClearKeepCount(target.itemID)
                ns.Print("keep amount cleared")
            end
            keepPrompt:Hide()
            HideMenu()
            Refresh()
        end

        keepBtn:SetScript("OnClick", Apply)
        autoBtn:SetScript("OnClick", function()
            local target = keepPrompt.__entry
            if target then Judge:ClearKeepCount(target.itemID) end
            keepPrompt:Hide()
            HideMenu()
            Refresh()
        end)
        box:SetScript("OnEnterPressed", Apply)
        box:SetScript("OnEscapePressed", function()
            keepPrompt:Hide()
        end)
        keepPrompt:Hide()
        ns.EscClose("QuartermasterKeepPrompt")
    end

    keepPrompt.__entry = entry
    local current = Judge:KeepCount(entry.itemID) or tonumber(entry.count) or 1
    keepPrompt.box:SetText(tostring(current))
    keepPrompt:ClearAllPoints()
    keepPrompt:SetPoint("TOPLEFT", row, "TOPRIGHT", 6, -24)
    keepPrompt:Show()
    keepPrompt.box:SetFocus()
    keepPrompt.box:HighlightText()
end

OpenMenu = function(row)
    local entry = row.__entry
    if not entry or not entry.itemID then return end
    local m = EnsureMenu()
    local options = {}
    local function add(label, fn) options[#options + 1] = { label = label, fn = fn } end

    add("Keep it", function() Judge:SetOverride(entry.itemID, "keep") end)
    add("Keep N here...", function() OpenKeepPrompt(row) end)

    local bank = Alts:Bank()
    if bank then
        add("Mail to " .. bank .. " (bank)", function()
            local ok, why = Judge:SetOverride(entry.itemID, "mail", bank)
            if not ok then ns.Print(why) end
        end)
    end
    for _, role in ipairs(Alts:Assigned()) do
        if role.name ~= bank then
            add("Mail to " .. role.name, function()
                local ok, why = Judge:SetOverride(entry.itemID, "mail", role.name)
                if not ok then ns.Print(why) end
            end)
        end
    end
    add("Leave it", function() Judge:SetOverride(entry.itemID, "look") end)
    add("Sell on the AH", function() Judge:SetOverride(entry.itemID, "auction") end)
    add("Vendor it", function() Judge:SetOverride(entry.itemID, "vendor") end)

    local overrides = ns.db.overrides
    if type(overrides) == "table" and overrides[entry.itemID] then
        add("Automatic again", function() Judge:ClearOverride(entry.itemID) end)
    end

    for i, opt in ipairs(options) do
        local r = MenuRow(i)
        r.label:SetText(opt.label)
        r:SetScript("OnClick", function()
            opt.fn()
            HideMenu()
            Refresh()
        end)
        r:Show()
    end
    for i = #options + 1, #menuRows do menuRows[i]:Hide() end

    local menuH = #options * MENU_ROW_H + 8
    m:SetSize(210, menuH)
    m:ClearAllPoints()
    -- Below the row normally; above it when there is not enough room, so the
    -- menu can never hang off the bottom of the window.
    local roomBelow
    if row.GetTop and frame.GetBottom then
        local rowTop, winBottom = row:GetTop(), frame:GetBottom()
        if rowTop and winBottom then roomBelow = rowTop - winBottom end
    end
    if roomBelow and roomBelow < menuH + 10 then
        m:SetPoint("BOTTOMLEFT", row, "TOPLEFT", 6, 0)
    else
        m:SetPoint("TOPLEFT", row, "TOPRIGHT", 6, 0)
    end
    m:Show()
end

Refresh = function()
    if not frame or not frame:IsShown() then return end
    local rows = {}
    if Judge and Judge.Verdicts then
        local ok, r = pcall(Judge.Verdicts, Judge)
        if ok and type(r) == "table" then rows = r end
    end
    local ordered = Order(rows)

    for i = 1, #rowPool do rowPool[i]:Hide() end
    for i, row in ipairs(ordered) do
        local e = row.entry or {}
        local widget = RowAt(i)
        local count = tonumber(e.count) or 1
        local countStr = count > 1 and (" x" .. count) or ""
        widget.__entry = e
        widget.__reason = row.reason
        local icon = e.icon
        if type(icon) == "string" and icon ~= "" then
            widget.icon:SetTexture(icon)
        else
            widget.icon:SetTexture(tonumber(icon) or FALLBACK_ICON)
        end
        widget.label:SetText(("|c%s%s|r %s%s"):format(
            COLOR[row.verdict] or COLOR.look, TAG[row.verdict] or "?",
            Truncate(Name_of(e), 34), countStr))
        widget.reason:SetText(Truncate(tostring(row.reason or ""), 24))
        widget:Show()
    end
    content:SetHeight(math.max(#ordered * ROW_H + 4, 40))
    if scroll and scroll.UpdateScrollChildRect then
        scroll:UpdateScrollChildRect()
    end

    local mailCount = 0
    for _, r in ipairs(ordered) do
        if r.verdict == "mail" then mailCount = mailCount + 1 end
    end
    SetTitle(("Quartermaster - %d items, %d to send"):format(#ordered, mailCount))

    if mailButton then
        local to = nil
        local okT, t = pcall(Judge.FirstDelivery, Judge)
        if okT then to = t end
        local text = to and ("Fill mail: " .. Truncate(tostring(to), 10)) or "Fill mail"
        if mailButton.label then mailButton.label:SetText(text) end
    end
end
Main.Refresh = Refresh

-- BAG_UPDATE fires in bursts while looting; a rescan per event stutters the
-- client, so collapse them into one refresh.
local refreshQueued = false
local function QueueRefresh()
    if refreshQueued then return end
    refreshQueued = true
    C_Timer.After(0.25, function()
        refreshQueued = false
        Refresh()
    end)
end

function Main:Toggle()
    if not frame then Main:Build() end
    if frame:IsShown() then frame:Hide() else frame:Show() end
    Refresh()
end

-- Strip UIPanelScrollFrameTemplate's bulky arrows and track while keeping
-- native ScrollFrame mouse-wheel and drag scrolling intact.
local function StyleScrollBar(sf)
    local name = sf.GetName and sf:GetName()
    local sb = (name and _G[name .. "ScrollBar"]) or sf.ScrollBar
    if not sb then return end
    local sbName = sb.GetName and sb:GetName() or ""

    for _, key in ipairs({ "ScrollUpButton", "ScrollDownButton", "Back", "Forward" }) do
        local btn = sb[key] or (sbName ~= "" and _G[sbName .. key])
        if btn then
            if btn.EnableMouse then btn:EnableMouse(false) end
            if btn.SetAlpha then btn:SetAlpha(0) end
            if btn.Hide then btn:Hide() end
        end
    end

    for _, key in ipairs({ "Top", "Middle", "Bottom", "ScrollBarTop", "ScrollBarMiddle", "ScrollBarBottom", "Track" }) do
        local art = sf[key] or sb[key]
            or (name and _G[name .. key])
            or (sbName ~= "" and _G[sbName .. key])
        if type(art) == "table" then
            if art.SetAlpha then art:SetAlpha(0) end
            if art.Hide then art:Hide() end
        end
    end

    local thumb = (sb.GetThumbTexture and sb:GetThumbTexture())
        or (sb.Track and sb.Track.Thumb)
    if sb.GetRegions then
        local regions = { sb:GetRegions() }
        for i = 1, #regions do
            local r = regions[i]
            if r and r ~= thumb and r.IsObjectType and r:IsObjectType("Texture") then
                r:SetAlpha(0)
            end
        end
    end

    sb:ClearAllPoints()
    sb:SetPoint("TOPRIGHT", sf, "TOPRIGHT", 10, -2)
    sb:SetPoint("BOTTOMRIGHT", sf, "BOTTOMRIGHT", 10, 2)
    sb:SetWidth(6)
    sb:EnableMouse(true)
    sb:SetFrameLevel((sf:GetFrameLevel() or 1) + 5)
    sf.scrollBarHideable = true

    if thumb then
        thumb:SetTexture(WHITE8X8)
        thumb:SetTexCoord(0, 1, 0, 1)
        thumb:SetVertexColor(C.thumb[1], C.thumb[2], C.thumb[3], C.thumb[4])
        thumb:SetWidth(2)

        local function FitThumb()
            local view = sf.GetHeight and sf:GetHeight() or 0
            local track = sb.GetHeight and sb:GetHeight() or 0
            if view <= 0 or track <= 0 then return end
            local sbMax = 0
            if sb.GetMinMaxValues then
                local _, hi = sb:GetMinMaxValues()
                sbMax = tonumber(hi) or 0
            end
            local range = math.max(sf.GetVerticalScrollRange and (sf:GetVerticalScrollRange() or 0) or 0, sbMax)
            if range <= 0 then
                thumb:SetHeight(track)
            else
                thumb:SetHeight(math.max(24, math.min(track, track * view / (view + range))))
            end
        end

        if sb.HookScript then
            sb:HookScript("OnEnter", function()
                thumb:SetWidth(4)
                thumb:SetVertexColor(C.thumbHi[1], C.thumbHi[2], C.thumbHi[3], C.thumbHi[4])
            end)
            sb:HookScript("OnLeave", function()
                thumb:SetWidth(2)
                thumb:SetVertexColor(C.thumb[1], C.thumb[2], C.thumb[3], C.thumb[4])
            end)
            sb:HookScript("OnShow", FitThumb)
            pcall(sb.HookScript, sb, "OnMinMaxChanged", FitThumb)
        end
        if sf.HookScript then
            sf:HookScript("OnScrollRangeChanged", FitThumb)
            sf:HookScript("OnSizeChanged", FitThumb)
        end
        FitThumb()
    end
end

-- The build. Frames are created once and reused.
function Main:Build()
    if frame then return frame end
    frame = CreateFrame("Frame", "QuartermasterFrame", UIParent, "BackdropTemplate")
    frame:SetSize(WIN_W, WIN_H)
    frame:SetPoint("CENTER")
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:SetClampedToScreen(true)
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)

    local px = Pixel(frame)
    local bg = Solid(frame, "BACKGROUND", -7, C.bg)
    bg:SetAllPoints(frame)
    AddBorder(frame, C.border, px)

    local catch = Solid(frame, "BORDER", 6, C.catch)
    catch:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -px)
    catch:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -px, -px)
    catch:SetHeight(px)

    local headDiv = Solid(frame, "BORDER", 6, C.border)
    headDiv:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -HEAD_H)
    headDiv:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -px, -HEAD_H)
    headDiv:SetHeight(px)

    frame:SetScript("OnShow", function()
        ns.Eui.PaintShell(frame)
        Refresh()
    end)
    frame:SetScript("OnHide", function() HideMenu() end)

    -- Close button (top right, flat ghost button).
    local close = CreateFrame("Button", nil, frame)
    close:SetSize(24, 24)
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -7)
    local closeHL = close:CreateTexture(nil, "HIGHLIGHT")
    closeHL:SetTexture(WHITE8X8)
    closeHL:SetVertexColor(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
    closeHL:SetAllPoints(close)
    close.label = close:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    close.label:SetPoint("CENTER", close, "CENTER", 0, 0)
    close.label:SetText("X")
    close.label:SetTextColor(C.textDim[1], C.textDim[2], C.textDim[3])
    Shadow(close.label)
    close:SetScript("OnEnter", function(self)
        self.label:SetTextColor(C.text[1], C.text[2], C.text[3])
    end)
    close:SetScript("OnLeave", function(self)
        self.label:SetTextColor(C.textDim[1], C.textDim[2], C.textDim[3])
    end)
    close:SetScript("OnMouseDown", function(self)
        self.label:SetPoint("CENTER", self, "CENTER", 0, -1)
    end)
    close:SetScript("OnMouseUp", function(self)
        self.label:SetPoint("CENTER", self, "CENTER", 0, 0)
    end)
    close:SetScript("OnClick", function() frame:Hide() end)

    titleFS = frame:CreateFontString("QuartermasterTitle", "OVERLAY", "GameFontHighlightLarge")
    titleFS:SetPoint("LEFT", frame, "TOPLEFT", 16, -HEAD_H / 2)
    titleFS:SetPoint("RIGHT", close, "LEFT", -8, 0)
    titleFS:SetJustifyH("LEFT")
    titleFS:SetWordWrap(false)
    titleFS:SetTextColor(C.text[1], C.text[2], C.text[3])
    Shadow(titleFS)
    titleFS:SetText("Quartermaster")

    local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hint:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 16, FOOT_H + 7)
    hint:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, FOOT_H + 7)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(false)
    hint:SetText("/qm mail  -  /qms who is who  -  right-click a row to reclassify")
    hint:SetTextColor(C.textMuted[1], C.textMuted[2], C.textMuted[3])
    Shadow(hint)

    scroll = CreateFrame("ScrollFrame", "QuartermasterScrollFrame", frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -(HEAD_H + 4))
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -20, FOOT_H + 22)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll() or 0
        local top = self:GetVerticalScrollRange() or 0
        local target = current - delta * ROW_H * 2
        if target < 0 then target = 0 end
        if target > top then target = top end
        self:SetVerticalScroll(target)
    end)

    content = CreateFrame("Frame", "QuartermasterScrollContent", scroll)
    content:SetSize(CONTENT_W, 100)
    scroll:SetScrollChild(content)
    pcall(StyleScrollBar, scroll)

    -- 56px footer band with 1px top divider and flat 28px buttons.
    local footer = CreateFrame("Frame", nil, frame)
    footer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", px, px)
    footer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -px, px)
    footer:SetHeight(FOOT_H)

    local footerBg = Solid(footer, "BACKGROUND", -5, C.footer)
    footerBg:SetAllPoints(footer)

    local footDiv = Solid(footer, "BORDER", 6, C.border)
    footDiv:SetPoint("TOPLEFT", footer, "TOPLEFT", 0, 0)
    footDiv:SetPoint("TOPRIGHT", footer, "TOPRIGHT", 0, 0)
    footDiv:SetHeight(px)

    local function Make(labelText, width, handler)
        local b = CreateFrame("Button", nil, footer)
        b:SetSize(width, 28)

        local bBg = Solid(b, "BACKGROUND", -4, C.panelAlt)
        bBg:SetAllPoints(b)
        AddBorder(b, C.border, px)

        local bHL = b:CreateTexture(nil, "HIGHLIGHT")
        bHL:SetTexture(WHITE8X8)
        bHL:SetVertexColor(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
        bHL:SetAllPoints(b)

        b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
        b.label:SetWidth(width - 12)
        b.label:SetJustifyH("CENTER")
        b.label:SetWordWrap(false)
        b.label:SetTextColor(C.text[1], C.text[2], C.text[3])
        Shadow(b.label)
        b.label:SetText(labelText)

        b:SetScript("OnMouseDown", function(self)
            self.label:SetPoint("CENTER", self, "CENTER", 0, -1)
        end)
        b:SetScript("OnMouseUp", function(self)
            self.label:SetPoint("CENTER", self, "CENTER", 0, 0)
        end)
        b:SetScript("OnClick", handler)
        return b
    end

    local rescanBtn = Make("Rescan", 80, function() Refresh() end)
    rescanBtn:SetPoint("LEFT", footer, "LEFT", 16, 0)

    -- Gold lives on the window's own footer: no slash command needed.
    local goldBtn = Make("Gold", 64, function()
        if ns.GoldWindow and ns.GoldWindow.Open then ns.GoldWindow:Open() end
    end)
    goldBtn:SetPoint("LEFT", rescanBtn, "RIGHT", 8, 0)

    local whoBtn = Make("Who is who", 96, function()
        if ns.Settings and ns.Settings.Open then ns.Settings:Open() end
    end)
    whoBtn:SetPoint("RIGHT", footer, "RIGHT", -16, 0)

    mailButton = Make("Fill mail", 136, function()
        local to, n = Judge:FirstDelivery()
        if not to then ns.Print("Nothing to mail right now.") return end
        local ok, why = Mail:Fill({ to = to, items = n })
        if not ok then ns.Print(why or "couldn't fill the mail") end
    end)
    mailButton:SetPoint("RIGHT", whoBtn, "LEFT", -8, 0)

    frame:Hide()
    ns.EscClose("QuartermasterFrame")
    return frame
end

-- /qm test : run the addon against the live game and report PASS/FAIL to
-- chat, plus one diagnostics line per suspect API. Everything is guarded so
-- one bad call can't stop the rest.
local function RunTest()
    local pass, fail, lines = 0, 0, {}
    local function check(name, cond)
        lines[#lines + 1] = "|c" .. (cond and "ff28f43" or "ffff3434")
            .. (cond and "PASS" or "FAIL") .. "|r  " .. name
        if cond then pass = pass + 1 else fail = fail + 1 end
    end
    local function note(text) lines[#lines + 1] = "|cff888888  " .. text .. "|r" end

    -- 1. Namespace wiring.
    check("core loaded", type(ns) == "table" and type(ns.Call) == "function")
    check("modules wired", type(ns.Alts) == "table" and type(ns.Judge) == "table"
        and type(ns.Scan) == "table" and type(ns.Mail) == "table")

    -- 2. The bag scan against the real client, guarded.
    local okScan, slots = pcall(function() return ns.Scan:All() end)
    check("bag scan runs", okScan and type(slots) == "table")
    check(("scan saw %d filled slots"):format((okScan and type(slots) == "table") and #slots or 0),
        okScan and type(slots) == "table")

    -- 3. Judge every slot, guarded; count verdicts.
    if okScan and type(slots) == "table" then
        local okV, rows = pcall(function()
            local out = {}
            for _, e in ipairs(slots) do
                local v, reason, to = ns.Judge:Verdict(e)
                out[#out + 1] = { v = v, reason = reason, to = to, e = e }
            end
            return out
        end)
        check("judge runs over every slot", okV and type(rows) == "table")
        if okV and type(rows) == "table" then
            local keep, mail, look = 0, 0, 0
            for _, r in ipairs(rows) do
                if r.v == "keep" then keep = keep + 1
                elseif r.v == "mail" then mail = mail + 1
                else look = look + 1 end
            end
            check(("verdicts: %d keep, %d mail, %d look"):format(keep, mail, look), true)
            local shown = 0
            for _, r in ipairs(rows) do
                if r.v == "mail" and shown < 3 then
                    shown = shown + 1
                    note(("route: %s -> %s"):format(Name_of(r.e), tostring(r.to)))
                end
            end
        end
    end

    -- 4. Both windows build and show without a Lua error.
    local okBuild, err = pcall(function() Main:Build() end)
    check("main window builds", okBuild)
    if not okBuild then note("build error: " .. tostring(err)) end
    if okBuild then
        local okShow, serr = pcall(function() frame:Show() Refresh() end)
        check("main window shows + lists", okShow)
        if not okShow then note("show error: " .. tostring(serr)) end
        frame:Hide()
    end
    local okSet, setErr = pcall(function() ns.Settings:Open() end)
    check("settings window builds", okSet)
    if not okSet then note("settings error: " .. tostring(setErr)) end

    -- 5. Autocomplete pool: how many toon names the addon can offer.
    local pool = {}
    local okPool, p = pcall(function() return ns.Settings:Candidates() end)
    if okPool and type(p) == "table" then pool = p end
    check(("autocomplete offers %d name(s)"):format(#pool), #pool > 0)
    if #pool > 0 then
        local names = {}
        for i = 1, math.min(#pool, 6) do names[#names + 1] = pool[i] end
        note("names: " .. table.concat(names, ", "))
    end

    -- 6. Mail driver: never touches the mailbox unless the Send Mail page is open.
    local okMail = pcall(function()
        if _G.SendMailFrame and _G.SendMailFrame:IsShown() then
            ns.Mail:Fill({ to = "Test", items = {} })
        end
    end)
    check("mail driver safe when no mailbox", okMail)

    -- 7. Diagnostics: the real shape of what the client hands back.
    local d = ns.Call({ "C_Container.GetContainerItemInfo" }, 0, 1)
    if type(d) == "table" then
        local keys = {}
        for k, v in pairs(d) do
            local tv = type(v)
            if tv ~= "table" and tv ~= "function" and tv ~= "userdata" then
                keys[#keys + 1] = k .. "=" .. tostring(v)
            end
        end
        table.sort(keys)
        note("slot 0/1 fields: " .. table.concat(keys, " "))
    else
        note("slot 0/1 returned nothing (empty backpack slot 1?)")
    end
    if okScan and type(slots) == "table" then
        for _, e in ipairs(slots) do
            if e.classID == 4 or e.classID == 2 then
                note(("gear probe: %s class=%s sub=%s equipLoc=%s ilvl=%s bound=%s")
                    :format(Name_of(e), tostring(e.classID), tostring(e.subclassID),
                        tostring(e.equipLoc), tostring(e.iLvl), tostring(e.bound)))
                break
            end
        end
        if #slots > 0 and not slots[1].icon then
            note("no icon resolved for " .. Name_of(slots[1]))
        end
    end
    note("interface " .. tostring((select(4, GetBuildInfo()))))

    for _, l in ipairs(lines) do ns.Print(l) end
    ns.Print(("|c%s%d passed|r  |c%s%d failed|r")
        :format(pass > 0 and "ff28f43" or "ff888888", pass,
            fail > 0 and "ffff3434" or "ff888888", fail))
end

-- Slash commands.
SLASH_QUARTERMASTER1, SLASH_QUARTERMASTER2 = "/qm", "/quartermaster"
SlashCmdList.QUARTERMASTER = function(msg)
    msg = (msg or ""):lower()
    if msg:match("^mail") then
        local to, n = ns.Judge:FirstDelivery()
        if not to then ns.Print("Nothing to mail right now.") return end
        local ok, why = ns.Mail:Fill({ to = to, items = n })
        if not ok then ns.Print(why or "couldn't fill the mail") end
        return
    end
    if msg:match("^test") then
        local ok, err = pcall(RunTest)
        if not ok then ns.Print("test crashed: " .. tostring(err)) end
        return
    end
    -- /qm gold       -- the ledger of every character's purse
    -- /qm gold send  -- fill the mail with this toon's excess for the bank alt
    if msg:match("^gold") then
        if msg:match("send") then
            local ok, why = ns.Gold:MailExcess()
            if not ok then ns.Print(why or "couldn't fill the mail") end
            return
        end
        local rows, total = ns.Gold:Ledger()
        ns.Print(("gold across %d toon(s): %s total"):format(#rows, ns.Prices.Money(total)))
        for _, r in ipairs(rows) do
            ns.Print(("  %-22s %s%s"):format(r.name, ns.Prices.Money(r.copper), r.isMe and "  (you)" or ""))
        end
        local keep = ns.Gold:Keep()
        if keep > 0 then
            local excess, carried = ns.Gold:Excess()
            ns.Print(("keep %s on each; you carry %s, %s is over"):format(
                ns.Prices.Money(keep), ns.Prices.Money(carried), ns.Prices.Money(excess)))
        end
        return
    end
    if msg:match("^s") then
        if ns.Settings and ns.Settings.Open then ns.Settings:Open() end
        return
    end
    -- /qm who <Name>  -- teach the settings autocomplete a toon it has not seen
    local who = msg:match("^who%s+(.+)$")
    if who then
        who = who:match("^%s*(.-)%s*$"):gsub("%s+", " ")
        if who ~= "" then
            if type(ns.db.known) ~= "table" then ns.db.known = {} end
            ns.db.known[who] = true
            ns.Print(("remembered %s (%d toon(s) known)"):format(who, (function()
                local n = 0
                for _ in pairs(ns.db.known) do n = n + 1 end
                return n
            end)()))
        end
        return
    end
    if msg:match("^who") then
        local names = {}
        for name in pairs(type(ns.db.known) == "table" and ns.db.known or {}) do
            names[#names + 1] = name
        end
        table.sort(names)
        ns.Print(#names .. " toon(s): " .. table.concat(names, ", "))
        return
    end
    -- /qm debug       -- what the settings window and autocomplete really got
    -- /qm debug open  -- force the autocomplete open and report what happened
    if msg:match("^debug") then
        local settings = ns.Settings
        if not settings or not settings.DebugReport then
            ns.Print("settings module missing")
            return
        end
        for _, line in ipairs(settings:DebugReport()) do ns.Print(line) end
        if msg:match("open") then
            for _, line in ipairs(settings:DebugOpen()) do ns.Print("  " .. line) end
        end
        return
    end
    -- /qm clear -- drop every manual classification
    if msg:match("^clear") then
        ns.db.overrides = {}
        ns.Print("manual classifications cleared")
        Refresh()
        return
    end
    Main:Toggle()
end

ns.Main = Main

-- Alts you have mailed turn up as inbox senders, which is the client's own
-- data (GetInboxHeaderInfo) -- so the settings autocomplete learns your toons
-- without borrowing another addon's saved variables.
local HARVEST_BLOCK = {
    ["Auction House"] = true, ["Blizzard"] = true, ["Postmaster"] = true,
}

local function HarvestSenders()
    if type(ns.db.known) ~= "table" then ns.db.known = {} end
    local count = tonumber(ns.Call("GetInboxNumItems")) or 0
    local added = 0
    for i = 1, math.min(count, 40) do
        local _, _, sender = ns.Call("GetInboxHeaderInfo", i)
        if type(sender) == "string" then
            sender = sender:gsub("%s+", " ")
            if sender:match("^%u%l+ %u%l+$") and not HARVEST_BLOCK[sender]
                and ns.db.known[sender] == nil then
                ns.db.known[sender] = (type(time) == "function") and time() or true
                added = added + 1
            end
        end
    end
    if added > 0 then
        ns.Print(("%d toon name(s) learned from your mail."):format(added))
    end
end
Main.HarvestSenders = HarvestSenders

-- Boot: keep the current toon's name fresh (and remember it, so the settings
-- autocomplete learns every character you log in on) and reflect bag changes.
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("UNIT_INVENTORY_CHANGED")
boot:RegisterEvent("BAG_UPDATE")
boot:RegisterEvent("MAIL_SHOW")
boot:RegisterEvent("PLAYER_MONEY")
boot:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        local name = (ns.PlayerName and ns.PlayerName())
            or ns.Call({ "UnitName" }, "player") or ""
        ns.db.playerName = name
        if name ~= "" then
            if type(ns.db.known) ~= "table" then ns.db.known = {} end
            ns.db.known[name] = (type(time) == "function") and time() or true
        end
        return
    end
    if event == "MAIL_SHOW" then
        pcall(HarvestSenders)
        return
    end
    if event == "PLAYER_MONEY" then
        pcall(ns.Gold.Record)
        if frame and frame:IsShown() and false then Refresh() end
        return
    end
    if frame and frame:IsShown() then QueueRefresh() end
end)
