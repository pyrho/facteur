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
-- The Gold column's two keep inputs (QM-014). File scope so RefreshGold can
-- refill them when money changes, not only when the window is built.
local accountBox, toonBox, goldTitle = nil, nil, nil

-- QM-032: the page fills the area under the title band and the tab bar of the
-- 620x560 window (Tabs.PAGE_W x Tabs.PAGE_H = 618x497); every offset below is
-- measured from the PAGE's top-left, not the window's.
local FRAME_W, FRAME_H = 618, 497
-- QM-197: the page's LIVE size. FRAME_W/FRAME_H stay the DEFAULT (the 620x560
-- window's page); the window resizes, so the two layout reads that ask "is there
-- room left" and "where does the gold column's bottom row stand" use this, set
-- at build from Tabs' argument and re-stated by the page's own relayout hook.
local LIVE_W, LIVE_H = FRAME_W, FRAME_H
local FOOT_H = 64                    -- footer band behind the bottom button row
-- QM-031: one box (the bank alt). QM-092/QM-093: a second role -- the enchanter
-- -- appears from Professions.ROLES, so the page asks two questions now.
local LIST_W, LIST_ROW_H = 210, 20
local LIST_MAX = 6

-- The Gold column (QM-014). QM-038: only the two keep inputs are left here --
-- the per-character ledger, the account total and the surplus sentence are the
-- GOLD tab's now. The amounts themselves stay exact (Gold.BoxMoney): a value the
-- player cannot retype is a bug, not a rounding choice.
local COL_G = 330                    -- gold column's left edge (QM-032: 618 wide, was 700)
-- QM-245: the item-tooltip row's band, pinned by ux4 [7] ("keeps its
-- gold-column place, x 330 y 282") -- the gold cursor restarts here, and
-- everything below the row is chained on it. BuildGold's return value.
local GOLD_TOOLTIP_ROW = 282
local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"

-- ------------------------------------------------- QM-245: the page's cursor
-- The page used to be a set of blocks that each anchored to its own `top`
-- literal, computed from the page as it looked when that block's card was
-- written. Two cards merged (QM-239's digest switch at 300, QM-243's fade
-- slider at 306) and the rows landed on top of each other: the checkbox sat on
-- the slider's left end and the two hints overprinted. Each block was correct
-- alone, so no branch gate could see it -- nothing owned the vertical cursor.
--
-- Now ONE owner does. A block never reads another block's number and never
-- states its own `top`: it asks for the next place on its column's cursor and
-- hands in its OWN measured height (`Take`). `TextBlock` is that measurement:
-- the string's line box at its stated physical size (Skin.TextBox, the rule the
-- footer bands already use) times the lines its ink needs in its box, so a hint
-- that wraps reserves its second line and a row is never shorter than its text.
--
-- Two cursors, one owner: the page is two columns (WHO IS WHO at x 20, GOLD at
-- x 330 behind a hairline) and a single serial cursor would have to stack them
-- one after the other -- a restyle, and it would move the gold rows that
-- ux4 [7] (item tooltip at y 282) and ux1 [18] (the Orders switch on the
-- footer) already pin. So the gold column's OWN upper rows stay frozen and
-- every block a feature appends below them (the tooltip row, the posting band)
-- takes the same cursor. The page-wide pin -- every block against every other,
-- every child inside its own block, at uiScale 0.64 AND 1.0 -- guards the frozen
-- rows too.
local GAP = 8            -- the page's MINIMUM vertical gap between two blocks
local HINT_AIR = 4       -- a row's control -> its own hint line (inside the block)
local TITLE_AIR = 5      -- a section header's line box -> its underline
local Layout = { y = {}, blocks = {} }

--- Start (or restart) one column at `top`, in page units from the page's top.
local function Column(name, top)
    Layout.y[name] = tonumber(top) or 0
    return Layout.y[name]
end

