-- tabs.lua -- QM-032 evidence: one window, three tabs (UI/Tabs.lua).
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN,
-- so it runs on its own:
--
--   node run.js <addonDir> harness.lua tabs.lua
--
--   [1]  the bar: three tabs (ITEMS / SETTINGS / GOLD) under the title band, real
--        buttons, one click each (the player path, not Tabs.Select directly).
--   [2]  Select shows EXACTLY one page: IsShown() on all three, for every key and
--        for a click sequence; an unknown key changes nothing.
--   [3]  the pages are pages: no second top-level frame is created for settings or
--        the graph, both are children of QuartermasterFrame, raised above everything
--        the list draws and mouse-enabled (frame occlusion: a page that is not on top
--        would let clicks fall through to the rows under it).
--   [4]  every entry point lands on its tab: /qm, /qms, /qm s, /gold, /qm gold graph,
--        the minimap's left and right click, the footer Settings button; and the
--        data commands (/qm rescan, /qm clear, /qm who, /qm mail) leave the tab alone.
--   [5]  switching repaints: SETTINGS re-reads the ledger, GOLD redraws -- from state
--        that changed while the page was hidden.
--   [6]  Escape / the window's close hide the whole window from any tab, only
--        QuartermasterFrame is in UISpecialFrames, and the next open lands on ITEMS.
--   [7]  the graph page has no OnUpdate anywhere, and no second window of its own.
--   [8]  the settings page keeps its controls: the bank alt saves, no quest
--        switch any more (QM-034), the keep boxes, Copy debug / Diagnostics /
--        Clear classifications.
--   [9]  /qm debug names the tab; the window stays 620x560.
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
    _G.QuartermasterDB = nil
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

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do
        local chunk, err = load(f.code, "@" .. f.name)
        if not chunk then error("SYNTAX " .. f.name .. ": " .. tostring(err)) end
        local ok, e = pcall(chunk, "Quartermaster", ns)
        if not ok then error("LOAD FAILED " .. f.name .. ": " .. tostring(e)) end
    end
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
    -- QM-046: the gold page reads its amounts from Syndicator now, so the world
    -- carries its read-only API (no QM-side ledger any more).
    override("SYNDICATOR_DATA", {
        Characters = {
            ["Nocturne-Forever"] = { money = 12345600 },
            ["Brigid-Forever"] = { money = 5000000 },
        },
    })
    override("Syndicator", { API = {
        GetAllCharacters = function() return { "Brigid-Forever", "Nocturne-Forever" } end,
        GetByCharacterFullName = function(n) return _G.SYNDICATOR_DATA.Characters[n] end,
    } })
    local ns = loadFresh(files)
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

local function win() return _G.QuartermasterFrame end
local function settings() return _G.QuartermasterSettings end
local function graph() return _G.QuartermasterGoldGraph end

--- The three pages' IsShown() as one string: "items=true settings=false gold=false".
local function shownLine(ns)
    local info = ns.Tabs.Info()
    return ("items=%s settings=%s gold=%s"):format(
        tostring(info.shown.items), tostring(info.shown.settings), tostring(info.shown.gold))
end

--- How many of the three pages are shown right now.
local function shownCount(ns)
    local n = 0
    for _, key in ipairs(ns.Tabs.KEYS) do
        if ns.Tabs.Info().shown[key] then n = n + 1 end
    end
    return n
end

