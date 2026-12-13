-- UI/Tabs.lua
-- QM-032: ONE window, tabbed -- ITEMS (the bag-verdicts view the /fac window
-- always was), SETTINGS and (flag on) ORDERS. The settings page used to be a
-- top-level window with its own close button; it is a page frame inside
-- FacteurFrame now and the window's own X / Escape owns navigation.
-- QM-176 retired the GOLD tab: the gold history lives in Midas (net worth +
-- /midas trades), so the tab bar no longer creates that page.
--
--   Tabs.Install(frame, headH)  once, at the end of Main:Build(): the tab bar under
--                               the title band + the pages
--   Tabs.Select(key)            "items" | "stock" | "settings" | "orders": exactly one
--                               page shown, the page it reveals is repainted
--   Tabs.Show(key)              build + show the WINDOW, then Select(key): what every
--                               entry point (/fs, the minimap right-click, the
--                               Settings button) calls
--   Tabs.Current()              the key on screen ("items" when nothing is installed)
--
-- How the pages stack. QM-247: the ITEMS view is a page like every other. Its
-- content (filter row, list, bulk bar, footer, summary line) is parented to
-- `pages.items` by Main, so `Apply` hides it with the other pages. It used to be
-- drawn straight on the window at a level BELOW the pages: opaque pages hid it,
-- but the page grounds are only as opaque as the window's fade, so at any value
-- under 100 % the ITEMS view showed through SETTINGS / STOCK / ORDERS.
-- SETTINGS, STOCK and ORDERS are opaque, mouse-enabled frames raised well above
-- everything the items page draws (frame level +60; the highest item popup is
-- +40) and sized to the area under the tab bar, so a page both hides the list
-- under it and eats every click aimed at it.
--
-- A fresh open always lands on ITEMS: the window's OnHide resets the selection (no
-- last-tab memory in ns.db). Entry points call Show(key), i.e. Show the window and
-- then Select(key), in the same Lua call, so the first frame already has the right
-- tab.
--
-- HookScript is not used: the window's OnShow/OnHide are wrapped by hand
-- (get the old script, set a new one that calls it first) so the harness stub, which
-- has no HookScript behaviour, drives the very same path the client does.
--
-- CreateFrame is a global, not a frame method.

local _, ns = ...

local Tabs = {}
ns.Tabs = Tabs

local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"

Tabs.KEYS = { "items", "stock", "settings" }
Tabs.LABELS = { items = "ITEMS", stock = "STOCK", settings = "SETTINGS", orders = "ORDERS" }

--- QM-080: the tab list for THIS install. The ORDERS tab only exists when the
--- feature flag is on, and it is not created-then-hidden: with the flag off the
--- window has exactly the tabs it had before (frame count identical to a
--- client without the module). Called at Install; a flag flip needs a /reload.
--- QM-177: STOCK sits before SETTINGS, so with ORDERS on the bar reads
--- ITEMS / ORDERS / STOCK / SETTINGS.
local function TabKeys()
    local keys = { "items", "stock", "settings" }
    local orders = ns.Orders
    if type(orders) == "table" and type(orders.On) == "function" then
        local ok, on = pcall(orders.On)
        if ok and on then table.insert(keys, 2, "orders") end
    end
    return keys
end

-- Geometry. The window's MINIMUM/default is 620x560 and QM-197 made it
-- resizable, so the numbers below are the DEFAULT page size (a page is anchored
-- to the frame's own two edges and therefore follows a resize); the pages fill
-- what is left under the title band (HEAD_H = 38, passed by Main) and the bar,
-- inside the one-pixel outline.
Tabs.H = 24                  -- the tab bar
Tabs.WIN_W, Tabs.WIN_H = 620, 560
Tabs.HEAD_H = 38
Tabs.PAGE_W = Tabs.WIN_W - 2
Tabs.PAGE_H = Tabs.WIN_H - Tabs.HEAD_H - Tabs.H - 1
Tabs.PAGE_LEVEL = 60         -- frame levels above the window
local TAB_W = 96

local C = {
    panel      = { 0.051, 0.059, 0.075, 1.00 },
    ground     = { 0.039, 0.043, 0.055, 1.00 },
    text       = { 0.957, 0.961, 0.969, 1.00 },
    textMuted  = { 0.569, 0.584, 0.620, 1.00 },
    divider    = { 1.000, 1.000, 1.000, 0.08 },
    hover      = { 1.000, 1.000, 1.000, 0.07 },
    accent     = { 0.345, 0.651, 1.000, 0.90 },
}
if type(ns.Skin) == "table" and type(ns.Skin.T) == "table" then
    for k, v in pairs(ns.Skin.T) do C[k] = v end
end

-- Everything kept between calls lives in one table: chunk locals are upvalues for
-- every function in this file (Lua 5.1 allows 60 per function).
local S = {
    frame = nil, bar = nil, pages = {}, buttons = {}, errors = {},
    current = "items", selects = 0, refreshes = { settings = 0, stock = 0 },
}

--- A flat WHITE8X8 rectangle. The 4th CreateTexture argument is a draw sublevel,
--- hard-capped to [-8, 7] on Forever: clamp it here (an over-cap call aborts the
--- whole Build silently).
local function Solid(parent, layer, sub, col, alpha)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil,
        math.max(-8, math.min(7, sub or 0)))
    t:SetTexture(WHITE8X8)
    ns.PaintTex(t, col, alpha)
    return t