--- Consume `height` units of `col`: answer this block's top and advance the
--- cursor past the block plus the page's gap. THE ONLY WAY A BLOCK ON THIS PAGE
--- GETS A VERTICAL POSITION. The block's own rect is recorded in `Layout.blocks`
--- so tools/harness/qm245.lua can assert the page's rule against the boxes the
--- page actually used (block vs block, and every child inside one of them).
local function Take(col, height)
    local top = Layout.y[col] or 0
    local h = tonumber(height) or 0
    if h < 1 then h = 1 end
    Layout.y[col] = top + h + GAP
    Layout.blocks[#Layout.blocks + 1] = { col = col, top = top, height = h }
    return top
end

--- The box a string needs inside `width` (UI units), at the size `FS` gave it:
--- its own line box (Skin.TextBox) times the lines its measured ink needs
--- there. With no width stated and no ink reading, one line: the answer that
--- can never under-reserve.
local function TextBlock(fs, role, width)
    if type(fs) ~= "table" then return 12, 1 end
    local PX = (ns.Skin and ns.Skin.PX) or {}
    local size = PX[role or "body"] or PX.body or 8
    local line = 12
    if ns.Skin and type(ns.Skin.TextBox) == "function" then
        line = tonumber(ns.Skin.TextBox(fs, size)) or 12
    end
    local w = tonumber(width)
    if not w and type(fs.GetWidth) == "function" then
        w = tonumber(fs:GetWidth())
    end
    local ink = 0
    if type(fs.GetStringWidth) == "function" then
        ink = tonumber(fs:GetStringWidth()) or 0
    end
    local lines = 1
    if w and w > 0 and ink > w then lines = math.ceil(ink / w) end
    return line * lines, lines
end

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
    if rowY + 24 + 2 + h <= LIVE_H - 40 then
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
--- vertical space (a second line per role pushed the column onto the next
--- control's row). A role added to ROLES later needs no UI edit to exist,
--- only a line here to explain itself.
local ROLE_HINT = {
    bank = "the toon your AH pile and gold surplus go to",
    enchanter = "who turns your greens into dust",
}

local function RoleBox(role, label)
    -- QM-245: the row is its own title, the page's gap, then its 22-unit box --
    -- measured and consumed from the cursor here, so the label can never be a
    -- stray 4 units above the block it belongs to (the list flip below needs the
    -- BOX's own top, which is what this computes).
    local title = FS(frame, "GameFontNormal", "header")
    title:SetJustifyH("LEFT")
    title:SetWidth(96)
    title:SetText(label)
    local titleH = TextBlock(title, "header")
    local top = Take("who", titleH + GAP + 22)
    title:SetPoint("TOPLEFT", 20, -top)
    local rowY = top + titleH + GAP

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

--- A one-pixel rule, so the two columns read apart without a second backdrop.
local function Hairline(parent, x, topY, bottomY)
    local t = parent:CreateTexture(nil, "BORDER")
    t:SetTexture(WHITE8X8)
    local col = (ns.Skin and ns.Skin.T and ns.Skin.T.divider) or { 1, 1, 1, 0.10 }
    ns.PaintTex(t, col, col[4] or 0.10)
    -- QM-218: one DEVICE pixel. A bare 1 is 1.56 device px at uiScale 0.64 and
    -- the client snaps the rule to 1 or 2 px down its length.
    local px = (ns.Skin and type(ns.Skin.PhysPx) == "function") and ns.Skin.PhysPx(1) or 1
    t:SetWidth(px)
    t:SetPoint("TOPLEFT", parent, "TOPLEFT", x, topY)
    t:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", x, bottomY)
    return t
end

--- Redraw the two keep boxes from saved state. Called on show, after a keep edit
--- and on PLAYER_MONEY, so the page never shows a stale amount. QM-176: the gold
--- history retired; these boxes are the mail-money rule and stay.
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
end
Settings.RefreshGold = RefreshGold

--- The Gold column: both keep boxes and nothing that only displays gold. Its
--- own function so Settings:Build stays under the Lua 5.1 upvalue budget.
local function BuildGold()
    goldTitle = FS(frame, "GameFontNormal", "header")
    goldTitle:SetText("GOLD")
    ns.PaintText(goldTitle, ns.Ink("text"))
    -- QM-245: the gold column starts on the page's cursor (48, top of both
    -- headers) and its rows state their own measured box like every other block.
    Column("gold", 48)
    goldTitle:SetPoint("TOPLEFT", COL_G,
        -Take("gold", (TextBlock(goldTitle, "header")) + TITLE_AIR))
    -- QM-013: the same accent underline as WHO IS WHO.
    if ns.Skin then ns.Skin.TitleRule(frame, goldTitle) end

    -- QM-245: one keep row is its label, the page's gap, then its 22-unit box --
    -- the same measurement the left column uses, so a label can never sit on top
    -- of its own input.
    local function KeepTop(lbl)
        local lh = (TextBlock(lbl, "body"))
        return Take("gold", lh + GAP + 22), lh
    end

    -- QM-038: the two keep rows are the whole column now. The per-character
    -- ledger, the account total and the surplus sentence left for the GOLD tab,
    -- so the rows sit straight under the header instead of under a list of
    -- purses -- no empty ledger-sized gap, nothing left to draw.
    local accountLabel = FS(frame, "GameFontNormalSmall", "body")
    accountLabel:SetText("keep on each toon")
    ns.PaintText(accountLabel, ns.Ink("text"))
    local accountY, accountLH = KeepTop(accountLabel)
    accountLabel:SetPoint("TOPLEFT", COL_G, -accountY)

    accountBox = CreateFrame("EditBox", "FacteurKeepGold", frame, "InputBoxTemplate")
    accountBox:SetSize(100, 22)
    accountBox:SetPoint("TOPLEFT", COL_G, -(accountY + accountLH + GAP))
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

    local toonLabel = FS(frame, "GameFontNormalSmall", "body")
    toonLabel:SetText("keep on this toon")
    ns.PaintText(toonLabel, ns.Ink("text"))
    local toonY, toonLH = KeepTop(toonLabel)
    toonLabel:SetPoint("TOPLEFT", COL_G, -toonY)

    toonBox = CreateFrame("EditBox", "FacteurKeepToon", frame, "InputBoxTemplate")
    toonBox:SetSize(100, 22)
    toonBox:SetPoint("TOPLEFT", COL_G, -(toonY + toonLH + GAP))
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

    -- QM-176: the chart's target, its dotted line and QM-108/111's axis+ETA
    -- switch retired with the GOLD tab. The column keeps the same footprint (the
    -- item-tooltip switch below is placed from this return) and points at the
    -- addon that does this now. QM-245: the note is two lines and states them.
    local retired = FS(frame, "GameFontNormalSmall", "meta")
    retired:SetText("Gold history moved to Midas:")
    ns.PaintText(retired, ns.Ink("textMuted"))
    local retiredY = Take("gold", 2 * (TextBlock(retired, "meta")))
    retired:SetPoint("TOPLEFT", COL_G, -retiredY)
    local retired2 = FS(frame, "GameFontNormalSmall", "meta")
    retired2:SetText("net worth + /midas trades")
    ns.PaintText(retired2, ns.Ink("textDim"))
    retired2:SetPoint("TOPLEFT", COL_G, -(retiredY + (TextBlock(retired2, "meta"))))

    -- QM-245: the item-tooltip row's band is PINNED at 282 by ux4 [7] ("keeps
    -- its gold-column place"), so the cursor restarts here instead of flowing
    -- through the band the retired chart block has always reserved. Everything
    -- below this row is chained on the cursor.
    Column("gold", GOLD_TOOLTIP_ROW)
    return GOLD_TOOLTIP_ROW
end

-- ------------------------------------------------- the item tooltip switch

--- QM-049: one square switch, in the page's own vocabulary (WHITE8X8 + the
--- border token) instead of a CheckButton template: that template draws its own
--- rounded glyph, and EllesmereUI's skin would put a second layer on it. The
--- whole row is the click target.
local tooltipSwitch

local function OutlineSquare(target, col)
    -- QM-218: the square's edges are ONE DEVICE pixel, stated through the scale
    -- (a bare 1 is 1.56 device px at uiScale 0.64 -> 1 px on one side, 2 on the
    -- other).
    local px = (ns.Skin and type(ns.Skin.PhysPx) == "function") and ns.Skin.PhysPx(1) or 1
    local function edge(where)
        local t = target:CreateTexture(nil, "BORDER", nil, 7)
        t:SetTexture(WHITE8X8)
        ns.PaintTex(t, col, col[4] or 0.30)
        if where == "top" then
            t:SetPoint("TOPLEFT", 0, 0)
            t:SetPoint("TOPRIGHT", 0, 0)
            t:SetHeight(px)
        elseif where == "bottom" then
            t:SetPoint("BOTTOMLEFT", 0, 0)
            t:SetPoint("BOTTOMRIGHT", 0, 0)
            t:SetHeight(px)
        elseif where == "left" then
            t:SetPoint("TOPLEFT", 0, 0)
            t:SetPoint("BOTTOMLEFT", 0, 0)
            t:SetWidth(px)
        else
            t:SetPoint("TOPRIGHT", 0, 0)
            t:SetPoint("BOTTOMRIGHT", 0, 0)
            t:SetWidth(px)
        end
    end
    edge("top")
    edge("bottom")
    edge("left")
    edge("right")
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

local function BuildTooltipSwitch()
    local skinT = ns.Skin and ns.Skin.T
    -- QM-115: the checkbox rung of the surface ladder (Skin.Ladder), not a literal
    local ground = (ns.Skin and ns.Skin.Rung and ns.Skin.Rung("checkbox")) or { 1, 1, 1, 0.06 }
    local accent = (skinT and skinT.accent) or { 0.310, 0.545, 0.741, 0.90 }
    local border = (skinT and skinT.borderControl) or { 1.000, 1.000, 1.000, 0.30 }
    local hover = (skinT and skinT.hover) or { 1.000, 1.000, 1.000, 0.07 }

    -- QM-245: the row's own hint is written and MEASURED first, so the box the
    -- cursor reserves is the box the row actually draws in (the switch's 20 plus
    -- the air plus the hint's own line box).
    local hint = FS(frame, "GameFontNormalSmall", "meta")
    hint:SetWidth(280)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(false)
    hint:SetText("show the decision on item tooltips")
    ns.PaintText(hint, ns.Ink("textDim"))
    local hintH = TextBlock(hint, "meta", 280)
    local top = Take("gold", 20 + HINT_AIR + hintH)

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
    hint:SetPoint("TOPLEFT", COL_G, -(top + 20 + HINT_AIR))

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
    hint:SetPoint("TOPLEFT", COL_G, -(top + 20 + HINT_AIR))
    hint:SetText("a priced shopping list for the bank alt")
    ns.PaintText(hint, ns.Ink("textDim"))

    ordersSwitch = sw
    PaintOrdersSwitch()
end

-- QM-239: the SESSION DIGEST switch -- one chat block after login. A BUTTON,
-- never a slash command (the house rule; `/fac digest` prints on demand and is
-- NOT gated by this switch). Same shape as the Orders switch: a checkbox on the
-- page's own band, the state in the label, and the ONE reader
-- (`ns.Digest.Enabled`) shared with the login path -- absent flag = ON.
local digestSwitch
local function PaintDigestSwitch()
    if not digestSwitch or not digestSwitch.fill then return end
    local digest = ns.Digest
    local on = true
    if type(digest) == "table" and type(digest.Enabled) == "function" then
        on = digest.Enabled() and true or false
    end
    digestSwitch.on = on
    digestSwitch.fill:SetShown(on)
    if digestSwitch.label then
        digestSwitch.label:SetText(on and "SESSION DIGEST \194\183 ON"
            or "SESSION DIGEST \194\183 OFF")
    end
end
Settings.PaintDigestSwitch = PaintDigestSwitch

local function BuildDigestSwitch()
    local skinT = ns.Skin and ns.Skin.T
    -- the same checkbox rung of the surface ladder the other switches wear
    local ground = (ns.Skin and ns.Skin.Rung and ns.Skin.Rung("checkbox")) or { 1, 1, 1, 0.06 }
    local accent = (skinT and skinT.accent) or { 0.310, 0.545, 0.741, 0.90 }
    local border = (skinT and skinT.borderControl) or { 1.000, 1.000, 1.000, 0.30 }
    local hover = (skinT and skinT.hover) or { 1.000, 1.000, 1.000, 0.07 }

    -- QM-245: a settings page hint is a FEATURE SUMMARY, not a sentence: one
    -- line that fits at his 0.64 as well as at 1.0. It is written and measured
    -- before the cursor is asked for space, so the row is as tall as its own
    -- text and the line below can never be overrun.
    local hint = FS(frame, "GameFontNormalSmall", "meta")
    hint:SetWidth(280)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(false)
    hint:SetText("one chat block after login")
    ns.PaintText(hint, ns.Ink("textDim"))
    local hintH = TextBlock(hint, "meta", 280)
    local top = Take("who", 20 + HINT_AIR + hintH)

    local sw = CreateFrame("Button", "FacteurDigestToggle", frame)
    sw:SetSize(280, 20)
    sw:SetPoint("TOPLEFT", 20, -top)

    local box = CreateFrame("Frame", "FacteurDigestToggleBox", sw)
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
    label:SetText("SESSION DIGEST \194\183 ON")
    ns.PaintText(label, ns.Ink("text"))
    sw.label = label

    local hl = sw:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    hl:SetAllPoints(sw)
    ns.PaintTex(hl, hover, hover[4] or 0.07)

    sw:SetScript("OnClick", function()
        local digest = ns.Digest
        if type(digest) ~= "table" or type(digest.SetFlag) ~= "function" then
            ns.Print("digest: module not loaded (Logic/Digest.lua)")
            return
        end
        local on = not digest.Enabled()
        digest.SetFlag(on)
        PaintDigestSwitch()
        if on then
            ns.Print("digest: ON - the block prints at the next login; /fac digest any time")
        else
            ns.Print("digest: OFF - the next login stays quiet; /fac digest still prints")
        end
    end)

    -- QM-245: the row's hint (measured above, before the cursor was asked for
    -- space) is placed inside the box this row reserved.
    hint:SetPoint("TOPLEFT", 20, -(top + 20 + HINT_AIR))

    digestSwitch = sw
    PaintDigestSwitch()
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

--- Build the three rows on the gold column's cursor (QM-245: the band's top is
--- the row after the item-tooltip row's own hint -- it used to be the literal
--- 322, which is the same trap the left column fell into). The group's own
--- height is its three rows: the switch's 20, the two chips at +20 (18 high),
--- the vendor row at +40 (20 high).
local function BuildPostingGroup()
    local top = Take("gold", 60)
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


