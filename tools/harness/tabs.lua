-- tabs.lua -- QM-032 evidence: one window, tabbed (UI/Tabs.lua).
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN,
-- so it runs on its own:
--
--   node run.js <addonDir> harness.lua tabs.lua
--
--   [1]  the bar: two tabs (ITEMS / SETTINGS) under the title band, real
--        buttons, one click each (the player path, not Tabs.Select directly).
--   [2]  Select shows EXACTLY one page: IsShown() on all three, for every key and
--        for a click sequence; an unknown key changes nothing.
--   [3]  the pages are pages: no second top-level frame is created for settings or
--        the graph, both are children of FacteurFrame, raised above everything
--        the list draws and mouse-enabled (frame occlusion: a page that is not on top
--        would let clicks fall through to the rows under it).
--   [4]  every entry point lands on its tab: /fac, /fs, /fac s, /gold,
--        the minimap's left and right click, the footer Settings button; and the
--        data commands (/fac rescan, /fac clear, /fac who, /fac mail) leave the tab alone.
--   [5]  switching repaints: SETTINGS re-reads its saved state -- from state
--        that changed while the page was hidden.
--   [6]  Escape / the window's close hide the whole window from any tab, only
--        FacteurFrame is in UISpecialFrames, and the next open lands on ITEMS.
--   [7]  the graph page has no OnUpdate anywhere, and no second window of its own.
--   [8]  the settings page keeps its controls: the bank alt saves, no quest
--        switch any more (QM-034), the keep boxes, Copy debug / Diagnostics /
--        Clear classifications.
--   [9]  /fac debug names the tab; the window stays 620x560.
--   [10] no skin layer: the window still builds, the pages still switch.
--   [11] one page failing to build does not take the window (or the other page) down.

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

--- Wrap CreateFrame BEFORE the load so every frame is visible to the suite, and
--- record what the strict stub forgets: size, anchors, mouse, frame level.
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
            t.SetHeight = function(s, hh) rawset(s, "__h", hh) end
            return t
        end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetHeight = function(s, hh) rawset(s, "__h", hh) end
        w.EnableMouse = function(s, v) rawset(s, "__mouse", v ~= false) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        return w
    end)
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

local chat = {}

--- A fresh addon, instrumented, nothing opened yet. `mid(ns)` runs after the load
--- and before anything is built (to break a module on purpose).
local function world(files, mid)
    reset()
    frames = {}
    chat = {}
    instrument()
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = t end })
    local ns = loadFresh(files)
    -- QM-176: the GOLD tab (and its purse ledger) retired; the surviving tabs
    -- are driven from saved settings, roles and the keep rule.
    ns.db.roles = { bank = "Coppergate" }
    ns.db.known = { Brigid = true, Mara = true }
    if mid then mid(ns) end
    return ns
end

-- ------------------------------------------------------------------- readers
local function kids(w) return rawget(w, "__children") or {} end

local function walk(w, fn)
    fn(w)
    for _, k in ipairs(kids(w)) do walk(k, fn) end
end

local function win() return _G.FacteurFrame end
local function settings() return _G.FacteurSettings end

--- The pages' IsShown() as one string: "items=true settings=false".
local function shownLine(ns)
    local info = ns.Tabs.Info()
    return ("items=%s stock=%s settings=%s"):format(
        tostring(info.shown.items), tostring(info.shown.stock),
        tostring(info.shown.settings))
end

--- How many of the pages are shown right now.
local function shownCount(ns)
    local n = 0
    for _, key in ipairs(ns.Tabs.KEYS) do
        if ns.Tabs.Info().shown[key] then n = n + 1 end
    end
    return n
end

--- The tab buttons: Buttons whose own FontString reads one of the tab labels.
local function tabButtons()
    local found = {}
    for _, f in ipairs(frames) do
        if rawget(f, "__kind") == "Button" and f.label and type(f.label.GetText) == "function" then
            local t = f.label:GetText()
            if (t == "ITEMS" or t == "SETTINGS" or t == "STOCK") and rawget(f, "__key") then
                found[rawget(f, "__key")] = f
            end
        end
    end
    return found
