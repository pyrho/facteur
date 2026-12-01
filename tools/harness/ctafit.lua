-- ctafit.lua -- QM-042 + QM-061 evidence: the Fill CTA's label must FIT its own
-- button, measured, in BOTH faces (EllesmereUI's outlined face and the plain
-- template face) -- and every size the window states must land on a WHOLE
-- PHYSICAL PIXEL at the live UI scale. Run AFTER harness.lua (it replaces RUN):
--
--   node run.js <addonDir> harness.lua ctafit.lua
--
-- The report: v0.25.0's footer CTA drew "FILL . 8" with its glyph BOTTOMS cut
-- off, reading heavier than the REFRESH ghost beside it. The label carried a
-- width, a CENTER point and nothing else -- no height, no vertical justify --
-- so its box was the theme's LINE metric while the ink the client draws is
-- taller than that (EUI hands QM its OUTLINE flag, +1px a side). QM-042 gave
-- the label an explicit box and a measured fit; QM-061 found the second half:
-- the client rasterises text at size * uiScale DEVICE pixels, and the player
-- runs uiScale 0.64 (WTF/Config.wtf, 3840x1600), so the old 10.5 px CTA
-- rendered at 6.72 px -- a fractional quad, and the bottom row of every glyph
-- was dropped. Polestar's labels clipped too: a client effect, not our layout.
--
-- What this suite pins:
--   [unit]  Skin.PhysPx(n) at 0.64 / 1.0 / 1.25 -- the card's own answers
--   [EUI]   every CTA width x every scale: the label owns the button's inner
--           box, is justified MIDDLE, its ink is inside that box, the box stays
--           inside the button in fill / hover / press, and its size * uiScale
--           is a WHOLE number (the rasterisation rule)
--   [plain] the same without EllesmereUI (template face, QM's size)
--   [fit]   the fit is MEASURED and every size it tries is one PHYSICAL pixel,
--           so a string too wide steps down to the next whole pixel, a short
--           one goes back to the top, and an oversized one stops at the floor
--   [scale] a UI_SCALE_CHANGED moves the live scale AND re-applies the sizes the
--           window already drew (the cvar is not read once and forgotten)
--   [audit] every label the window builds carries a physical-pixel size, its
--           size * uiScale is whole, and none clips its ink
--
-- The count widths are REAL: the fixture puts N distinct mailable stacks in the
-- bags (the button states the number of stacks Fill will attach), so "FILL . 1",
-- "FILL . 8", "FILL . 26" and "FILL . 120" are the drawing code's own strings --
-- each case asserts the text it got before it measures it.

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

local EPS = 1e-6
--- A number that is a whole pixel (within float noise).
local function whole(v)
    v = tonumber(v) or 0
    return math.abs(v - math.floor(v + 0.5)) < EPS
end
local function near(a, b)
    return math.abs((tonumber(a) or 0) - (tonumber(b) or 0)) < EPS
end

-- ----------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}
local frames = {}
local scaleCvar = "1"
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
    frames = {}
    for k in pairs(_G) do
        if not baseline[k] then _G[k] = nil end
    end
    _G.SlashCmdList = {}
    _G.UISpecialFrames = {}
    _G.FacteurDB = nil
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do
        local chunk, err = load(f.code, "@" .. f.name)
        if not chunk then error("SYNTAX " .. f.name .. ": " .. tostring(err)) end
        local ok, e = pcall(chunk, "Facteur", ns)
        if not ok then error("LOAD FAILED " .. f.name .. ": " .. tostring(e)) end
    end
    return ns
end

-- --------------------------------------------------------------- the fixture
-- N DISTINCT trade goods (one bag stack each): the CTA states the number of
-- stacks the Fill will attach, so N is the string's number. Bags of 24 slots
-- over the backpack + 4 bags = the 120 a real character can hold.
local MAIL_TOON = "Brigid"
local ITEM_BASE = 20000