-- ------------------------------------------- QM-243: the window fade slider
--- The one look setting on this page: how see-through the window is while he is
--- not using it. The number lives in Core (`ns.Fade`), the page only draws it --
--- the row is `FADE  [--------]  85%`, in the page's own vocabulary (FS labels,
--- WHITE8X8 track, the accent thumb), so nothing here reads alpha from the UI.
---
--- The slider is the CLIENT's Slider with our own thumb: the template's arrow
--- would be a second language on a page that has none. `SetObeyStepOnDrag` is
--- guarded because it is the one call a stub without it would miss, and a missing
--- obey-step only means the thumb can land between two 5 % marks (the clamp
--- quantises it back when it is saved).
local fadeSlider, fadeValue
-- > 0 while the page itself is pushing a value into the slider: the client fires
-- OnValueChanged for SetValue too, and a repaint must not look like a drag.
local fadeSilent = false

--- Paint the row from a value. `save` = the player moved it (then the value goes
--- to the save through Core and every surface is repainted); otherwise this is a
--- repaint from the save and nothing is written.
local function PaintFade(value, save)
    local fade = ns.Fade
    if type(fade) ~= "table" then return nil end
    local v = save and fade.Set(value) or fade.Clamp(value)
    if fadeValue then
        fadeValue:SetText(("%d%%"):format(fade.Percent(v)))
    end
    if fadeSlider then
        -- The client's Slider keeps a FLOAT32: a value written as 0.85 comes
        -- back as 0.85000002, so an exact compare would call SetValue on every
        -- repaint and fire OnValueChanged for a drag that did not happen. A
        -- tenth of the step is "the same number" here.
        local now = tonumber(fadeSlider.GetValue and fadeSlider:GetValue() or nil)
        if not (now and math.abs(now - v) < fade.STEP * 0.1) then
            fadeSilent = true
            pcall(fadeSlider.SetValue, fadeSlider, v)
            fadeSilent = false
        end
    end
    return v