--- The tab buttons: Buttons whose own FontString reads one of the three labels.
local function tabButtons()
    local found = {}
    for _, f in ipairs(frames) do
        if rawget(f, "__kind") == "Button" and f.label and type(f.label.GetText) == "function" then
            local t = f.label:GetText()
            if (t == "ITEMS" or t == "SETTINGS" or t == "GOLD") and rawget(f, "__key") then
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
        check("[1] three tabs exist: ITEMS, SETTINGS, GOLD (real buttons)",
            btns.items and btns.settings and btns.gold and true or false)
        check("[1] ...and the module names exactly those three keys, in that order",
            #ns.Tabs.KEYS == 3 and ns.Tabs.KEYS[1] == "items" and ns.Tabs.KEYS[2] == "settings"
            and ns.Tabs.KEYS[3] == "gold")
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
        local ok, err = click(btns.gold)
        check("[1] clicking GOLD selects it", ok and ns.Tabs.Current() == "gold", err)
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
        for _, key in ipairs({ "settings", "gold", "items", "gold", "items", "settings", "settings" }) do
            ns.Tabs.Select(key)
            local info = ns.Tabs.Info()
            local line = key .. ": " .. shownLine(ns)
            if shownCount(ns) ~= 1 or not info.shown[key] or ns.Tabs.Current() ~= key then
                allOne = false
                detail[#detail + 1] = line
            end
        end
        check("[2] after every Select exactly ONE of the three pages is shown, and it is the one asked for",
            allOne, table.concat(detail, " | "))

        ns.Tabs.Select("settings")
        check("[2] SETTINGS up: settings page shown, items and gold hidden",
            settings():IsShown() == true and graph():IsShown() == false
            and ns.Tabs.Info().shown.items == false, shownLine(ns))
        ns.Tabs.Select("gold")
        check("[2] GOLD up: graph page shown, the settings page hidden",
            graph():IsShown() == true and settings():IsShown() == false
            and ns.Tabs.Info().shown.items == false, shownLine(ns))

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
        ns.GoldGraph.Open()
        ns.Tabs.Select("settings")
        ns.Tabs.Select("gold")
        local after = topLevel()
        local added = {}
        for name in pairs(after) do if not before[name] then added[#added + 1] = name end end
        table.sort(added)
        check("[3] opening settings and the graph creates exactly one top-level frame: the window",
            #added == 1 and added[1] == "QuartermasterFrame", table.concat(added, ","))
        check("[3] QuartermasterSettings is a child of QuartermasterFrame, not of UIParent",
            settings() ~= nil and rawget(settings(), "__parent") == win())
        check("[3] QuartermasterGoldGraph is a child of QuartermasterFrame, not of UIParent",
            graph() ~= nil and rawget(graph(), "__parent") == win())

        -- frame occlusion: a page must sit above everything the list draws, and
        -- eat the mouse, or clicks fall through to rows under it
        local maxOther = 0
        walk(win(), function(w)
            if w ~= win() and w ~= settings() and w ~= graph() then
                -- skip the pages' own descendants
                local p, inPage = rawget(w, "__parent"), false
                while p do
                    if p == settings() or p == graph() then inPage = true break end
                    p = rawget(p, "__parent")
                end
                if not inPage and level(w) > maxOther then maxOther = level(w) end
            end
        end)
        check("[3] both pages sit above every other frame of the window (frame level)",
            level(settings()) > maxOther and level(graph()) > maxOther,
            ("settings=%d graph=%d highest other=%d"):format(level(settings()), level(graph()), maxOther))
        check("[3] ...and both are mouse-enabled, so a click on a page never reaches a row under it",
            rawget(settings(), "__mouse") == true and rawget(graph(), "__mouse") == true)
        local ps = rawget(settings(), "__pts") or {}
        local pg = rawget(graph(), "__pts") or {}
        check("[3] both pages are anchored under the tab bar (TOPLEFT y = -(38 + 24)) and fill the window",
            ps[1] and ps[1][5] == -62 and pg[1] and pg[1][5] == -62
            and ps[2] and ps[2][1] == "BOTTOMRIGHT" and pg[2] and pg[2][1] == "BOTTOMRIGHT",
            ps[1] and tostring(ps[1][5]))
    end

    -- ============================================== [4] entry points
    do
        local ns = world(files)
        local slash = _G.SlashCmdList.QUARTERMASTER
        local qms = _G.SlashCmdList.QUARTERMASTERSETTINGS
        local gold = _G.SlashCmdList.QUARTERMASTERGOLD

        slash("")
        check("[4] /qm lands on ITEMS (window up)", win():IsShown() == true and ns.Tabs.Current() == "items",
            ns.Tabs.Current())
        slash("")
        check("[4] ...and a second /qm closes the window", win():IsShown() == false)

        qms()
        check("[4] /qms lands on SETTINGS", win():IsShown() == true and ns.Tabs.Current() == "settings"
            and settings():IsShown() == true, ns.Tabs.Current())
        check("[4] ...with exactly one page shown", shownCount(ns) == 1, shownLine(ns))
        win():Hide()

        slash("s")
        check("[4] /qm s lands on SETTINGS", win():IsShown() == true and ns.Tabs.Current() == "settings",
            ns.Tabs.Current())
        win():Hide()

        slash("gold graph")
        check("[4] /qm gold graph lands on GOLD", win():IsShown() == true and ns.Tabs.Current() == "gold"
            and graph():IsShown() == true, ns.Tabs.Current())
        win():Hide()

        ns.GoldGraph.Open()
        check("[4] GoldGraph.Open() (the module's own door) lands on GOLD",
            win():IsShown() == true and ns.Tabs.Current() == "gold", ns.Tabs.Current())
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
        ns.Tabs.Select("gold")
        qms()
        check("[4] /qms while the window is up on GOLD switches to SETTINGS (no toggle-off)",
            win():IsShown() == true and ns.Tabs.Current() == "settings")
        slash("gold graph")
        check("[4] /qm gold graph while up on SETTINGS switches to GOLD", ns.Tabs.Current() == "gold"
            and win():IsShown() == true)

        -- data commands act on the data and leave the tab where it is
        ns.Tabs.Select("gold")
        for _, line in ipairs({ "rescan", "clear", "who Bob", "who", "mail", "gold" }) do
            say(slash, line)
            check(("[4] /qm %s leaves the tab on GOLD"):format(line),
                ns.Tabs.Current() == "gold" and win():IsShown() == true, ns.Tabs.Current())
        end
        ns.Tabs.Select("settings")
        say(slash, "rescan")
        check("[4] /qm rescan while SETTINGS is up does not switch tabs", ns.Tabs.Current() == "settings")
    end

    -- ============================================== [5] switching repaints
    do
        local ns = world(files)
        ns.Settings:Open()
        -- QM-038: the purse readout left this page for the GOLD tab, so what a
        -- tab switch has to repaint here is the keep amount, not a ledger.
        check("[5] (SETTINGS up, the keep box is empty: nothing saved yet)",
            _G.QuartermasterKeepGold ~= nil and _G.QuartermasterKeepGold:GetText() == "",
            _G.QuartermasterKeepGold and _G.QuartermasterKeepGold:GetText())
        check("[5] ...and no recorded purse is on this page any more (QM-038)",
            findText(settings(), "(you)") == nil, tostring(findText(settings(), "(you)") or "-"))

        ns.Tabs.Select("items")
        ns.Gold.SetKeep("777")                                        -- changed while hidden
        local r0 = ns.Tabs.Info().settingsRefreshes
        ns.Tabs.Select("settings")
        check("[5] switching to SETTINGS repaints the page: a keep amount saved while it was hidden is there",
            _G.QuartermasterKeepGold:GetText() == "777g",
            _G.QuartermasterKeepGold and _G.QuartermasterKeepGold:GetText())
        check("[5] ...and the refresh counter moved by one", ns.Tabs.Info().settingsRefreshes == r0 + 1,
            ns.Tabs.Info().settingsRefreshes)

        -- the graph: redrawn when it becomes visible, from data that changed while hidden
        local T0 = 1796000000
        ns.db.goldHistory = {
            { t = T0, total = 1000000, chars = 2 }, { t = T0 + 3600, total = 2000000, chars = 2 },
            { t = T0 + 7200, total = 3000000, chars = 2 },
        }
        override("time", function() return T0 + 7200 end)
        ns.Tabs.Select("items")
        local d0 = ns.GoldGraph.Info().draws
        ns.Tabs.Select("gold")
        check("[5] switching to GOLD redraws the graph (draw counter +1)", ns.GoldGraph.Info().draws == d0 + 1,
            ("%s -> %s"):format(tostring(d0), tostring(ns.GoldGraph.Info().draws)))
        check("[5] ...from the data as it is NOW: three samples in the footer",
            findText(graph(), "3 samples") ~= nil, tostring(findText(graph(), "sample")))
        ns.db.goldHistory[#ns.db.goldHistory + 1] = { t = T0 + 10800, total = 4000000, chars = 2 }
        override("time", function() return T0 + 10800 end)
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        check("[5] ...and again after the data moved while the page was hidden (four samples)",
            findText(graph(), "4 samples") ~= nil, tostring(findText(graph(), "sample")))
        check("[5] Select(items) draws nothing (items keep their last render)",
            (function()
                local d = ns.GoldGraph.Info().draws
                local s = ns.Tabs.Info().settingsRefreshes
                ns.Tabs.Select("items")
                return ns.GoldGraph.Info().draws == d and ns.Tabs.Info().settingsRefreshes == s
            end)())
    end

    -- ============================================== [6] escape and close
    do
        local ns = world(files)
        local slash = _G.SlashCmdList.QUARTERMASTER
        slash("")
        local reg = {}
        for _, n in ipairs(_G.UISpecialFrames) do reg[#reg + 1] = n end
        check("[6] only QuartermasterFrame is in UISpecialFrames",
            #reg == 1 and reg[1] == "QuartermasterFrame", table.concat(reg, ","))

        for _, key in ipairs({ "items", "settings", "gold" }) do
            ns.Tabs.Show(key)
            check(("[6] (the window is up on %s)"):format(key),
                win():IsShown() == true and ns.Tabs.Current() == key)
            local hidden = escape()
            check(("[6] Escape from %s hides the window alone"):format(key),
                #hidden == 1 and hidden[1] == "QuartermasterFrame" and win():IsShown() == false,
                table.concat(hidden, ","))
            check(("[6] ...none of the three pages is left showing (from %s)"):format(key),
                shownCount(ns) == 0 or (shownCount(ns) == 1 and ns.Tabs.Info().shown.items),
                shownLine(ns))
            check(("[6] ...and the next /qm after Escape from %s lands on ITEMS"):format(key),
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

    -- ============================================== [7] the graph page
    do
        local ns = world(files)
        ns.GoldGraph.Open()
        local onUpdate = 0
        walk(graph(), function(w)
            if type(rawget(w, "__scripts")) == "table" and rawget(w, "__scripts").OnUpdate then
                onUpdate = onUpdate + 1
            end
        end)
        check("[7] the graph page and everything on it has no OnUpdate script", onUpdate == 0, onUpdate)
        local anyOnUpdate = 0
        for _, f in ipairs(frames) do
            local n = rawget(f, "__name")
            if n and n:find("^QuartermasterGoldGraph") and f.__scripts.OnUpdate then
                anyOnUpdate = anyOnUpdate + 1
            end
        end
        check("[7] ...by name either", anyOnUpdate == 0, anyOnUpdate)
        check("[7] ...positive control: the page does carry scripts (OnHide) so the walk reached it",
            type(graph().__scripts.OnHide) == "function")
        check("[7] the graph has no close button and no drag handlers of its own",
            graph().__scripts.OnDragStart == nil and graph().__scripts.OnDragStop == nil
            and (function()
                local closes = 0
                walk(graph(), function(w) if rawget(w, "__qmClose") then closes = closes + 1 end end)
                return closes == 0
            end)())
    end

    -- ============================================== [8] the settings controls
    do
        local ns = world(files)
        ns.Settings:Open()
        local box = _G.QuartermasterRole_bank
        check("[8] the bank alt box is on the page", box ~= nil and rawget(box, "__parent") == settings())
        if box then
            box:SetText("Brigid")
            box.__scripts.OnEnterPressed(box)
            check("[8] ...and Enter saves the bank alt", ns.Alts:Bank() == "Brigid", tostring(ns.Alts:Bank()))
        end
        check("[8] the gold keep box and the per-toon keep box are on the page",
            _G.QuartermasterKeepGold ~= nil and _G.QuartermasterKeepToon ~= nil
            and rawget(_G.QuartermasterKeepGold, "__parent") == settings())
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
        -- not overlap: a 52px pitch for a 22px box.
        local function yOffset(w)
            local pts = rawget(w, "__pts") or {}
            return type(pts[1]) == "table" and type(pts[1][3]) == "number" and pts[1][3] or nil
        end
        local ay, ty = yOffset(_G.QuartermasterKeepGold), yOffset(_G.QuartermasterKeepToon)
        check("[8] QM-038: the keep rows sit just under the GOLD header (no ledger-sized gap)",
            ay ~= nil and ty ~= nil and ay >= -120 and ay <= -60 and ty < ay,
            tostring(ay) .. " / " .. tostring(ty))
        check("[8] QM-038: ...and the two rows do not overlap (52px pitch, 22px box)",
            ay ~= nil and ty ~= nil and (ay - ty) == 52,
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
        check("[8] the Graph button is a switch to the GOLD tab", (function()
            local g = buttonByText(settings(), "Graph")
            if not g then return false end
            g.__scripts.OnClick(g)
            return ns.Tabs.Current() == "gold"
        end)(), ns.Tabs.Current())
    end

    -- ============================================== [9] debug + size
    do
        local ns = world(files)
        ns.Settings:Open()
        local text = ns.Debug.Build()
        check("[9] /qm debug names the tab on the frames line (tab=settings)",
            has(text, "tab=settings"), tostring(text:match("frames[^\n]*")))
        ns.Tabs.Select("gold")
        check("[9] ...and follows the tab (tab=gold)", has(ns.Debug.Build(), "tab=gold"))
        local sz = rawget(win(), "__size")
        check("[9] the window is still 620x560", sz and sz[1] == 620 and sz[2] == 560,
            sz and (tostring(sz[1]) .. "x" .. tostring(sz[2])))
        local info = ns.Tabs.Info()
        check("[9] Tabs.Info() reports built, the tab and no page errors",
            info.built == true and info.current == "gold" and next(info.errors) == nil)
    end

    -- ============================================== [10] no skin layer
    do
        local ns = world(files, function(n) n.Skin = nil end)
        local ok, err = pcall(ns.Settings.Open, ns.Settings)
        check("[10] without ns.Skin the window builds and opens on SETTINGS",
            ok and win() ~= nil and ns.Tabs.Current() == "settings" and settings():IsShown() == true, err)
        check("[10] ...the bank box and the keep boxes are all there (no quest switch)",
            _G.QuartermasterRole_bank ~= nil and buttonByText(settings(), "Quest items:") == nil
            and _G.QuartermasterKeepGold ~= nil and _G.QuartermasterKeepToon ~= nil)
        ns.Tabs.Select("gold")
        check("[10] ...and the graph tab still switches", graph():IsShown() == true and shownCount(ns) == 1,
            shownLine(ns))
    end

    -- ============================================== [11] one page failing
    do
        local ns = world(files, function(n)
            n.GoldGraph.BuildPage = function() error("boom") end
        end)
        local ok = pcall(ns.Main.Toggle, ns.Main)
        check("[11] a page that fails to build does not stop the window from opening",
            ok and win() ~= nil and win():IsShown() == true)
        check("[11] ...the failure is recorded for /qm debug (errors.gold)",
            ns.Tabs.Info().errors.gold ~= nil and has(ns.Tabs.Info().errors.gold, "boom"),
            tostring(ns.Tabs.Info().errors.gold))
        check("[11] ...its tab answers false and changes nothing", ns.Tabs.Select("gold") == false
            and ns.Tabs.Current() == "items")
        check("[11] ...while the SETTINGS page still works", ns.Tabs.Select("settings") == true
            and settings():IsShown() == true and shownCount(ns) == 1, shownLine(ns))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("tabs failures: " .. failures) end
end

_G.RUN = run