local function installBags(n)
    local contents, left = {}, n
    for bag = 0, 4 do
        local slots = {}
        for i = 1, 24 do
            if left > 0 then slots[i] = ITEM_BASE + (n - left + 1); left = left - 1 end
        end
        contents[bag] = slots
    end
    local function idOf(bag, slot) return (contents[bag] or {})[slot] end
    override("C_Container", {
        GetContainerNumSlots = function(bag) return #(contents[bag] or {}) end,
        GetContainerItemLink = function(bag, slot)
            local id = idOf(bag, slot)
            if not id then return nil end
            return ("|cff9d9d9d|Hitem:%d::::::::::|h[Gem %d]|h|r"):format(id, id - ITEM_BASE)
        end,
        GetContainerItemInfo = function(bag, slot)
            local id = idOf(bag, slot)
            if not id then return nil end
            return { itemID = id, stackCount = 1, quality = 1, isBound = false, hasNoValue = false }
        end,
        PickupContainerItem = function() return nil end,
        SplitContainerItem = function() return nil end,
        UseContainerItem = function() return nil end,
    })
    -- The item cache, in the client's own 18 returns (harness.lua's StubItemInfo
    -- order: name, link, quality, iLevel, minLevel, type, subType, stack, equip,
    -- texture, sellPrice 11th, classID 12th, subclass, bind, ...).
    override("C_Item", {
        GetItemInfo = function(id)
            local n = tonumber(id)
            if not n or n < ITEM_BASE then return nil end
            local i = n - ITEM_BASE
            return ("Gem %d"):format(i), ("|cff9d9d9d|Hitem:%d::::::::::|h[Gem %d]|h|r"):format(n, i),
                1, 1, 1, "Trade Goods", "Jewelcrafting", 1, "", "icon", 1, 7, 4, 0, 0, 0, false, "stub"
        end,
        GetItemInfoInstant = function(id) return id, "", "", "", "icon", 7, 4 end,
    })
end

--- Keep every frame the addon creates while it LOADS (before the window's own
--- instrumentation): the UI scale watcher lives in UI/Skin.lua and is only
--- reachable through its OnEvent script (QM-061's scale-change case).
local function collectFrames()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        -- The stub has no event registry, so record what each frame registers:
        -- "reached a frame that listens" must mean the frame asked for THIS
        -- event, not merely that it has an OnEvent script.
        w.RegisterEvent = function(self, evt)
            local evs = rawget(self, "__events") or {}
            evs[evt] = true
            rawset(self, "__events", evs)
        end
        return w
    end)
end

--- Fire `evt` at every frame that REGISTERED it, the way the client dispatches.
local function fireEvent(evt)
    local fired = 0
    for _, f in ipairs(frames) do
        local scripts = rawget(f, "__scripts") or {}
        local evs = rawget(f, "__events") or {}
        if type(scripts.OnEvent) == "function" and evs[evt] then
            pcall(scripts.OnEvent, f, evt)
            fired = fired + 1
        end
    end
    return fired
end

--- Record the anchors of everything created from here on: the stub keeps sizes
--- and metrics, but a fontstring's PLACE inside its button is what "the glyph
--- box never leaves the button" is about.
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        local cfs = w.CreateFontString
        w.CreateFontString = function(self, ...)
            local fs = cfs(self, ...)
            fs.SetPoint = function(s, ...)
                local pts = rawget(s, "__pts") or {}
                pts[#pts + 1] = { ... }
                rawset(s, "__pts", pts)
            end
            fs.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
            return fs
        end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        return w
    end)
end

