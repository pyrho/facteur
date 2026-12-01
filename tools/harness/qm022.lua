-- qm022.lua -- QM-022 evidence: the diagnostics menu (UI/DebugMenu.lua).
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN,
-- so it runs on its own:
--
--   node run.js <addonDir> harness.lua qm022.lua
--
-- What the card asks for, one block each:
--   [1] the settings page carries a Diagnostics BUTTON, and pressing it opens
--       the popup (the player path, not ns.DebugMenu.Toggle directly); pressing
--       it again closes it; the popup hangs above that button.
--   [2] the popup is the card's shape: ~260px wide, three action buttons
--       (Dump / Mail / Self-test) plus Copy, and it is NOT in UISpecialFrames
--       (QM-027 / the 0.19.5 rule: ESC hides every listed frame, so a listed
--       popup would close the /fac window and the settings page with it).
--   [3] clicking DUMP renders EXACTLY what ns.Debug.Build() produces (no
--       second dump implementation: same text, same first line, same section
--       labels) and hands that same text to CopyToClipboard from the click.
--   [4] clicking MAIL renders the /fac debug mail variant (the last-Fill block)
--       and copies that, while the plain dump still carries no mail block.
--   [5] clicking SELF-TEST runs the real /fac test runner through the /fac
--       handler -- its own stage names and its PASS/FAIL lines land in the box,
--       ns.Print is put back afterwards, and a main window the player had up
--       is not left hidden by it.
--   [6] READ-ONLY: no click rescans the bags and none moves the ns.Call error
--       counters; no clipboard call happens on show (a restricted call).
--   [7]  the popup does not move the window, the tab or any other frame of ours
--        (QM-032: the settings page is a tab of the /fac window, so the menu can no
--        longer be used with the window hidden).
--   [8]  QM-027 ESC rule: UISpecialFrames carries the /fac window and NOT the
--        diagnostics menu; the popup's own Close button still closes it; the page
--        going away (another tab, or the whole window closing) takes the menu with
--        it, and the button still reopens it afterwards.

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

local function has(text, needle)
    return type(text) == "string" and text:find(needle, 1, true) ~= nil
end

local function firstLine(text)
    return (tostring(text or ""):match("^([^\n]*)"))
end

-- ----------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}

local function override(name, value)
    local head, field = name:match("^([^%.]+)%.(.+)$")
    if head then
        local holder = _G[head]
        if type(holder) ~= "table" then holder = {}; _G[head] = holder end
        if originals[name] == nil then originals[name] = { value = holder[field] } end
        holder[field] = value
        return
    end
    if originals[name] == nil then
        originals[name] = { had = rawget(_G, name) ~= nil, value = rawget(_G, name) }
    end
    _G[name] = value
end

local function reset()
    for name, o in pairs(originals) do
        local head, field = name:match("^([^%.]+)%.(.+)$")
        if head then
            if type(_G[head]) == "table" and o.value ~= nil then _G[head][field] = o.value end
        else
            _G[name] = o.had and o.value or nil
        end
    end
    originals = {}
    for k in pairs(_G) do
        if not baseline[k] then _G[k] = nil end
    end
    _G.SlashCmdList = {}
    _G.UISpecialFrames = {}
    _G.FacteurDB = nil
end

local frames = {}

--- Wrap CreateFrame BEFORE the load so every frame the popup makes is visible
--- to the suite, and record the geometry + colours the strict stub forgets.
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
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetWidth = function(s, ww) rawset(s, "__w", ww) end
        w.SetHeight = function(s, hh) rawset(s, "__h", hh) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        return w
    end)
    return base
end

