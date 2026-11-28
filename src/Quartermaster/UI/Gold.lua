-- UI/Gold.lua
-- The gold window: every character's purse, the keep-amount, and the button
-- that fills the mail for the bank alt. Everything here is a button or a box;
-- nothing has to be typed into chat.

local _, ns = ...

local W, H = 360, 330
local ROW_H = 18

local Gold_Window = {}
local frame, rows = nil, {}
local totalText, keepBox, mailBtn, statusText

local TEXT = { 0.97, 0.97, 0.99 }
local DIM = { 0.64, 0.65, 0.66 }
local GOLD = { 1.0, 0.82, 0.25 }

local function Solid(parent, layer, color)
    local t = parent:CreateTexture(nil, layer)
    t:SetTexture("Interface\\Buttons\\WHITE8X8")
    if color then t:SetVertexColor(color[1], color[2], color[3], color[4] or 1) end
    return t
end

local function Row(i)
    local row = rows[i]
    if not row then
        row = CreateFrame("Frame", nil, frame)
        row:SetHeight(ROW_H)
        row:SetPoint("TOPLEFT", 16, -(46 + (i - 1) * ROW_H))
        row:SetPoint("TOPRIGHT", -16, -(46 + (i - 1) * ROW_H))

        row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.name:SetPoint("LEFT", 0, 0)
        row.name:SetWidth(210)
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)

        row.money = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.money:SetPoint("RIGHT", 0, 0)
        row.money:SetJustifyH("RIGHT")
        row.money:SetWordWrap(false)
        rows[i] = row
    end
    return row
end

local function Refresh()
    if not frame then return end
    local ledger, total = ns.Gold:Ledger()
    local shown = math.min(#ledger, 10)
    for i = 1, shown do
        local row = Row(i)
        local entry = ledger[i]
        row.name:SetText(entry.isMe and (entry.name .. "  (you)") or entry.name)
        row.name:SetTextColor(TEXT[1], TEXT[2], TEXT[3])
        row.money:SetText(ns.Prices.Money(entry.copper))
        row.money:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
        row:Show()
    end
    for i = shown + 1, #rows do rows[i]:Hide() end
    if #ledger == 0 then
        Row(1).name:SetText("no character has been recorded yet")
        Row(1).name:SetTextColor(DIM[1], DIM[2], DIM[3])
        Row(1).money:SetText("")
        Row(1):Show()
    end
    totalText:SetText(("total: %s across %d toon(s)"):format(ns.Prices.Money(total), #ledger))

    local keep = ns.Gold.Keep()
    keepBox:SetText(keep > 0 and tostring(keep / 10000) or "")

    local _, carried = ns.Gold:Excess()
    local bank = ns.Alts and ns.Alts:Bank()
    if keep <= 0 then
        statusText:SetText("set a keep amount to enable mailing the extra")
    elseif not bank or bank == "" then
        statusText:SetText("set a bank alt in who-is-who first")
    else
        local excess = ns.Gold:Excess()
        statusText:SetText(("you carry %s - %s over the keep, for %s"):format(
            ns.Prices.Money(carried), ns.Prices.Money(excess or 0), bank))
    end
end
Gold_Window.Refresh = Refresh

function Gold_Window:Open()
    if not frame then Gold_Window:Build() end
    frame:Show()
    Refresh()
end

function Gold_Window:Build()
    if frame then return frame end
    frame = CreateFrame("Frame", "QuartermasterGold", UIParent, "BackdropTemplate")
    frame:SetSize(W, H)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetFrameLevel(20)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8",
        tile = false, edgeSize = 1,
        insets = { left = 0, right = 0, top = 0, bottom = 0 },
    })
    frame:SetBackdropColor(0.13, 0.14, 0.15, 0.96)
    frame:SetBackdropBorderColor(1, 1, 1, 0.10)
    frame:SetScript("OnShow", function()
        if ns.Eui then ns.Eui.PaintShell(frame) end
        Refresh()
    end)

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    title:SetPoint("TOP", 0, -12)
    title:SetText("Quartermaster - Gold")

    totalText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    totalText:SetPoint("BOTTOM", 0, 210)
    totalText:SetTextColor(DIM[1], DIM[2], DIM[3])

    local divider = Solid(frame, "BORDER", { 1, 1, 1, 0.10 })
    divider:SetPoint("BOTTOMLEFT", 16, 196)
    divider:SetPoint("BOTTOMRIGHT", -16, 196)
    divider:SetHeight(1)

    local keepLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    keepLabel:SetPoint("BOTTOMLEFT", 16, 160)
    keepLabel:SetText("Keep on each toon")

    keepBox = CreateFrame("EditBox", "QuartermasterGoldKeep", frame, "InputBoxTemplate")
    keepBox:SetSize(90, 22)
    keepBox:SetPoint("LEFT", keepLabel, "RIGHT", 16, 0)
    keepBox:SetAutoFocus(false)
    keepBox:SetMaxLetters(12)
    keepBox:SetScript("OnEnterPressed", function(self)
        local copper = ns.Gold:SetKeep(self:GetText())
        if copper == nil then
            ns.Print("couldn't read that amount - try 500 or 500g")
        end
        self:ClearFocus()
        Refresh()
    end)
    keepBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        Refresh()
    end)
    if ns.Eui then ns.Eui.EditBox(keepBox) end

    local keepHint = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    keepHint:SetPoint("LEFT", keepBox, "RIGHT", 8, 0)
    keepHint:SetText("gold")
    keepHint:SetTextColor(DIM[1], DIM[2], DIM[3])

    statusText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statusText:SetPoint("BOTTOMLEFT", 16, 132)
    statusText:SetWidth(W - 32)
    statusText:SetJustifyH("LEFT")
    statusText:SetTextColor(DIM[1], DIM[2], DIM[3])

    local function Button(labelText, width, rightOffset, handler)
        local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        b:SetSize(width, 22)
        b:SetPoint("BOTTOMRIGHT", -rightOffset, 96)
        b:SetText(labelText)
        b:SetScript("OnClick", handler)
        if ns.Eui then ns.Eui.Button(b) end
        return b
    end

    Button("Close", 80, 16, function() frame:Hide() end)

    Button("Refresh", 80, 104, function() Refresh() end)

    mailBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    mailBtn:SetSize(150, 22)
    mailBtn:SetPoint("BOTTOMLEFT", 16, 96)
    mailBtn:SetText("Mail the extra")
    mailBtn:SetScript("OnClick", function()
        local ok, why = ns.Gold:MailExcess()
        if not ok then ns.Print(why or "couldn't fill the mail") end
        Refresh()
    end)
    if ns.Eui then ns.Eui.Button(mailBtn) end

    local footNote = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    footNote:SetPoint("BOTTOM", 0, 40)
    footNote:SetText("nothing is sent until you press Send in the mailbox")
    footNote:SetTextColor(0.45, 0.45, 0.45)

    frame:Hide()
    ns.EscClose("QuartermasterGold")
    return frame
end

ns.GoldWindow = Gold_Window