end
Settings.PaintFade = PaintFade

local function BuildFade()
    local fade = ns.Fade
    local label = FS(frame, "GameFontNormalSmall", "body")
    label:SetWidth(40)
    label:SetJustifyH("LEFT")
    label:SetText("FADE")
    ns.PaintText(label, ns.Ink("text"))

    -- QM-245: same rule as the digest row above it -- the hint is written and
    -- measured first, the row is `max(control, text)` plus the hint's own line,
    -- and the whole box comes from the page cursor. "soft while idle, solid
    -- under the mouse" is the one-line summary (the old wording clipped to an
    -- ellipsis at 0.64; this one is measured to fit at 0.64 AND 1.0).
    local hint = FS(frame, "GameFontNormalSmall", "meta")
    hint:SetWidth(280)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(false)
    hint:SetText("soft while idle, solid under the mouse")
    ns.PaintText(hint, ns.Ink("textDim"))
    local hintH = TextBlock(hint, "meta", 280)
    local labelH = TextBlock(label, "body", 40)
    local rowH = math.max(16, labelH)     -- the slider's control height vs its label
    local top = Take("who", rowH + HINT_AIR + hintH)

    label:SetPoint("TOPLEFT", 20, -top)

    local slider = CreateFrame("Slider", "FacteurFadeSlider", frame)
    slider:SetOrientation("HORIZONTAL")
    slider:SetSize(150, 16)
    -- QM-245: the slider's TOPLEFT rides the label's TOPRIGHT, so the control
    -- sits at the row's own top (a RIGHT anchor alone centres it on the label's
    -- midline and pushed its top 1.5 units above the box the cursor reserved).
    slider:SetPoint("TOPLEFT", label, "TOPRIGHT", 12, 0)
    slider:SetMinMaxValues(fade.FLOOR, fade.CEIL)
    slider:SetValueStep(fade.STEP)
    if type(slider.SetObeyStepOnDrag) == "function" then
        pcall(slider.SetObeyStepOnDrag, slider, true)
    end

    -- The track: one hairline under the thumb, the control rung of the palette.
    local track = slider:CreateTexture(nil, "BACKGROUND")
    track:SetTexture(WHITE8X8)
    local skinT = ns.Skin and ns.Skin.T
    local control = (skinT and skinT.borderControl) or { 1.000, 1.000, 1.000, 0.30 }
    ns.PaintTex(track, control, control[4] or 0.30)
    local px = (ns.Skin and type(ns.Skin.PhysPx) == "function") and ns.Skin.PhysPx(3) or 3
    track:SetPoint("LEFT", 0, 0)
    track:SetPoint("RIGHT", 0, 0)
    track:SetHeight(px)

    -- The thumb: WHITE8X8 tinted with the accent. SetThumbTexture is what MAKES
    -- the thumb on 16001 (a Slider draws none without it); the size is stated on
    -- the region it just created, so the thumb is a control, not the 8 px default.
    if type(slider.SetThumbTexture) == "function" then
        pcall(slider.SetThumbTexture, slider, WHITE8X8)
        local thumb = type(slider.GetThumbTexture) == "function" and slider:GetThumbTexture() or nil
        if type(thumb) == "table" then
            local accent = (skinT and skinT.accent) or { 0.310, 0.545, 0.741, 0.90 }
            ns.PaintTex(thumb, accent, accent[4] or 0.90)
            local wide = (ns.Skin and type(ns.Skin.PhysPx) == "function") and ns.Skin.PhysPx(4) or 4
            if type(thumb.SetSize) == "function" then thumb:SetSize(wide, 16) end
        end
    end

    fadeValue = FS(frame, "GameFontNormalSmall", "body")
    fadeValue:SetPoint("LEFT", slider, "RIGHT", 12, 0)
    fadeValue:SetWidth(48)
    fadeValue:SetJustifyH("LEFT")
    fadeValue:SetWordWrap(false)
    ns.PaintText(fadeValue, ns.Ink("text"))

    -- QM-245: the row's hint was placed from the cursor's own box above; this
    -- is its one line, under the control and inside the reserved height.
    hint:SetPoint("TOPLEFT", 20, -(top + rowH + HINT_AIR))

    slider:SetScript("OnValueChanged", function(self, value)
        if fadeSilent then return end
        PaintFade(value, true)
    end)

    fadeSlider = slider
    PaintFade(fade.Value(), false)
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