--- A window whose footer CTA carries `n` mailable stacks (or the disabled
--- state when n == 0), a `withEui` face, and the player's `uiScale`:
---   * EUI: a fake EllesmereUI planted BEFORE the load, its skin callback fired
---     before the window builds, GetFont answering an OUTLINE flag -- exactly
---     the face the player reported (that flag is also why the string reads
---     heavier than the ghost);
---   * no EUI: nothing registered, Skin keeps the template face.
---   * QM-061: C_CVar.GetCVar("uiScale") answers `scale` -- 16001 has no bare
---     GetCVar (wow_api_diff), so that is the reader the addon uses.
local function world(files, n, withEui, scale)
    reset()
    scaleCvar = tostring(scale or 1)
    installBags(0)
    override("IsShiftKeyDown", function() return false end)
    override("print", function() end)
    override("C_CVar", {
        GetCVar = function(name)
            if name == "uiScale" then return scaleCvar end
            return nil
        end,
    })
    local W = {}
    if withEui then
        local facade = {
            Shell = function() end, Panel = function() end,
            Button = function() end, CloseButton = function() end,
            GetAccentColor = function() return 1, 0, 0 end,
            GetPanelColor = function() return 0.5, 0.5, 0.5, 0.9 end,
            GetFont = function() return "Fonts\\FAKE.TTF", "OUTLINE" end,
            OnLooksChanged = function() end,
        }
        override("EllesmereUI", {
            EXPRESSWAY = "Fonts\\FAKE.TTF",
            RegisterSkin = function(name, cb) W.reg = cb; return true end,
        })
        W.facade = facade
    end
    collectFrames()
    local ns = loadFresh(files)
    ns.db.roles = { bank = "Coppergate" }
    if withEui and W.reg then W.reg(W.facade) end   -- login: the skin callback lands
    if n > 0 then
        installBags(n)
        for i = 1, n do ns.Judge:SetOverride(ITEM_BASE + i, "mail", MAIL_TOON) end
    end
    instrument()
    ns.Main:Toggle()
    return ns
end

-- ---------------------------------------------------------------- inspection
local function kids(w) return rawget(w, "__children") or {} end

local function walk(root, fn)
    fn(root)
    for _, kid in ipairs(kids(root)) do walk(kid, fn) end
end

local function findButton(win, pred)
    local hit
    walk(win, function(w)
        if not hit and type(rawget(w, "label")) == "table" then
            local t = w.label:GetText() or ""
            if pred(t, w) then hit = w end
        end
    end)
    return hit
end

