-- UI/Settings.lua
-- The one settings page: who is who (QM-031: the bank alt, the only role left)
-- and the Gold column -- the account keep-amount and this toon's own. QM-038:
-- the purse readout (the per-character ledger, the account total and the surplus
-- sentence) lives on the GOLD tab now, so this page keeps the two keep boxes and
-- nothing else that only displays gold. QM-032: it is a PAGE of the one /fac
-- window now (the SETTINGS tab),
-- built by Settings.BuildPage(parent) from UI/Tabs.lua -- no window of its own, no
-- close button, no Escape handling. /fs (or /fac s) and the minimap right-click
-- land on the tab; /gold lands on it with the Gold column called out (QM-014).
--
-- Names in this client are "Firstname Lastname" with a space, so every box
-- has an autocomplete list. THE LIST IS A CHILD OF THIS WINDOW, never a frame
-- parented to UIParent: a top-level panel survives its owner and stayed on
-- screen as a stray black box after the window closed. Parented here, it is
-- hidden by the window itself, it cannot outlive /fs, and it cannot draw over
-- the game outside these edges. It also flips above the box when there is no
-- room underneath.
--
-- The candidate pool is Facteur's OWN memory: names assigned to a role
-- plus every character recorded at PLAYER_LOGIN. No other addon is read.
--
-- CreateFrame is a global, not a frame method.

local _, ns = ...
local Alts, Professions = ns.Alts, ns.Professions

local Settings = {}
local frame
local boxes = {}

-- QM-061: every string on this page states its size in PHYSICAL pixels. The
-- template name only picks the face and its flags; the DESIGN size is the role
-- (Skin.PX), and Skin.TextPx divides it by the live uiScale. Handing the
-- template's own 10/12 UI px straight to SetFont rendered 6.4 / 7.68 device px
-- at the player's 0.64 -- fractional, so the client snapped the glyph quad and
-- dropped the bottom row. That is the clipping he reported, on this page too.
local function FS(parent, template, role)
    local fs = ns.FontString(parent, nil, "OVERLAY", template)
    if fs and ns.Skin and type(ns.Skin.TextPx) == "function" then
        local PX = ns.Skin.PX or {}
        ns.Skin.TextPx(fs, PX[role or "body"] or 8)
    end
    return fs
end
-- The Gold column's three inputs (QM-014, QM-048). File scope so RefreshGold can
-- refill them when money changes, not only when the window is built.
local accountBox, toonBox, goldTargetBox, goldTitle = nil, nil, nil, nil

-- QM-032: the page fills the area under the title band and the tab bar of the
-- 620x560 window (Tabs.PAGE_W x Tabs.PAGE_H = 618x497); every offset below is
-- measured from the PAGE's top-left, not the window's.
local FRAME_W, FRAME_H = 618, 497
local FOOT_H = 64                    -- footer band behind the bottom button row
-- QM-031: one box (the bank alt). QM-092/QM-093: a second role -- the enchanter
-- -- appears from Professions.ROLES, so the page asks two questions now.
local ROW_TOP, ROW_STEP = 76, 28
local LIST_W, LIST_ROW_H = 210, 20
local LIST_MAX = 6

-- The Gold column (QM-014). QM-038: only the two keep inputs are left here --
-- the per-character ledger, the account total and the surplus sentence are the
-- GOLD tab's now. The amounts themselves stay exact (Gold.BoxMoney): a value the
-- player cannot retype is a bug, not a rounding choice.
local COL_G = 330                    -- gold column's left edge (QM-032: 618 wide, was 700)
local GOLD_ROW_TOP = 76              -- first keep label, from the page top (= ROW_TOP)
local GOLD_ROW_STEP = 52             -- label -> its box -> the next label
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
--- QM-031: the bank alt plus the names the player has actually used. QM-093:
--- the enchanter too -- it is a role with its own box, so it belongs in every
--- list that offers a toon (the autocomplete and the "your toons" chips).
--- Older profession entries in ns.db.roles are NOT read.
function Settings:Candidates()
    local pool, seen = {}, {}
    if Alts and Alts.Bank then AddName(pool, seen, Alts:Bank()) end
    if Alts and Alts.Enchanter then AddName(pool, seen, Alts:Enchanter()) end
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
    list = CreateFrame("Frame", "FacteurAutoComplete", frame, "BackdropTemplate")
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
    -- QM-093: the placeholder follows the SAVE, not the keystroke -- an empty
    -- box after Enter shows its hint again.
    if box.SyncHint then box.SyncHint(box) end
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
        hint = "no toons known - type a name, or /fac who <Name>"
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
            local t = FS(row, "GameFontNormalSmall", "body")
            t:SetPoint("LEFT", 4, 0)
            t:SetWidth(LIST_W - 16)
            t:SetJustifyH("LEFT")
            t:SetWordWrap(false)
            row.text = t
            local hl = row:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(row)
            local hv = (ns.Skin and ns.Skin.T and ns.Skin.T.hover) or { 1, 1, 1, 0.07 }
            hl:SetColorTexture(hv[1], hv[2], hv[3], hv[4])
            row:SetScript("OnMouseDown", function(self) Accept(self.__name) end)
            listRows[i] = row
        end
        if hint then
            row.__name = nil
            row.text:SetText(hint)
            ns.PaintText(row.text, ns.Ink("textMuted"))
        else
            row.__name = matches[i]
            row.text:SetText(matches[i])
            ns.PaintText(row.text, ns.Ink("text"))
        end
        row:Show()
    end
    for i = count + 1, #listRows do listRows[i]:Hide() end
    l:Show()
end

-- --------------------------------------------------------------- the window

--- QM-093: the box's own caption while it is empty. A titled box with no answer
--- is a riddle -- "Enchanter" alone does not say whether it is a profession, a
--- target or a filter. The text is the control's placeholder, so it costs no
--- vertical space (a second line per role pushed the floors list onto the
--- tooltip switch row). A role added to ROLES later needs no UI edit to exist,
--- only a line here to explain itself.
local ROLE_HINT = {
    bank = "the toon your AH pile and gold surplus go to",
    enchanter = "who turns your greens into dust",
}

local function RoleBox(role, label, rowY)
    local title = FS(frame, "GameFontNormal", "header")
    title:SetPoint("TOPLEFT", 20, -rowY + 4)
    title:SetJustifyH("LEFT")
    title:SetWidth(96)
    title:SetText(label)

    local box = CreateFrame("EditBox", "FacteurRole_" .. role.key, frame, "InputBoxTemplate")
    box:SetSize(170, 22)
    box:SetPoint("TOPLEFT", 122, -rowY)
    box:SetAutoFocus(false)
    box:SetMaxLetters(32)   -- "Firstname Lastname" can run past 24
    box:SetText(Alts:Toon(role.key) or "")

    -- QM-093: the placeholder. Shown only while the box is empty, exactly like
    -- the filter box's "filter by name" (Main.BuildFilterRow) -- one vocabulary
    -- for "type a name here", not two.
    local hint = FS(box, "GameFontNormalSmall", "meta")
    hint:SetPoint("LEFT", box, "LEFT", 6, 0)
    hint:SetWidth(158)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(false)
    hint:SetText(ROLE_HINT[role.key] or "")
    ns.PaintText(hint, ns.Ink("textMuted"))
    box.__hint = hint
    box.__roleKey = role.key
    local function SyncHint(self)
        if (self:GetText() or "") == "" then hint:Show() else hint:Hide() end
    end
    box.SyncHint = SyncHint
    SyncHint(box)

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
        SyncHint(self)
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

-- QM-108: the chart's AXIS switch (does the x-domain grow to the projected
-- date?). Declared HERE, defined with the switch vocabulary below (it needs
-- OutlineSquare, which is a later local), so BuildGold can call it.
local BuildExtendSwitch
local extendSwitch

--- A one-pixel rule, so the two columns read apart without a second backdrop.
local function Hairline(parent, x, topY, bottomY)
    local t = parent:CreateTexture(nil, "BORDER")
    t:SetTexture(WHITE8X8)
    local col = (ns.Skin and ns.Skin.T and ns.Skin.T.divider) or { 1, 1, 1, 0.10 }
    ns.PaintTex(t, col, col[4] or 0.10)
    t:SetWidth(1)
    t:SetPoint("TOPLEFT", parent, "TOPLEFT", x, topY)
    t:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", x, bottomY)
    return t