end

--- QM-218: a thin mark in DEVICE pixels. The bar rule and the active tab's
--- underline used to be stated as 1 / 2 UI units, which is 0.64 / 1.28 device
--- px at the player's uiScale 0.64: the rasteriser lands each on a different
--- pixel row, so a rule reads 1 px thick here and 2 px (or nothing) there.
local function Phys(n)
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.PhysPx) == "function" then
        return skin.PhysPx(n)
    end
    return n
end

--- Colour the tab labels / underlines for the current key.
local function PaintButtons()
    for _, key in ipairs(Tabs.KEYS) do
        local b = S.buttons[key]
        if b then
            local on = key == S.current
            local col = on and C.text or C.textMuted
            ns.PaintText(b.label, col)
            if on then b.rule:Show() else b.rule:Hide() end
            b.__active = on
        end
    end
end

--- Show exactly one page and hide the others. No refresh: this is also what the
--- window's OnShow / OnHide use.
local function Apply(key)
    S.current = key
    -- hide first, show last: there is never a moment with two pages up. A page
    -- is only touched when its own flag really changes: `IsShown()` is the
    -- frame's OWN flag on this client (`IsVisible()` is the ancestor-walking
    -- one), so Hide() is not run again on a page that is already down -- the
    -- settings page's OnHide closes the debug dump.
    for _, k in ipairs(Tabs.KEYS) do
        local p = S.pages[k]
        if p and k ~= key and p:IsShown() then p:Hide() end
    end
    local want = S.pages[key]
    if want and not want:IsShown() then want:Show() end
    PaintButtons()
end

--- Repaint the page a switch just revealed. Each page owns its own repaint; a
--- missing module only costs that page its refresh, never the switch.
local function Reveal(key)
    if key == "settings" then
        local s = ns.Settings
        if type(s) == "table" and type(s.RefreshPage) == "function" then
            S.refreshes.settings = S.refreshes.settings + 1
            local ok, err = pcall(s.RefreshPage)
            if not ok then S.errors.settings = tostring(err) end
        end
    elseif key == "orders" then
        -- QM-080: the page repaints from the model, never re-scans.
        local o = ns.OrdersUI
        if type(o) == "table" and type(o.Draw) == "function" then
            S.refreshes.orders = (S.refreshes.orders or 0) + 1
            local ok, err = pcall(o.Draw)
            if not ok then S.errors.orders = tostring(err) end
        end
    elseif key == "stock" then
        -- QM-177: the STOCK page repaints from the floors/prices model; a tab
        -- switch never scans and never writes.
        local s = ns.StockUI
        if type(s) == "table" and type(s.Draw) == "function" then
            S.refreshes.stock = (S.refreshes.stock or 0) + 1
            local ok, err = pcall(s.Draw)
            if not ok then S.errors.stock = tostring(err) end
        end
    end
end

--- Switch to `key`. Returns true when that page exists.
function Tabs.Select(key)
    if not S.frame or not S.pages[key] then return false end
    Apply(key)
    S.selects = S.selects + 1
    Reveal(key)
    return true
end

function Tabs.Current()
    return S.current
end

--- Build (once) and show the WINDOW, then land on `key` (default "items").
--- The entry points all come through here, so "which tab does X open" is one place.
function Tabs.Show(key)
    key = key or "items"
    if not S.frame then
        local main = ns.Main
        if type(main) == "table" and type(main.Build) == "function" then
            local ok, err = pcall(main.Build, main)
            if not ok then
                ns.Print("window failed to build: " .. tostring(err))
                return false
            end
        end
    end
    local f = S.frame
    if not f then return false end
    if not f:IsShown() then f:Show() end
    return Tabs.Select(key)
