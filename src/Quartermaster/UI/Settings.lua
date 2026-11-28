-- UI/Settings.lua
-- Assign each profession role (and the bank alt) to one of your toons, saved
-- account wide. /qms (or /qm s) opens it.
--
-- Names in this client are "Firstname Lastname" with a space, so every box
-- has an autocomplete list. THE LIST IS A CHILD OF THIS WINDOW, never a frame
-- parented to UIParent: a top-level panel survives its owner and stayed on
-- screen as a stray black box after the window closed. Parented here, it is
-- hidden by the window itself, it cannot outlive /qms, and it cannot draw over
-- the game outside these edges. It also flips above the box when there is no
-- room underneath.
--
-- The candidate pool is Quartermaster's OWN memory: names assigned to a role
-- plus every character recorded at PLAYER_LOGIN. No other addon is read.
--
-- CreateFrame is a global, not a frame method.

local _, ns = ...
local Alts, Professions = ns.Alts, ns.Professions

local Settings = {}
local frame
local boxes = {}

local FRAME_W, FRAME_H = 420, 560
local ROW_TOP, ROW_STEP = 104, 30
local LIST_W, LIST_ROW_H = 210, 20
local LIST_MAX = 6

-- ------------------------------------------------------------ name matching

local function Trim(s)
    s = tostring(s or "")
    s = s:match("^%s*(.-)%s*$") or ""
    s = s:gsub("%s+", " ")
    return s
end

