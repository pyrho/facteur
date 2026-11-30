-- ctafit.lua -- QM-042 evidence: the Fill CTA's label must FIT its own button,
-- measured, in BOTH faces (EllesmereUI's outlined face and the plain template
-- face). Run AFTER harness.lua (it replaces RUN):
--
--   node run.js <addonDir> harness.lua ctafit.lua
--
-- The report: v0.25.0's footer CTA drew "FILL . 8" with its glyph BOTTOMS cut
-- off, reading heavier than the REFRESH ghost beside it. The label carried a
-- width, a CENTER point and nothing else -- no height, no vertical justify --
-- so its box was the theme's LINE metric while the ink the client draws is
-- taller than that (EUI hands QM its OUTLINE flag, +1px a side) and the client
-- cut the overflow: that is the "bottoms missing + looks bolder" screenshot.
-- The press nudge (-1px) then moved the already-tight ink 1px further down.
--
-- What this suite pins (the FIT RULE, not the client's font engine):
--   [1]-[4] EUI face: 1, 2 and 3 digit counts and the disabled string -- the
--           label owns the button's inner box, is justified MIDDLE, its ink is
--           inside that box, and the box stays inside the button in fill, hover
--           and press (the press nudge is bounded by the margin the box leaves)
--   [5]     the same four widths with NO EllesmereUI at all (fallback face)
--   [6]     the fit is MEASURED: a string too wide for the label steps the size
--           down instead of clipping, and a short string goes back to the
--           theme's size (no permanent shrink)
--   [7]     hierarchy: the CTA stays heavier than the ghost in size AND ink
--   [8]     audit: every other label the window draws still fits its own box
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
--- state when n == 0), and a `withEui` face:
---   * EUI: a fake EllesmereUI planted BEFORE the load, its skin callback fired
---     before the window builds, GetFont answering an OUTLINE flag -- exactly
---     the face the player reported (that flag is also why the string reads
---     heavier than the ghost);
---   * no EUI: nothing registered, Skin keeps the template face.
local function world(files, n, withEui)
    reset()
    installBags(0)
    override("IsShiftKeyDown", function() return false end)
    override("print", function() end)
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