end

--- Redraw the two keep boxes from saved state. Called on show, after a keep edit
--- and on PLAYER_MONEY, so the page never shows a stale amount.
--- QM-038: this is all that is left on the page that reads gold -- the ledger,
--- the account total and the surplus sentence are the GOLD tab's now.
local function RefreshGold()
    if not frame or not ns.Gold then return end
    local account = ns.Gold.AccountKeep()
    if accountBox then
        accountBox:SetText(account > 0 and ns.Gold.BoxMoney(account) or "")
    end
    local toon = ns.Gold.ToonKeep()
    if toonBox then
        toonBox:SetText(toon and ns.Gold.BoxMoney(toon) or "")
    end
    -- QM-048: the chart target, shown exactly the way it is retyped (BoxMoney).
    local target = ns.Gold.Target and ns.Gold.Target() or 0
    if goldTargetBox then
        goldTargetBox:SetText(target > 0 and ns.Gold.BoxMoney(target) or "")
    end
end
Settings.RefreshGold = RefreshGold

--- The Gold column: both keep boxes and nothing that only displays gold. Its
--- own function so Settings:Build stays under the Lua 5.1 upvalue budget.
local function BuildGold()
    goldTitle = FS(frame, "GameFontNormal", "header")
    goldTitle:SetPoint("TOPLEFT", COL_G, -48)
    goldTitle:SetText("GOLD")
    ns.PaintText(goldTitle, ns.Ink("text"))
    -- QM-013: the same accent underline as WHO IS WHO.
    if ns.Skin then ns.Skin.TitleRule(frame, goldTitle) end

    -- QM-026 / QM-032: the gold-over-time graph is the GOLD tab now; this button
    -- is the same switch the tab bar carries. UI/Tabs.lua loads before this page is
    -- built but is read at CLICK time, like every cross-module call here.
    local graphBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    graphBtn:SetSize(56, 20)
    graphBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -20, -46)
    graphBtn:SetText("Graph")
    graphBtn:SetScript("OnClick", function()
        local tabs = ns.Tabs
        if type(tabs) == "table" and type(tabs.Select) == "function" then
            tabs.Select("gold")
        else
            ns.Print("tabs module not loaded (UI/Tabs.lua)")
        end
    end)
    ns.Eui.Button(graphBtn)

    -- QM-038: the two keep rows are the whole column now. The per-character
    -- ledger, the account total and the surplus sentence left for the GOLD tab,
    -- so the rows sit straight under the header instead of under a list of
    -- purses -- no empty ledger-sized gap, nothing left to draw.
    local accountY = GOLD_ROW_TOP
    local accountLabel = FS(frame, "GameFontNormalSmall", "body")
    accountLabel:SetPoint("TOPLEFT", COL_G, -accountY)
    accountLabel:SetText("keep on each toon")
    ns.PaintText(accountLabel, ns.Ink("text"))

    accountBox = CreateFrame("EditBox", "FacteurKeepGold", frame, "InputBoxTemplate")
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

    local accountHint = FS(frame, "GameFontNormalSmall", "meta")
    accountHint:SetPoint("LEFT", accountBox, "RIGHT", 8, 0)
    -- QM-038: an example amount here would print "5g 41s" on a page that must
    -- show no gold value at all; the chat refusal on a bad parse teaches the
    -- accepted forms. The box itself is untouched.
    accountHint:SetText("blank clears it")
    ns.PaintText(accountHint, ns.Ink("textMuted"))

    local toonY = accountY + GOLD_ROW_STEP
    local toonLabel = FS(frame, "GameFontNormalSmall", "body")
    toonLabel:SetPoint("TOPLEFT", COL_G, -toonY)
    toonLabel:SetText("keep on this toon")
    ns.PaintText(toonLabel, ns.Ink("text"))

    toonBox = CreateFrame("EditBox", "FacteurKeepToon", frame, "InputBoxTemplate")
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

    local toonHint = FS(frame, "GameFontNormalSmall", "meta")
    toonHint:SetPoint("LEFT", toonBox, "RIGHT", 8, 0)
    toonHint:SetText("blank = the account amount")
    ns.PaintText(toonHint, ns.Ink("textMuted"))

    -- QM-048: the chart's gold target -- a reference line, not a rule: nothing
    -- here keeps, mails or moves money. A third row in the same column, one
    -- GOLD_ROW_STEP below the toon row (y 180), so the page geometry is the same
    -- rhythm and still clears the footer band (top at 433 of 497).
    local targetY = toonY + GOLD_ROW_STEP
    local targetLabel = FS(frame, "GameFontNormalSmall", "body")
    targetLabel:SetPoint("TOPLEFT", COL_G, -targetY)
    targetLabel:SetText("Gold target")
    ns.PaintText(targetLabel, ns.Ink("text"))

    goldTargetBox = CreateFrame("EditBox", "FacteurGoldTarget", frame, "InputBoxTemplate")
    goldTargetBox:SetSize(100, 22)
    goldTargetBox:SetPoint("TOPLEFT", COL_G, -(targetY + 16))
    goldTargetBox:SetAutoFocus(false)
    goldTargetBox:SetMaxLetters(12)
    -- QM-048: one commit path for Enter AND focus loss (the page's own saving
    -- pattern). A value that parses saves; junk is refused with the same chat
    -- line. A focus loss writes nothing when the amount did not change, so
    -- Enter's own ClearFocus cannot save twice or print twice.
    local function CommitTarget(self, speak)
        local copper = ns.Gold.ParseMoney(self:GetText())
        local saved = ns.Gold.Target and ns.Gold.Target() or 0
        if copper == nil then
            if speak then
                ns.Print("couldn't read that amount - type 20, 12g 50s, 150s20c or 1c")
            end
            RefreshGold()
            return
        end
        if copper ~= saved then
            ns.Gold.SetTarget(self:GetText())
            if speak then
                ns.Print(copper > 0
                    and ("gold target %s on the chart"):format(ns.Gold.BoxMoney(copper))
                    or "gold target cleared")
            end
        end
        RefreshGold()
    end
    goldTargetBox:SetScript("OnEnterPressed", function(self)
        CommitTarget(self, true)
        self:ClearFocus()
    end)
    goldTargetBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        RefreshGold()
    end)
    goldTargetBox:SetScript("OnEditFocusLost", function(self)
        CommitTarget(self, false)
    end)
    ns.Eui.EditBox(goldTargetBox)

    -- the hint sits UNDER the box: "drawn on the gold chart as a dotted line" is
    -- too wide for the right of a 100px box at COL_G (it would clip at 618).
    -- Grey .53 (textMuted): it explains a feature, it is not a .41 tag.
    local targetHint = FS(frame, "GameFontNormalSmall", "meta")
    targetHint:SetPoint("TOPLEFT", goldTargetBox, "BOTTOMLEFT", 0, -4)
    targetHint:SetText("drawn on the gold chart as a dotted line")
    ns.PaintText(targetHint, ns.Ink("textMuted"))

    -- QM-108: the chart's axis switch, under the target block. The gold column
    -- is clear between here (~242) and the Orders switch at the bottom band, so
    -- this is one row + its hint, not a third column. QM-109: hands back the
    -- next free gold-column row (the AXIS switch's top + 40) -- the item-tooltip
    -- switch now stands there.
    return BuildExtendSwitch(targetY + 62)
end

-- ------------------------------------------------- QM-020c: Everyone needs
-- The per-item floors (Judge:SetMinimum), listed with a Clear button each. The
-- right-click prompt in the /fac window writes them; this is where they are
-- read back, one by one or all at once. Display + clear only.

-- QM-109: a window of FLOOR_VISIBLE whole rows over the name-sorted list, moved
-- by the mouse wheel or the rail's thumb. 5 x 20 = 100 px: the band from the
-- first row (324) to the footer (433) is 109 px, so five rows fit and the list
-- ends 9 px clear of it.
local FLOOR_VISIBLE = 5
local FLOOR_STEP = 20
local FLOOR_H = FLOOR_VISIBLE * FLOOR_STEP
local floorUI = { rows = {}, offset = 0, total = 0, thumbH = 10 }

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

--- QM-098: the account's stock pass (Judge.StockPass) -- the SAME table the
--- window's LOW STOCK line was built from -- or nil when Judge is missing or the
--- pass throws (the shortfall column then simply does not exist).
local function StockPassNow()
    if not (ns.Judge and type(ns.Judge.StockPass) == "function") then return nil end
    local ok, pass = pcall(ns.Judge.StockPass)
    return ok and type(pass) == "table" and pass or nil
end

--- QM-098: the row's tooltip, "on hand 26 . 6 spare . everyone needs 60", from
--- the item's entry in the stock pass; "on hand unknown (syndicator off)" when
--- the pass could not answer for it. QM-129: `spare` is the pass's `routable` --
--- the units that can actually reach the short toons (each holder's surplus over
--- its own floor) -- and it is the number the column's "-N" is measured against,
--- so the two cannot disagree. Built here at hover time and written nowhere:
--- RefreshFloors stays the only place that writes row text.
local function FloorTip(row)
    local id = row.__id
    if not id or not GameTooltip then return end
    local pass = StockPassNow()
    local item = pass and pass.byID[id]
    local line
    if item then
        line = ("on hand %d %s %d spare %s everyone needs %d"):format(item.onHand,
            (ns.Main and ns.Main.DOT) or "-", tonumber(item.routable) or 0,
            (ns.Main and ns.Main.DOT) or "-", item.demand)
    else
        line = ("on hand unknown (%s)"):format(pass and pass.why or "syndicator off")
    end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:AddLine(row.__name or FloorItemName(id), ns.Shade(ns.Ink("text")))
    GameTooltip:AddLine(line, ns.Shade(ns.Ink("textDim")))
    GameTooltip:Show()
end

--- QM-109: the window's 0-based offset held inside the list: never below 0 and
--- never past the point where the last row is the last drawn row.
local function ClampOffset(n)
    return math.max(0, math.min(floorUI.offset, n - FLOOR_VISIBLE))
end

--- QM-109: the rail beside the list. Shown only when the list is longer than the
--- window; the thumb is the window's share of the list, placed by the offset.
local function PaintFloorRail(n)
    local rail, thumb = floorUI.rail, floorUI.thumb
    if not rail then return end
    if n <= FLOOR_VISIBLE then
        rail:Hide()
        return
    end
    local thumbH = math.max(10, math.floor(FLOOR_H * FLOOR_VISIBLE / n))
    floorUI.thumbH = thumbH
    thumb:SetSize(2, thumbH)
    thumb:ClearAllPoints()
    thumb:SetPoint("TOPLEFT", rail, "TOPLEFT", 0,
        -math.floor((FLOOR_H - thumbH) * floorUI.offset / math.max(1, n - FLOOR_VISIBLE)))
    rail:Show()
end

--- Redraw the section from saved state: on build, on show, on a scroll, after a clear.
local function RefreshFloors()
    if not floorUI.title then return end
    local list = FloorList()
    local pass = StockPassNow()
    floorUI.total = #list
    floorUI.offset = ClampOffset(#list)
    for i = 1, FLOOR_VISIBLE do
        local row, e = floorUI.rows[i], list[floorUI.offset + i]
        if e then
            row.__id, row.__name = e.id, e.name
            row.name:SetText(e.name)
            row.count:SetText(("at least %d"):format(e.n))
            -- QM-098: "-34", only for an item the pass KNOWS is low; unknown
            -- and fine both leave it empty. It prints `missing` (units short
            -- of what the other toons need), never the floor.
            -- QM-101: a floor every row of which is off limits cannot act, so
            -- the column says so ("held" for your own keep, "blocked" for a
            -- soulbound/quest item) instead of a shortfall nobody will fill.
            -- Same kind as the row hint and /fac debug, from Judge.FloorStatus.
            local status = ns.Judge and type(ns.Judge.FloorStatus) == "function"
                and ns.Judge.FloorStatus(e.id) or nil
            local item = pass and pass.byID[e.id]
            if type(status) == "table" and status.blocked then
                row.short:SetText(status.blocked == "override" and "held" or "blocked")
                row.short:Show()
            elseif item and item.low then
                row.short:SetText(("-%d"):format(item.missing))
                row.short:Show()
            else
                row.short:SetText("")
                row.short:Hide()
            end
            row:Show()
        else
            row.__id, row.__name = nil, nil
            row.short:SetText("")
            row.short:Hide()
            row:Hide()
        end
    end
    if #list == 0 then
        floorUI.empty:Show()
    else
        floorUI.empty:Hide()
    end
    floorUI.count:SetText(("\194\183 %d"):format(#list))
    PaintFloorRail(#list)
    if #list > 0 then floorUI.clearAll:Show() else floorUI.clearAll:Hide() end
end
Settings.RefreshFloors = RefreshFloors

--- QM-109: move the window to `want` (0-based) and redraw; RefreshFloors clamps,
--- so both ends are silent -- no chat line, no overscroll. The wheel and the
--- thumb both come through here.
local function SetFloorOffset(want)
    floorUI.offset = want
    RefreshFloors()
    -- the row under the cursor now holds another item: say so, or hide the
    -- tooltip when it holds none (a tooltip must never name a stale item).
    for _, row in ipairs(floorUI.rows) do
        if row:IsMouseOver() then
            if row.__id then FloorTip(row) elseif GameTooltip then GameTooltip:Hide() end
        end
    end
end

--- QM-109: the thumb follows the cursor. The cursor's y (GetCursorPosition is in
--- screen pixels, so it is divided by the rail's effective scale) is measured
--- from the rail's top; the thumb's CENTRE rides it, mapped over the rail's
--- travel (100 px less the thumb) to a whole row.
local function DragFloorThumb()
    local rail, cursor = floorUI.rail, rawget(_G, "GetCursorPosition")
    if not rail or type(cursor) ~= "function" then return end
    local top, scale = rail:GetTop(), rail:GetEffectiveScale()
    if type(top) ~= "number" then return end
    if type(scale) ~= "number" or scale <= 0 then scale = 1 end
    local _, cy = cursor()
    if type(cy) ~= "number" then return end
    local travel = FLOOR_H - floorUI.thumbH
    local span = math.max(0, floorUI.total - FLOOR_VISIBLE)
    local frac = (top - cy / scale - floorUI.thumbH / 2) / math.max(1, travel)
    local want = math.floor(math.max(0, math.min(1, frac)) * span + 0.5)
    -- OnUpdate runs every frame: redraw (a sort and a stock pass) only on a new row.
    if want ~= floorUI.offset then SetFloorOffset(want) end
end

--- QM-109: what the gate reads: the 0-based offset, the rows drawn at most, the
--- list's length, and the largest offset the list allows.
function Settings.FloorView()
    local n = #FloorList()
    return floorUI.offset, FLOOR_VISIBLE, n, math.max(0, n - FLOOR_VISIBLE)
end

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
    local title = FS(frame, "GameFontNormal", "header")
    title:SetPoint("TOPLEFT", 20, -top)
    title:SetText("Everyone needs")
    ns.PaintText(title, ns.Ink("text"))
    if ns.Skin then ns.Skin.TitleRule(frame, title) end
    floorUI.title = title

    -- QM-109: how many there are, beside the title (the title string is untouched).
    local count = FS(frame, "GameFontNormalSmall", "meta")
    count:SetPoint("LEFT", title, "RIGHT", 8, 0)
    count:SetText("\194\183 0")
    ns.PaintText(count, ns.Ink("textMuted"))
    floorUI.count = count

    local clearAll = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    clearAll:SetSize(80, 18)
    clearAll:SetPoint("TOPLEFT", 205, -(top - 2))
    clearAll:SetText("Clear all")
    clearAll:SetScript("OnClick", function()
        for _, e in ipairs(FloorList()) do ns.Judge:ClearMinimum(e.id) end
        ns.Print("all minimums cleared")
        RefreshFloors()
        RedrawMain()
    end)
    ns.Eui.Button(clearAll)
    floorUI.clearAll = clearAll

    -- QM-109: the rows are children of one plain container that owns the wheel.
    -- The rows keep EnableMouse for their tooltip; a child that does not enable
    -- the wheel does not eat it (UI/Auction.lua and UI/Main.lua rely on the same).
    local list = CreateFrame("Frame", "FacteurFloorList", frame)
    list:SetSize(290, FLOOR_H)
    list:SetPoint("TOPLEFT", 20, -(top + 24))
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta)
        SetFloorOffset(floorUI.offset - (delta or 0))
    end)
    floorUI.list = list

    for i = 1, FLOOR_VISIBLE do
        local row = CreateFrame("Frame", nil, list)
        row:SetSize(290, 18)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * FLOOR_STEP)
        -- QM-098: name 0..116, count 120..190, the shortfall column 194..228
        -- (right-aligned), Clear 230..290 -- the row still closes at 290, inside
        -- the hairline that starts the gold column. Clear stays last.
        row.name = FS(row, "GameFontNormalSmall", "body")
        row.name:SetPoint("LEFT", 0, 0)
        row.name:SetWidth(116)
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)
        ns.PaintText(row.name, ns.Ink("text"))
        row.count = FS(row, "GameFontNormalSmall", "meta")
        row.count:SetPoint("LEFT", 120, 0)
        row.count:SetWidth(70)
        row.count:SetJustifyH("LEFT")
        row.count:SetWordWrap(false)
        row.count:SetTextColor(1.0, 0.82, 0.25)
        -- QM-098: "-34", shown only for an item known to be low (RefreshFloors).
        row.short = FS(row, "GameFontNormalSmall", "meta")
        row.short:SetPoint("LEFT", 194, 0)
        row.short:SetWidth(34)
        row.short:SetJustifyH("RIGHT")
        row.short:SetWordWrap(false)
        ns.PaintText(row.short, ns.Ink("warn"))
        row.short:SetText("")
        row.short:Hide()
        -- ...and the row says why on hover: what the account holds against what
        -- the other toons need. A tooltip, not a control.
        row:EnableMouse(true)
        row:SetScript("OnEnter", FloorTip)
        row:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        row.clear = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.clear:SetSize(60, 18)
        row.clear:SetPoint("LEFT", 230, 0)
        row.clear:SetText("Clear")
        row.clear:SetScript("OnClick", function() ClearFloor(row) end)
        ns.Eui.Button(row.clear)
        row:Hide()
        floorUI.rows[i] = row
    end

    local empty = FS(frame, "GameFontNormalSmall", "meta")
    empty:SetPoint("TOPLEFT", 20, -(top + 24))
    empty:SetWidth(280)
    empty:SetJustifyH("LEFT")
    empty:SetText("none set - right-click an item in /fac: Everyone needs at least...")
    ns.PaintText(empty, ns.Ink("textMuted"))
    floorUI.empty = empty

    -- QM-109: the rail, 2 px at x=314 (the row closes at 310, the page's hairline
    -- is at 318). A plain frame and plain textures in the ink vocabulary -- no
    -- accent (the theme audit counts accent textures as jobs), no template, no
    -- atlas. The hit rect of the thumb is widened by 4 px each side: 2 px is
    -- not a thing to aim at.
    local rail = CreateFrame("Frame", "FacteurFloorRail", frame)
    rail:SetSize(2, FLOOR_H)
    rail:SetPoint("TOPLEFT", 314, -(top + 24))
    local track = rail:CreateTexture(nil, "BACKGROUND")
    track:SetTexture(WHITE8X8)
    track:SetAllPoints(rail)
    ns.PaintTex(track, ns.Ink("border"), 0.12)
    local thumb = CreateFrame("Frame", "FacteurFloorThumb", rail)
    thumb:SetSize(2, 10)
    thumb:SetPoint("TOPLEFT", rail, "TOPLEFT", 0, 0)
    thumb:EnableMouse(true)
    thumb:SetHitRectInsets(-4, -4, 0, 0)
    local grip = thumb:CreateTexture(nil, "ARTWORK")
    grip:SetTexture(WHITE8X8)
    grip:SetAllPoints(thumb)
    ns.PaintTex(grip, ns.Ink("textDim"), 0.53)
    local function LetGo(self) self:SetScript("OnUpdate", nil) end
    thumb:SetScript("OnMouseDown", function(self) self:SetScript("OnUpdate", DragFloorThumb) end)
    thumb:SetScript("OnMouseUp", LetGo)
    thumb:SetScript("OnHide", LetGo)
    rail:Hide()
    floorUI.rail, floorUI.thumb = rail, thumb
end

-- ------------------------------------------------- the item tooltip switch

--- QM-049: one square switch, in the page's own vocabulary (WHITE8X8 + the
--- border token) instead of a CheckButton template: that template draws its own
--- rounded glyph, and EllesmereUI's skin would put a second layer on it. The
--- whole row is the click target.
local tooltipSwitch