end

--- /fac-style toggle for one tab: closes the window when it is up on `key`,
--- otherwise opens (or switches) to it.
function Tabs.Toggle(key)
    local f = S.frame
    if f and f:IsShown() and S.current == key then
        f:Hide()
        return true
    end
    return Tabs.Show(key)
end

--- Read-only state for /fac debug and the suite. Never builds, selects or draws.
function Tabs.Info()
    local shown = {}
    for _, k in ipairs(Tabs.KEYS) do
        local p = S.pages[k]
        shown[k] = p ~= nil and p:IsShown() and true or false
    end
    return {
        built = S.frame ~= nil, current = S.current, shown = shown,
        selects = S.selects, settingsRefreshes = S.refreshes.settings,
        errors = S.errors,
    }
end

--- One tab button on the bar.
local function MakeTab(bar, key, index)
    local b = CreateFrame("Button", nil, bar)
    b:SetSize(TAB_W, Tabs.H)
    b:SetPoint("TOPLEFT", bar, "TOPLEFT", 10 + (index - 1) * (TAB_W + 2), 0)
    local hl = Solid(b, "HIGHLIGHT", 0, C.hover)
    hl:SetAllPoints(b)
    b.label = ns.FontString(b, nil, "OVERLAY", "GameFontNormalSmall")
    -- QM-061: tab labels are small text like the rest of the window, so their
    -- size is stated in PHYSICAL pixels (Skin.PX.body) rather than taken from
    -- the template -- a 10 UI px template label renders 6.4 px at uiScale 0.64.
    if ns.Main and type(ns.Main.Px) == "function" then ns.Main.Px(b.label, "body") end
    b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.label:SetText(Tabs.LABELS[key])
    -- the active tab's underline: two pixels of accent along the bar's bottom edge
    b.rule = Solid(b, "OVERLAY", 2, C.accent)
    b.rule:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 8, 0)
    b.rule:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -8, 0)
    -- QM-218: two DEVICE pixels -- a bare 2 is 3.13 device px at uiScale 0.64.
    b.rule:SetHeight(Phys(2))
    b.rule:Hide()
    b.__key = key
    b:SetScript("OnClick", function() Tabs.Select(key) end)
    S.buttons[key] = b
    return b
end

--- QM-247: build the page frame. Every page wears the same rect -- under the tab
--- bar, inside the window's one-pixel outline -- and the same level, so the pages
--- can be stated once and the ITEMS page (built by Main, which must parent its
--- own widgets to it) is not a second definition of the same geometry.
function Tabs.NewPage(frame, headH, name, level)
    local page = CreateFrame("Frame", name, frame)
    page:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -(headH + Tabs.H))
    page:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
    page:SetFrameLevel(level or ((frame:GetFrameLevel() or 1) + 1))
    return page
end