--- The one measurement block every case runs: the drawn text is the control,
--- then the box, the ink and the three states.
local function measureCase(tag, btn, expectedText)
    local fs = btn.label
    local text = fs:GetText() or ""
    check(("[" .. tag .. "] the CTA draws %q (the fixture really reached this width)"):format(expectedText),
        text == expectedText, text)
    local h, w = tonumber(fs:GetHeight()) or 0, tonumber(fs:GetWidth()) or 0
    check(("[" .. tag .. "] the label owns the button's inner box (30 of 32, px=1)"),
        h == 30 and (tonumber(btn:GetHeight()) or 0) == 32, ("h=%s btn=%s"):format(h, tostring(btn:GetHeight())))
    check(("[" .. tag .. "] the label is vertically justified MIDDLE"),
        rawget(fs, "__justifyV") == "MIDDLE", tostring(rawget(fs, "__justifyV")))
    local ih, iw = tonumber(fs:GetStringHeight()) or 0, tonumber(fs:GetStringWidth()) or 0
    check(("[" .. tag .. "] the ink is no taller than the label box (no clipped bottoms)"),
        ih <= h, ("inkH=%s boxH=%s"):format(ih, h))
    check(("[" .. tag .. "] the ink is no wider than the label box"),
        iw <= w, ("inkW=%.1f boxW=%s"):format(iw, w))
    local rest = boxOf(btn)
    check(("[" .. tag .. "] the label box sits inside the button (fill)"), inside(rest), nums(rest))
    btn.__scripts.OnEnter(btn)
    local hover = boxOf(btn)
    check(("[" .. tag .. "] the label box sits inside the button (hover)"), inside(hover), nums(hover))
    btn.__scripts.OnMouseDown(btn)
    local press = boxOf(btn)
    check(("[" .. tag .. "] the label box sits inside the button (press, nudge %s)"):format(press.dy),
        inside(press) and press.dy < 0, nums(press))
    btn.__scripts.OnMouseUp(btn)
    btn.__scripts.OnLeave(btn)
    local after = boxOf(btn)
    check(("[" .. tag .. "] releasing the mouse puts the label back (nudge 0)"),
        after.dy == 0 and math.abs(after.bottom - rest.bottom) < 0.001, nums(after))
    return ih, h
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ================================================== EUI face (outlined)
    local WIDTHS = {
        { n = 1,   text = "FILL " .. DOT .. " 1" },
        { n = 8,   text = "FILL " .. DOT .. " 8" },
        { n = 26,  text = "FILL " .. DOT .. " 26" },
        { n = 120, text = "FILL " .. DOT .. " 120" },
    }
    local euiInk = {}
    for i, case in ipairs(WIDTHS) do
        local ns = world(files, case.n, true)
        local win = _G.QuartermasterFrame
        local btn = findButton(win, function(t) return t:find("^FILL") ~= nil end)
        check(("[EUI %d] the footer CTA is the primary control and it is live"):format(i),
            btn ~= nil and rawget(btn, "__primary") == true and btn:IsEnabled() == true)
        if btn then
            local ih = measureCase(("EUI %d"):format(case.n), btn, case.text)
            euiInk[i] = ih
            local size = select(2, btn.label:GetFont())
            check(("[EUI %d] the theme's 10.5px size fits this client (no step down)"):format(case.n),
                tonumber(size) == 10.5, tostring(size))
            check(("[EUI %d] the measured ink at the fitted size is unchanged by the width"):format(case.n),
                ih == 13, tostring(ih))
            -- the ghost beside it, for the hierarchy pin below
            if case.n == 120 then
                local ghost = findButton(win, function(t) return t == "REFRESH" end)
                check("[EUI] the REFRESH ghost is there (control for the hierarchy pin)", ghost ~= nil)
                if ghost then
                    local gs = select(2, ghost.label:GetFont())
                    check("[EUI] hierarchy: the CTA's size is above the ghost's",
                        tonumber(size) > tonumber(gs), ("cta=%s ghost=%s"):format(tostring(size), tostring(gs)))
                    check("[EUI] hierarchy: the CTA's ink is taller than the ghost's",
                        tonumber(btn.label:GetStringHeight()) > tonumber(ghost.label:GetStringHeight()),
                        ("cta=" .. tostring(btn.label:GetStringHeight()) .. " ghost=" .. tostring(ghost.label:GetStringHeight())))
                    check("[EUI] hierarchy: the CTA's box is taller than the ghost's",
                        tonumber(btn.label:GetHeight()) > (tonumber(ghost.label:GetHeight()) or 0),
                        ("cta=" .. tostring(btn.label:GetHeight()) .. " ghost=" .. tostring(ghost.label:GetHeight())))
                end
            end
        end
    end
    -- disabled: nothing to mail -> FILL MAIL, grey, still fitted
    do
        local ns = world(files, 0, true)
        local win = _G.QuartermasterFrame
        local btn = findButton(win, function(t) return t:find("^FILL") ~= nil end)
        check("[EUI disabled] the CTA is disabled with nothing to mail",
            btn ~= nil and btn:IsEnabled() == false)
        if btn then
            measureCase("EUI FILL MAIL", btn, "FILL MAIL")
            check("[EUI disabled] the disabled string keeps the theme's size",
                tonumber((select(2, btn.label:GetFont()))) == 10.5,
                tostring(select(2, btn.label:GetFont())))
        end
    end

    -- ================================================ fallback face (no EUI)
    for i, case in ipairs(WIDTHS) do
        local ns = world(files, case.n, false)
        local win = _G.QuartermasterFrame
        local btn = findButton(win, function(t) return t:find("^FILL") ~= nil end)
        check(("[plain %d] the footer CTA is the primary control and it is live"):format(i),
            btn ~= nil and rawget(btn, "__primary") == true and btn:IsEnabled() == true)
        if btn then
            measureCase(("plain %d"):format(case.n), btn, case.text)
            local face, size, flags = btn.label:GetFont()
            check(("[plain %d] the fallback face keeps the template's family and takes 10.5"):format(case.n),
                type(face) == "string" and face ~= "" and tonumber(size) == 10.5, tostring(face))
            check(("[plain %d] no outline flag without EUI, and the ink still fits"):format(case.n),
                (type(flags) ~= "string" or not flags:find("OUTLINE", 1, true))
                and tonumber(btn.label:GetStringHeight()) <= tonumber(btn.label:GetHeight()),
                tostring(flags))
            if case.n == 120 then
                local ghost = findButton(win, function(t) return t == "REFRESH" end)
                if ghost then
                    check("[plain] hierarchy: the CTA's size is above the ghost's",
                        tonumber(size) > tonumber((select(2, ghost.label:GetFont()))),
                        tostring(size) .. " / " .. tostring(select(2, ghost.label:GetFont())))
                end
            end
        end
    end
    do
        local ns = world(files, 0, false)
        local btn = findButton(_G.QuartermasterFrame, function(t) return t:find("^FILL") ~= nil end)
        if btn then measureCase("plain FILL MAIL", btn, "FILL MAIL") end
    end

    -- ======================================= the fit is measured, not assumed
    do
        local ns = world(files, 8, true)
        local btn = findButton(_G.QuartermasterFrame, function(t) return t:find("^FILL") ~= nil end)
        check("[fit] the CTA exists for the fit probe", btn ~= nil)
        if btn then
            local fs = btn.label
            local long = "FILL " .. DOT .. " AAAAAAAAAAAA"
            fs:SetText(long)                       -- 20 glyphs: wider than 118 at 10.5
            local at = ns.Main.FitLabel(fs, 10.5, 8)
            check("[fit] a string too wide for the label steps the size DOWN",
                tonumber(at) == 9.5, tostring(at))
            check("[fit] ...and the measured ink now fits the label box",
                tonumber(fs:GetStringWidth()) <= tonumber(fs:GetWidth())
                and tonumber(fs:GetStringHeight()) <= tonumber(fs:GetHeight()),
                ("w=%.1f/%.1f h=%s/%s"):format(fs:GetStringWidth(), fs:GetWidth(),
                    tostring(fs:GetStringHeight()), tostring(fs:GetHeight())))
            check("[fit] the step down preserved the face and the outline flag",
                select(1, fs:GetFont()) == "Fonts\\FAKE.TTF"
                and tostring(select(3, fs:GetFont())):find("OUTLINE", 1, true) ~= nil,
                tostring(select(1, fs:GetFont())) .. " / " .. tostring(select(3, fs:GetFont())))
            fs:SetText("FILL " .. DOT .. " 8")
            local back = ns.Main.FitLabel(fs, 10.5, 8)
            check("[fit] a short string goes back to the theme's size (no permanent shrink)",
                tonumber(back) == 10.5 and tonumber((select(2, fs:GetFont()))) == 10.5, tostring(back))
            -- the draw re-runs the fit for what it just wrote
            local painted = ns.Main.LayoutInfo()
            check("[fit] the draw's own string was fitted by the draw path",
                tostring(painted and painted.mailButton) == "FILL " .. DOT .. " 8",
                tostring(painted and painted.mailButton))
        end
    end

    -- ==================================================== the rest of the audit
    do
        local ns = world(files, 26, true)
        local win = _G.QuartermasterFrame
        local seen, bad, example = 0, 0, nil
        walk(win, function(w)
            local fs = rawget(w, "label")
            if type(fs) == "table" then
                seen = seen + 1
                local ih, h = tonumber(fs:GetStringHeight()) or 0, tonumber(fs:GetHeight()) or 0
                local iw, wd = tonumber(fs:GetStringWidth()) or 0, tonumber(fs:GetWidth()) or 0
                -- only a region that MEASURES can clip: a label with no box and
                -- no wrap is the client's own auto layout (the ghost, the bulk
                -- bar, the chips) and is left as it was.
                if h > 0 and wd > 0 and (ih > h or iw > wd) then
                    bad = bad + 1
                    example = example or ((fs:GetText() or "?") .. (" inkH=%s/%s"):format(ih, h))
                end
            end
        end)
        check("[audit] every label the window builds was inspected (positive control)", seen > 8, seen)
        check("[audit] no other label with an explicit box clips its ink", bad == 0, example)
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("ctafit failures: " .. failures) end
end

_G.RUN = run