--- Repaint everything on the page that reads saved state: the keep boxes and
--- the toon chips. Tabs.Select calls it on every switch to SETTINGS, so a value
--- changed while the tab was hidden is current.
function Settings.RefreshPage()
    if not frame then return false end
    RefreshGold()
    PaintTooltipSwitch()
    -- QM-080: the Orders switch follows the saved flag (it can be flipped by
    -- /fac feature orders on from another window and must read the truth here).
    if Settings.PaintOrdersSwitch then Settings.PaintOrdersSwitch() end
    -- QM-239: the digest switch reads the same flag through ns.Digest.Enabled().
    if Settings.PaintDigestSwitch then Settings.PaintDigestSwitch() end
    -- QM-132: the posting rows follow the saved per-toon book (a switch flipped
    -- from the Diagnostics probe or by /fac is the truth here on the next reveal).
    if Settings.PaintPostingGroup then Settings.PaintPostingGroup() end
    -- QM-243: the fade row follows the SAVE (a value written by a hand-edited
    -- save, or by /run, is the truth here on the next reveal).
    if Settings.PaintFade and ns.Fade then Settings.PaintFade(ns.Fade.Value(), false) end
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
function Settings.BuildPage(parent, width, height, pageLevel)
    if frame then return frame end
    local window = parent
    -- QM-197: Tabs hands the PAGE's live size; FRAME_W/FRAME_H remain the
    -- default (a build that never resizes asks for exactly 618x497).
    LIVE_W = tonumber(width) or FRAME_W
    LIVE_H = tonumber(height) or FRAME_H
    frame = CreateFrame("Frame", "FacteurSettings", parent)
    if pageLevel then frame:SetFrameLevel(pageLevel) end   -- before the children exist
    frame:SetSize(LIVE_W, LIVE_H)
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

    local helpW = FRAME_W - 40
    local help = FS(frame, "GameFontNormalSmall", "meta")
    help:SetJustifyH("LEFT")
    help:SetWidth(helpW)
    help:SetText("Click a box: the list shows toons you have used here (or type any name). "
        .. "Down/Up cycles, Tab or a click fills it, Enter saves, Esc cancels.")
    ns.PaintText(help, ns.Ink("textDim"))
    -- QM-245: the page starts here, and the help line's own measured box (two
    -- lines at his 0.64, one at 1.0) is the cursor's first advance.
    Column("who", 8)
    local helpTop = Take("who", (TextBlock(help, "meta", helpW)))
    help:SetPoint("TOPLEFT", 20, -helpTop)

    -- QM-197: the page is anchored to the window's own two edges (Tabs), so it
    -- stretches with a resize; the two columns are a fixed split and do not
    -- reflow. What DOES move is everything measured off the page's own box: the
    -- help line's width and the gold column's bottom row (the Orders switch),
    -- which is anchored from the TOP and would otherwise float mid-page on a
    -- taller window. Registered as a field for Tabs.Resize.
    frame.__qmRelayout = function(page, width, height)
        local w = tonumber(width) or 0
        local h = tonumber(height) or 0
        local liveW = (type(page.GetWidth) == "function" and tonumber(page:GetWidth())) or nil
        local liveH = (type(page.GetHeight) == "function" and tonumber(page:GetHeight())) or nil
        if liveW and liveW > 0 then w = liveW end
        if liveH and liveH > 0 then h = liveH end
        if w <= 0 then w = LIVE_W end
        if h <= 0 then h = LIVE_H end
        LIVE_W, LIVE_H = w, h
        help:SetWidth(w - 40)
        -- the Orders switch is "bottom of the gold column": keep it there
        local sw = rawget(_G, "FacteurOrdersToggle")
        if type(sw) == "table" and type(sw.ClearAllPoints) == "function" then
            sw:ClearAllPoints()
            sw:SetPoint("TOPLEFT", COL_G, -(h - FOOT_H - 37))
        end
        return true
    end

    -- One page, two columns: who-is-who on the left, gold on the right (QM-014).
    Hairline(frame, COL_G - 12, -40, FOOT_H + 4)

    local whoTitle = FS(frame, "GameFontNormal", "header")
    whoTitle:SetText("WHO IS WHO")
    ns.PaintText(whoTitle, ns.Ink("text"))
    local whoTop = Take("who", (TextBlock(whoTitle, "header")) + TITLE_AIR)
    whoTitle:SetPoint("TOPLEFT", 20, -whoTop)
    -- QM-013: a one-pixel accent underline, the same treatment the /fac section
    -- headers wear (the label itself is QM-008's, untouched).
    if ns.Skin then ns.Skin.TitleRule(frame, whoTitle) end

    -- QM-031: the profession roles are gone (materials sell on the AH).
    -- QM-092/QM-093: the page asks two questions again -- the bank alt (the mail
    -- and gold destination) and the enchanter (the disenchant destination) --
    -- and both boxes come from Professions.ROLES, so a third role is a data line.
    -- The `ns.db.roles` table keeps older profession entries in the save and
    -- nothing reads them. QM-245: a role row is its 22-unit box on the cursor.
    listRows = {}
    for _, role in ipairs(Professions.ROLES) do
        RoleBox(role, role.label)
    end

    local me = FS(frame, "GameFontNormalSmall", "body")
    me:SetText((("You are: %s"):format((ns.PlayerName and ns.PlayerName())
        or ns.Call({ "UnitName" }, "player") or "?")))
    ns.PaintText(me, ns.Ink("textDim"))
    me:SetPoint("TOPLEFT", 20, -Take("who", (TextBlock(me, "body"))))

    -- ---------------------------------------------------------------- gold
    -- The column the standalone /gold window used to own (QM-014). BuildGold
    -- runs the gold cursor itself and leaves it on the pinned item-tooltip band
    -- (282, ux4 [7]) where the rows a feature appends begin.
    BuildGold()

    -- ------------------------------------------------------- your toons
    -- The same names the popup offers, but drawn IN the window: assigning a
    -- toon must never depend on a popup that might not appear.
    local chipsTitle = FS(frame, "GameFontNormalSmall", "body")
    chipsTitle:SetText("Your toons - click one to fill the role box you last clicked")
    ns.PaintText(chipsTitle, ns.Ink("textMuted"))
    chipsTitle:SetWidth(290)
    chipsTitle:SetJustifyH("LEFT")
    chipsTitle:SetPoint("TOPLEFT", 20,
        -Take("who", (TextBlock(chipsTitle, "body", 290))))

    -- QM-245: the chip BAND is six rows of 18, 20 apart (the pool is capped at
    -- six) and it reserves that whole box whatever the pool holds, so the row
    -- under it never moves when another name is known. The last row's own 18
    -- plus five gaps is the band: 6*20 - 2.
    local chipTop = Take("who", 6 * 20 - 2)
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
    -- QM-199: the "Everyone needs" list that stood under the toon chips is
    -- retired with the account-wide floor; that band is empty now.
    -- QM-239: the session digest's ONE switch lives in it. A BUTTON with the
    -- state in its label (the FacteurBankPanelToggle shape), reading the flag
    -- through ns.Digest.Enabled() -- the SAME reader the login path asks, so a
    -- flag written anywhere repaints from here on the next reveal. Absent = ON.
    -- The automatic print happens at the next login; `/fac digest` ignores the
    -- switch, because that is a deliberate ask.
    BuildDigestSwitch()
    -- QM-049 / QM-109: the tooltip switch stands in the GOLD column, on the band
    -- BuildGold hands back (282, pinned by ux4 [7]). QM-245: from here down the
    -- gold column is on the page cursor, so posting follows this row's own box.
    BuildTooltipSwitch()
    -- QM-080: the Orders tab's switch, bottom of the gold column. QM-109: derived
    -- from the footer (LIVE_H - 64 - 37 = 396 at the default, where it has always
    -- stood), never from the list that used to sit above it (QM-199: the
    -- "Everyone needs" block is retired). QM-197: LIVE_H, so a taller window
    -- keeps it on the footer.
    BuildOrdersSwitch(LIVE_H - FOOT_H - 37)
    -- QM-132: the posting group -- QM-245: the row the gold cursor is on now,
    -- never the literal 322 it used to state for itself.
    BuildPostingGroup()
    -- QM-243: the fade slider, the last row of the left column. QM-245: it takes
    -- the cursor from the digest row above it and states its own box -- no bare
    -- 306, no `chipTop + 6*20 + 12`.
    BuildFade()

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

    -- QM-190: the bank side panel's ONE switch. A BUTTON, never a slash command
    -- (the house rule); /fac feature bank on|off is the console escape hatch.
    -- It sits on the bottom button row, between "Clear classifications" and the
    -- Diagnostics pair, where there is free width.
    local function BankSwitchLabel()
        local judge = ns.Judge
        local on = type(judge) == "table" and type(judge.BankOn) == "function"
            and judge.BankOn() or false
        return on and "Bank panel: ON" or "Bank panel: off"
    end
    local bankBtn = CreateFrame("Button", "FacteurBankPanelToggle", frame, "UIPanelButtonTemplate")
    bankBtn:SetSize(150, 22)
    bankBtn:SetPoint("BOTTOMLEFT", 168, 30)
    bankBtn:SetText(BankSwitchLabel())
    bankBtn:SetScript("OnClick", function(self)
        local judge = ns.Judge
        if type(judge) ~= "table" or type(judge.SetBankFlag) ~= "function" then
            ns.Print("bank: the judge module is not loaded (Logic/Judge.lua)")
            return
        end
        local on = judge.SetBankFlag(not judge.BankOn())
        self:SetText(BankSwitchLabel())
        if on then
            -- Main's filter row is built once (QM-189's CycleList gate): the
            -- BANK chip appears on the next /reload. The panel itself needs no
            -- reload -- it opens at the next banker.
            ns.Print("bank: ON - the BANK chip appears after /reload; the panel opens at the next banker")
        else
            ns.Print("bank: off - the panel is hidden now; /reload drops the BANK chip")
            local panel = ns.BankPanel
            if type(panel) == "table" and type(panel.Close) == "function" then
                pcall(panel.Close, panel)
            end
        end
    end)
    ns.Eui.Button(bankBtn)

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

-- QM-245: the page's own vertical rule, read by tools/harness/qm245.lua -- the
-- page-wide pin asserts a MINIMUM gap of the page's GAP and every child inside
-- one of these blocks, so those numbers live here (one owner) and not in the
-- suite. `columns` are the two bands the page draws in.
Settings.LAYOUT = {
    GAP = GAP, HINT_AIR = HINT_AIR, TITLE_AIR = TITLE_AIR,
    blocks = Layout.blocks,
    columns = { who = { left = 20, right = 310 }, gold = { left = COL_G, right = 618 } },
}

ns.Settings = Settings
