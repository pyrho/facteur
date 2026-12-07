-- UI/DebugMenu.lua
-- QM-022: the diagnostics menu -- Dump, Mail and Self-test as buttons, so a
-- bug report never needs a slash line typed. The standing rule behind it:
-- "I want UI buttons, not typing anything in chat".
--
-- Self-contained on purpose (the shape UI/Vendor.lua already proved): its own
-- frames, its own state table, and NO hunk in UI/Main.lua -- so it cannot
-- collide with a sibling worker editing the window and cannot push Main's
-- upvalue count anywhere.
--
-- Nothing here re-implements the diagnostics:
--   * Dump and Mail call ns.Debug.Build(), the same function /fac debug uses,
--     so the list in this popup, the /fac debug copy window and the slash line
--     can never drift apart. No section is formatted twice.
--   * Self-test drives the REAL /fac test runner through the /fac handler
--     (SlashCmdList.FACTEUR "test"), which pcall's every stage. The
--     runner is not forked: this module only swaps ns.Print for the duration
--     to keep the lines it prints.
--
-- Read-only discipline: every read runs under ns.Silent (the wrapper the slash
-- dump uses), so opening the menu neither rescans the bags nor moves the
-- ns.Call error counters the dump reports. CopyToClipboard is a restricted
-- call on 16001: it is called from a button's own OnClick and never from
-- Show/OnShow/refresh.
--
-- CreateFrame is a global, not a frame method.

local _, ns = ...

local DebugMenu = {}

-- Everything kept between calls lives in one table: chunk locals are upvalues
-- for every function in this file and the Lua 5.1 budget is 60 per function.
local state = {
    frame = nil, edit = nil, scroll = nil, status = nil,
    buttons = {}, text = "", arg = nil, page = nil, recorder = nil,
}

local W, H = 260, 340        -- the popup: ~260px wide per the card
local PAD = 10
local HEAD_H = 26
local FOOT_H = 26
local ROW_H = 20
local ROW_GAP = 4
local LINE_H = 13
-- QM-125: the actions are two rows now. Both rows are LAYOUT, not literals in
-- the draw calls: the list starts under the last row, so a third button row
-- cannot land on top of the text. QM-132: four rows -- the posting probe sits
-- under the own-auction log's.
local ROW_STEP = ROW_H + ROW_GAP
local ROWS = 4
local LIST_TOP = HEAD_H + 6 + ROWS * ROW_STEP + 6

-- ------------------------------------------------------------------ helpers

--- Run one of the addon's own readers without its ns.Call misses counting
--- toward the numbers the dump reports. Returns pcall's results, like Quiet()
--- in Logic/Debug.lua.
local function Quiet(fn, ...)
    if type(ns.Silent) == "function" then return ns.Silent(fn, ...) end
    return pcall(fn, ...)
end

--- Chat colour escapes off a line: |cAARRGGBB ... |r. /fac test paints PASS
--- green and FAIL red; an edit box would show the codes as literal text.
local function Plain(s)
    s = tostring(s or "")
    return (s:gsub("|c%x+", ""):gsub("|r", ""))
end