--- Build the bar and the pages inside `frame` (Main's window). Called once
--- at the end of Main:Build(); a second call is a no-op. A page that fails to build
--- is recorded in `Info().errors` and its tab answers false -- one broken page never
--- takes the window with it.
function Tabs.Install(frame, headH)
    if not frame or S.frame == frame then return S.frame end
    S.frame = frame
    headH = tonumber(headH) or Tabs.HEAD_H
    local level = (frame:GetFrameLevel() or 1)
    -- QM-080: the tab set for this install, decided once (flag off = two tabs)
    Tabs.KEYS = TabKeys()

    -- the bar: under the title band, one panel-coloured strip with a hairline under it
    local bar = CreateFrame("Frame", nil, frame)
    bar:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -headH)
    bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -headH)
    bar:SetHeight(Tabs.H)
    bar:SetFrameLevel(level + 2)
    bar:EnableMouse(true)
    local bg = Solid(bar, "BACKGROUND", -7, C.panel)
    bg:SetAllPoints(bar)
    local rule = Solid(bar, "BORDER", 1, C.divider)
    rule:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)
    rule:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    -- QM-218: one DEVICE pixel (see Phys above).
    rule:SetHeight(Phys(1))
    S.bar = bar
    for i, key in ipairs(Tabs.KEYS) do MakeTab(bar, key, i) end

    -- ITEMS: the page Main built its own content into (QM-247). Main creates it
    -- with Tabs.NewPage BEFORE its builders, because the filter row, the list,
    -- the bulk bar and the footer are parented to it as they are made; a caller
    -- that never built them (a suite driving this module alone) gets a bare page
    -- of the same rect here, so "exactly one page is shown" still holds.
    local items = (type(ns.Main) == "table" and rawget(ns.Main, "itemsPage")) or nil
    if type(items) ~= "table" then
        items = Tabs.NewPage(frame, headH, "FacteurItemsPage", level + 1)
    end
    S.pages.items = items

    -- SETTINGS / ORDERS: built by their own modules into a page frame of this window
    local builders = {
        settings = function() return ns.Settings and ns.Settings.BuildPage end,
        -- QM-177: the STOCK page (per-toon floors + Midas timing). Not flag
        -- gated: it reads the floors, which always exist.
        stock = function() return ns.StockUI and ns.StockUI.BuildPage end,
        -- QM-080: only asked for when the tab exists; a nil builder is not an
        -- error here (the flag decides, not a missing module)
        orders = function()
            if not S.pages or Tabs.LABELS.orders == nil then return nil end
            return ns.OrdersUI and ns.OrdersUI.BuildPage
        end,
    }
    for _, key in ipairs(Tabs.KEYS) do
        if key ~= "items" then
            local build = builders[key] and builders[key]()
            if type(build) ~= "function" then
                -- QM-080: "orders" is in KEYS only when the flag is on, so a nil
                -- builder there is the flag's answer, not a broken module.
                if key ~= "orders" then S.errors[key] = "no page builder" end
            else
                local pageLevel = level + Tabs.PAGE_LEVEL
                -- the level goes in with the build (the page's children take theirs from it
                -- when they are created) and is set again below, as the one owner
                local ok, page = pcall(build, frame, Tabs.PAGE_W, Tabs.PAGE_H, pageLevel)
                if ok and type(page) == "table" then
                    page:ClearAllPoints()
                    page:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -(headH + Tabs.H))
                    page:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
                    page:SetFrameLevel(pageLevel)
                    page:Hide()
                    S.pages[key] = page
                else
                    S.errors[key] = tostring(page)
                    ns.Print((("%s page failed to build: %s"):format(Tabs.LABELS[key], S.errors[key])))
                end
            end
        end
    end

    -- the window owns navigation: closing it forgets the tab (the next open lands on
    -- ITEMS), showing it puts the current page back. The old scripts run first.
    local oldShow, oldHide = frame:GetScript("OnShow"), frame:GetScript("OnHide")
    frame:SetScript("OnShow", function(self, ...)
        if oldShow then oldShow(self, ...) end
        Apply(S.current)
    end)
    frame:SetScript("OnHide", function(self, ...)
        if oldHide then oldHide(self, ...) end
        Apply("items")
    end)

    Apply("items")
    return frame
end

--- QM-197: the window was RESIZED (or the UI scale moved). The pages are
--- anchored to the frame's own two edges, so they already have the new size --
--- what each page must re-derive is its OWN column table (a header label whose
--- x came from a load-time TABLE_W slides while its rows stay put: the zig-zag
--- the QM-149 rule exists to prevent). A page that has no columns registers no
--- hook and is left alone.
function Tabs.Resize(frame, L)
    if not frame or S.frame ~= frame then return 0 end
    local w = tonumber(L and L.w) or tonumber(frame:GetWidth()) or Tabs.PAGE_W
    local h = tonumber(L and L.h) or tonumber(frame:GetHeight()) or Tabs.WIN_H
    Tabs.PAGE_W, Tabs.PAGE_H = w - 2, h - Tabs.HEAD_H - Tabs.H - 1
    local moved = 0
    for key, page in pairs(S.pages) do
        if type(page) == "table" then
            -- the one-pixel outline inset Install used, restated: a page must
            -- never be left at a stale SetSize after the edges moved. In the
            -- client two-edge anchors already size the page; stating the number
            -- as well is what lets a suite (and any future page that is NOT
            -- anchored on both edges) read the same width the layout used.
            if type(page.SetSize) == "function" then
                pcall(page.SetSize, page, Tabs.PAGE_W, Tabs.PAGE_H)
            end
            local hook = rawget(page, "__qmRelayout")
            if type(hook) == "function" then
                local ok = pcall(hook, page, Tabs.PAGE_W, Tabs.PAGE_H)
                if ok then moved = moved + 1 end
            end
        end
    end
    S.resizes = (S.resizes or 0) + 1
    return moved
end