end

local function click(btn, ...)
    if type(btn) ~= "table" or type(btn.__scripts) ~= "table"
        or type(btn.__scripts.OnClick) ~= "function" then
        return false, "no OnClick"
    end
    return pcall(btn.__scripts.OnClick, btn, ...)
end

local function texts(frame, acc)
    acc = acc or {}
    for _, kid in ipairs(kids(frame)) do
        if rawget(kid, "__kind") == "FontString" then acc[#acc + 1] = kid:GetText() end
        texts(kid, acc)
    end
    return acc
end

local function findText(frame, needle)
    for _, t in ipairs(texts(frame)) do
        if type(t) == "string" and t:find(needle, 1, true) then return t end
    end
end

local function buttonByText(frame, prefix)
    local found
    walk(frame, function(w)
        if not found and rawget(w, "__kind") == "Button" then
            local t = w:GetText()
            if type(t) == "string" and t:sub(1, #prefix) == prefix then found = w end
        end
    end)
    return found
end

local function say(...) return pcall(...) end

--- Hide every shown UISpecialFrames entry, no early break: the client's own
--- CloseSpecialWindows(). Returns the names it hid.
local function escape()
    local hidden = {}
    for _, name in ipairs(_G.UISpecialFrames or {}) do
        local f = rawget(_G, name)
        if type(f) == "table" and f:IsShown() then
            f:Hide()
            hidden[#hidden + 1] = name
        end
    end
    return hidden
end

local function level(w) return rawget(w, "__frameLevel") or 1 end

-- ===========================================================================
local function run(files)
    -- ============================================== [1] the bar
    do
        local ns = world(files)
        ns.Main:Toggle()
        local btns = tabButtons()
        check("[1] three tabs exist: ITEMS, STOCK, SETTINGS (real buttons)",
            btns.items and btns.stock and btns.settings and true or false)
        check("[1] ...and the module names exactly those three keys, in that order",
            #ns.Tabs.KEYS == 3 and ns.Tabs.KEYS[1] == "items" and ns.Tabs.KEYS[2] == "stock"
            and ns.Tabs.KEYS[3] == "settings",
            table.concat(ns.Tabs.KEYS, ","))
        -- QM-176: the GOLD tab is gone, by name and by frame.
        check("[1] ...and no GOLD tab is built any more", btns.gold == nil,
            btns.gold and "still there")
        check("[1] the window opens on ITEMS", ns.Tabs.Current() == "items" and win():IsShown() == true,
            ns.Tabs.Current())

        -- the bar hangs under the 38px title band
        local bar
        for _, f in ipairs(frames) do
            if rawget(f, "__parent") == win() and rawget(f, "__h") == ns.Tabs.H then bar = f end
        end
        local p1 = bar and (rawget(bar, "__pts") or {})[1]
        check("[1] the tab bar is anchored under the title band (y = -38, TOPLEFT)",
            p1 ~= nil and p1[1] == "TOPLEFT" and p1[5] == -38, p1 and tostring(p1[5]))

        -- the player path: a click on each tab
        local ok, err = click(btns.stock)
        check("[1] clicking STOCK selects it", ok and ns.Tabs.Current() == "stock", err)
        ok, err = click(btns.settings)
        check("[1] clicking SETTINGS selects it", ok and ns.Tabs.Current() == "settings", err)
        ok, err = click(btns.items)
        check("[1] clicking ITEMS goes back", ok and ns.Tabs.Current() == "items", err)
    end

    -- ============================================== [2] exactly one page
    do
        local ns = world(files)
        ns.Main:Toggle()
        local btns = tabButtons()
        local allOne = true
        local detail = {}
        for _, key in ipairs({ "settings", "items", "items", "settings", "settings" }) do
            ns.Tabs.Select(key)
            local info = ns.Tabs.Info()
            local line = key .. ": " .. shownLine(ns)
            if shownCount(ns) ~= 1 or not info.shown[key] or ns.Tabs.Current() ~= key then
                allOne = false
                detail[#detail + 1] = line
            end
        end
        check("[2] after every Select exactly ONE of the pages is shown, and it is the one asked for",
            allOne, table.concat(detail, " | "))

        ns.Tabs.Select("settings")
        check("[2] SETTINGS up: settings page shown, items hidden",
            settings():IsShown() == true and ns.Tabs.Info().shown.items == false, shownLine(ns))
        check("[2] ...and the retired GOLD page does not exist to select",
            ns.Tabs.Select("gold") == false and ns.Tabs.Current() == "settings", ns.Tabs.Current())

        local before = ns.Tabs.Current()
        local r = ns.Tabs.Select("nonsense")
        check("[2] an unknown key is refused and changes nothing",
            r == false and ns.Tabs.Current() == before and shownCount(ns) == 1, shownLine(ns))

        -- the buttons show which one is up (underline), one at a time
        local ruleOn = 0
        for key, b in pairs(btns) do
            if b.rule and rawget(b.rule, "__shown") ~= false and ns.Tabs.Current() == key then
                ruleOn = ruleOn + 1
            end
        end
        check("[2] the active tab's underline is the only one lit", ruleOn == 1, ruleOn)
    end

    -- ============================================== [3] pages, not windows
    do
        reset()
        frames = {}
        instrument()
        local ns = loadFresh(files)
        ns.db.roles = { bank = "Coppergate" }
        -- QM-232: this block pins QM-197's named exception -- the grip must sit
        -- ABOVE a page -- so it opens the window with the resize path switched
        -- on. The shipped default (no grip frame at all) is qm232.lua's [1]/[2].
        ns.db.flags = ns.db.flags or {}
        ns.db.flags.resize = true
        local function topLevel()
            local set = {}
            for _, f in ipairs(frames) do
                local parent = rawget(f, "__parent")
                if (parent == nil or parent == _G.UIParent) and rawget(f, "__kind") == "Frame"
                    and rawget(f, "__name") then
                    set[rawget(f, "__name")] = true
                end
            end
            return set
        end
        local before = topLevel()
        ns.Settings:Open()
        ns.Tabs.Select("settings")
        ns.Tabs.Select("items")
        local after = topLevel()
        local added = {}
        for name in pairs(after) do if not before[name] then added[#added + 1] = name end end
        table.sort(added)
        check("[3] opening settings creates exactly one top-level frame: the window",
            #added == 1 and added[1] == "FacteurFrame", table.concat(added, ","))
        check("[3] FacteurSettings is a child of FacteurFrame, not of UIParent",
            settings() ~= nil and rawget(settings(), "__parent") == win())

        -- frame occlusion: a page must sit above everything the list draws, and
        -- eat the mouse, or clicks fall through to rows under it
        -- QM-177: every PAGE frame (a third one now exists) is skipped the same
        -- way, and so are its children.
        -- QM-197: the RESIZE GRIP is skipped here too, because it is the one
        -- control that must sit ABOVE a page (16 px in the window's corner; a
        -- page is anchored to the window's own two edges and would otherwise eat
        -- the corner). It is asserted separately, right below, so the rule did
        -- not get weaker -- it got a named exception with its own check.
        local pages = { [settings()] = true, [_G.FacteurStock] = true }
        local grip = _G.FacteurResizeGrip
        local maxOther = 0
        walk(win(), function(w)
            if w ~= win() and not pages[w] and w ~= grip then
                -- skip the pages' own descendants
                local p, inPage = rawget(w, "__parent"), false
                while p do
                    if pages[p] then inPage = true break end
                    p = rawget(p, "__parent")
                end
                if not inPage and level(w) > maxOther then maxOther = level(w) end
            end
        end)
        check("[3] the page sits above every other frame of the window (frame level)",
            level(settings()) > maxOther,
            ("settings=%d highest other=%d"):format(level(settings()), maxOther))
        check("[3] QM-197: ...the resize grip excepted, and it sits ABOVE the page on purpose",
            grip ~= nil and level(grip) > level(settings()),
            ("grip=%s page=%s"):format(tostring(grip and level(grip)), tostring(level(settings()))))
        check("[3] ...and it is mouse-enabled, so a click on a page never reaches a row under it",
            rawget(settings(), "__mouse") == true)
        local ps = rawget(settings(), "__pts") or {}
        check("[3] the page is anchored under the tab bar (TOPLEFT y = -(38 + 24)) and fills the window",
            ps[1] and ps[1][5] == -62
            and ps[2] and ps[2][1] == "BOTTOMRIGHT",
            ps[1] and tostring(ps[1][5]))
    end

    -- ============================================== [4] entry points
    do
        local ns = world(files)
        local slash = _G.SlashCmdList.FACTEUR
        local qms = _G.SlashCmdList.FACTEURS
        local gold = _G.SlashCmdList.FACTEURSGOLD

        slash("")
        check("[4] /fac lands on ITEMS (window up)", win():IsShown() == true and ns.Tabs.Current() == "items",
            ns.Tabs.Current())
        slash("")
        check("[4] ...and a second /fac closes the window", win():IsShown() == false)

        qms()
        check("[4] /fs lands on SETTINGS", win():IsShown() == true and ns.Tabs.Current() == "settings"
            and settings():IsShown() == true, ns.Tabs.Current())
        check("[4] ...with exactly one page shown", shownCount(ns) == 1, shownLine(ns))
        win():Hide()

        slash("s")
        check("[4] /fac s lands on SETTINGS", win():IsShown() == true and ns.Tabs.Current() == "settings",
            ns.Tabs.Current())
        win():Hide()

        local goldLine = {}
        override("C_ChatInfo", { Print = function(t) goldLine[#goldLine + 1] = tostring(t) end })
        slash("gold graph")
        local said = table.concat(goldLine, " ")
        check("[4] /fac gold graph answers with the retirement pointer and opens nothing",
            win():IsShown() == false and ns.Tabs.Current() == "items"
            and said:find("see Midas", 1, true) ~= nil, ns.Tabs.Current() .. " " .. said)
        win():Hide()

        gold()
        check("[4] /gold lands on SETTINGS (the Gold column called out)",
            win():IsShown() == true and ns.Tabs.Current() == "settings", ns.Tabs.Current())
        win():Hide()

        local mm = ns.MinimapButton and ns.MinimapButton()
        check("[4] (the minimap button exists)", mm ~= nil)
        if mm then
            mm.__scripts.OnClick(mm, "RightButton")
            check("[4] the minimap RIGHT-click lands on SETTINGS",
                win():IsShown() == true and ns.Tabs.Current() == "settings", ns.Tabs.Current())
            win():Hide()
            mm.__scripts.OnClick(mm, "LeftButton")
            check("[4] the minimap LEFT-click lands on ITEMS",
                win():IsShown() == true and ns.Tabs.Current() == "items", ns.Tabs.Current())
        end

        -- QM-037: the footer no longer carries a Settings button -- the tab bar
        -- is the door (QM-032), and [1] above already pins the tab click. Here the
        -- rule is the ABSENCE, with the tab bar as the positive control.
        local footerSettings
        for _, f in ipairs(frames) do
            if rawget(f, "__kind") == "Button" and f.label and type(f.label.GetText) == "function"
                and f.label:GetText() == "Settings" then
                footerSettings = f
            end
        end
        check("[4] no footer Settings button inside the window (the tab bar is the door)",
            footerSettings == nil and tabButtons().settings ~= nil,
            footerSettings and "still there")
        local okTab, errTab = click(tabButtons().settings)
        check("[4] ...and the SETTINGS tab still lands on SETTINGS",
            okTab and ns.Tabs.Current() == "settings", errTab or ns.Tabs.Current())

        -- an entry point while the window is already up on ANOTHER tab switches it
        ns.Tabs.Select("items")
        qms()
        check("[4] /fs while the window is up on ITEMS switches to SETTINGS (no toggle-off)",
            win():IsShown() == true and ns.Tabs.Current() == "settings")

        -- data commands act on the data and leave the tab where it is
        ns.Tabs.Select("settings")
        for _, line in ipairs({ "rescan", "clear", "who Bob", "who", "mail", "gold" }) do
            say(slash, line)
            check(("[4] /fac %s leaves the tab on SETTINGS"):format(line),
                ns.Tabs.Current() == "settings" and win():IsShown() == true, ns.Tabs.Current())
        end
        say(slash, "rescan")
        check("[4] /fac rescan while SETTINGS is up does not switch tabs", ns.Tabs.Current() == "settings")
    end

    -- ============================================== [5] switching repaints
    do
        local ns = world(files)
        ns.Settings:Open()
        -- QM-176: the gold history retired, so what a tab switch has to repaint
        -- here is the keep amount, not a ledger.
        check("[5] (SETTINGS up, the keep box is empty: nothing saved yet)",
            _G.FacteurKeepGold ~= nil and _G.FacteurKeepGold:GetText() == "",
            _G.FacteurKeepGold and _G.FacteurKeepGold:GetText())
        check("[5] ...and no recorded purse is on this page any more",
            findText(settings(), "(you)") == nil, tostring(findText(settings(), "(you)") or "-"))

        ns.Tabs.Select("items")
        ns.Gold.SetKeep("777")                                        -- changed while hidden
        local r0 = ns.Tabs.Info().settingsRefreshes
        ns.Tabs.Select("settings")
        check("[5] switching to SETTINGS repaints the page: a keep amount saved while it was hidden is there",
            _G.FacteurKeepGold:GetText() == "777g",
            _G.FacteurKeepGold and _G.FacteurKeepGold:GetText())
        check("[5] ...and the refresh counter moved by one", ns.Tabs.Info().settingsRefreshes == r0 + 1,
            ns.Tabs.Info().settingsRefreshes)

        -- QM-176: the GOLD page is gone; switching back to ITEMS draws nothing
        -- extra and moves no counter (the items view keeps its last render).
        check("[5] Select(items) draws nothing (items keep their last render)",
            (function()
                local s0 = ns.Tabs.Info().settingsRefreshes
                ns.Tabs.Select("items")
                return ns.Tabs.Info().settingsRefreshes == s0
            end)())
    end

    -- ============================================== [6] escape and close
    do
        local ns = world(files)
        local slash = _G.SlashCmdList.FACTEUR
        slash("")
        local reg = {}
        for _, n in ipairs(_G.UISpecialFrames) do reg[#reg + 1] = n end
        check("[6] only FacteurFrame is in UISpecialFrames",
            #reg == 1 and reg[1] == "FacteurFrame", table.concat(reg, ","))

        for _, key in ipairs({ "items", "settings" }) do
            ns.Tabs.Show(key)
            check(("[6] (the window is up on %s)"):format(key),
                win():IsShown() == true and ns.Tabs.Current() == key)
            local hidden = escape()
            check(("[6] Escape from %s hides the window alone"):format(key),
                #hidden == 1 and hidden[1] == "FacteurFrame" and win():IsShown() == false,
                table.concat(hidden, ","))
            check(("[6] ...no page is left showing (from %s)"):format(key),
                shownCount(ns) == 0 or (shownCount(ns) == 1 and ns.Tabs.Info().shown.items),
                shownLine(ns))
            check(("[6] ...and the next /fac after Escape from %s lands on ITEMS"):format(key),
                (function()
                    slash("")
                    return win():IsShown() == true and ns.Tabs.Current() == "items"
                        and shownCount(ns) == 1 and ns.Tabs.Info().shown.items == true
                end)(), ns.Tabs.Current() .. " " .. shownLine(ns))
            win():Hide()
        end

        -- the window's own Hide (its X) is the same path, and so is a re-Show
        ns.Tabs.Show("settings")
        win():Hide()
        win():Show()
        check("[6] closing from SETTINGS and re-showing the frame lands on ITEMS (no last-tab memory)",
            ns.Tabs.Current() == "items" and settings():IsShown() == false, ns.Tabs.Current())
        check("[6] ...nothing is persisted in ns.db for it", (function()
            for k in pairs(ns.db) do
                if tostring(k):lower():find("tab") then return false end
            end
            return true
        end)())
    end

    -- ============================================== [7] the retired GOLD page
    do
        local ns = world(files)
        ns.Main:Toggle()
        local named = {}
        for _, f in ipairs(frames) do
            local n = rawget(f, "__name")
            if n and n:find("^FacteurGoldGraph") then named[#named + 1] = n end
        end
        check("[7] the GOLD page does not exist: no GoldGraph module and no frame by its name",
            ns.GoldGraph == nil and #named == 0, tostring(ns.GoldGraph) .. " " .. table.concat(named, ","))
        check("[7] ...by key either: Select('gold') is refused and nothing is left showing",
            ns.Tabs.Select("gold") == false and shownCount(ns) == 1, ns.Tabs.Current())
        -- positive control: the page that must keep working is there and paints
        check("[7] ...positive control: SETTINGS still builds and shows",
            ns.Tabs.Select("settings") == true and settings() ~= nil and settings():IsShown() == true)
    end

    -- ============================================== [8] the settings controls
    do
        local ns = world(files)
        ns.Settings:Open()
        local box = _G.FacteurRole_bank
        check("[8] the bank alt box is on the page", box ~= nil and rawget(box, "__parent") == settings())
        if box then
            box:SetText("Brigid")
            box.__scripts.OnEnterPressed(box)
            check("[8] ...and Enter saves the bank alt", ns.Alts:Bank() == "Brigid", tostring(ns.Alts:Bank()))
        end
        check("[8] the gold keep box and the per-toon keep box are on the page",
            _G.FacteurKeepGold ~= nil and _G.FacteurKeepToon ~= nil
            and rawget(_G.FacteurKeepGold, "__parent") == settings())
        -- QM-038: the GOLD column keeps ONLY its two inputs. The per-character
        -- ledger, the account total and the surplus sentence moved to the GOLD
        -- tab, so this page must name no purse, print no total and render no
        -- amount. The walk reads FontStrings only: the keep boxes' own text is
        -- an EditBox value, which is the one gold string the page may show.
        local pageText = {}
        walk(settings(), function(w)
            if rawget(w, "__kind") == "FontString" then
                local t = w.GetText and w:GetText()
                if type(t) == "string" and t ~= "" then pageText[#pageText + 1] = t end
            end
        end)
        local function anyText(needle)
            for _, t in ipairs(pageText) do if t:find(needle, 1, true) then return t end end
            return nil
        end
        local function moneyText()
            for _, t in ipairs(pageText) do
                if t:find("%d+g") or t:find("%d+s") or t:find("%d+c") then return t end
            end
            return nil
        end
        check("[8] QM-038: the two keep labels are on the page (positive control)",
            anyText("keep on each toon") ~= nil and anyText("keep on this toon") ~= nil,
            table.concat(pageText, " | "))
        check("[8] QM-038: no fontstring on the page renders a formatted gold value",
            moneyText() == nil, tostring(moneyText()))
        check("[8] QM-038: the money pattern is not vacuous",
            ("178g 70s 50c"):find("%d+g") ~= nil and ("5s 3c"):find("%d+c") ~= nil)
        check("[8] QM-038: no purse, total or surplus sentence is left on the page",
            anyText("each character's purse") == nil and anyText("over the keep") == nil
            and anyText("set a keep amount") == nil and anyText("set a bank alt above") == nil
            and anyText("toon(s)") == nil and anyText("(you)") == nil
            and anyText("no character recorded yet") == nil
            and anyText("nothing is sent until") == nil,
            table.concat(pageText, " | "))
        -- QM-038 spec 4: the column shrank to fit. The keep rows sit just under
        -- the header now (the ledger used to push them ~250px down) and they do
        -- not overlap. QM-245: the pitch is MEASURED now (label 13 + the page's
        -- 8 + a 22 box + the page's 8 = 51), so the pin states the property --
        -- a pitch of at least the box plus the page's own gap -- instead of the
        -- literal 52 that the old fixed rows happened to sit at.
        local function yOffset(w)
            local pts = rawget(w, "__pts") or {}
            return type(pts[1]) == "table" and type(pts[1][3]) == "number" and pts[1][3] or nil
        end
        local ay, ty = yOffset(_G.FacteurKeepGold), yOffset(_G.FacteurKeepToon)
        check("[8] QM-038: the keep rows sit just under the GOLD header (no ledger-sized gap)",
            ay ~= nil and ty ~= nil and ay >= -120 and ay <= -60 and ty < ay,
            tostring(ay) .. " / " .. tostring(ty))
        check("[8] QM-038: ...and the two rows do not overlap (pitch >= 22px box + the page's 8)",
            ay ~= nil and ty ~= nil and (ay - ty) >= 22 + 8,
            tostring(ay) .. " / " .. tostring(ty))
        -- QM-034 re-pin: the "Quest items: shown/hidden" switch is gone. The
        -- rule itself (a quest row is never drawn) is pinned in qm016.lua;
        -- this page-level check only proves no control mentions quest items,
        -- with the neighbouring buttons as the positive control.
        local quest = buttonByText(settings(), "Quest items:")
        check("[8] no quest switch is on the page any more", quest == nil)
        check("[8] ...and its neighbours are still drawn (positive control)",
            buttonByText(settings(), "Clear classifications") ~= nil)
        check("[8] Copy debug, Diagnostics and Clear classifications are on the page",
            buttonByText(settings(), "Copy debug") ~= nil and buttonByText(settings(), "Diagnostics") ~= nil
            and buttonByText(settings(), "Clear classifications") ~= nil)
        check("[8] the Graph button retired with the GOLD tab (and Copy debug is its control)",
            buttonByText(settings(), "Graph") == nil and buttonByText(settings(), "Copy debug") ~= nil)
    end

    -- ============================================== [9] debug + size
    do
        local ns = world(files)
        ns.Settings:Open()
        local text = ns.Debug.Build()
        check("[9] /fac debug names the tab on the frames line (tab=settings)",
            has(text, "tab=settings"), tostring(text:match("frames[^\n]*")))
        ns.Tabs.Select("items")
        check("[9] ...and follows the tab (tab=items)", has(ns.Debug.Build(), "tab=items"))
        local sz = rawget(win(), "__size")
        check("[9] the window is still 620x560", sz and sz[1] == 620 and sz[2] == 560,
            sz and (tostring(sz[1]) .. "x" .. tostring(sz[2])))
        local info = ns.Tabs.Info()
        check("[9] Tabs.Info() reports built, the tab and no page errors",
            info.built == true and info.current == "items" and next(info.errors) == nil)
    end

    -- ============================================== [10] no skin layer
    do
        local ns = world(files, function(n) n.Skin = nil end)
        local ok, err = pcall(ns.Settings.Open, ns.Settings)
        check("[10] without ns.Skin the window builds and opens on SETTINGS",
            ok and win() ~= nil and ns.Tabs.Current() == "settings" and settings():IsShown() == true, err)
        check("[10] ...the bank box and the keep boxes are all there (no quest switch)",
            _G.FacteurRole_bank ~= nil and buttonByText(settings(), "Quest items:") == nil
            and _G.FacteurKeepGold ~= nil and _G.FacteurKeepToon ~= nil)
        ns.Tabs.Select("settings")
        check("[10] ...and the surviving tab switch still works", settings():IsShown() == true and shownCount(ns) == 1,
            shownLine(ns))
    end

    -- ============================================== [11] one page failing
    do
        local ns = world(files, function(n)
            if type(n.Settings) == "table" then
                n.Settings.BuildPage = function() error("boom") end
            end
        end)
        local ok = pcall(ns.Main.Toggle, ns.Main)
        check("[11] a page that fails to build does not stop the window from opening",
            ok and win() ~= nil and win():IsShown() == true)
        check("[11] ...the failure is recorded for /fac debug (errors.settings)",
            ns.Tabs.Info().errors.settings ~= nil and has(ns.Tabs.Info().errors.settings, "boom"),
            tostring(ns.Tabs.Info().errors.settings))
        check("[11] ...its tab answers false and changes nothing", ns.Tabs.Select("settings") == false
            and ns.Tabs.Current() == "items")
        check("[11] ...while the ITEMS view still works", ns.Tabs.Select("items") == true
            and shownCount(ns) == 1, shownLine(ns))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("tabs failures: " .. failures) end
end

_G.RUN = run
