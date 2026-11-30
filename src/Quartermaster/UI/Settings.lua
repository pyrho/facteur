-- UI/Settings.lua
-- The one settings page: who is who (every profession role and the bank alt,
-- saved account wide) and the Gold column (every recorded purse, the account
-- keep-amount and this toon's own). /qms (or /qm s) opens it; /gold opens the
-- same window with the Gold column called out (QM-014).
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
-- The Gold column's widgets (QM-014). File scope so RefreshGold can redraw
-- them when money changes, not only when the window is built.
local ledgerRows, accountBox, toonBox, goldStatus, goldTotal, goldTitle = {}, nil, nil, nil, nil, nil

local FRAME_W, FRAME_H = 700, 620   -- QM-023: +20 for the notes line above the role boxes
local HEAD_H = 38                    -- title band, same height as /qm's
local FOOT_H = 96                    -- footer band behind the bottom buttons
-- QM-023: the first role box sits 16px lower than it used to, to make room for
-- the one-line "profession routing is off" note above them.
local ROW_TOP, ROW_STEP = 112, 28
local LIST_W, LIST_ROW_H = 210, 20
local LIST_MAX = 6

-- The Gold column (QM-014): the ledger the deleted /gold window used to draw,
-- on the same page as who-is-who. Everything here is exact (Gold.BoxMoney):
-- a purse the player cannot retype is a bug, not a rounding choice.
local COL_G = 420                    -- gold column's left edge
local GOLD_TOP = 112                 -- first ledger row, from the window top
local GOLD_STEP = 18
local GOLD_ROWS = 10                 -- drawn before "+N more"
local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"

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
local activeBox, activeRole, activeLabel

local function HideList()
    if list then list:Hide() end
    activeBox, activeRole, activeLabel = nil, nil, nil
end

local function EnsureList()
    if list then return list end
    list = CreateFrame("Frame", "QuartermasterAutoComplete", frame, "BackdropTemplate")
    list:SetSize(LIST_W, LIST_ROW_H + 6)
    list:SetFrameLevel((frame:GetFrameLevel() or 1) + 20)
    list:EnableMouse(true)
    -- QM-013: the list wears the same black glass and hairline outline as the
    -- window it hangs under; without the skin layer it keeps the tooltip look.
    if ns.Skin and ns.Skin.Popup then
        ns.Skin.Popup(list)
    else
        list:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 8, edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        list:SetBackdropColor(0, 0, 0, 0.92)
    end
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
    activeBox, activeRole, activeLabel = box, role, label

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
            local hv = (ns.Skin and ns.Skin.T and ns.Skin.T.hover) or { 1, 1, 1, 0.12 }
            hl:SetColorTexture(hv[1], hv[2], hv[3], hv[4])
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

-- ------------------------------------------------------------- the gold column

--- A one-pixel rule, so the two columns read apart without a second backdrop.
local function Hairline(parent, x, topY, bottomY)
    local t = parent:CreateTexture(nil, "BORDER")
    t:SetTexture(WHITE8X8)
    local col = (ns.Skin and ns.Skin.T and ns.Skin.T.divider) or { 1, 1, 1, 0.10 }
    t:SetVertexColor(col[1], col[2], col[3], col[4] or 0.10)
    t:SetWidth(1)
    t:SetPoint("TOPLEFT", parent, "TOPLEFT", x, topY)
    t:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", x, bottomY)
    return t
end

--- Ledger row i: the character's name left, its exact purse right.
local function LedgerRow(i)
    local row = ledgerRows[i]
    if row then return row end
    row = CreateFrame("Frame", nil, frame)
    row:SetHeight(GOLD_STEP)
    row:SetPoint("TOPLEFT", frame, "TOPLEFT", COL_G, -(GOLD_TOP + (i - 1) * GOLD_STEP))
    row:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -20, -(GOLD_TOP + (i - 1) * GOLD_STEP))
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.name:SetPoint("LEFT", 0, 0)
    row.name:SetWidth(150)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.money = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.money:SetPoint("RIGHT", 0, 0)
    row.money:SetJustifyH("RIGHT")
    row.money:SetWordWrap(false)
    ledgerRows[i] = row
    return row
end