local function OutlineSquare(target, col)
    local function edge(where)
        local t = target:CreateTexture(nil, "BORDER", nil, 7)
        t:SetTexture(WHITE8X8)
        ns.PaintTex(t, col, col[4] or 0.30)
        if where == "top" then
            t:SetPoint("TOPLEFT", 0, 0)
            t:SetPoint("TOPRIGHT", 0, 0)
            t:SetHeight(1)
        elseif where == "bottom" then
            t:SetPoint("BOTTOMLEFT", 0, 0)
            t:SetPoint("BOTTOMRIGHT", 0, 0)
            t:SetHeight(1)
        elseif where == "left" then
            t:SetPoint("TOPLEFT", 0, 0)
            t:SetPoint("BOTTOMLEFT", 0, 0)
            t:SetWidth(1)
        else
            t:SetPoint("TOPRIGHT", 0, 0)
            t:SetPoint("BOTTOMRIGHT", 0, 0)
            t:SetWidth(1)
        end
    end
    edge("top")
    edge("bottom")
    edge("left")
    edge("right")
end

-- --------------------------------------------------- QM-111: the ETA switch
-- The chart's trend/axis toggle, in the gold column: same square + accent fill
-- and the same whole-row click target as the item-tooltip switch above. It
-- writes the SAME per-character key the ETA chip on the GOLD page writes,
-- through GoldGraph.SetEta (which re-lays the graph in place), so the two
-- controls can never disagree. One switch for both behaviours: on draws the
-- trend and widens the axis to its crossing, off does neither.