-- QM-086: ONE load funnel (harness.lua's LoadFile). It names a file that
-- throws OR that loads and defines no module, and marks the run failed; the
-- fallback keeps the same contract for a suite run without harness.lua.
local LoadFile = _G.LoadFile or function(file, ns)
    local chunk, err = load(file.code, "@" .. file.name)
    if not chunk then error("LOAD error: " .. file.name .. ": SYNTAX " .. tostring(err), 0) end
    local ok, e = pcall(chunk, "Facteur", ns)
    if not ok then error("LOAD error: " .. file.name .. ": " .. tostring(e), 0) end
    return true
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do LoadFile(f, ns) end
    return ns
end

--- A fresh addon with a scanned world and the settings page OPEN (the card's
--- entry point is a button on that page).
local function openSettings(files)
    reset()
    frames = {}
    instrument()
    local ns = loadFresh(files)
    ns.db.roles = { blacksmithing = "Brigid", bank = "Coppergate" }
    ns.Scan:All()
    ns.Judge:Verdicts()
    ns.Settings:Open()
    return ns
end

-- ------------------------------------------------------------------- readers
local function menu() return _G.FacteurDebugMenu end

local function box()
    return _G.FacteurDebugMenuEdit
end

local function boxText()
    local e = box()
    return e and e:GetText() or ""
end

local function buttonIn(parent, label)
    for _, kid in ipairs(rawget(parent or {}, "__children") or {}) do
        if rawget(kid, "__kind") == "Button" and kid:GetText() == label then return kid end
    end
end

--- QM-030: a close button carries its glyph as ONE FontString child (Skin.CloseButton
--- draws a plain button, no template glyph and no SetText on the button), so it is
--- matched by the tag that helper sets instead of by GetText().
local function closeButtonIn(parent)
    for _, kid in ipairs(rawget(parent or {}, "__children") or {}) do
        if rawget(kid, "__qmClose") then return kid end
    end
end

local function diagButton()
    return buttonIn(_G.FacteurSettings, "Diagnostics")
end

local function menuButton(label)
    return buttonIn(menu(), label)
end

local function press(btn)
    if type(btn) ~= "table" or type(btn.__scripts) ~= "table"
        or type(btn.__scripts.OnClick) ~= "function" then
        return false, "no OnClick handler on " .. tostring(btn and btn.GetText and btn:GetText())
    end
    return pcall(btn.__scripts.OnClick, btn)
end

--- The popup's status strip: the FontString whose text carries `needle`.
local function statusText(needle)
    for _, kid in ipairs(rawget(menu() or {}, "__children") or {}) do
        if rawget(kid, "__kind") == "FontString" then
            local t = kid:GetText()
            if type(t) == "string" and t:find(needle, 1, true) then return t end
        end
    end
end

--- The strict stub does not record geometry, so a frame that REPORT the
--- rectangle the client would give it (qm019's rect() helper does the same).
local function rect(f, w, h)
    rawset(f, "GetWidth", function() return w end)
    rawset(f, "GetHeight", function() return h end)
end

local function escList()
    local seen = {}
    for _, n in ipairs(_G.UISpecialFrames or {}) do seen[n] = true end
    return seen
end

-- ===========================================================================
local function run(files)
    -- ============== 1 the settings button is the entry point
    do
        local ns = openSettings(files)
        check("[1] the settings page finished building", _G.FacteurSettings ~= nil)
        local btn = diagButton()
        check("[1] the settings page has a Diagnostics button", btn ~= nil)
        check("[1] ...and it sits in the footer band, right of the left column (QM-032: one button row, bottom right)",
            btn ~= nil and type(rawget(btn, "__pts")) == "table" and (function()
                local p = rawget(btn, "__pts")[1]
                return p and p[1] == "BOTTOMRIGHT" and p[2] == -128 and p[3] == 30
            end)())

        check("[1] nothing is built before the player presses it (lazy, no load hunk)",
            menu() == nil and escList()["FacteurDebugMenu"] == nil)

        rect(btn, 110, 22)      -- a laid-out button, as the client reports it
        local ok, err = press(btn)
        check("[1] pressing Diagnostics opens the menu", ok and menu() ~= nil
            and menu():IsShown() == true, err)
        check("[1] ...and the settings page stays up", _G.FacteurSettings:IsShown() == true)

        -- The card: anchored ABOVE the settings button.
        local pts = rawget(menu(), "__pts") or {}
        local last = pts[#pts]
        check("[1] the popup hangs above that button",
            last ~= nil and last[1] == "BOTTOMLEFT" and last[2] == btn
            and last[3] == "TOPLEFT", last and tostring(last[1]) .. "/" .. tostring(last[3]))

        -- A button the client has not laid out yet (width 0/nil) must not hang
        -- the popup off an empty rectangle: it centres instead.
        ns.DebugMenu.Popup({ GetWidth = function() return 0 end })
        local pts2 = rawget(menu(), "__pts") or {}
        local last2 = pts2[#pts2]
        check("[1] an unlaid-out anchor centres the popup instead of anchoring to it",
            last2 ~= nil and last2[1] == "CENTER",
            last2 and tostring(last2[1]))
        ns.DebugMenu.Popup(btn)

        press(btn)
        check("[1] pressing it again closes the menu", menu():IsShown() == false)
        press(btn)
        check("[1] ...and a third press reopens it", menu():IsShown() == true)
    end

    -- ============== 2 the popup's shape
    do
        local ns = openSettings(files)
        press(diagButton())
        local m = menu()
        check("[2] the popup is ~260px wide", (rawget(m, "__size") or {})[1] == 260,
            (rawget(m, "__size") or {})[1])
        check("[2] the three actions the card names are buttons on it",
            menuButton("Dump") ~= nil and menuButton("Mail") ~= nil
            and menuButton("Self-test") ~= nil)
        check("[2] it has a Copy button", menuButton("Copy") ~= nil)
        check("[2] the list is a read-only multiline edit box in a scroll frame",
            box() ~= nil and box().__kind == "EditBox"
            and _G.FacteurDebugMenuScroll ~= nil)
        check("[2] it opens with instructions instead of a blank box",
            has(boxText(), "Press Dump"), boxText():sub(1, 60))

        local esc = escList()
        check("[2] the popup is NOT in UISpecialFrames (one ESC must not close /fac too)",
            esc["FacteurDebugMenu"] == nil)
        -- QM-028: the settings page left that list too (CloseSpecialWindows()
        -- hides every entry), so it closes on its own X like this popup does.
        check("[2] the settings page is NOT in UISpecialFrames either (QM-028)",
            esc["FacteurSettings"] == nil, esc["FacteurSettings"])
        -- The 0.19.5 rule: UISpecialFrames is not a stack -- CloseSpecialWindows()
        -- hides every entry -- so no popup of ours is registered; each one is
        -- closed by its own button and by the frame that owns it.
        check("[2] the main window's own popups are still not registered",
            esc["FacteurMenu"] == nil and esc["FacteurKeepPrompt"] == nil)
    end

    -- ============== 3 Dump = the /fac debug text, verbatim
    do
        local ns = openSettings(files)
        press(diagButton())

        -- Read the dump the same way the button does (silenced), then press.
        local okB, expected = ns.Silent(ns.Debug.Build)
        check("[3] the debug module still builds a dump", okB and type(expected) == "string"
            and #expected > 100)

        local copied
        override("CopyToClipboard", function(t) copied = t; return #t end)
        local ok, err = press(menuButton("Dump"))
        check("[3] pressing Dump does not error", ok, err)

        local text = boxText()
        check("[3] the box holds EXACTLY the /fac debug text (no second dump format)",
            text == expected, ("popup %d chars vs dump %d"):format(#text, #expected or -1))
        check("[3] ...same first line", firstLine(text) == firstLine(expected)
            and has(firstLine(text), "=== Facteur "))
        check("[3] ...and the section labels /fac debug prints",
            has(text, "prices     :") and has(text, "verdicts   :") and has(text, "errors     :"))
        check("[3] ...with real verdict rows in it (not an empty shell)",
            has(text, "judged="), text:sub(1, 200))
        check("[3] the copy is that same text (click-privileged, full length)",
            copied == expected, copied and #copied)
        check("[3] the popup's status line says it copied",
            statusText("copied") ~= nil, statusText("copied"))
        check("[3] the plain dump carries no mail block",
            not has(text, "--- mail: last Fill() attempt ---"))
    end

    -- ============== 4 Mail = the /fac debug mail variant
    do
        local ns = openSettings(files)
        press(diagButton())
        local okM, expected = ns.Silent(ns.Debug.Build, "mail")
        local copied
        override("CopyToClipboard", function(t) copied = t; return #t end)
        local ok, err = press(menuButton("Mail"))
        check("[4] pressing Mail does not error", ok, err)
        local text = boxText()
        check("[4] the box holds the mail variant", text == expected
            and has(text, "--- mail: last Fill() attempt ---"))
        check("[4] ...which the plain dump does not have",
            not has(ns.Debug.Build(), "--- mail: last Fill() attempt ---"))
        check("[4] ...and that text was copied", copied == expected)
    end

    -- ============== 5 Self-test = the real /fac test runner
    do
        local ns = openSettings(files)
        press(diagButton())
        local realPrint = ns.Print
        local ok, err = press(menuButton("Self-test"))
        check("[5] pressing Self-test does not error", ok, err)
        local text = boxText()
        check("[5] the stage names only the real runner prints are in the box",
            has(text, "core loaded") and has(text, "settings window builds")
            and has(text, "bag scan runs"), text:sub(1, 200))
        check("[5] ...as PASS lines, colour codes stripped for the box",
            has(text, "PASS  core loaded") and not has(text, "|cff28f43"))

        local pass, fail = 0, 0
        for line in (text .. "\n"):gmatch("([^\n]*)\n") do
            if line:find("^PASS") then pass = pass + 1
            elseif line:find("^FAIL") then fail = fail + 1 end
        end
        check(("[5] the runner's own tally line is there (%d pass / %d fail)"):format(pass, fail),
            has(text, ("passed, %d failed ---"):format(fail)) and pass >= 5)

        check("[5] ns.Print is put back after the run (no capture left behind)",
            ns.Print == realPrint)

        -- A main window the player already had up must not be left hidden.
        -- (QM-032: Settings:Open put it up already -- the page lives inside it.)
        check("[5] (the /fac window is up before the self-test)", _G.FacteurFrame:IsShown() == true)
        press(menuButton("Self-test"))
        check("[5] ...and Self-test leaves it up, not hidden by /fac test's own Hide",
            _G.FacteurFrame:IsShown() == true)

        local copied
        override("CopyToClipboard", function(t) copied = t; return #t end)
        press(menuButton("Copy"))
        check("[5] Copy hands the self-test list to the clipboard", copied == boxText()
            and has(copied, "PASS"))
    end

    -- ============== 6 read-only
    do
        local ns = openSettings(files)

        local scans = 0
        local realAll = ns.Scan.All
        ns.Scan.All = function(...) scans = scans + 1 return realAll(...) end

        local stats = ns.CallStats()
        local e0, m0 = stats.errors, stats.missing
        local copied = 0
        override("CopyToClipboard", function(t) copied = copied + 1; return #t end)

        press(diagButton())
        check("[6] showing the menu copies nothing (show is not a click)",
            copied == 0, copied)

        press(menuButton("Dump"))
        press(menuButton("Mail"))
        check("[6] no click rescans the bags", scans == 0, scans)
        check("[6] ...and none moves the ns.Call error counters",
            stats.errors == e0 and stats.missing == m0,
            ("%d/%d -> %d/%d"):format(e0, m0, stats.errors, stats.missing))
        check("[6] only the two click-driven copies happened", copied == 2, copied)
        ns.Scan.All = realAll
    end

    -- ============== 7 a click on the menu changes nothing else
    -- QM-032: the settings page is a tab of the /fac window, so the menu can no
    -- longer be used with the window hidden; what stays pinned is that neither
    -- the menu nor Dump moves the window, the tab or any other frame of ours.
    do
        local ns = openSettings(files)
        check("[7] (the /fac window is up on the SETTINGS tab)",
            _G.FacteurFrame:IsShown() == true and ns.Tabs.Current() == "settings")
        local ok, err = press(diagButton())
        check("[7] the menu opens from the page", ok and menu():IsShown() == true, err)
        local okD = press(menuButton("Dump"))
        check("[7] ...and Dump still renders", okD and has(boxText(), "=== Facteur "))
        check("[7] ...and it moved neither the window nor the tab",
            _G.FacteurFrame:IsShown() == true and ns.Tabs.Current() == "settings")
        check("[7] the settings page keeps its own place", _G.FacteurSettings:IsShown() == true)

        -- Nothing else of ours may be opened or hidden by it. (This world has
        -- no merchant, so the panel must stay unbuilt -- a diagnostics popup
        -- that built one would be a write.)
        local vp = _G.FacteurVendorPanel
        press(diagButton())
        press(diagButton())
        check("[7] no vendor panel is built or hidden by it",
            _G.FacteurVendorPanel == vp)
        check("[7] reopening the menu leaves the settings page up",
            menu():IsShown() == true and _G.FacteurSettings:IsShown() == true)
    end

    -- ============== 8 QM-027: the ESC rule and the popup's own close paths
    do
        local ns = openSettings(files)
        check("[8] (the /fac window is built and up)", _G.FacteurFrame ~= nil
            and _G.FacteurFrame:IsShown() == true)

        press(diagButton())
        local esc = escList()
        check("[8] UISpecialFrames carries the /fac window", esc["FacteurFrame"] == true)
        check("[8] ...and NOT FacteurDebugMenu (one ESC must not close both)",
            esc["FacteurDebugMenu"] == nil, esc["FacteurDebugMenu"])
        check("[8] (the menu is up before the close paths run)",
            menu() ~= nil and menu():IsShown() == true)

        -- (c) the popup's own Close button still closes it.
        local x = closeButtonIn(menu())
        check("[8] the popup has its own Close button", x ~= nil)
        local okX, errX = press(x)
        check("[8] ...and pressing it closes the menu", okX and menu():IsShown() == false, errX)

        -- (b) the page that opened it never leaves it behind. The popup watches
        -- the page it came from: the page going away (another tab, or the window
        -- closing -- ESC in game hides that same frame) closes the menu on the
        -- next client tick.
        press(diagButton())
        check("[8] (reopened from the settings button)", menu():IsShown() == true)
        local tick = menu():GetScript("OnUpdate")
        check("[8] the popup watches the page it was opened from", type(tick) == "function")
        if type(tick) == "function" then tick(menu(), 0.05) end
        check("[8] ...and stays put while the page is up", menu():IsShown() == true)

        check("[8] (the settings page is a tab: switching to ITEMS hides it)",
            ns.Tabs.Select("items") and _G.FacteurSettings:IsShown() == false)
        if type(tick) == "function" then tick(menu(), 0.05) end   -- one client frame
        check("[8] hiding the settings page hides the diagnostics menu with it",
            menu():IsShown() == false, "menu still up after the page closed")

        -- ...and the menu is not dead: the page's button brings it straight back.
        ns.Settings:Open()
        press(diagButton())
        check("[8] ...and the button still reopens it after that",
            menu():IsShown() == true)

        -- the same watch when the WHOLE window goes (ESC / its X)
        _G.FacteurFrame:Hide()
        if type(tick) == "function" then tick(menu(), 0.05) end
        check("[8] closing the window hides the diagnostics menu too (the page went with it)",
            menu():IsShown() == false and _G.FacteurSettings:IsShown() == false)
    end

    -- ============== 9 QM-028: one ESC closes the /fac window ALONE
    do
        local ns = openSettings(files)
        check("[9] (the /fac window is built and up)", _G.FacteurFrame ~= nil
            and _G.FacteurFrame:IsShown() == true)

        -- The dump the player opens from this page ("Copy debug").
        local copyDebug
        for _, kid in ipairs(rawget(_G.FacteurSettings, "__children") or {}) do
            if rawget(kid, "__kind") == "Button" and kid:GetText() == "Copy debug" then copyDebug = kid end
        end
        check("[9] the settings page has a Copy debug button", copyDebug ~= nil)
        local okB, errB = press(copyDebug)
        local dbgWin = _G.FacteurDebug
        check("[9] pressing it opens the debug copy window",
            okB and dbgWin ~= nil and dbgWin:IsShown() == true, errB)

        local esc = escList()
        check("[9] UISpecialFrames carries the /fac window", esc["FacteurFrame"] == true)
        check("[9] ...and NOT the settings page (ESC must not close both)",
            esc["FacteurSettings"] == nil, esc["FacteurSettings"])
        check("[9] ...and NOT the debug dump window (ESC must not close three)",
            esc["FacteurDebug"] == nil, esc["FacteurDebug"])

        -- The client's own CloseSpecialWindows(): walk the whole list and hide
        -- EVERY shown entry (no early break). A registered page or dump would be
        -- hidden here, which is exactly the bug QM-028 fixed. The window is up
        -- for the walk: that is the ESC the player presses at the mailbox.
        local hiddenByEsc = {}
        for _, name in ipairs(_G.UISpecialFrames or {}) do
            local f = rawget(_G, name)
            if type(f) == "table" and f:IsShown() then
                f:Hide()
                hiddenByEsc[#hiddenByEsc + 1] = name
            end
        end
        check("[9] one ESC hides the /fac window",
            #hiddenByEsc == 1 and hiddenByEsc[1] == "FacteurFrame",
            table.concat(hiddenByEsc, ","))
        check("[9] ...the settings page goes with it (it is a page of that window)",
            _G.FacteurSettings:IsShown() == false and ns.Tabs.Current() == "items")
        check("[9] ...and leaves the debug dump up (QM-028: the dump is its own window)",
            dbgWin ~= nil and dbgWin:IsShown() == true)

        -- The page that opened the dump owns it while the window stays: leaving
        -- the page for another tab takes the dump with it.
        ns.Settings:Open()
        check("[9] (the window is back up on SETTINGS, the dump still up)",
            _G.FacteurSettings:IsShown() == true and dbgWin:IsShown() == true)
        local okP = ns.Tabs.Select("items")
        check("[9] switching to another tab does not error", okP == true)
        check("[9] the page is hidden", _G.FacteurSettings:IsShown() == false)
        check("[9] ...and the debug dump goes with it (it belongs to that page)",
            dbgWin ~= nil and dbgWin:IsShown() == false, "dump still up after the page closed")

        -- ...and the dump's own Close button still works on its own.
        ns.Settings:Open()
        press(copyDebug)
        check("[9] (reopened from the page's button)", dbgWin ~= nil and dbgWin:IsShown() == true)
        local dumpClose = closeButtonIn(dbgWin)
        check("[9] the dump has its own Close button", dumpClose ~= nil)
        local okX, errX = press(dumpClose)
        check("[9] ...and pressing it closes the dump", okX and dbgWin:IsShown() == false, errX)
        check("[9] ...leaving the settings page up", _G.FacteurSettings:IsShown() == true)
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm022 failures: " .. failures) end
end

_G.RUN = run