--- Redraw the Gold column from saved state: every recorded purse, both keep
--- boxes, the rule that is in force and what it would send on. Called on show,
--- after a keep edit and on PLAYER_MONEY, so the page never shows a stale purse.
local function RefreshGold()
    if not frame or not ns.Gold then return end
    local rows, total = ns.Gold:Ledger()
    local shown = math.min(#rows, GOLD_ROWS)
    for i = 1, shown do
        local row = LedgerRow(i)
        local entry = rows[i]
        row.name:SetText(entry.isMe and (entry.name .. " (you)") or entry.name)
        row.name:SetTextColor(0.95, 0.95, 0.97)
        row.money:SetText(ns.Gold.BoxMoney(entry.copper))
        row.money:SetTextColor(1.0, 0.82, 0.25)
        row:Show()
        -- QM-013: the ledger wears the same alternating band as the list rows
        -- when the skin layer is present (guarded: the page works without it).
        if ns.Skin and ns.Skin.RowStripe then ns.Skin.RowStripe(row, i) end
    end
    for i = shown + 1, #ledgerRows do ledgerRows[i]:Hide() end
    if shown == 0 then
        local row = LedgerRow(1)
        row.name:SetText("no character recorded yet")
        row.name:SetTextColor(0.55, 0.55, 0.55)
        row.money:SetText("")
        row:Show()
    end
    if goldTotal then
        local more = #rows > GOLD_ROWS and (" (+%d more)"):format(#rows - GOLD_ROWS) or ""
        goldTotal:SetText(("total %s across %d toon(s)%s"):format(
            ns.Gold.BoxMoney(total), #rows, more))
    end

    local account = ns.Gold.AccountKeep()
    if accountBox then
        accountBox:SetText(account > 0 and ns.Gold.BoxMoney(account) or "")
    end
    local toon = ns.Gold.ToonKeep()
    if toonBox then
        toonBox:SetText(toon and ns.Gold.BoxMoney(toon) or "")
    end

    if not goldStatus then return end
    local keep = ns.Gold.Keep()
    local bank = ns.Alts and ns.Alts:Bank()
    if ns.Gold.IsBank() then
        goldStatus:SetText(ns.Gold.BankLine())
    elseif keep <= 0 then
        goldStatus:SetText("set a keep amount - a Fill mail to the bank alt then carries whatever is over it")
    elseif not bank or bank == "" then
        goldStatus:SetText("set a bank alt above - a Fill mail to it carries whatever is over the keep")
    else
        local excess, carried = ns.Gold:Excess()
        local which = ns.Gold.KeepSource() == "toon" and "this toon's amount" or "the account amount"
        goldStatus:SetText(("you carry %s - %s over the keep (%s), for %s"):format(
            ns.Gold.BoxMoney(carried), ns.Gold.BoxMoney(excess or 0), which, bank))
    end
end
Settings.RefreshGold = RefreshGold

--- The Gold column: ledger + both keep boxes + the rule in force. Its own
--- function so Settings:Build stays under the Lua 5.1 upvalue budget.
local function BuildGold()
    goldTitle = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    goldTitle:SetPoint("TOPLEFT", COL_G, -74)
    goldTitle:SetText("GOLD")
    goldTitle:SetTextColor(0.95, 0.95, 0.97)
    -- QM-013: the same accent underline as WHO IS WHO.
    if ns.Skin then ns.Skin.TitleRule(frame, goldTitle) end

    -- QM-026: the gold-over-time graph, one button away. UI/GoldGraph.lua loads
    -- AFTER this file (toc order), so the module is read at CLICK time.
    local graphBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    graphBtn:SetSize(56, 20)
    graphBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -20, -72)
    graphBtn:SetText("Graph")
    graphBtn:SetScript("OnClick", function()
        local graph = ns.GoldGraph
        if type(graph) == "table" and type(graph.Toggle) == "function" then
            graph.Toggle()
        else
            ns.Print("gold graph module not loaded (UI/GoldGraph.lua)")
        end
    end)
    ns.Eui.Button(graphBtn)

    local sub = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    sub:SetPoint("TOPLEFT", COL_G, -94)
    sub:SetText("each character's purse, richest first")
    sub:SetTextColor(0.55, 0.55, 0.55)

    -- Ledger rows are made on demand by LedgerRow; the pool tops out at
    -- GOLD_ROWS and the total line says how many are not drawn.
    goldTotal = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    goldTotal:SetPoint("TOPLEFT", COL_G, -(GOLD_TOP + GOLD_ROWS * GOLD_STEP + 4))
    goldTotal:SetJustifyH("LEFT")
    goldTotal:SetTextColor(0.7, 0.7, 0.7)

    local accountY = GOLD_TOP + GOLD_ROWS * GOLD_STEP + 26
    local accountLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    accountLabel:SetPoint("TOPLEFT", COL_G, -accountY)
    accountLabel:SetText("keep on each toon")
    accountLabel:SetTextColor(0.9, 0.9, 0.9)

    accountBox = CreateFrame("EditBox", "QuartermasterKeepGold", frame, "InputBoxTemplate")
    accountBox:SetSize(100, 22)
    accountBox:SetPoint("TOPLEFT", COL_G, -(accountY + 16))
    accountBox:SetAutoFocus(false)
    accountBox:SetMaxLetters(12)
    accountBox:SetScript("OnEnterPressed", function(self)
        local copper = ns.Gold.SetKeep(self:GetText())
        if copper == nil then
            ns.Print("couldn't read that amount - type 500, 5g 41s, 150s20c or 1c")
        else
            ns.Print(copper > 0
                and ("keeping %s on every toon"):format(ns.Prices.Money(copper))
                or "keep-amount cleared")
        end
        self:ClearFocus()
        RefreshGold()
    end)
    accountBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        RefreshGold()
    end)
    ns.Eui.EditBox(accountBox)

    local accountHint = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    accountHint:SetPoint("LEFT", accountBox, "RIGHT", 8, 0)
    accountHint:SetText("e.g. 500 / 5g 41s / 1c")
    accountHint:SetTextColor(0.55, 0.55, 0.55)

    local toonY = accountY + 52
    local toonLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    toonLabel:SetPoint("TOPLEFT", COL_G, -toonY)
    toonLabel:SetText("keep on this toon")
    toonLabel:SetTextColor(0.9, 0.9, 0.9)

    toonBox = CreateFrame("EditBox", "QuartermasterKeepToon", frame, "InputBoxTemplate")
    toonBox:SetSize(100, 22)
    toonBox:SetPoint("TOPLEFT", COL_G, -(toonY + 16))
    toonBox:SetAutoFocus(false)
    toonBox:SetMaxLetters(12)
    toonBox:SetScript("OnEnterPressed", function(self)
        local copper = ns.Gold.SetToonKeep(self:GetText())
        if copper == nil then
            ns.Print("couldn't save this toon's amount - type 200, 2g 30s or 1c (0 clears it)")
        end
        self:ClearFocus()
        RefreshGold()
    end)
    toonBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        RefreshGold()
    end)
    ns.Eui.EditBox(toonBox)

    local toonHint = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    toonHint:SetPoint("LEFT", toonBox, "RIGHT", 8, 0)
    toonHint:SetText("blank = the account amount")
    toonHint:SetTextColor(0.55, 0.55, 0.55)

    goldStatus = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    goldStatus:SetPoint("TOPLEFT", COL_G, -(toonY + 52))
    goldStatus:SetWidth(FRAME_W - COL_G - 20)
    goldStatus:SetJustifyH("LEFT")
    goldStatus:SetTextColor(0.7, 0.7, 0.7)

    local foot = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    foot:SetPoint("TOPLEFT", COL_G, -(toonY + 120))
    foot:SetWidth(FRAME_W - COL_G - 20)
    foot:SetJustifyH("LEFT")
    foot:SetText("nothing is sent until you press Send in the mailbox")
    foot:SetTextColor(0.45, 0.45, 0.45)