--- ON paints the accent square, OFF leaves it hollow. Reads the live answer, so
--- a chip click on the GOLD page repaints this row on the next page reveal.
local function PaintExtendSwitch()
    if not extendSwitch or not extendSwitch.fill then return end
    local graph = ns.GoldGraph
    local on = type(graph) == "table" and type(graph.Eta) == "function"
        and graph.Eta() or false
    extendSwitch.on = on and true or false
    extendSwitch.fill:SetShown(on and true or false)
end
Settings.PaintExtendSwitch = PaintExtendSwitch

function BuildExtendSwitch(top)
    local skinT = ns.Skin and ns.Skin.T
    -- QM-115: the checkbox rung of the surface ladder (Skin.Ladder), not a literal
    local ground = (ns.Skin and ns.Skin.Rung and ns.Skin.Rung("checkbox")) or { 1, 1, 1, 0.06 }
    local accent = (skinT and skinT.accent) or { 0.310, 0.545, 0.741, 0.90 }
    local border = (skinT and skinT.borderControl) or { 1.000, 1.000, 1.000, 0.30 }
    local hover = (skinT and skinT.hover) or { 1.000, 1.000, 1.000, 0.07 }

    local sw = CreateFrame("Button", "FacteurExtendAxisToggle", frame)
    sw:SetSize(280, 20)
    sw:SetPoint("TOPLEFT", COL_G, -top)

    local box = CreateFrame("Frame", "FacteurExtendAxisToggleBox", sw)
    box:SetSize(16, 16)
    box:SetPoint("TOPLEFT", 0, -2)
    local bg = box:CreateTexture(nil, "BACKGROUND", nil, -4)
    bg:SetTexture(WHITE8X8)
    bg:SetAllPoints(box)
    ns.PaintTex(bg, ground, ground[4] or 1)
    OutlineSquare(box, border)
    local fill = box:CreateTexture(nil, "ARTWORK", nil, 1)
    fill:SetTexture(WHITE8X8)
    fill:SetPoint("TOPLEFT", 4, -4)
    fill:SetPoint("BOTTOMRIGHT", -4, 4)
    ns.PaintTex(fill, accent, accent[4] or 0.9)
    sw.fill = fill

    local label = FS(sw, "GameFontNormalSmall", "body")
    label:SetText("Draw the trend and extend the chart to the projected date")
    ns.PaintText(label, ns.Ink("text"))
    sw.label = label
    -- QM-111: QM-108's sentence was 37 glyphs; this one is 52, and at the
    -- player's 0.7 scale it measures ~358 UI units of ink against the 254 the
    -- gold column has. It WRAPS (two lines at most) instead of running off the
    -- 618-wide page, and the row below moves by the height it really takes.
    local room = FRAME_W - (COL_G + 24) - 10
    local ink = tonumber(label:GetStringWidth()) or 0
    local px = (ns.Skin and ns.Skin.PX and ns.Skin.PX.body) or 8
    local lineH = (ns.Skin and type(ns.Skin.TextBox) == "function"
        and ns.Skin.TextBox(label, px)) or 10
    local lines = 1
    if room > 0 and ink > room then lines = math.min(2, math.ceil(ink / room)) end
    local rowH = math.max(20, lines * lineH + 4)
    label:SetWidth(room)
    label:SetWordWrap(true)
    label:SetJustifyV("TOP")
    label:SetPoint("TOPLEFT", box, "TOPRIGHT", 8, 2)
    sw.rowH = rowH

    local hl = sw:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    hl:SetAllPoints(sw)
    ns.PaintTex(hl, hover, hover[4] or 0.07)

    sw:SetScript("OnClick", function()
        local graph = ns.GoldGraph
        if type(graph) ~= "table" or type(graph.SetEta) ~= "function" then
            ns.Print("gold graph module not loaded (UI/GoldGraph.lua)")
            return
        end
        local on = not graph.Eta()
        graph.SetEta(on)
        PaintExtendSwitch()
        ns.Print(on and "chart: drawing the trend to the projected date"
            or "chart: keeping the range you picked")
    end)

    -- The hint is the .53 grey behind the switch, exactly like the tooltip row:
    -- it explains the switch, it is not a tag. QM-111: under the WRAPPED label,
    -- so a two-line row pushes it down instead of letting the ink collide.
    local hint = FS(frame, "GameFontNormalSmall", "meta")
    hint:SetPoint("TOPLEFT", COL_G, -(top + rowH))
    hint:SetText("off: the chart keeps the range you picked")
    ns.PaintText(hint, ns.Ink("textDim"))

    extendSwitch = sw
    PaintExtendSwitch()
    -- QM-109: the next free gold-column row: this switch (rowH) + its hint (20).
    return top + rowH + 20