local function AddName(pool, seen, n)
    if type(n) ~= "string" then return end
    n = Trim(n)
    if n == "" or #n < 2 or #n > 32 then return end
    if n:find("%d") then return end
    local key = n:lower()
    if seen[key] then return end
    seen[key] = true
    pool[#pool + 1] = n
end

--- Every toon name the addon can offer, sorted. Own data only, rebuilt each
--- call (a handful of names; a cache would go stale on the next login).
function Settings:Candidates()
    local pool, seen = {}, {}
    if type(ns.db.roles) == "table" then
        for _, n in pairs(ns.db.roles) do AddName(pool, seen, n) end
    end
    if type(ns.db.known) == "table" then
        for n in pairs(ns.db.known) do AddName(pool, seen, n) end
    end
    table.sort(pool, function(a, b) return a:lower() < b:lower() end)
    return pool
end

--- Prefix of the whole name, or of any word in it ("shadow" -> "Nocturne
--- Shadowglide"). Empty text lists everything.
function Settings:Matches(text)
    text = Trim(text):lower()
    local out = {}
    for _, name in ipairs(self:Candidates()) do
        local low = name:lower()
        local hit = (text == "") or low:find(text, 1, true) == 1
        if not hit then
            for word in low:gmatch("[^%s%-]+") do
                if word:find(text, 1, true) == 1 then hit = true break end
            end
        end
        if hit then out[#out + 1] = name end
        if #out >= LIST_MAX then break end
    end
    return out
end

-- ------------------------------------------------------- the in-window list

local list, listRows
local activeBox, activeRole, activeLabel, activeRowY

local function HideList()
    if list then list:Hide() end
    activeBox, activeRole, activeLabel, activeRowY = nil, nil, nil, nil
end

local function EnsureList()
    if list then return list end
    list = CreateFrame("Frame", "QuartermasterAutoComplete", frame, "BackdropTemplate")
    list:SetSize(LIST_W, LIST_ROW_H + 6)
    list:SetFrameLevel((frame:GetFrameLevel() or 1) + 20)
    list:EnableMouse(true)
    list:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 8, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    list:SetBackdropColor(0, 0, 0, 0.92)
    list:Hide()
    return list
end

local function Apply(role, box, label)
    local text = Trim(box:GetText())
    if text:lower() == "-" or text:lower() == "none" then text = "" end
    Alts:Set(role, text)
    box:SetText(Alts:Toon(role) or "")
    -- A name you typed once is offered in every other box from now on.
    if text ~= "" then
        if type(ns.db.known) ~= "table" then ns.db.known = {} end
        ns.db.known[text] = true
    end
    ns.Print(("%s: %s"):format(label, (Alts:Toon(role) or "nobody")))
    if frame and frame.RefreshChips then frame.RefreshChips() end
end

local function Accept(name)
    if not (activeBox and name) then return end
    local box, role, label = activeBox, activeRole, activeLabel
    box:SetText(name)
    box:SetCursorPosition(#name)
    Apply(role, box, label)
    HideList()
end

local function ShowList(box, role, label, rowY)
    local matches = Settings:Matches(box:GetText())
    Settings.lastShow = {
        text = box:GetText() or "",
        matches = #matches,
        names = table.concat(matches, ", "),
    }
    -- An empty pool used to close the list, which reads as "it's broken".
    -- Show one grey hint row instead so the box explains itself.
    local hint
    if #matches == 0 then
        if Trim(box:GetText()) ~= "" then return HideList() end
        hint = "no toons known - type a name, or /qm who <Name>"
    end
    local l = EnsureList()
    activeBox, activeRole, activeLabel, activeRowY = box, role, label, rowY

    local count = hint and 1 or #matches
    local h = count * LIST_ROW_H + 6
    l:SetSize(LIST_W, h)
    l:ClearAllPoints()
    -- rowY is the distance from the window's top to this box's top edge; flip
    -- the list above the box when it would spill past the bottom edge.
    if rowY + 24 + 2 + h <= FRAME_H - 40 then
        l:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -2)
    else
        l:SetPoint("BOTTOMLEFT", box, "TOPLEFT", 0, 2)
    end

    for i = 1, count do
        local row = listRows[i]
        if not row then
            row = CreateFrame("Button", nil, l)
            row:SetHeight(LIST_ROW_H)
            row:SetPoint("TOPLEFT", 3, -(i - 1) * LIST_ROW_H - 3)
            row:SetPoint("TOPRIGHT", -3, -(i - 1) * LIST_ROW_H - 3)
            local t = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            t:SetPoint("LEFT", 4, 0)
            t:SetWidth(LIST_W - 16)
            t:SetJustifyH("LEFT")
            t:SetWordWrap(false)
            row.text = t
            local hl = row:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(row)
            hl:SetColorTexture(1, 1, 1, 0.12)
            row:SetScript("OnMouseDown", function(self) Accept(self.__name) end)
            listRows[i] = row
        end
        if hint then
            row.__name = nil
            row.text:SetText(hint)
            row.text:SetTextColor(0.55, 0.55, 0.55)
        else
            row.__name = matches[i]
            row.text:SetText(matches[i])
            row.text:SetTextColor(0.9, 0.9, 0.9)
        end
        row:Show()
    end
    for i = count + 1, #listRows do listRows[i]:Hide() end
    l:Show()
end

-- --------------------------------------------------------------- the window

local function RoleBox(role, label, rowY)
    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 20, -rowY + 4)
    title:SetJustifyH("LEFT")
    title:SetWidth(150)
    title:SetText(label)

    local box = CreateFrame("EditBox", "QuartermasterRole_" .. role.key, frame, "InputBoxTemplate")
    box:SetSize(160, 22)
    box:SetPoint("TOPLEFT", 175, -rowY)
    box:SetAutoFocus(false)
    box:SetMaxLetters(32)   -- "Firstname Lastname" can run past 24
    box:SetText(Alts:Toon(role.key) or "")

    box:SetScript("OnEnterPressed", function(self)
        Apply(role.key, self, label)
        HideList()
        self:ClearFocus()
    end)
    box:SetScript("OnEscapePressed", function(self)
        self:SetText(Alts:Toon(role.key) or "")
        HideList()
        self:ClearFocus()
    end)
    box:SetScript("OnEditFocusGained", function(self)
        ShowList(self, role.key, label, rowY)
    end)
    box:SetScript("OnEditFocusLost", function(self)
        -- A click on the list is a focus loss first: let it land.
        C_Timer.After(0.15, function()
            if not (list and list:IsShown()) then return end
            if list:IsMouseOver() then return end
            if activeBox == self then HideList() end
        end)
    end)
    box:SetScript("OnTextChanged", function(self, userInput)
        if userInput then ShowList(self, role.key, label, rowY) end
    end)
    box:SetScript("OnKeyDown", function(self, key)
        if key == "TAB" then
            local m = Settings:Matches(self:GetText())
            if m[1] then Accept(m[1]) end
        elseif key == "DOWN" or key == "UP" then
            local m = Settings:Matches(self:GetText())
            if #m == 0 then return end
            local cur = self.__cursor or 0
            if key == "DOWN" then cur = (cur % #m) + 1
            else cur = ((cur - 2) % #m) + 1 end
            self.__cursor = cur
            self:SetText(m[cur])
            self:SetCursorPosition(#m[cur])
        end
    end)

    ns.Eui.EditBox(box)
    boxes[role.key] = box
    return box
end

function Settings:Open()
    if not frame then Settings:Build() end
    frame:Show()
end

function Settings:Build()
    if frame then return frame end
    frame = CreateFrame("Frame", "QuartermasterSettings", UIParent, "BackdropTemplate")
    frame:SetSize(FRAME_W, FRAME_H)
    frame:SetPoint("CENTER")
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:SetClampedToScreen(true)
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    frame:SetScript("OnShow", function() ns.Eui.PaintShell(frame) end)
    frame:SetScript("OnHide", function()
        HideList()
        for _, box in pairs(boxes) do box:ClearFocus() end
    end)

    local close = CreateFrame("Button", nil, frame, "UIMenuButtonStretchTemplate")
    close:SetSize(24, 24)
    close:SetPoint("TOPRIGHT", -4, -4)
    close:SetText("X")
    close:SetScript("OnClick", function() frame:Hide() end)
    ns.Eui.CloseButton(close)

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    title:SetPoint("TOP", 0, -14)
    title:SetText("Quartermaster - Who is who")

    local help = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    help:SetPoint("TOPLEFT", 20, -42)
    help:SetJustifyH("LEFT")
    help:SetWidth(FRAME_W - 40)
    help:SetText("Click a box: the list shows toons you have used here (or type any name). "
        .. "Down/Up cycles, Tab or a click fills it, Enter saves, Esc cancels.")
    help:SetTextColor(0.7, 0.7, 0.7)

    listRows = {}
    local y = ROW_TOP
    for _, role in ipairs(Professions.ROLES) do
        RoleBox(role, role.label, y)
        y = y + ROW_STEP
    end

    local me = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    me:SetPoint("TOPLEFT", 20, -y - 2)
    me:SetText(("You are: %s"):format((ns.PlayerName and ns.PlayerName())
        or ns.Call({ "UnitName" }, "player") or "?"))
    me:SetTextColor(0.7, 0.7, 0.7)

    -- ---------------------------------------------------------------- gold
    local goldY = y + 30
    local goldLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    goldLabel:SetPoint("TOPLEFT", 20, -goldY + 4)
    goldLabel:SetWidth(150)
    goldLabel:SetJustifyH("LEFT")
    goldLabel:SetText("Keep on each toon")

    local goldBox = CreateFrame("EditBox", "QuartermasterKeepGold", frame, "InputBoxTemplate")
    goldBox:SetSize(100, 22)
    goldBox:SetPoint("TOPLEFT", 175, -goldY)
    goldBox:SetAutoFocus(false)
    goldBox:SetMaxLetters(12)
    goldBox:SetText(ns.Gold and ns.Gold.Keep() > 0 and tostring(ns.Gold.Keep() / 10000) or "")
    goldBox:SetScript("OnEnterPressed", function(self)
        local copper = ns.Gold:SetKeep(self:GetText())
        if copper == nil then
            ns.Print("couldn't read that amount - try 500 or 500g")
            self:SetText("")
        else
            self:SetText(copper > 0 and tostring(copper / 10000) or "")
            ns.Print(copper > 0
                and ("keeping %s on every toon"):format(ns.Prices.Money(copper))
                or "keep-amount cleared")
        end
        self:ClearFocus()
    end)
    goldBox:SetScript("OnEscapePressed", function(self)
        self:SetText(ns.Gold and ns.Gold.Keep() > 0 and tostring(ns.Gold.Keep() / 10000) or "")
        self:ClearFocus()
    end)
    ns.Eui.EditBox(goldBox)

    local goldHint = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    goldHint:SetPoint("LEFT", goldBox, "RIGHT", 8, 0)
    goldHint:SetText("gold, e.g. 500")
    goldHint:SetTextColor(0.55, 0.55, 0.55)
    frame.goldHint = goldHint

    local mailGold = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    mailGold:SetSize(150, 22)
    mailGold:SetPoint("BOTTOMLEFT", 20, 68)
    mailGold:SetText("Mail the extra")
    mailGold:SetScript("OnClick", function()
        local ok, why = ns.Gold:MailExcess()
        if not ok then ns.Print(why or "couldn't fill the mail") end
    end)
    ns.Eui.Button(mailGold)

    local ledgerLine = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    ledgerLine:SetPoint("TOPLEFT", 20, -goldY - 26)
    ledgerLine:SetWidth(FRAME_W - 40)
    ledgerLine:SetJustifyH("LEFT")
    ledgerLine:SetTextColor(0.7, 0.7, 0.7)
    frame.ledgerLine = ledgerLine

    local function RefreshLedger()
        if not (ns.Gold and frame.ledgerLine) then return end
        local rows, total = ns.Gold:Ledger()
        frame.ledgerLine:SetText(("tracked: %d toon(s), %s"):format(#rows, ns.Prices.Money(total)))
    end
    frame.RefreshLedger = RefreshLedger

    -- ------------------------------------------------------- your toons
    -- The same names the popup offers, but drawn IN the window: assigning a
    -- toon must never depend on a popup that might not appear.
    local chipsTitle = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    chipsTitle:SetPoint("TOPLEFT", 20, -goldY - 48)
    chipsTitle:SetText("Your toons - click one to fill the role box you last clicked")
    chipsTitle:SetTextColor(0.55, 0.55, 0.55)

    local chipTop = goldY + 66
    local chipButtons = {}

    local function RoleLabelFor(key)
        for _, role in ipairs(Professions.ROLES) do
            if role.key == key then return role.label end
        end
        return nil
    end

    local function AssignToChip(name)
        local role = activeRole
        if not role then
            for _, r in ipairs(Professions.ROLES) do
                if not Alts:Toon(r.key) then role = r.key break end
            end
        end
        if not role then
            ns.Print("click a role box first, then a name.")
            return
        end
        Alts:Set(role, name)
        local box = boxes[role]
        if box then box:SetText(Alts:Toon(role) or "") end
        if type(ns.db.known) ~= "table" then ns.db.known = {} end
        ns.db.known[name] = true
        ns.Print(("%s: %s"):format(RoleLabelFor(role) or role, name))
        if frame.RefreshChips then frame.RefreshChips() end
    end

    local function RefreshChips()
        local names = Settings:Candidates()
        local shownCount = math.min(#names, 6)
        for i = 1, shownCount do
            local chip = chipButtons[i]
            if not chip then
                chip = CreateFrame("Button", nil, frame)
                chip:SetSize(185, 18)
                local rowIndex = math.floor((i - 1) / 2)
                local column = (i - 1) % 2
                chip:SetPoint("TOPLEFT", 20 + column * 192, -chipTop - rowIndex * 20)
                local text = chip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                text:SetPoint("LEFT", 2, 0)
                text:SetWidth(178)
                text:SetJustifyH("LEFT")
                text:SetWordWrap(false)
                chip.text = text
                local highlight = chip:CreateTexture(nil, "HIGHLIGHT")
                highlight:SetAllPoints(chip)
                highlight:SetColorTexture(1, 1, 1, 0.08)
                chip:SetScript("OnClick", function(self)
                    if self.__name then AssignToChip(self.__name) end
                end)
                chipButtons[i] = chip
            end
            local name = names[i]
            chip.__name = name
            local held
            for _, role in ipairs(Professions.ROLES) do
                if ns.SameToon(Alts:Toon(role.key) or "", name) then held = role.label end
            end
            chip.text:SetText(held and ("%s  (%s)"):format(name, held) or name)
            chip:Show()
        end
        for i = shownCount + 1, #chipButtons do chipButtons[i]:Hide() end
        if shownCount == 0 then
            chipsTitle:SetText("Your toons - none known yet: type a name above, or /qm who <Name>")
        else
            chipsTitle:SetText("Your toons - click one to fill the role box you last clicked")
        end
    end
    frame.RefreshChips = RefreshChips

    local shown = frame.GetScript and frame:GetScript("OnShow")
    frame:SetScript("OnShow", function(self)
        if shown then shown(self) end
        RefreshLedger()
        RefreshChips()
    end)
    RefreshLedger()
    RefreshChips()

    local foot = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    foot:SetPoint("BOTTOM", 0, 18)
    foot:SetText("Saved account wide - every toon reads the same list.")
    foot:SetTextColor(0.55, 0.55, 0.55)

    -- Fill the roles this character actually has, on demand.
    local detect = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    detect:SetSize(150, 22)
    detect:SetPoint("BOTTOMRIGHT", -20, 40)
    detect:SetText("Use this toon's skills")
    detect:SetScript("OnClick", function()
        local filled = ns.FillRolesFromProfessions and ns.FillRolesFromProfessions() or {}
        for key, box in pairs(boxes) do
            box:SetText(Alts:Toon(key) or "")
        end
        if #filled == 0 then
            ns.Print("nothing to add: this toon's professions are already listed.")
        else
            ns.Print(("set: %s"):format(table.concat(filled, ", ")))
        end
    end)
    ns.Eui.Button(detect)

    -- Every slash command that mattered, as a button.
    local clearBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    clearBtn:SetSize(150, 22)
    clearBtn:SetPoint("BOTTOMLEFT", 20, 40)
    clearBtn:SetText("Clear classifications")
    clearBtn:SetScript("OnClick", function()
        ns.db.overrides = {}
        if ns.Main and ns.Main.Refresh then pcall(ns.Main.Refresh) end
        ns.Print("manual classifications cleared")
    end)
    ns.Eui.Button(clearBtn)

    local debugBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    debugBtn:SetSize(90, 22)
    debugBtn:SetPoint("BOTTOMRIGHT", -20, 40)
    debugBtn:SetText("Debug")
    debugBtn:SetScript("OnClick", function()
        for _, line in ipairs(ns.Settings:DebugReport()) do ns.Print(line) end
        for _, line in ipairs(ns.Settings:DebugOpen()) do ns.Print("  " .. line) end
    end)
    ns.Eui.Button(debugBtn)

    frame:Hide()
    ns.EscClose("QuartermasterSettings")
    return frame
end

-- The slash key must match the SlashCmdList entry: SLASH_QUARTERMASTER3
-- registered /qms on the MAIN handler, so /qms opened the bag window.
SLASH_QUARTERMASTERSETTINGS1 = "/qms"
SlashCmdList["QUARTERMASTERSETTINGS"] = function() Settings:Open() end

--------------------------------------------------------------------------------
-- Diagnostics: report what the settings window and its autocomplete actually
-- got, so a "it does nothing" report can be answered with facts from the
-- client instead of another guess.
--------------------------------------------------------------------------------

function Settings:DebugReport()
    local out = {}
    local saved = _G.QuartermasterDB
    local function count(t)
        local n = 0
        if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
        return n
    end
    out[#out + 1] = ("db: bound=%s same=%s keys=%d roles=%d known=%d overrides=%d gold=%d"):format(
        tostring(type(ns.db) == "table"), tostring(saved == ns.db),
        count(saved), count(ns.db.roles), count(ns.db.known),
        count(ns.db.overrides), count(ns.db.gold))
    out[#out + 1] = ("you: UnitName=%s | PlayerName=%s"):format(
        tostring(ns.Call({ "UnitName" }, "player")),
        tostring(ns.PlayerName and ns.PlayerName()))
    local pool = self:Candidates()
    local shownPool = {}
    for i = 1, math.min(#pool, 6) do shownPool[#shownPool + 1] = pool[i] end
    out[#out + 1] = ("pool: %d -> %s"):format(#pool, table.concat(shownPool, ", "))
    out[#out + 1] = ("window: built=%s shown=%s"):format(
        tostring(frame ~= nil), tostring(frame and frame:IsShown() or false))
    local last = self.lastShow
    if last then
        out[#out + 1] = ("last list: text=%q matches=%d [%s]"):format(
            tostring(last.text), last.matches or 0, tostring(last.names))
    else
        out[#out + 1] = "last list: never opened"
    end
    local panel = _G.QuartermasterAutoComplete
    if panel then
        local parent = panel.GetParent and panel:GetParent()
        out[#out + 1] = ("panel: shown=%s parent=%s"):format(
            tostring(panel:IsShown()), tostring(parent and parent:GetName() or "?"))
    else
        out[#out + 1] = "panel: not created yet"
    end
    local box = boxes.leatherworking
    out[#out + 1] = ("box: exists=%s text=%q focus=%s"):format(
        tostring(box ~= nil), tostring(box and box:GetText() or ""),
        tostring(box and box.HasFocus and box:HasFocus() or false))
    return out
end

--- Force-open the autocomplete on a role box and report what happened. This is
--- the "does it actually draw" test: it drives the very same handler the
--- player's click drives.
function Settings:DebugOpen(roleKey)
    roleKey = roleKey or "leatherworking"
    if not frame then Settings:Build() end
    frame:Show()
    local box = boxes[roleKey]
    if not box then return { "no box for " .. tostring(roleKey) } end
    local handler = box.GetScript and box:GetScript("OnEditFocusGained")
    if not handler then return { "box has no OnEditFocusGained handler" } end
    box:SetText("")
    local ok, err = pcall(handler, box)
    local panel = _G.QuartermasterAutoComplete
    local out = {
        ("handler ran=%s%s"):format(tostring(ok), ok and "" or (" :: " .. tostring(err))),
        ("panel: created=%s shown=%s"):format(
            tostring(panel ~= nil), tostring(panel and panel:IsShown() or false)),
    }
    if self.lastShow then
        out[#out + 1] = ("matches for empty box: %d [%s]"):format(
            self.lastShow.matches or 0, tostring(self.lastShow.names))
    end
    return out
end

ns.Settings = Settings