--- Where the label's box sits inside its button, from the recorded anchor:
--- SetPoint("CENTER", btn, "CENTER", dx, dy) and both sizes.
local function boxOf(btn)
    local fs = btn.label
    local pts = rawget(fs, "__pts") or {}
    local p = pts[#pts]
    local dx, dy = 0, 0
    if p then dx, dy = tonumber(p[4]) or 0, tonumber(p[5]) or 0 end
    local h, w = tonumber(fs:GetHeight()) or 0, tonumber(fs:GetWidth()) or 0
    local bh, bw = tonumber(btn:GetHeight()) or 0, tonumber(btn:GetWidth()) or 0
    return { bottom = bh / 2 + dy - h / 2, top = bh / 2 + dy + h / 2,
        left = bw / 2 + dx - w / 2, right = bw / 2 + dx + w / 2,
        h = h, w = w, bh = bh, bw = bw, dx = dx, dy = dy }
end

local function inside(b)
    return type(b) == "table" and b.bh > 0 and b.bw > 0
        and b.bottom >= -0.001 and b.top <= b.bh + 0.001
        and b.left >= -0.001 and b.right <= b.bw + 0.001
end

local function nums(b)
    return ("box %.1f..%.1f in %.0f (w %.1f..%.1f in %.0f)")
        :format(b.bottom, b.top, b.bh, b.left, b.right, b.bw)
end

local DOT = "\194\183"   -- U+00B7, the CTA's separator

--- QM-061: the three scales the card names. 0.64 is the player's own
--- (WTF/Config.wtf: 3840x1600, useUiScale 1); 1.0 is a stock client; 1.25 is a
--- scaled-up one. The rule must hold at every one -- the sizes are divided by
--- the live scale, never pinned to one client.
local SCALES = { 0.64, 1.0, 1.25 }

--- The CTA's ink in the stub's metric model, per scale, DELIBERATELY re-pinned
--- for QM-061: ink = ceil(size) + 2 (EUI's OUTLINE) and the label is 8 PHYSICAL
--- px, so the UI-unit size is 8 / scale:
---   0.64 -> 12.5 UI px -> ceil 13 + 2 = 15
---   1.0  ->  8.0 UI px -> ceil  8 + 2 = 10
---   1.25 ->  6.4 UI px -> ceil  7 + 2 =  9
local CTA_INK = { ["0.64"] = 15, ["1.0"] = 10, ["1.25"] = 9 }

--- A string length that does NOT fit at the top size and DOES at one physical
--- pixel below it, per scale (the stub's width model is
--- #text * (size * 0.55 + em * size) against the CTA's 118 px of label width).
--- 16 chars at 0.64 / 26 at 1.0 / 32 at 1.25 all land on 7 physical px.
local MID_CHARS = { ["0.64"] = 16, ["1.0"] = 26, ["1.25"] = 32 }

--- The one measurement block every case runs: the drawn text is the control,
--- then the box, the ink, the physical-pixel rule and the three states.
local function measureCase(tag, btn, expectedText, S)
    local fs = btn.label
    local text = fs:GetText() or ""
    check((("[%s] the CTA draws %q (the fixture really reached this width)"):format(tag, expectedText)),
        text == expectedText, text)
    local h, w = tonumber(fs:GetHeight()) or 0, tonumber(fs:GetWidth()) or 0
    check((("[%s] the label owns the button's inner box (30 of 32, px=1)"):format(tag)),
        h == 30 and (tonumber(btn:GetHeight()) or 0) == 32, ("h=%s btn=%s"):format(h, tostring(btn:GetHeight())))
    check((("[%s] the label is vertically justified MIDDLE"):format(tag)),
        rawget(fs, "__justifyV") == "MIDDLE", tostring(rawget(fs, "__justifyV")))
    -- QM-061: the size is PHYSICAL pixels / live scale, and the product the
    -- client rasterises at is a whole pixel.
    local size = tonumber((select(2, fs:GetFont()))) or 0
    check((("[%s] the label's size * uiScale is a WHOLE pixel"):format(tag)),
        whole(size * S), ("size=%s x %s = %s"):format(tostring(size), tostring(S), tostring(size * S)))
    check((("[%s] ...and it is the CTA rule's 8 physical px"):format(tag)),
        near(size * S, 8), tostring(size * S))
    -- QM-061: the letterspacing is stated in em, so it follows the size instead
    -- of staying the old 0.63 literal.
    check((("[%s] the letterspacing follows the em rule (6%% of the UI-unit size)"):format(tag)),
        near(tonumber(rawget(fs, "__spacing")), size * 0.06), tostring(rawget(fs, "__spacing")))
    local ih, iw = tonumber(fs:GetStringHeight()) or 0, tonumber(fs:GetStringWidth()) or 0
    check((("[%s] the ink is no taller than the label box (no clipped bottoms)"):format(tag)),
        ih <= h, ("inkH=%s boxH=%s"):format(ih, h))
    check((("[%s] the ink is no wider than the label box"):format(tag)),
        iw <= w, ("inkW=%.1f boxW=%s"):format(iw, w))
    local rest = boxOf(btn)
    check((("[%s] the label box sits inside the button (fill)"):format(tag)), inside(rest), nums(rest))
    btn.__scripts.OnEnter(btn)
    local hover = boxOf(btn)
    check((("[%s] the label box sits inside the button (hover)"):format(tag)), inside(hover), nums(hover))
    btn.__scripts.OnMouseDown(btn)
    local press = boxOf(btn)
    check((("[%s] the label box sits inside the button (press, nudge %s)"):format(tag, press.dy)),
        inside(press) and press.dy < 0, nums(press))
    btn.__scripts.OnMouseUp(btn)
    btn.__scripts.OnLeave(btn)
    local after = boxOf(btn)
    check((("[%s] releasing the mouse puts the label back (nudge 0)"):format(tag)),
        after.dy == 0 and math.abs(after.bottom - rest.bottom) < 0.001, nums(after))
    return ih, h, size
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ================================================ [unit] the scale itself
    -- The card's own answers: 8 physical px is 12.5 UI units at the player's
    -- 0.64, 8 at a stock client, 6.4 at 1.25.
    local UNIT = { ["0.64"] = 12.5, ["1.0"] = 8, ["1.25"] = 6.4 }
    for _, S in ipairs(SCALES) do
        local tag = tostring(S)
        local ns = world(files, 0, true, S)
        check(("[unit %s] Skin.Scale() is the live cvar"):format(tag), near(ns.Skin.Scale(), S),
            tostring(ns.Skin.Scale()))
        check(("[unit %s] Skin.PhysPx(8) answers %s"):format(tag, tostring(UNIT[tag])),
            near(ns.Skin.PhysPx(8), UNIT[tag]), tostring(ns.Skin.PhysPx(8)))
        check(("[unit %s] ...and PhysPx(8) * uiScale is 8 again"):format(tag),
            whole(ns.Skin.PhysPx(8) * S) and near(ns.Skin.PhysPx(8) * S, 8),
            tostring(ns.Skin.PhysPx(8) * S))
        check(("[unit %s] a meta (7) and a header (9) size stay whole too"):format(tag),
            whole(ns.Skin.PhysPx(7) * S) and whole(ns.Skin.PhysPx(9) * S)
            and whole(ns.Skin.PhysPx(10) * S),
            ("%s / %s / %s"):format(tostring(ns.Skin.PhysPx(7) * S),
                tostring(ns.Skin.PhysPx(9) * S), tostring(ns.Skin.PhysPx(10) * S)))
    end

    -- ================================================== EUI face (outlined)
    local WIDTHS = {
        { n = 1,   text = "FILL " .. DOT .. " 1" },
        { n = 8,   text = "FILL " .. DOT .. " 8" },
        { n = 26,  text = "FILL " .. DOT .. " 26" },
        { n = 120, text = "FILL " .. DOT .. " 120" },
    }
    for _, S in ipairs(SCALES) do
        local tag = tostring(S)
        for i, case in ipairs(WIDTHS) do
            local ns = world(files, case.n, true, S)
            local win = _G.FacteurFrame
            local btn = findButton(win, function(t) return t:find("^FILL") ~= nil end)
            check((("[EUI %s %d] the footer CTA is the primary control and it is live"):format(tag, case.n)),
                btn ~= nil and rawget(btn, "__primary") == true and btn:IsEnabled() == true)
            if btn then
                local ih, _, size = measureCase(("EUI %s %d"):format(tag, case.n), btn, case.text, S)
                check((("[EUI %s %d] the theme's 8 physical px size fits this client (no step down)"):format(tag, case.n)),
                    near(size, 8 / S), tostring(size))
                check((("[EUI %s %d] the measured ink at the fitted size is unchanged by the width"):format(tag, case.n)),
                    ih == CTA_INK[tag], tostring(ih))
                -- the ghost beside it, for the hierarchy pin below
                if case.n == 120 then
                    local ghost = findButton(win, function(t) return t == "REFRESH" end)
                    check(("[EUI %s] the REFRESH ghost is there (control for the hierarchy pin)"):format(tag),
                        ghost ~= nil)
                    if ghost then
                        local gs = tonumber((select(2, ghost.label:GetFont()))) or 0
                        -- QM-061 re-pin: the two controls deliberately SHARE the
                        -- 8 physical px label size; the hierarchy is the accent
                        -- fill and EUI's outline, not a bigger number.
                        check(("[EUI %s] the CTA and the ghost share the 8 physical px label size"):format(tag),
                            near(gs, 8 / S) and near(size, 8 / S),
                            ("cta=%s ghost=%s"):format(tostring(size), tostring(gs)))
                        check(("[EUI %s] hierarchy: the CTA's outlined ink is taller than the ghost's"):format(tag),
                            tonumber(btn.label:GetStringHeight()) > tonumber(ghost.label:GetStringHeight()),
                            ("cta=" .. tostring(btn.label:GetStringHeight()) .. " ghost="
                                .. tostring(ghost.label:GetStringHeight())))
                        check(("[EUI %s] hierarchy: the CTA's box is taller than the ghost's"):format(tag),
                            tonumber(btn.label:GetHeight()) > (tonumber(ghost.label:GetHeight()) or 0),
                            ("cta=" .. tostring(btn.label:GetHeight()) .. " ghost="
                                .. tostring(ghost.label:GetHeight())))
                        check(("[EUI %s] the ghost's size is whole physical px too"):format(tag),
                            whole(gs * S), tostring(gs * S))
                    end
                end
            end
        end
        -- disabled: nothing to mail -> FILL MAIL, grey, still fitted
        do
            local ns = world(files, 0, true, S)
            local win = _G.FacteurFrame
            local btn = findButton(win, function(t) return t:find("^FILL") ~= nil end)
            check(("[EUI %s disabled] the CTA is disabled with nothing to mail"):format(tag),
                btn ~= nil and btn:IsEnabled() == false)
            if btn then
                measureCase(("EUI %s FILL MAIL"):format(tag), btn, "FILL MAIL", S)
                check(("[EUI %s disabled] the disabled string keeps the 8 physical px size"):format(tag),
                    near((select(2, btn.label:GetFont())) * S, 8),
                    tostring(select(2, btn.label:GetFont())))
            end
        end
    end

    -- ================================================ fallback face (no EUI)
    for _, S in ipairs(SCALES) do
        local tag = tostring(S)
        for i, case in ipairs(WIDTHS) do
            local ns = world(files, case.n, false, S)
            local win = _G.FacteurFrame
            local btn = findButton(win, function(t) return t:find("^FILL") ~= nil end)
            check((("[plain %s %d] the footer CTA is the primary control and it is live"):format(tag, case.n)),
                btn ~= nil and rawget(btn, "__primary") == true and btn:IsEnabled() == true)
            if btn then
                local _, _, size = measureCase(("plain %s %d"):format(tag, case.n), btn, case.text, S)
                local face, sz, flags = btn.label:GetFont()
                -- QM-061 re-pin: without EUI the template FACE survives and the
                -- SIZE is still QM's physical-pixel rule (8 / scale = 12.5 here).
                check((("[plain %s %d] the fallback face keeps the template's family and takes 8 physical px"):format(tag, case.n)),
                    type(face) == "string" and face ~= "" and near(tonumber(sz), 8 / S),
                    tostring(face) .. " / " .. tostring(sz))
                check((("[plain %s %d] no outline flag without EUI, and the ink still fits"):format(tag, case.n)),
                    (type(flags) ~= "string" or not flags:find("OUTLINE", 1, true))
                    and tonumber(btn.label:GetStringHeight()) <= tonumber(btn.label:GetHeight()),
                    tostring(flags))
                if case.n == 120 then
                    local ghost = findButton(win, function(t) return t == "REFRESH" end)
                    if ghost then
                        check(("[plain %s] the CTA and the ghost share the 8 physical px label size"):format(tag),
                            near(tonumber((select(2, ghost.label:GetFont()))) * S, 8),
                            tostring(select(2, ghost.label:GetFont())))
                        check(("[plain %s] hierarchy: the CTA's box is taller than the ghost's"):format(tag),
                            tonumber(btn.label:GetHeight()) > (tonumber(ghost.label:GetHeight()) or 0),
                            tostring(btn.label:GetHeight()) .. " / " .. tostring(ghost.label:GetHeight()))
                    end
                end
            end
        end
        do
            local ns = world(files, 0, false, S)
            local btn = findButton(_G.FacteurFrame, function(t) return t:find("^FILL") ~= nil end)
            if btn then measureCase(("plain %s FILL MAIL"):format(tag), btn, "FILL MAIL", S) end
        end
    end

    -- ======================================= the fit is measured, not assumed
    -- QM-061: the fit walks WHOLE PHYSICAL PIXELS (the step is 1/uiScale), so
    -- every size it can leave behind still rasterises on a pixel boundary. The
    -- expected sizes below are deliberate re-pins: an oversized string stops at
    -- the 6 px floor, a mid-width one lands one pixel down (7), and a short one
    -- goes back to the 8 px top.
    for _, S in ipairs(SCALES) do
        local tag = tostring(S)
        local ns = world(files, 8, true, S)
        local btn = findButton(_G.FacteurFrame, function(t) return t:find("^FILL") ~= nil end)
        check(("[fit %s] the CTA exists for the fit probe"):format(tag), btn ~= nil)
        if btn then
            local fs = btn.label
            fs:SetText(string.rep("A", 40))            -- 40 glyphs: wider than 118 at every scale
            local at = ns.Main.FitLabel(fs, 8, 6)
            check(("[fit %s] an oversized string stops at the 6 physical px floor"):format(tag),
                near(at, 6 / S), tostring(at))
            check(("[fit %s] ...and the size it leaves is a whole pixel"):format(tag),
                whole((tonumber(at) or 0) * S), tostring((tonumber(at) or 0) * S))
            check(("[fit %s] ...and the measured ink is still inside the box's height"):format(tag),
                tonumber(fs:GetStringHeight()) <= tonumber(fs:GetHeight()),
                ("h=%s/%s"):format(tostring(fs:GetStringHeight()), tostring(fs:GetHeight())))
            check(("[fit %s] the step down preserved the face and the outline flag"):format(tag),
                select(1, fs:GetFont()) == "Fonts\\FAKE.TTF"
                and tostring(select(3, fs:GetFont())):find("OUTLINE", 1, true) ~= nil,
                tostring(select(1, fs:GetFont())) .. " / " .. tostring(select(3, fs:GetFont())))
            fs:SetText(string.rep("A", MID_CHARS[tag]))
            local mid = ns.Main.FitLabel(fs, 8, 6)
            check(("[fit %s] a mid-width string steps DOWN exactly one physical pixel (7)"):format(tag),
                near(mid, 7 / S) and whole((tonumber(mid) or 0) * S), tostring(mid))
            fs:SetText("FILL " .. DOT .. " 8")
            local back = ns.Main.FitLabel(fs, 8, 6)
            check(("[fit %s] a short string goes back to the 8 physical px top (no permanent shrink)"):format(tag),
                near(back, 8 / S) and near((select(2, fs:GetFont())), 8 / S), tostring(back))
            -- the draw re-runs the fit for what it just wrote
            local painted = ns.Main.LayoutInfo()
            check(("[fit %s] the draw's own string was fitted by the draw path"):format(tag),
                tostring(painted and painted.mailButton) == "FILL " .. DOT .. " 8",
                tostring(painted and painted.mailButton))
        end
    end

    -- ============================== a UI scale change reaches what is already drawn
    -- The cvar is not read once at load: the client fires UI_SCALE_CHANGED, the
    -- skin re-reads the scale and re-applies every physical-pixel size it owns.
    for _, S in ipairs(SCALES) do
        local from = S
        local to = (S == 0.64) and 1.25 or 0.64
        local tag = tostring(from)
        local ns = world(files, 26, true, from)
        local btn = findButton(_G.FacteurFrame, function(t) return t:find("^FILL") ~= nil end)
        local ghost = findButton(_G.FacteurFrame, function(t) return t == "REFRESH" end)
        check(("[scale %s] the probe controls exist"):format(tag), btn ~= nil and ghost ~= nil)
        if btn and ghost then
            local before = tonumber((select(2, btn.label:GetFont()))) or 0
            local beforeGhost = tonumber((select(2, ghost.label:GetFont()))) or 0
            check(("[scale %s] the window starts at the load-time scale"):format(tag),
                near(before, 8 / from) and near(beforeGhost, 8 / from),
                ("cta=%s ghost=%s"):format(tostring(before), tostring(beforeGhost)))
            scaleCvar = tostring(to)                 -- the player moved the slider
            local fired = fireEvent("UI_SCALE_CHANGED")
            check(("[scale %s] UI_SCALE_CHANGED reached a frame that listens"):format(tag), fired >= 1, fired)
            check(("[scale %s] Skin.PhysPx follows the new scale (%s)"):format(tag, tostring(8 / to)),
                near(ns.Skin.PhysPx(8), 8 / to), tostring(ns.Skin.PhysPx(8)))
            local after = tonumber((select(2, btn.label:GetFont()))) or 0
            local afterGhost = tonumber((select(2, ghost.label:GetFont()))) or 0
            check(("[scale %s] the CTA label is re-sized for the new scale"):format(tag),
                near(after, 8 / to), tostring(after))
            check(("[scale %s] the ghost label is re-sized too (the registry, not one string)"):format(tag),
                near(afterGhost, 8 / to), tostring(afterGhost))
            check(("[scale %s] the CTA's ink still fits after the move"):format(tag),
                tonumber(btn.label:GetStringHeight()) <= tonumber(btn.label:GetHeight()),
                tostring(btn.label:GetStringHeight()))
        end
    end

    -- ==================================================== the rest of the audit
    for _, S in ipairs(SCALES) do
        local tag = tostring(S)
        local ns = world(files, 26, true, S)
        local win = _G.FacteurFrame
        -- QM-060 is live on UI/GoldGraph.lua while this card runs, so that page
        -- keeps its template sizes: its strings are COUNTED and named, never
        -- converted here (a follow-up card owns them). Everything else in the
        -- window must state its size in physical pixels.
        local foreign, foreignCount = {}, 0
        local gold = rawget(_G, "FacteurGoldGraph")
        if type(gold) == "table" then
            walk(gold, function(w)
                local fs = rawget(w, "label")
                if type(fs) == "table" and not foreign[fs] then
                    foreign[fs] = true
                    foreignCount = foreignCount + 1
                end
            end)
        end
        -- Positive control for the exclusion: the GOLD page really does build
        -- labels in this fixture, so "skipped" is a real number, not zero.
        check((("[audit %s] the GOLD page's labels are out of scope (%d found)"):format(tag, foreignCount)),
            foreignCount >= 1, foreignCount)
        local seen, converted, fractional, clipped, skipped = 0, 0, 0, 0, 0
        local badPx, badInk
        -- Drive the player path that BUILDS the context menu (right-click a row):
        -- its rows are labels of their own, and a fixture that never right-clicks
        -- would audit a window that is missing them.
        local opened, menuRows = 0, 0
        walk(win, function(w)
            if opened == 0 and rawget(w, "__entry") ~= nil
                and type(rawget(w, "__scripts")) == "table"
                and type(rawget(w, "__scripts").OnMouseUp) == "function" then
                pcall(w.__scripts.OnMouseUp, w, "RightButton")
                opened = opened + 1
            end
        end)
        local menu = rawget(_G, "FacteurMenu")
        if type(menu) == "table" then
            walk(menu, function(w)
                if type(rawget(w, "label")) == "table" then menuRows = menuRows + 1 end
            end)
        end
        check(("[audit %s] the context menu was opened so its rows are covered"):format(tag),
            opened >= 1 and menuRows >= 2, ("opened=%d rows=%d"):format(opened, menuRows))
        walk(win, function(w)
            local fs = rawget(w, "label")
            if type(fs) == "table" then
                seen = seen + 1
                if foreign[fs] then
                    skipped = skipped + 1
                else
                    local px = tonumber(rawget(fs, "__qmPx"))
                    if px then converted = converted + 1 end
                    local size = tonumber((select(2, fs:GetFont()))) or 0
                    if not whole(size * S) then
                        fractional = fractional + 1
                        badPx = badPx or ((fs:GetText() or "?") .. (" size=%s px=%s")
                            :format(tostring(size), tostring(size * S)))
                    end
                end
                local ih, h = tonumber(fs:GetStringHeight()) or 0, tonumber(fs:GetHeight()) or 0
                if h > 0 and ih > h then
                    clipped = clipped + 1
                    badInk = badInk or ((fs:GetText() or "?") .. (" inkH=%s/%s"):format(ih, h))
                end
            end
        end)
        check(("[audit %s] every label the window builds was inspected (positive control)"):format(tag),
            seen > 8, seen)
        check(("[audit %s] every label outside the GOLD page states its size in PHYSICAL pixels"):format(tag),
            converted == seen - skipped and converted > 8,
            ("%d of %d (%d gold-page)"):format(converted, seen - skipped, skipped))
        check(("[audit %s] every converted label's size * uiScale is a whole pixel"):format(tag),
            fractional == 0, badPx)
        check(("[audit %s] no label with an explicit box clips its ink"):format(tag),
            clipped == 0, badInk)
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("ctafit failures: " .. failures) end
end

_G.RUN = run