end

--- ON paints the accent square, OFF leaves it hollow. Reads the live answer, so
--- a value written anywhere else repaints from here.
local function PaintTooltipSwitch()
    if not tooltipSwitch or not tooltipSwitch.fill then return end
    local mod = ns.Tooltip
    local on = type(mod) == "table" and type(mod.Enabled) == "function" and mod.Enabled() or false
    tooltipSwitch.on = on and true or false
    tooltipSwitch.fill:SetShown(on and true or false)
end
Settings.PaintTooltipSwitch = PaintTooltipSwitch

local function BuildTooltipSwitch(top)
    local skinT = ns.Skin and ns.Skin.T
    -- QM-115: the checkbox rung of the surface ladder (Skin.Ladder), not a literal
    local ground = (ns.Skin and ns.Skin.Rung and ns.Skin.Rung("checkbox")) or { 1, 1, 1, 0.06 }
    local accent = (skinT and skinT.accent) or { 0.310, 0.545, 0.741, 0.90 }
    local border = (skinT and skinT.borderControl) or { 1.000, 1.000, 1.000, 0.30 }
    local hover = (skinT and skinT.hover) or { 1.000, 1.000, 1.000, 0.07 }

    local sw = CreateFrame("Button", "FacteurTooltipToggle", frame)
    sw:SetSize(280, 20)
    sw:SetPoint("TOPLEFT", COL_G, -top)    -- QM-109: the gold column, under the AXIS hint

    local box = CreateFrame("Frame", "FacteurTooltipToggleBox", sw)
    box:SetSize(16, 16)
    box:SetPoint("TOPLEFT", 0, -2)
    local bg = box:CreateTexture(nil, "BACKGROUND", nil, -4)
    bg:SetTexture(WHITE8X8)
    bg:SetAllPoints(box)
    ns.PaintTex(bg, ground, ground[4] or 1)
    OutlineSquare(box, border)
    local fill = box:CreateTexture(nil, "ARTWORK", nil, 1)
    fill:SetTexture(WHITE8X8)
    fill:SetPoint("TOPLEFT", 4, -4)
    fill:SetPoint("BOTTOMRIGHT", -4, 4)
    ns.PaintTex(fill, accent, accent[4] or 0.9)
    sw.fill = fill

    local label = FS(sw, "GameFontNormalSmall", "body")
    label:SetPoint("LEFT", box, "RIGHT", 8, 0)
    label:SetText("Item tooltip")
    ns.PaintText(label, ns.Ink("text"))

    local hl = sw:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    hl:SetAllPoints(sw)
    ns.PaintTex(hl, hover, hover[4] or 0.07)

    sw:SetScript("OnClick", function()
        local mod = ns.Tooltip
        if type(mod) ~= "table" or type(mod.Set) ~= "function" then
            ns.Print("tooltip module not loaded (UI/Tooltip.lua)")
            return
        end
        local on = not mod.Enabled()
        mod.Set(on)
        PaintTooltipSwitch()
        ns.Print(on and "item tooltip: on" or "item tooltip: off")
    end)

    -- The hint is the .53 grey (textDim): it explains the switch, it is not a tag.
    local hint = FS(frame, "GameFontNormalSmall", "meta")
    hint:SetPoint("TOPLEFT", COL_G, -(top + 20))
    hint:SetText("show the decision on item tooltips")
    ns.PaintText(hint, ns.Ink("textDim"))

    tooltipSwitch = sw
    PaintTooltipSwitch()
end

-- QM-080: the ORDERS tab's switch. OFF by default; the tab (and its page) is
-- not built at all while it is off, so switching it ON prints the one thing a
-- player must know: /reload builds it. The switch is the door -- the slash
-- command (/fac feature orders on) exists only so a report can carry the state.
local ordersSwitch
local function PaintOrdersSwitch()
    if not ordersSwitch or not ordersSwitch.fill then return end
    local orders = ns.Orders
    local on = type(orders) == "table" and type(orders.On) == "function" and orders.On()
    ordersSwitch.on = on and true or false
    ordersSwitch.fill:SetShown(on and true or false)
    if ordersSwitch.label then
        ordersSwitch.label:SetText(on and "Orders tab: ON" or "Orders tab: off")
    end
end
Settings.PaintOrdersSwitch = PaintOrdersSwitch

local function BuildOrdersSwitch(top)
    local skinT = ns.Skin and ns.Skin.T
    -- QM-115: the checkbox rung of the surface ladder (Skin.Ladder), not a literal
    local ground = (ns.Skin and ns.Skin.Rung and ns.Skin.Rung("checkbox")) or { 1, 1, 1, 0.06 }
    local accent = (skinT and skinT.accent) or { 0.310, 0.545, 0.741, 0.90 }
    local border = (skinT and skinT.borderControl) or { 1.000, 1.000, 1.000, 0.30 }
    local hover = (skinT and skinT.hover) or { 1.000, 1.000, 1.000, 0.07 }

    local sw = CreateFrame("Button", "FacteurOrdersToggle", frame)
    sw:SetSize(260, 20)
    sw:SetPoint("TOPLEFT", COL_G, -top)

    local box = CreateFrame("Frame", "FacteurOrdersToggleBox", sw)
    box:SetSize(16, 16)
    box:SetPoint("TOPLEFT", 0, -2)
    local bg = box:CreateTexture(nil, "BACKGROUND", nil, -4)
    bg:SetTexture(WHITE8X8)
    bg:SetAllPoints(box)
    ns.PaintTex(bg, ground, ground[4] or 1)
    OutlineSquare(box, border)
    local fill = box:CreateTexture(nil, "ARTWORK", nil, 1)
    fill:SetTexture(WHITE8X8)
    fill:SetPoint("TOPLEFT", 4, -4)
    fill:SetPoint("BOTTOMRIGHT", -4, 4)
    ns.PaintTex(fill, accent, accent[4] or 0.9)
    sw.fill = fill

    local label = FS(sw, "GameFontNormalSmall", "body")
    label:SetPoint("LEFT", box, "RIGHT", 8, 0)
    label:SetText("Orders tab")
    ns.PaintText(label, ns.Ink("text"))
    sw.label = label

    local hl = sw:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    hl:SetAllPoints(sw)
    ns.PaintTex(hl, hover, hover[4] or 0.07)

    sw:SetScript("OnClick", function()
        local orders = ns.Orders
        if type(orders) ~= "table" or type(orders.SetFlag) ~= "function" then
            ns.Print("orders module not loaded (Logic/Orders.lua)")
            return
        end
        local on = not orders.On()
        orders.SetFlag(on)
        PaintOrdersSwitch()
        if on then
            ns.Print("orders: on - /reload builds the ORDERS tab")
        else
            ns.Print("orders: off - /reload removes the ORDERS tab")
        end
    end)

    local hint = FS(frame, "GameFontNormalSmall", "meta")
    hint:SetPoint("TOPLEFT", COL_G, -(top + 20))
    hint:SetText("a priced shopping list for the bank alt")
    ns.PaintText(hint, ns.Ink("textDim"))

    ordersSwitch = sw
    PaintOrdersSwitch()