--- One line per element of a multi-line string (never throws on nil).
local function Lines(text)
    local out = {}
    text = tostring(text or "")
    if text == "" then return out end
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        out[#out + 1] = line
    end
    return out
end

--- The popup's status line, plus one chat line: the status strip can be cut
--- short by a long message, the chat line never is. QM-138: the chat line goes
--- through the ONE Diagnostics formatter (Logic/Debug.lua), so every button's
--- confirmation -- toggles included -- wears the loaded version.
local function Report(msg)
    msg = tostring(msg or "")
    if state.status then state.status:SetText(msg) end
    local line = "diagnostics: " .. msg
    local dl = ns.DebugLine
    if type(dl) == "function" then
        pcall(dl, line)
    else
        local say = ns.Print
        if type(say) == "function" then pcall(say, line) end
    end
    return msg
end

--- Hand `text` to the clipboard. CLICK ONLY -- every caller is a button's
--- OnClick. A refusal is not an error: the box holds the text either way.
local function CopyText(text)
    local fn = rawget(_G, "CopyToClipboard")
    if type(fn) ~= "function" then
        return false, "no clipboard call on this client - select the box and press Ctrl+C"
    end
    local ok, chars = pcall(fn, text)
    if not ok then
        return false, "the clipboard call refused - select the box and press Ctrl+C"
    end
    return true, ("copied %s characters"):format(tostring(chars or #text))
end

--- Put `lines` into the popup's read-only box and remember the text so the
--- Copy button copies exactly what is on screen.
local function Render(lines, arg)
    lines = type(lines) == "table" and lines or {}
    local text = table.concat(lines, "\n")
    state.text = text
    state.arg = arg
    if state.edit then
        state.edit:SetText(text)
        state.edit:SetHeight(math.max(1, #lines) * LINE_H + 24)
        if state.scroll and state.scroll.UpdateScrollChildRect then
            state.scroll:UpdateScrollChildRect()
        end
        if state.scroll then state.scroll:SetVerticalScroll(0) end
    end
    return text
end

-- -------------------------------------------------------------------- dumps

--- The dump exactly as /fac debug prints it. ns.Debug.Build owns every section;
--- this module never formats one of its own. Returns the text, or nil when the
--- debug module is not loaded.
local function Dump(arg)
    local dbg = ns.Debug
    if type(dbg) ~= "table" or type(dbg.Build) ~= "function" then
        Render({ "<the debug module is not loaded - nothing to dump>" }, arg)
        return nil
    end
    local ok, text = Quiet(dbg.Build, arg)
    if not ok or type(text) ~= "string" or text == "" then
        text = "=== Facteur debug ===\n(the dump failed: "
            .. tostring(text) .. ")\n=== end ==="
    end
    Render(Lines(text), arg)
    return text
end

--- Run the real /fac test stage runner and keep everything it prints. The
--- previous ns.Print goes back even when the run throws. READ ONLY in the sense
--- that matters here: no verdict, bag, mail or saved variable is written, and
--- the whole run sits under ns.Silent so it cannot move the error counters.
local function SelfTest()
    local out, saved = {}, ns.Print
    ns.Print = function(line) out[#out + 1] = Plain(line) end
    local handler = type(_G.SlashCmdList) == "table" and _G.SlashCmdList.FACTEUR
    local ok, err
    if type(handler) == "function" then
        ok, err = Quiet(handler, "test")
    else
        ok, err = false, "the /fac handler is not loaded (UI/Main.lua missing)"
    end
    ns.Print = saved
    if not ok then
        out[#out + 1] = "FAIL  self-test crashed: " .. tostring(err)
    end

    local pass, fail = 0, 0
    for _, line in ipairs(out) do
        if line:find("^PASS") then pass = pass + 1
        elseif line:find("^FAIL") then fail = fail + 1 end
    end
    if #out == 0 then
        out[1] = "FAIL  the /fac test runner printed nothing"
        fail = 1
    end
    out[#out + 1] = ("--- %d passed, %d failed ---"):format(pass, fail)
    Render(out, "test")
    return pass, fail
end

-- ------------------------------------------------------------------ actions
-- One function per button, so the click handler is a plain reference and Build
-- keeps a small upvalue set.

local function ActDump()
    local text = Dump(nil)
    if not text then return Report("the debug module is not loaded") end
    local _, msg = CopyText(text)
    Report("dump ready - " .. msg)
end

local function ActMail()
    local text = Dump("mail")
    if not text then return Report("the debug module is not loaded") end
    local _, msg = CopyText(text)
    Report("mail dump ready - " .. msg)
end

local function ActTest()
    -- /fac test shows the main window and hides it again; put a window the
    -- player already had up back the way it was (Show only paints -- Main's
    -- OnShow never rescans).
    local main = _G.FacteurFrame
    local wasShown = false
    if type(main) == "table" and type(main.IsShown) == "function" then
        local ok, shown = pcall(main.IsShown, main)
        wasShown = ok and shown and true or false
    end
    local pass, fail = SelfTest()
    if wasShown then
        local okShown, shown = pcall(main.IsShown, main)
        if okShown and not shown then pcall(main.Show, main) end
    end
    Report(("self-test: %d passed, %d failed"):format(pass, fail))
end

local function ActCopy()
    local _, msg = CopyText(state.text or "")
    Report(msg)
end

--- QM-125: the market recorder's switch, as a BUTTON (the standing rule: no
--- slash line to type). The label always says what the flag currently is, so
-- the state is readable without pressing it.
local function RecorderLabel()
    local db = ns.db
    local on = type(db) == "table" and type(db.flags) == "table" and db.flags.recorder == true
    return on and "Recorder: ON" or "Recorder: OFF", on
end

local function ActRecorder()
    local market = ns.Market
    if type(market) ~= "table" or type(market.SetFlag) ~= "function" then
        return Report("the market module is not loaded (Logic/Market.lua)")
    end
    local _, on = RecorderLabel()
    local ok, now = Quiet(market.SetFlag, not on)
    if not ok then return Report("the recorder refused the flag: " .. tostring(now)) end
    local label, isOn = RecorderLabel()
    if state.recorder then state.recorder:SetText(label) end
    Report(isOn
        and "market recorder ON - it will record the next full Auctionator scan"
        or "market recorder OFF - nothing is read or stored")
end

--- QM-125: one line about auction 0 of the current replicate list. This is how
--- the player answers "is owner filled in on this client" without typing.
local function ActProbe()
    local market = ns.Market
    if type(market) ~= "table" or type(market.Probe) ~= "function" then
        return Report("the market module is not loaded (Logic/Market.lua)")
    end
    local ok, line = Quiet(market.Probe)
    if not ok then return Report("the scan probe failed: " .. tostring(line)) end
    Render({ tostring(line or "scan probe: nothing to read") }, "probe")
    Report("scan probe - the line is in the box")
end

-- -------------------------------------------------------------------- frame

--- QM-128: the market debug block's switch. Same pattern as the recorder's --
--- the label IS the state -- and the chat line names the other gate, because
--- two flags must both be on before a line appears.
local function MarketTipLabel()
    local db = ns.db
    local flags = type(db) == "table" and db.flags
    local on = type(flags) == "table" and flags.markettip == true
    -- The label says the SWITCH and nothing else: "Market tip: ON (recorder off)"
    -- measures ~184 px of ink in a 118 px button (the emulator's own numbers at
    -- 0.65) and clips. The second gate is a chat line, not a label.
    return on and "Market tip: ON" or "Market tip: OFF", on
end

local function ActMarketTip()
    local tip = ns.Tooltip
    if type(tip) ~= "table" or type(tip.SetMarket) ~= "function" then
        return Report("the tooltip module is not loaded (UI/Tooltip.lua)")
    end
    local _, on = MarketTipLabel()
    local ok, now = Quiet(tip.SetMarket, not on)
    if not ok then return Report("the tooltip refused the flag: " .. tostring(now)) end
    local label, isOn = MarketTipLabel()
    if state.markettip then state.markettip:SetText(label) end
    local db = ns.db
    local flags = type(db) == "table" and db.flags
    local rec = type(flags) == "table" and flags.recorder == true
    if not isOn then
        Report("market lines OFF - the tooltip is unchanged")
    elseif rec then
        Report("market lines ON - the next hover reads the recorder's numbers")
    else
        Report("market lines ON, but the recorder is OFF - turn Recorder: ON too")
    end
end

--- QM-126: ONE line about the owned-auction list -- which `status` values it
--- carries, whether timeLeftSeconds is filled, and what the two mail-subject
--- format strings say. Read-only: it stores nothing.
local function ActPostsProbe()
    local market = ns.Market
    if type(market) ~= "table" or type(market.PostsProbe) ~= "function" then
        return Report("the own-auction log is not loaded (Logic/Market.lua)")
    end
    local ok, line = Quiet(market.PostsProbe)
    if not ok then return Report("the posts probe failed: " .. tostring(line)) end
    Render({ tostring(line or "posts probe: nothing to read") }, "probe")
    Report("posts probe - the line is in the box")
end

--- QM-132: the posting probe -- ONE chat line, nothing posted. The client
--- answers the three questions a real post needs (the duration set, the
--- commodity status, whether the AH is ready); Logic/Posting.lua owns the line
--- and prints it, so this button cannot format a second one.
local function ActPostProbe()
    local post = ns.Posting
    if type(post) ~= "table" or type(post.Probe) ~= "function" then
        return Report("the posting module is not loaded (Logic/Posting.lua)")
    end
    local ok, line = Quiet(post.Probe)
    if not ok then return Report("the post probe failed: " .. tostring(line)) end
    Render({ tostring(line or "post probe: nothing to read") }, "postprobe")
    -- The status strip, NOT a second chat line: the probe's own line is the
    -- answer, and one click must read as one answer.
    if state.status then state.status:SetText("post probe - the line is in the box") end
end

--- QM-134: the AH panel's market view switch. Same shape as the tooltip's: the
--- label IS the state, and a fresh save (no key) reads ON. The panel module owns
--- the write (Panel.SetPanelMarket) so the button only renders and reports.
local function PanelMarketLabel()
    local db = ns.db
    local flags = type(db) == "table" and db.flags
    local off = type(flags) == "table" and flags.panelmarket == false
    return off and "Panel market: OFF" or "Panel market: ON", not off
end

local function ActPanelMarket()
    local panel = ns.AuctionPanel
    if type(panel) ~= "table" or type(panel.SetPanelMarket) ~= "function" then
        return Report("the AH panel module is not loaded (UI/Auction.lua)")
    end
    local _, on = PanelMarketLabel()
    local ok, now = Quiet(panel.SetPanelMarket, not on)
    if not ok then return Report("the panel refused the flag: " .. tostring(now)) end
    local label, isOn = PanelMarketLabel()
    if state.panelmarket then state.panelmarket:SetText(label) end
    local db = ns.db
    local flags = type(db) == "table" and db.flags
    local rec = type(flags) == "table" and flags.recorder == true
    if not isOn then
        Report("AH panel market view OFF - the rows are the plain list again")
    elseif rec then
        Report("AH panel market view ON - a row with a recorded scan shows its strip")
    else
        -- QM-166: the view reads the STORED scans, so recording OFF is not a
        -- blocker any more -- it only means the history stops growing.
        Report("AH panel market view ON - stored scans; recording OFF only stops new ones")
    end
end

local function MakeButton(parent, label, width, x, onClick, y)
    local btn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    btn:SetSize(width, ROW_H)
    btn:SetPoint("TOPLEFT", x, y or -(HEAD_H + 6))
    btn:SetText(label)
    btn:SetScript("OnClick", onClick)
    if ns.Eui and ns.Eui.Button then ns.Eui.Button(btn) end
    state.buttons[#state.buttons + 1] = btn
    return btn
end

--- Build once: the popup frame, its title band, the three action buttons, the
--- scrollable read-only list and the Copy footer.
local function Build()
    local f = CreateFrame("Frame", "FacteurDebugMenu", UIParent, "BackdropTemplate")
    f:SetSize(W, H)
    f:SetPoint("CENTER")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    -- FULLSCREEN_DIALOG, like Logic/Debug.lua's copy window: the popup hangs
    -- over the settings page it is opened from, and a DIALOG-level frame can be
    -- buried under it (the suites cannot see draw order).
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetToplevel(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)

    -- The house layer (UI/Skin.lua): the same glass, hairline, title band,
    -- accent rule and footer band the window and the settings page wear. Kept
    -- behind the ns.Skin check so the module still works without it.
    if ns.Skin then
        local px = (ns.Skin.Px and ns.Skin.Px(f)) or 1
        ns.Skin.Ground(f, px)
        ns.Skin.HeaderBar(f, HEAD_H, px)
        ns.Skin.AccentRule(f, HEAD_H, px)
        ns.Skin.FooterBar(f, FOOT_H, px)
    else
        f:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 16, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
    end
    f:SetScript("OnShow", function()
        if ns.Eui and ns.Eui.PaintShell then ns.Eui.PaintShell(f) end
    end)

    -- QM-030: one control, one glyph (see Skin.CloseButton).
    local close = (ns.Skin and ns.Skin.CloseButton or ns.CloseButton)(f, 20, -4, -3)
    close:SetScript("OnClick", function() f:Hide() end)

    local title = ns.Main.Px(ns.FontString(f, nil, "OVERLAY", "GameFontNormal"), "header")
    title:SetPoint("TOPLEFT", PAD, -(HEAD_H - 8))
    title:SetText("Diagnostics")
    ns.PaintText(title, ns.Ink("text"))

    MakeButton(f, "Dump", 74, PAD, ActDump)
    MakeButton(f, "Mail", 74, PAD + 80, ActMail)
    MakeButton(f, "Self-test", 88, PAD + 160, ActTest)
    -- QM-125: the market recorder, on its own row under the three actions.
    local label = RecorderLabel()
    state.recorder = MakeButton(f, label, 118, PAD, ActRecorder, -(HEAD_H + 6) - ROW_STEP)
    MakeButton(f, "Scan probe", 96, PAD + 124, ActProbe, -(HEAD_H + 6) - ROW_STEP)
    -- QM-126: the own-auction log's probe, on a third row (LIST_TOP follows ROWS).
    MakeButton(f, "Posts probe", 96, PAD, ActPostsProbe, -(HEAD_H + 6) - 2 * ROW_STEP)
    -- QM-128: the tooltip block's switch, right of the posts probe (96 + 6 gap).
    state.markettip = MakeButton(f, MarketTipLabel(), 118, PAD + 102, ActMarketTip,
        -(HEAD_H + 6) - 2 * ROW_STEP)
    -- QM-132: the posting probe, on its own fourth row (LIST_TOP follows ROWS).
    MakeButton(f, "Post probe", 96, PAD, ActPostProbe, -(HEAD_H + 6) - 3 * ROW_STEP)
    -- QM-134: the AH panel's market view, right of the post probe (96 + 6 gap),
    -- so the popup keeps its four rows.
    state.panelmarket = MakeButton(f, PanelMarketLabel(), 118, PAD + 102, ActPanelMarket,
        -(HEAD_H + 6) - 3 * ROW_STEP)

    -- The list: a multi-line, read-only EditBox inside a scroll frame -- the
    -- same pair Logic/Debug.lua's copy window uses, proven on this client.
    local scroll = CreateFrame("ScrollFrame", "FacteurDebugMenuScroll", f,
        "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", PAD, -LIST_TOP)
    scroll:SetPoint("BOTTOMRIGHT", -PAD - 12, FOOT_H + 6)

    local edit = CreateFrame("EditBox", "FacteurDebugMenuEdit", scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetMaxLetters(65535)
    edit:SetFontObject(_G.ChatFontNormal or _G.GameFontHighlightSmall or "GameFontHighlightSmall")
    edit:SetWidth(W - 2 * PAD - 16)
    edit:SetHeight(H)
    scroll:SetScrollChild(edit)
    -- Display-only: a typed or pasted change snaps back to the dump.
    edit:SetScript("OnTextChanged", function(self, userInput)
        if userInput and state.text and self:GetText() ~= state.text then
            self:SetText(state.text)
        end
    end)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() f:Hide() end)

    local status = ns.Main.Px(ns.FontString(f, nil, "OVERLAY", "GameFontNormalSmall"), "meta")
    status:SetPoint("BOTTOMLEFT", PAD, 9)
    status:SetWidth(W - 2 * PAD - 66)
    status:SetJustifyH("LEFT")
    status:SetWordWrap(false)
    ns.PaintText(status, ns.Ink("textDim"))

    local copy = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    copy:SetSize(58, ROW_H)
    copy:SetPoint("BOTTOMRIGHT", -PAD, 4)
    copy:SetText("Copy")
    copy:SetScript("OnClick", ActCopy)
    if ns.Eui and ns.Eui.Button then ns.Eui.Button(copy) end

    state.frame, state.edit, state.scroll, state.status = f, edit, scroll, status
    state.buttons[#state.buttons + 1] = copy

    f:Hide()
    -- QM-027 / the 0.19.5 rule: NOT in UISpecialFrames. CloseSpecialWindows()
    -- walks the whole list and hides EVERY shown entry -- no early break -- so a
    -- registered popup made one ESC close the /fac window and this together. It
    -- is closed by its own Close button, and while it is up it watches the page
    -- it was opened from: the page going away (another tab, or the /fac window
    -- closing -- QM-032) takes the menu with it, so the popup can never outlive the
    -- page that owns it.
    -- An OnUpdate only ticks while the frame is shown, so a closed menu costs
    -- nothing; no hook, so the page's own OnHide stays its own business.
    f:SetScript("OnUpdate", function(self)
        local page = state.page
        if type(page) ~= "table" or type(page.IsShown) ~= "function" then return end
        local ok, shown = pcall(page.IsShown, page)
        if ok and not shown then self:Hide() end
    end)

    Render({ "Press Dump for the state dump, Mail for the last Fill() block, or",
        "Self-test for the /fac test stages. Read-only: nothing is scanned,",
        "mailed or sold. Copy puts this list on the clipboard." }, nil)
    if state.status then state.status:SetText("press a button") end
    return f
end

--- Hang the popup above `anchor` (the settings Diagnostics button). A missing
--- or zero-size rect (a frame that is not laid out yet) centres it instead, and
--- ClampedToScreen keeps it inside the screen either way.
local function Place(anchor)
    local f = state.frame
    if not f then return end
    f:ClearAllPoints()
    local usable = type(anchor) == "table" and type(anchor.GetWidth) == "function"
    if usable then
        local ok, w = pcall(anchor.GetWidth, anchor)
        if not ok or type(w) ~= "number" or w <= 0 then usable = false end
    end
    if usable then
        f:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 6)
    else
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
end

--- Build (once), place and show the menu. `anchor` is the settings button it
--- hangs above; without one it centres on the screen.
function DebugMenu.Popup(anchor)
    if not state.frame then Build() end
    -- The page that owns the popup: it is the frame the button hangs on. The
    -- OnUpdate watch hides the menu the moment that page goes away (QM-027).
    state.page = rawget(_G, "FacteurSettings")
    Place(anchor)
    state.frame:Show()
    return state.frame
end

--- The settings button's handler: open the menu, or close it when it is up.
function DebugMenu:Toggle(anchor)
    if not state.frame then return DebugMenu.Popup(anchor) end
    if state.frame:IsShown() then
        state.frame:Hide()
        return state.frame
    end
    return DebugMenu.Popup(anchor)
end

--- What the menu is showing right now (the settings page and /fac debug read
--- this; display state only, never a verdict).
function DebugMenu.Info()
    return {
        built = state.frame ~= nil,
        shown = state.frame ~= nil and state.frame:IsShown() or false,
        buttons = #state.buttons,
        chars = #(state.text or ""),
        arg = state.arg,
    }
end

ns.DebugMenu = DebugMenu