end

-- ------------------------------------------------- QM-020c: Everyone needs
-- The per-item floors (Judge:SetMinimum), listed with a Clear button each. The
-- right-click prompt in the /qm window writes them; this is where they are
-- read back, one by one or all at once. Display + clear only.

local FLOOR_ROWS = 3                 -- drawn before "+N more"
local FLOOR_STEP = 20
local floorUI = { rows = {} }

local function FloorItemName(id)
    local name = ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, id)
    if type(name) == "string" and name ~= "" then return name end
    return "item " .. tostring(id)
end

--- Every floor as { id, n, name }, by item name then id.
local function FloorList()
    local list = {}
    local floors = type(ns.db) == "table" and ns.db.minPerToon
    if type(floors) ~= "table" then return list end
    for id in pairs(floors) do
        local n = ns.Judge and ns.Judge:Minimum(id)
        if n and n > 0 then list[#list + 1] = { id = tonumber(id), n = n, name = FloorItemName(id) } end
    end
    table.sort(list, function(a, b)
        local an, bn = a.name:lower(), b.name:lower()
        if an == bn then return a.id < b.id end
        return an < bn
    end)
    return list
end

local function RedrawMain()
    if ns.Main and ns.Main.Refresh then pcall(ns.Main.Refresh) end
end

--- Redraw the section from saved state: on build, on show, after a clear.
local function RefreshFloors()
    if not floorUI.title then return end
    local list = FloorList()
    for i = 1, FLOOR_ROWS do
        local row, e = floorUI.rows[i], list[i]
        if e then
            row.__id, row.__name = e.id, e.name
            row.name:SetText(e.name)
            row.count:SetText(("at least %d"):format(e.n))
            row:Show()
        else
            row.__id, row.__name = nil, nil
            row:Hide()
        end
    end
    if #list == 0 then
        floorUI.empty:Show()
    else
        floorUI.empty:Hide()
    end
    if #list > FLOOR_ROWS then
        floorUI.more:SetText(("+%d more - clear one to see the next"):format(#list - FLOOR_ROWS))
        floorUI.more:Show()
    else
        floorUI.more:SetText("")
        floorUI.more:Hide()
    end
    if #list > 0 then floorUI.clearAll:Show() else floorUI.clearAll:Hide() end
end
Settings.RefreshFloors = RefreshFloors

local function ClearFloor(row)
    local id = row.__id
    if not id then return end
    ns.Judge:ClearMinimum(id)
    ns.Print(("minimum cleared for %s"):format(row.__name or FloorItemName(id)))
    RefreshFloors()
    RedrawMain()
end

--- The section under the toon chips. Its own function so Settings:Build stays
--- under the Lua 5.1 upvalue budget.
local function BuildFloors(top)
    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 20, -top)
    title:SetText("Everyone needs")
    title:SetTextColor(0.95, 0.95, 0.97)
    if ns.Skin then ns.Skin.TitleRule(frame, title) end
    floorUI.title = title

    local clearAll = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    clearAll:SetSize(80, 18)
    clearAll:SetPoint("TOPLEFT", 300, -(top - 2))
    clearAll:SetText("Clear all")
    clearAll:SetScript("OnClick", function()
        for _, e in ipairs(FloorList()) do ns.Judge:ClearMinimum(e.id) end
        ns.Print("all minimums cleared")
        RefreshFloors()
        RedrawMain()
    end)
    ns.Eui.Button(clearAll)
    floorUI.clearAll = clearAll

    for i = 1, FLOOR_ROWS do
        local row = CreateFrame("Frame", nil, frame)
        row:SetSize(360, 18)
        row:SetPoint("TOPLEFT", 20, -(top + 24 + (i - 1) * FLOOR_STEP))
        row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.name:SetPoint("LEFT", 0, 0)
        row.name:SetWidth(190)
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)
        row.name:SetTextColor(0.9, 0.9, 0.9)
        row.count = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.count:SetPoint("LEFT", 200, 0)
        row.count:SetWidth(80)
        row.count:SetJustifyH("LEFT")
        row.count:SetWordWrap(false)
        row.count:SetTextColor(1.0, 0.82, 0.25)
        row.clear = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.clear:SetSize(60, 18)
        row.clear:SetPoint("LEFT", 290, 0)
        row.clear:SetText("Clear")
        row.clear:SetScript("OnClick", function() ClearFloor(row) end)
        ns.Eui.Button(row.clear)
        row:Hide()
        floorUI.rows[i] = row
    end

    local empty = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    empty:SetPoint("TOPLEFT", 20, -(top + 24))
    empty:SetWidth(370)
    empty:SetJustifyH("LEFT")
    empty:SetText("none set - right-click an item in /qm: Everyone needs at least...")
    empty:SetTextColor(0.55, 0.55, 0.55)
    floorUI.empty = empty

    local more = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    more:SetPoint("TOPLEFT", 20, -(top + 24 + FLOOR_ROWS * FLOOR_STEP))
    more:SetJustifyH("LEFT")
    more:SetTextColor(0.55, 0.55, 0.55)
    more:Hide()
    floorUI.more = more
end

--- Open the page. `where == "gold"` (/gold) puts the eye on the Gold column:
--- the layout is fixed, so nothing scrolls -- the header takes the accent for a
--- moment and fades back.
function Settings:Open(where)
    if not frame then Settings:Build() end
    frame:Show()
    RefreshGold()
    RefreshFloors()
    if where == "gold" and goldTitle then
        goldTitle:SetTextColor(1.0, 0.82, 0.25)
        if C_Timer and C_Timer.After then
            C_Timer.After(2, function()
                if goldTitle then goldTitle:SetTextColor(0.95, 0.95, 0.97) end
            end)
        end
    end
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

    -- QM-013: the same black glass, hairline outline, title band, accent rule
    -- and footer band the /qm window wears, from UI/Skin.lua. Without the skin
    -- layer the page keeps the plain dialog backdrop it always had.
    local px = 1
    if ns.Skin then
        px = ns.Skin.Px and ns.Skin.Px(frame) or 1
        ns.Skin.Ground(frame, px)
        ns.Skin.HeaderBar(frame, HEAD_H, px)
        ns.Skin.AccentRule(frame, HEAD_H, px)
        ns.Skin.FooterBar(frame, FOOT_H, px)
    else
        frame:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 11, right = 12, top = 12, bottom = 11 },
        })
    end
    frame:SetScript("OnShow", function() ns.Eui.PaintShell(frame) end)
    frame:SetScript("OnHide", function()
        HideList()
        for _, box in pairs(boxes) do box:ClearFocus() end
        -- QM-028: the debug copy window is opened from this page's "Copy debug"
        -- button and is NOT in UISpecialFrames any more (one ESC used to close
        -- the page, the dump and the /qm window together), so the page owns it:
        -- hiding the page takes the dump with it. Looked up at hide time --
        -- Logic/Debug.lua is loaded before this file but builds the window
        -- lazily, so a nil module at build time is normal.
        local dbg = ns.Debug
        if type(dbg) == "table" and type(dbg.Hide) == "function" then pcall(dbg.Hide) end
    end)

    local close = CreateFrame("Button", nil, frame, "UIMenuButtonStretchTemplate")
    close:SetSize(24, 24)
    close:SetPoint("TOPRIGHT", -4, -4)
    close:SetText("X")
    close:SetScript("OnClick", function() frame:Hide() end)
    ns.Eui.CloseButton(close)

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    title:SetPoint("TOP", 0, -14)
    title:SetText("Quartermaster - Settings")
    -- QM-013: the version chip on the title band, left of the close button.
    -- It never takes a click, so a drag on the band still moves the window.
    if ns.Skin then ns.Skin.VersionChip(frame, close) end

    local help = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    help:SetPoint("TOPLEFT", 20, -40)
    help:SetJustifyH("LEFT")
    help:SetWidth(COL_G - 40)
    help:SetText("Click a box: the list shows toons you have used here (or type any name). "
        .. "Down/Up cycles, Tab or a click fills it, Enter saves, Esc cancels.")
    help:SetTextColor(0.7, 0.7, 0.7)

    -- One page, two columns: who-is-who on the left, gold on the right (QM-014).
    Hairline(frame, COL_G - 20, -70, 70)

    local whoTitle = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    whoTitle:SetPoint("TOPLEFT", 20, -74)
    whoTitle:SetText("WHO IS WHO")
    whoTitle:SetTextColor(0.95, 0.95, 0.97)
    -- QM-013: a one-pixel accent underline, the same treatment the /qm section
    -- headers wear (the label itself is QM-008's, untouched).
    if ns.Skin then ns.Skin.TitleRule(frame, whoTitle) end

    -- QM-023: the roles are still stored and still drive the bank alt, the
    -- floor roster and the mail candidates -- but they no longer route a
    -- material anywhere. One line says so, above the boxes.
    local note = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    note:SetPoint("TOPLEFT", 20, -96)
    note:SetText("Profession routing is off - materials go to the auction house.")
    note:SetTextColor(0.55, 0.55, 0.55)

    listRows = {}
    local y = ROW_TOP
    for _, role in ipairs(Professions.ROLES) do
        RoleBox(role, role.label, y)
        y = y + ROW_STEP
    end

    local me = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    me:SetPoint("TOPLEFT", 20, -y - 2)
    me:SetText((("You are: %s"):format((ns.PlayerName and ns.PlayerName())
        or ns.Call({ "UnitName" }, "player") or "?")))
    me:SetTextColor(0.7, 0.7, 0.7)

    -- ---------------------------------------------------------------- gold
    -- The column the standalone /gold window used to own (QM-014).
    BuildGold()

    -- ------------------------------------------------------- your toons
    -- The same names the popup offers, but drawn IN the window: assigning a
    -- toon must never depend on a popup that might not appear.
    local chipsTitle = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    chipsTitle:SetPoint("TOPLEFT", 20, -(y + 22))
    chipsTitle:SetText("Your toons - click one to fill the role box you last clicked")
    chipsTitle:SetTextColor(0.55, 0.55, 0.55)

    local chipTop = y + 38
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
                local hv = (ns.Skin and ns.Skin.T and ns.Skin.T.hover) or { 1, 1, 1, 0.08 }
                highlight:SetColorTexture(hv[1], hv[2], hv[3], hv[4])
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
        RefreshGold()
        RefreshFloors()
        RefreshChips()
    end)
    RefreshGold()
    RefreshChips()
    -- QM-020c: the "Everyone needs" section sits under the toon chips (the last
    -- chip row ends at chipTop + 60), clear of the footer band.
    BuildFloors(chipTop + 68)
    RefreshFloors()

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

    -- QM-016: quest items never showed anything actionable, so the window
    -- hides them by default. This is the one switch that says otherwise, and it
    -- is saved account wide like every other setting.
    local questBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    questBtn:SetSize(170, 22)
    questBtn:SetPoint("BOTTOMLEFT", 20, 68)
    local function PaintQuest()
        questBtn:SetText("Quest items: " .. (ns.db.showQuestItems and "shown" or "hidden"))
    end
    questBtn:SetScript("OnClick", function()
        ns.db.showQuestItems = not ns.db.showQuestItems or nil
        PaintQuest()
        if ns.Main and ns.Main.Refresh then pcall(ns.Main.Refresh) end
    end)
    ns.Eui.Button(questBtn)
    PaintQuest()

    -- The full state dump: chat summary + a read-only copy window. The old
    -- autocomplete diagnostics moved to /qm debug settings and /qm debug open.
    local debugBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    debugBtn:SetSize(150, 22)
    debugBtn:SetPoint("BOTTOMRIGHT", -20, 68)
    debugBtn:SetText("Copy debug")
    debugBtn:SetScript("OnClick", function()
        if ns.Debug and ns.Debug.Run then ns.Debug.Run() else ns.Print("debug module missing") end
    end)
    ns.Eui.Button(debugBtn)

    -- QM-022: the diagnostics menu -- Dump / Mail / Self-test with their copy
    -- buttons, so none of it needs a slash line typed. UI/DebugMenu.lua loads
    -- AFTER this file (toc order), so the module is looked up at CLICK time and
    -- nothing is touched at load: a missing module says so instead of throwing
    -- while the page is built.
    local diagBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    diagBtn:SetSize(110, 22)
    diagBtn:SetPoint("BOTTOMRIGHT", -178, 68)
    diagBtn:SetText("Diagnostics")
    diagBtn:SetScript("OnClick", function(self)
        local menu = ns.DebugMenu
        if type(menu) == "table" and type(menu.Toggle) == "function" then
            menu:Toggle(self)
        else
            ns.Print("diagnostics module not loaded (UI/DebugMenu.lua)")
        end
    end)
    ns.Eui.Button(diagBtn)

    frame:Hide()
    -- QM-028 / the 0.19.5 rule: NOT in UISpecialFrames. CloseSpecialWindows()
    -- hides EVERY listed shown frame in one pass, so a registered page made one
    -- ESC at a mailbox close the /qm window and this page together. The page
    -- closes on its own X button; an edit box's ESC reverts that box only.
    return frame
end

-- The slash key must match the SlashCmdList entry: SLASH_QUARTERMASTER3
-- registered /qms on the MAIN handler, so /qms opened the bag window.
SLASH_QUARTERMASTERSETTINGS1 = "/qms"
SlashCmdList["QUARTERMASTERSETTINGS"] = function() Settings:Open() end

-- /gold lands on the same page with the Gold column called out (QM-014: the
-- standalone gold window and its "Mail the extra" button are gone; the ledger
-- and both keep boxes live here now).
SLASH_QUARTERMASTERGOLD1 = "/gold"
SlashCmdList["QUARTERMASTERGOLD"] = function() Settings:Open("gold") end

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
    -- The probe must not damage the page: this used to blank the box for good, and
    -- the next Enter applied the empty text, silently unassigning the role (0.19.5).
    local before = box:GetText()
    box:SetText("")
    local ok, err = pcall(handler, box)
    box:SetText(before or "")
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