end

-- ------------------------------------------------- QM-132: posting (AH panel)
-- The one free band of the gold column: under the item-tooltip switch's hint
-- (312) and above the Orders switch (396). Three rows of 20/18, so the group
-- ends 18 px clear of that switch and 6 px clear of the footer band:
--
--   Posting enabled  [ ]        the master switch, OFF by default
--   Undercut 1c | Duration 24 h two value chips, each click cycles a ladder
--   Min price vs vendor  [x]    the vendor floor
--
-- The MASTER SWITCH is the whole feature: OFF means nothing about posting is
-- drawn anywhere but these three rows (no Post button on the AH panel, no chip
-- on a row). The rows stay here regardless -- a switch a player cannot reach
-- is not a default, it is a bug.
--
-- One text rule for the band: both switches and both chips print through FS()
-- at the body role, in physical pixels. A template button here would have
-- brought its own face and size into a band that is otherwise FS (QM-070).
local postSwitch, postUndercut, postDuration, postVendor

--- The live settings, or nil when Logic/Posting.lua is not loaded.
local function PostSettings()
    local post = ns.Posting
    if type(post) ~= "table" or type(post.Settings) ~= "function" then return nil end
    local ok, s = pcall(post.Settings)
    return ok and type(s) == "table" and s or nil
end

--- The hours AFTER the current one, inside the client's own duration set. Reads
--- Posting.Duration(), which is memoised: a click asks the client nothing.
local function NextHours()
    local post = ns.Posting
    local dur
    if type(post) == "table" and type(post.Duration) == "function" then
        local ok, got = pcall(post.Duration)
        if ok and type(got) == "table" then dur = got end
    end
    local set = {}
    for part in tostring((dur and dur.set) or "2/8/24"):gmatch("%d+") do
        set[#set + 1] = tonumber(part)
    end
    if #set == 0 then return 24 end
    local now = (dur and dur.hours) or set[#set]
    for i = 1, #set do
        if set[i] == now then return set[(i % #set) + 1] end
    end
    return set[1]
end

--- A token as words: "1c" -> "1 copper", "0.5%" -> "0.5 percent". The page
--- prints the value in words on purpose -- a chip reading "Undercut 1c" is a
--- gold value to anything that scans this page for one (qm014 [5], tabs [8]:
--- QM-038's rule is that the settings page draws no purse number), and "1
--- copper" is the same information in a form nothing mistakes for a ledger.
local function UnderWord(token)
    local post = ns.Posting
    if type(post) ~= "table" or type(post.UndercutValue) ~= "function" then
        return tostring(token)
    end
    local ok, u = pcall(post.UndercutValue, token)
    if not ok or type(u) ~= "table" then return tostring(token) end
    if u.kind == "percent" then return ("%s percent"):format(tostring(u.value)) end
    return ("%d copper"):format(math.floor(u.value))
end

--- Paint the four controls from the saved settings (never the other way round).
local function PaintPostingGroup()
    local s = PostSettings()
    local on = s ~= nil and s.on == true
    if postSwitch and postSwitch.fill then postSwitch.fill:SetShown(on) end
    if postUndercut and postUndercut.text then
        postUndercut.text:SetText("Undercut " .. UnderWord(s and s.undercut or "1c"))
    end
    if postDuration and postDuration.text then
        postDuration.text:SetText(("Duration %d h"):format((s and s.duration) or 24))
    end
    if postVendor then
        local floorOn = s == nil or s.minVendor ~= false
        if postVendor.fill then postVendor.fill:SetShown(floorOn) end
    end
end
Settings.PaintPostingGroup = PaintPostingGroup

--- One control row: the 16 px square the other switches wear, ON paints the
--- accent fill, OFF leaves it hollow, and the WHOLE row is the click target.
--- Returns the frame with `.fill` and `.text` on it.
local function PostRow(name, top, label)
    local skinT = ns.Skin and ns.Skin.T
    local ground = (ns.Skin and ns.Skin.Rung and ns.Skin.Rung("checkbox")) or { 1, 1, 1, 0.06 }
    local accent = (skinT and skinT.accent) or { 0.310, 0.545, 0.741, 0.90 }
    local border = (skinT and skinT.borderControl) or { 1.000, 1.000, 1.000, 0.30 }
    local hover = (skinT and skinT.hover) or { 1.000, 1.000, 1.000, 0.07 }

    local row = CreateFrame("Button", "FacteurPost" .. name, frame)
    row:SetSize(268, 20)
    row:SetPoint("TOPLEFT", COL_G, -top)

    -- QM-132: the box is NAMED, like every other accent-painted on-state in this
    -- addon: euitheme [2] asks each accent texture to declare its job, and an
    -- anonymous frame reads as a stray.
    local box = CreateFrame("Frame", "FacteurPost" .. name .. "Box", row)
    box:SetSize(16, 16)
    box:SetPoint("TOPLEFT", 0, -2)
    local bg = box:CreateTexture(nil, "BACKGROUND", nil, -4)
    bg:SetTexture(WHITE8X8)
    bg:SetAllPoints(box)
    ns.PaintTex(bg, ground, ground[4] or 1)
    OutlineSquare(box, border)
    local fill = box:CreateTexture(nil, "ARTWORK", nil, 1)
    fill:SetTexture(WHITE8X8)
    fill:SetPoint("TOPLEFT", 4, -4)
    fill:SetPoint("BOTTOMRIGHT", -4, 4)
    ns.PaintTex(fill, accent, accent[4] or 0.9)
    row.fill = fill

    local text = FS(row, "GameFontNormalSmall", "body")
    text:SetPoint("LEFT", box, "RIGHT", 8, 0)
    text:SetText(label)
    ns.PaintText(text, ns.Ink("text"))
    row.text = text

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    hl:SetAllPoints(row)
    ns.PaintTex(hl, hover, hover[4] or 0.07)
    return row
end

--- One value chip: the same 16 px square vocabulary, no square -- a ground, a
--- hairline and the label -- and the whole chip cycles its ladder.
local function PostChip(name, top, x, width, label)
    local skinT = ns.Skin and ns.Skin.T
    local ground = (ns.Skin and ns.Skin.Rung and ns.Skin.Rung("checkbox")) or { 1, 1, 1, 0.06 }
    local border = (skinT and skinT.borderControl) or { 1.000, 1.000, 1.000, 0.30 }
    local hover = (skinT and skinT.hover) or { 1.000, 1.000, 1.000, 0.07 }

    local chip = CreateFrame("Button", "FacteurPost" .. name, frame)
    chip:SetSize(width, 18)
    chip:SetPoint("TOPLEFT", x, -top)

    local bg = chip:CreateTexture(nil, "BACKGROUND", nil, -4)
    bg:SetTexture(WHITE8X8)
    bg:SetAllPoints(chip)
    ns.PaintTex(bg, ground, ground[4] or 1)
    OutlineSquare(chip, border)

    local text = FS(chip, "GameFontNormalSmall", "body")
    text:SetPoint("LEFT", 6, 0)
    text:SetWidth(width - 12)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(false)
    text:SetText(label)
    ns.PaintText(text, ns.Ink("text"))
    chip.text = text

    local hl = chip:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    hl:SetAllPoints(chip)
    ns.PaintTex(hl, hover, hover[4] or 0.07)
    return chip
end

--- Build the three rows. `top` is the band's first row (322): the caller
--- derives it from the gold column's own rows, never from a bare literal down
--- here (BuildGold hands back 282; the item-tooltip hint sits 20 below it).
local function BuildPostingGroup(top)
    postSwitch = PostRow("Toggle", top, "Posting enabled")
    postSwitch:SetScript("OnClick", function()
        local post = ns.Posting
        if type(post) ~= "table" or type(post.SetOn) ~= "function" then
            ns.Print("posting module not loaded (Logic/Posting.lua)")
            return
        end
        local on = post.SetOn(not post.On())
        PaintPostingGroup()
        if on then
            ns.Print("posting: ON - the settings apply; the AH panel has no Post button yet")
        else
            ns.Print("posting: OFF - nothing about auctions is posted or shown")
        end
    end)

    postUndercut = PostChip("Undercut", top + 20, COL_G, 130, "Undercut 1 copper")
    postUndercut:SetScript("OnClick", function()
        local post = ns.Posting
        if type(post) ~= "table" or type(post.NextUndercut) ~= "function" then
            ns.Print("posting module not loaded (Logic/Posting.lua)")
            return
        end
        local s = PostSettings()
        local token = post.NextUndercut(s and s.undercut or "1c")
        post.Set("undercut", token)
        PaintPostingGroup()
        ns.Print(("posting: undercut %s per unit"):format(token))
    end)

    postDuration = PostChip("Duration", top + 20, COL_G + 136, 130, "Duration 24 h")
    -- QM-132: the chip cycles the client's OWN set (2/8/24 or 12/24/48): the
    -- index follows the hours, so a chip that says 24 h posts at index 3 in a
    -- 2/8/24 house and index 2 in a 12/24/48 one.
    postDuration:SetScript("OnClick", function()
        local post = ns.Posting
        if type(post) ~= "table" or type(post.Set) ~= "function" then
            ns.Print("posting module not loaded (Logic/Posting.lua)")
            return
        end
        local hours = post.Set("duration", NextHours())
        PaintPostingGroup()
        ns.Print(("posting: duration %d h"):format(hours))
    end)

    postVendor = PostRow("Vendor", top + 40, "Min price vs vendor")
    postVendor:SetScript("OnClick", function()
        local post = ns.Posting
        if type(post) ~= "table" or type(post.Set) ~= "function" then
            ns.Print("posting module not loaded (Logic/Posting.lua)")
            return
        end
        local s = PostSettings()
        local on = post.Set("minVendor", not (s and s.minVendor ~= false))
        PaintPostingGroup()
        ns.Print(on and "posting: a price under the vendor value is refused"
            or "posting: the vendor floor is OFF - a price under it goes through")
    end)

    PaintPostingGroup()
end


--- Open the page. QM-032: that is the window's SETTINGS tab -- Tabs.Show builds
--- and shows the window, selects the tab and repaints it. `where == "gold"`
--- (/gold) puts the eye on the Gold column: the layout is fixed, so nothing
--- scrolls -- the header takes the accent for a moment and fades back.
function Settings:Open(where)
    local tabs = ns.Tabs
    if type(tabs) ~= "table" or type(tabs.Show) ~= "function" then
        ns.Print("tabs module not loaded (UI/Tabs.lua)")
        return false
    end
    if not tabs.Show("settings") then return false end
    if where == "gold" and goldTitle then
        goldTitle:SetTextColor(1.0, 0.82, 0.25)
        if C_Timer and C_Timer.After then
            C_Timer.After(2, function()
                if goldTitle then ns.PaintText(goldTitle, ns.Ink("text")) end
            end)
        end
    end
    return true
end

--- Repaint everything on the page that reads saved state: the ledger and keep
--- boxes, the floors list, the toon chips. Tabs.Select calls it on every switch
--- to SETTINGS, so a purse or a floor changed while the tab was hidden is current.
function Settings.RefreshPage()
    if not frame then return false end
    RefreshGold()
    RefreshFloors()
    PaintTooltipSwitch()
    -- QM-108: the axis switch follows the saved per-character key (the AXIS chip
    -- on the GOLD page can flip it while this page is hidden).
    if Settings.PaintExtendSwitch then Settings.PaintExtendSwitch() end
    -- QM-080: the Orders switch follows the saved flag (it can be flipped by
    -- /fac feature orders on from another window and must read the truth here).
    if Settings.PaintOrdersSwitch then Settings.PaintOrdersSwitch() end
    -- QM-132: the posting rows follow the saved per-toon book (a switch flipped
    -- from the Diagnostics probe or by /fac is the truth here on the next reveal).
    if Settings.PaintPostingGroup then Settings.PaintPostingGroup() end
    if frame.RefreshChips then frame.RefreshChips() end
    return true
end

--- The page frame (nil until the window is built). Building the window builds it:
--- the page has no existence of its own any more.
function Settings:Build()
    if frame then return frame end
    local main = ns.Main
    if type(main) == "table" and type(main.Build) == "function" then pcall(main.Build, main) end
    return frame
end

--- Build the SETTINGS page into `parent` (the /fac window) and return it. Called
--- once by Tabs.Install. The page is an opaque, mouse-enabled frame: it hides the
--- bag list under it and eats the clicks aimed at it. No close button, no drag
--- handlers, no Escape handling -- the window owns all three.
function Settings.BuildPage(parent, _, _, pageLevel)
    if frame then return frame end
    local window = parent
    frame = CreateFrame("Frame", "FacteurSettings", parent)
    if pageLevel then frame:SetFrameLevel(pageLevel) end   -- before the children exist
    frame:SetSize(FRAME_W, FRAME_H)
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 1, -62)
    frame:EnableMouse(true)

    -- The ground: a flat opaque wash from WHITE8X8 (no backdrop template), so the
    -- page reads the same with and without the skin layer and the list under it
    -- never shows through. The footer band behind the button row comes from the
    -- skin when it is there.
    local skinT = ns.Skin and ns.Skin.T
    local ground = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
    ground:SetTexture(WHITE8X8)
    local gc = (skinT and skinT.bg) or { 0.069, 0.058, 0.047, 1 }   -- QM-115: the warm ground
    ns.PaintTex(ground, gc, 1)
    ground:SetAllPoints(frame)
    if ns.Skin and ns.Skin.FooterBar then
        ns.Skin.FooterBar(frame, FOOT_H, (ns.Skin.Px and ns.Skin.Px(frame)) or 1)
    end

    -- The window's own OnShow paints the EllesmereUI shell (UI/Main.lua); a page
    -- inside it takes no shell of its own.
    frame:SetScript("OnHide", function()
        HideList()
        for _, box in pairs(boxes) do box:ClearFocus() end
        -- QM-028: the debug copy window is opened from this page's "Copy debug"
        -- button and is NOT in UISpecialFrames (one ESC used to close the page,
        -- the dump and the /fac window together), so the page owns it WHILE THE
        -- WINDOW STAYS: leaving the page for another tab takes the dump with it.
        -- When the whole window closes (its X, Escape) the dump is left alone, as
        -- QM-028 pinned: one ESC closes the /fac window alone, and the dump has its
        -- own Close button. (The window's IsShown is already false by the time the
        -- page's OnHide runs for that case.) Looked up at hide time -- Logic/Debug.lua
        -- is loaded before this file but builds the window lazily, so a nil module at
        -- build time is normal.
        local dbg = ns.Debug
        if window:IsShown() and type(dbg) == "table" and type(dbg.Hide) == "function" then
            pcall(dbg.Hide)
        end
    end)

    local help = FS(frame, "GameFontNormalSmall", "meta")
    help:SetPoint("TOPLEFT", 20, -8)
    help:SetJustifyH("LEFT")
    help:SetWidth(FRAME_W - 40)
    help:SetText("Click a box: the list shows toons you have used here (or type any name). "
        .. "Down/Up cycles, Tab or a click fills it, Enter saves, Esc cancels.")
    ns.PaintText(help, ns.Ink("textDim"))

    -- One page, two columns: who-is-who on the left, gold on the right (QM-014).
    Hairline(frame, COL_G - 12, -40, FOOT_H + 4)

    local whoTitle = FS(frame, "GameFontNormal", "header")
    whoTitle:SetPoint("TOPLEFT", 20, -48)
    whoTitle:SetText("WHO IS WHO")
    ns.PaintText(whoTitle, ns.Ink("text"))
    -- QM-013: a one-pixel accent underline, the same treatment the /fac section
    -- headers wear (the label itself is QM-008's, untouched).
    if ns.Skin then ns.Skin.TitleRule(frame, whoTitle) end

    -- QM-031: the profession roles are gone (materials sell on the AH).
    -- QM-092/QM-093: the page asks two questions again -- the bank alt (the mail
    -- and gold destination) and the enchanter (the disenchant destination) --
    -- and both boxes come from Professions.ROLES, so a third role is a data line.
    -- The `ns.db.roles` table keeps older profession entries in the save and
    -- nothing reads them.
    listRows = {}
    local y = ROW_TOP
    for _, role in ipairs(Professions.ROLES) do
        RoleBox(role, role.label, y)
        y = y + ROW_STEP
    end

    local me = FS(frame, "GameFontNormalSmall", "body")
    me:SetPoint("TOPLEFT", 20, -y - 2)
    me:SetText((("You are: %s"):format((ns.PlayerName and ns.PlayerName())
        or ns.Call({ "UnitName" }, "player") or "?")))
    ns.PaintText(me, ns.Ink("textDim"))

    -- ---------------------------------------------------------------- gold
    -- The column the standalone /gold window used to own (QM-014).
    local goldNextTop = BuildGold()

    -- ------------------------------------------------------- your toons
    -- The same names the popup offers, but drawn IN the window: assigning a
    -- toon must never depend on a popup that might not appear.
    local chipsTitle = FS(frame, "GameFontNormalSmall", "body")
    chipsTitle:SetPoint("TOPLEFT", 20, -(y + 18))
    chipsTitle:SetText("Your toons - click one to fill the role box you last clicked")
    ns.PaintText(chipsTitle, ns.Ink("textMuted"))
    chipsTitle:SetWidth(290)
    chipsTitle:SetJustifyH("LEFT")

    local chipTop = y + 42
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
                chip:SetSize(280, 18)
                chip:SetPoint("TOPLEFT", 20, -chipTop - (i - 1) * 20)
                local text = FS(chip, "GameFontNormalSmall", "body")
                text:SetPoint("LEFT", 2, 0)
                text:SetWidth(274)
                text:SetJustifyH("LEFT")
                text:SetWordWrap(false)
                chip.text = text
                local highlight = chip:CreateTexture(nil, "HIGHLIGHT")
                highlight:SetAllPoints(chip)
                local hv = (ns.Skin and ns.Skin.T and ns.Skin.T.hover) or { 1, 1, 1, 0.07 }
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
            chipsTitle:SetText("Your toons - none known yet: type a name above, or /fac who <Name>")
        else
            chipsTitle:SetText("Your toons - click one to fill the role box you last clicked")
        end
    end
    frame.RefreshChips = RefreshChips

    -- QM-032: no OnShow here -- Tabs.Select repaints the page (Settings.RefreshPage)
    -- every time the tab is revealed, which is the one path that runs.
    RefreshGold()
    RefreshChips()
    -- QM-020c: the "Everyone needs" section sits under the toon chips (six chip
    -- rows end at chipTop + 120). QM-093: the gap is 6 px, not 10, because the
    -- second role box pushed this column down and the switch row below it has to
    -- stay clear of the footer band.
    local floorsTop = chipTop + 126
    BuildFloors(floorsTop)
    RefreshFloors()
    -- QM-049 / QM-109: the tooltip switch stands in the GOLD column, on the next
    -- free row under the AXIS switch and its hint (BuildGold hands that row back:
    -- 282), so the whole left band down to the footer belongs to the floors list.
    BuildTooltipSwitch(goldNextTop)
    -- QM-080: the Orders tab's switch, bottom of the gold column. QM-109: derived
    -- from the footer (497 - 64 - 37 = 396, where it has always stood), no longer
    -- from the floors block, which does not own that band any more.
    BuildOrdersSwitch(FRAME_H - FOOT_H - 37)
    -- QM-132: the posting group, in the one free band of the gold column: the
    -- item-tooltip switch's hint ends at 312, the Orders switch starts at 396.
    BuildPostingGroup(322)

    local foot = FS(frame, "GameFontNormalSmall", "meta")
    foot:SetPoint("BOTTOM", 0, 10)
    foot:SetText("Saved account wide - every toon reads the same list.")
    ns.PaintText(foot, ns.Ink("textMuted"))

    -- QM-031: "Use this toon's skills" is gone with the profession roles: there
    -- is nothing for the client to detect any more (the bank alt is a decision,
    -- not a skill line).
    -- Every slash command that mattered, as a button -- one row along the bottom.
    local clearBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    clearBtn:SetSize(140, 22)
    clearBtn:SetPoint("BOTTOMLEFT", 20, 30)
    clearBtn:SetText("Clear classifications")
    clearBtn:SetScript("OnClick", function()
        ns.db.overrides = {}
        if ns.Main and ns.Main.Refresh then pcall(ns.Main.Refresh) end
        ns.Print("manual classifications cleared")
    end)
    ns.Eui.Button(clearBtn)

    -- QM-034: the "Quest items: shown/hidden" switch is gone. Quest items are
    -- never drawn (UI/Main.lua ShownRows filters them unconditionally); the
    -- flag stays on the row and in /fac debug as state truth.

    -- The full state dump: chat summary + a read-only copy window. The old
    -- autocomplete diagnostics moved to /fac debug settings and /fac debug open.
    -- QM-037: this is the ONE Copy debug. The ITEMS tab carried a second copy of
    -- this button in its footer; that one is deleted (not hidden), so the dump
    -- has a single home, on the page the Diagnostics menu already lives on.
    -- Behaviour and payload are unchanged: ns.Debug.Run(), the same dump
    -- /fac debug prints and the Diagnostics popup lists.
    local debugBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    debugBtn:SetSize(100, 22)
    debugBtn:SetPoint("BOTTOMRIGHT", -20, 30)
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
    diagBtn:SetSize(100, 22)
    diagBtn:SetPoint("BOTTOMRIGHT", -128, 30)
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

    -- QM-028 / the 0.19.5 rule: NOT in UISpecialFrames. CloseSpecialWindows()
    -- hides EVERY listed shown frame in one pass. QM-032: the page is part of the
    -- /fac window, which is the one registered frame; an edit box's ESC reverts
    -- that box only.
    return frame
end

-- The slash key must match the SlashCmdList entry: SLASH_FACTEURS1
-- registered /fs; it used to sit on the MAIN handler, so /fs opened the bag window.
SLASH_FACTEURS1 = "/fs"
SlashCmdList["FACTEURS"] = function() Settings:Open() end

-- /gold lands on the same page with the Gold column called out (QM-014: the
-- standalone gold window and its "Mail the extra" button are gone; the ledger
-- and both keep boxes live here now).
SLASH_FACTEURSGOLD1 = "/gold"
SlashCmdList["FACTEURSGOLD"] = function() Settings:Open("gold") end

--------------------------------------------------------------------------------
-- Diagnostics: report what the settings window and its autocomplete actually
-- got, so a "it does nothing" report can be answered with facts from the
-- client instead of another guess.
--------------------------------------------------------------------------------

function Settings:DebugReport()
    local out = {}
    local saved = _G.FacteurDB
    local function count(t)
        local n = 0
        if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
        return n
    end
    out[#out + 1] = ("db: bound=%s same=%s keys=%d roles=%d known=%d overrides=%d"):format(
        tostring(type(ns.db) == "table"), tostring(saved == ns.db),
        count(saved), count(ns.db.roles), count(ns.db.known),
        count(ns.db.overrides))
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
    local panel = _G.FacteurAutoComplete
    if panel then
        local parent = panel.GetParent and panel:GetParent()
        out[#out + 1] = ("panel: shown=%s parent=%s"):format(
            tostring(panel:IsShown()), tostring(parent and parent:GetName() or "?"))
    else
        out[#out + 1] = "panel: not created yet"
    end
    local box = boxes.bank
    out[#out + 1] = ("box: exists=%s text=%q focus=%s"):format(
        tostring(box ~= nil), tostring(box and box:GetText() or ""),
        tostring(box and box.HasFocus and box:HasFocus() or false))
    return out
end

--- Force-open the autocomplete on the bank-alt box and report what happened. This is
--- the "does it actually draw" test: it drives the very same handler the
--- player's click drives.
function Settings:DebugOpen(roleKey)
    roleKey = roleKey or "bank"
    if not (ns.Tabs and ns.Tabs.Show and ns.Tabs.Show("settings")) then
        return { "settings page could not be opened (window failed to build)" }
    end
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
    local panel = _G.FacteurAutoComplete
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
