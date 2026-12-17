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
--   [unit]  Skin.PhysPx(n) at 0.5 / 0.64 / 0.75 / 1.0 / 1.25 -- the card's own
--           answers. 0.5 and 0.75 are QM-062: the player tried both at
--           3840x1600 before settling on 0.64, and the low end is where the
--           OUTLINE pixels dominate a small label (7 px physical is 14 UI px
--           at 0.5, plus one pixel above and below for the outline).
--   [EUI]   every CTA width x every scale: the label owns the button's inner
--           box, is justified MIDDLE, its ink is inside that box, the box stays
--           inside the button in fill / hover / press, and its size * uiScale
--           is a WHOLE number (the rasterisation rule)
--   [plain] the same without EllesmereUI (template face, QM's size)
--   [headroom] QM-062's own assertion, scale by scale: for every label that
--           states a physical size, the box reserves the line box AND the
--           outline pixels (box >= ceil(PhysPx(px)) + (outlined and 2 or 0))
--           and the measured ink fits inside what is left once the outline is
--           given back (ink <= box - (outlined and 2 or 0)); plus the case that
--           says WHICH scales catch a box authored at 1.0 scale
--   [fit]   the fit is MEASURED and every size it tries is one PHYSICAL pixel,
--           so a string too wide steps down to the next whole pixel, a short
--           one goes back to the top, and an oversized one stops at the floor
--   [scale] a UI_SCALE_CHANGED moves the live scale AND re-applies the sizes the
--           window already drew (the cvar is not read once and forgotten)
--   [audit] every label the window builds -- the GOLD page's chips included, no
--           skip list -- carries a physical-pixel size, its size * uiScale is
--           whole, none clips its ink, and every one of them carries the
--           outline headroom its own face and scale need
--   [gold]  retired with the GOLD tab (QM-176): the page and its 41 strings are gone.
--           sites build (the window walk only reaches `.label`) state their
--           sizes in physical pixels, their size * uiScale is whole, and the
--           labels that own an explicit box reserve the line box plus the
--           outline at every scale
--   [pages] QM-061 round 2: the SETTINGS (22 strings) and VENDOR (7) pages --
--           the ones the player also saw clipped -- state their sizes in
--           physical pixels, their size * uiScale is whole, and any box they own
--           holds its ink plus the outline
--   [routing] the re-size path goes THROUGH Skin.Font (a raw SetFont there would
--           skip the shadow read/restore a face swap needs), plus a stub that
--           models the client DROPPING a shadow on SetFont, so the regression is
--           observable at all
--   [rule]  the outline box rule as PRODUCTION answers it, per scale:
--           Skin.TextBox(outlined, 8) == ceil(PhysPx(8)) + PhysPx(2) and a plain
--           face gets the line box and no more -- the +2 used to be a coincidence
--           of the CTA's 30-unit padding and no mutant could drop it
--   [band]  QM-070 + QM-071, the rule the two footer controls live under: FILL
--           and REFRESH wear ONE button shape. Same face, same flags, same
--           physical size, same letterspacing (both 0), same ink (ghostInk),
--           same panelAlt ground, same 26 px height, same hover wash, both
--           labels on the button's vertical centre -- and the ONLY difference is
--           the border: the CTA's is the accent, at an alpha that is the state
--           (.75 idle / .90 hover / .65 press, control border when disabled),
--           the ghost's is C.borderControl and never moves. The suite also pins
--           what the player asked to REMOVE: no filled accent surface anywhere
--           behind the CTA. (QM-070 is why the FACE is pinned: the CTA used to
--           wear EUI's OUTLINE while the ghost beside it was plain -- 10 px of
--           ink next to 8 at the same stated 8 px.) A theme that publishes an
--           OUTLINE flag still cannot reach either label (the "ActionFont no
--           longer reads Skin.FontFlags" pin). The separator glyph is ONE
--           constant (`Main.DOT`), shared with the summary line and footer note.
--   [scan]  static: no font-size literal in src/ is a half pixel (a .5 size is
--           fractional at EVERY scale), and SetFont is called only at the two
--           conversion choke points (Skin's face swap, Main.FitLabel's step-down)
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
--- QM-071: TEXTURES are recorded too -- their draw layer and the colour they
--- were painted. The footer's whole design decision is now "the same button,
--- different border colour", and a suite cannot read that off geometry: it has
--- to see the four edges the accent is painted on and the ground behind them.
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
            -- QM-071: the ink the string wears, recorded -- "the two labels answer
            -- the same ink" is a colour claim, and one of the pins below is that
            -- the CTA's ink is NOT the accent's near-black any more.
            fs.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
            return fs
        end
        local ctex = w.CreateTexture
        w.CreateTexture = function(self, n, layer, tmpl)
            local t = ctex(self, n, layer, tmpl)
            rawset(t, "__layer", layer)
            -- Skin.Tint paints through SetVertexColor; a raw SetColorTexture is
            -- the other way a flat fill happens, so both land in `__vc`.
            t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            t.SetColorTexture = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            t.SetAlpha = function(s, a) rawset(s, "__alpha", a) end
            t.SetTexture = function(s, path) rawset(s, "__tex", path) end
            return t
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
---     the face the player reported, and (QM-070) the flag that used to make
---     the CTA heavier than its ghost. `euiFlags` swaps that flag, so a case can
---     demand the footer labels do NOT inherit it;
---   * no EUI: nothing registered, Skin keeps the template face.
---   * QM-061: C_CVar.GetCVar("uiScale") answers `scale` -- 16001 has no bare
---     GetCVar (wow_api_diff), so that is the reader the addon uses.
local function world(files, n, withEui, scale, euiFlags)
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
            GetFont = function() return "Fonts\\FAKE.TTF", euiFlags or "OUTLINE" end,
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
    OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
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

--- QM-071: the textures of `btn` on one draw layer ("BORDER" = the four
--- outline edges AddBorder answered, "BACKGROUND" = the ground behind it,
--- "HIGHLIGHT" = the hover wash).
local function texturesOn(btn, layer)
    local list = {}
    for _, kid in ipairs(kids(btn)) do
        if rawget(kid, "__kind") == "Texture" and rawget(kid, "__layer") == layer then
            list[#list + 1] = kid
        end
    end
    return list
end

local function sameCol(a, b)
    return type(a) == "table" and type(b) == "table"
        and near(a[1], b[1]) and near(a[2], b[2]) and near(a[3], b[3])
end

--- The ONE colour a draw layer is painted: nil when that layer has no textures,
--- or when the textures of it disagree (itself the bug -- the four edges of one
--- border must be one colour). Returns the colour and how many edges answered.
local function layerColour(btn, layer)
    local tex = texturesOn(btn, layer)
    if #tex == 0 then return nil, 0 end
    local first = rawget(tex[1], "__vc")
    if type(first) ~= "table" then return nil, #tex end
    for i = 2, #tex do
        local v = rawget(tex[i], "__vc")
        if type(v) ~= "table" or not near(v[4] or 1, first[4] or 1) or not sameCol(v, first) then
            return nil, #tex
        end
    end
    return first, #tex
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

--- QM-061 + QM-062: the five scales the suites must hold at. 0.64 is the
--- player's own (WTF/Config.wtf: 3840x1600, useUiScale 1); he also tried 0.5 and
--- 0.75 during the diagnosis, so those are pinned too -- at 0.5 a 7 px meta
--- label is 14 UI px and the +2 of outline is what decides between a glyph and
--- a fragment. 1.0 is a stock client; 1.25 is a scaled-up one. The rule must
--- hold at every one -- the sizes are divided by the live scale, never pinned to
--- one client.
local SCALES = { 0.5, 0.64, 0.75, 1.0, 1.25 }

--- The CTA's ink in the stub's metric model, per scale, DELIBERATELY re-pinned
--- for QM-070: ink = ceil(size) and NO outline, because the CTA's label wears
--- the band's plain flags now (EUI's OUTLINE was the defect: it added 2 px of
--- ink that the ghost never had). The label is 8 PHYSICAL px, so the UI-unit
--- size is 8 / scale:
---   0.5  -> 16.0 UI px -> ceil 16 = 16
---   0.64 -> 12.5 UI px -> ceil 13 = 13
---   0.75 -> 10.67 UI px -> ceil 11 = 11
---   1.0  ->  8.0 UI px -> ceil  8 =  8
---   1.25 ->  6.4 UI px -> ceil  7 =  7
local CTA_INK = { ["0.5"] = 16, ["0.64"] = 13, ["0.75"] = 11, ["1.0"] = 8, ["1.25"] = 7 }

--- A string length that does NOT fit at the top size and DOES at one physical
--- pixel below it, per scale (the stub's width model is
--- #text * (size * 0.55 + spacing) against the CTA's label width -- QM-071 made
--- that 132 - 12 = 120 UI units with NO letterspacing, where the filled CTA's
--- was 118 plus .06 em, so every count below was re-derived, not inherited).
--- Measure with a run, never by hand: one character either way silently turns
--- this block into "a string that fits already" and the step-down is untested.
local MID_CHARS = { ["0.5"] = 14, ["0.64"] = 18, ["0.75"] = 21, ["1.0"] = 28, ["1.25"] = 35 }

--- The one measurement block every case runs: the drawn text is the control,
--- then the box, the ink, the physical-pixel rule and the three states.
--- QM-071: the CTA is a 26 px ghost now -- same height, same box rule, no
--- letterspacing -- so the box it owns is 26 - 2 * the footer padding (24) and
--- the em-derived spacing check is replaced by "there is none".
local function measureCase(tag, btn, expectedText, S)
    local fs = btn.label
    local text = fs:GetText() or ""
    check((("[%s] the CTA draws %q (the fixture really reached this width)"):format(tag, expectedText)),
        text == expectedText, text)
    local h, w = tonumber(fs:GetHeight()) or 0, tonumber(fs:GetWidth()) or 0
    check((("[%s] the label owns the button's inner box (24 of 26, px=1)"):format(tag)),
        h == 24 and (tonumber(btn:GetHeight()) or 0) == 26, ("h=%s btn=%s"):format(h, tostring(btn:GetHeight())))
    check((("[%s] the label is vertically justified MIDDLE"):format(tag)),
        rawget(fs, "__justifyV") == "MIDDLE", tostring(rawget(fs, "__justifyV")))
    -- QM-061: the size is PHYSICAL pixels / live scale, and the product the
    -- client rasterises at is a whole pixel.
    local size = tonumber((select(2, fs:GetFont()))) or 0
    check((("[%s] the label's size * uiScale is a WHOLE pixel"):format(tag)),
        whole(size * S), ("size=%s x %s = %s"):format(tostring(size), tostring(S), tostring(size * S)))
    check((("[%s] ...and it is the CTA rule's 8 physical px"):format(tag)),
        near(size * S, 8), tostring(size * S))
    -- QM-071: the band states NO letterspacing. Both labels are built by the
    -- same helper and both call SetSpacing(0), so the value is present and 0 --
    -- not absent (an absent value would let the theme's default back in).
    check((("[%s] the label carries no letterspacing (QM-071: 0, stated)"):format(tag)),
        rawget(fs, "__spacing") ~= nil and near(tonumber(rawget(fs, "__spacing")), 0),
        tostring(rawget(fs, "__spacing")))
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

--- QM-062: the OUTLINE headroom, as one rule over a label the window really
--- built. A label states its size in PHYSICAL pixels (`__qmPx`, Skin.TextPx);
--- the client lays that out as a line box of ceil(px / uiScale) UI units and
--- draws an OUTLINED face one pixel above and below it. So the box the label
--- owns must reserve BOTH, and the ink the label measures must fit inside what
--- is left once the outline pixels are given back:
---
---     box height      >= ceil(PhysPx(px)) + (outlined and 2 or 0)
---     GetStringHeight <= box height     - (outlined and 2 or 0)
---
--- The second half is the one a bare `ink <= box` misses: a box that is exactly
--- the ink has no room for the outline, and the bottom row of the glyph is what
--- goes. At 0.5 a 7 px meta label is 14 UI px of line box plus 2 of outline -- 16
--- units of box where a 1.0-scale client needed 9, which is why the low scales
--- are in SCALES at all.
---
--- Returns a report table, or nil when the label states no physical size (a
--- template-sized string -- the GOLD page was the last one, until QM-063 --
--- is counted by the caller, never silently skipped here).
local function headroom(fs, S)
    local px = tonumber(rawget(fs, "__qmPx"))
    if not px or px <= 0 then return nil end
    local okFace, face, size, flags = pcall(fs.GetFont, fs)
    size = okFace and (tonumber(size) or 0) or 0
    local outlined = type(flags) == "string" and flags:find("OUTLINE", 1, true) ~= nil
    local head = outlined and 2 or 0
    -- ceil() of the physical rule: 8 / 0.64 is 12.5 -> a 13 UI px line box. The
    -- epsilon keeps an exact integer (8 / 0.5) from rounding up on float noise.
    local line = math.ceil(px / S - 1e-9)
    local box = tonumber(fs:GetHeight()) or 0
    local ink = tonumber(fs:GetStringHeight()) or 0
    return {
        px = px, head = head, outlined = outlined, line = line,
        box = box, ink = ink, size = size,
        -- the label is still wearing the size it states (a fitted-down string is
        -- the [fit] block's business, not this rule's)
        atStated = size > 0 and whole(size * S) and near(size * S, px),
        boxOk = box >= line + head,
        inkOk = box > 0 and ink <= box - head,
        -- the ink the suite MEASURED carries the outline the face draws: a model
        -- that dropped the +2 would otherwise certify every box as fitting.
        inkRule = ink == math.ceil(size) + head,
    }
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ================================================ [unit] the scale itself
    -- The card's own answers: 8 physical px is 16 UI units at the player's 0.5,
    -- 12.5 at his 0.64, 10.67 at the 0.75 he also tried, 8 at a stock client,
    -- 6.4 at 1.25.
    local UNIT = { ["0.5"] = 16, ["0.64"] = 12.5, ["0.75"] = 10.666666666667, ["1.0"] = 8, ["1.25"] = 6.4 }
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
                        -- 8 physical px label size. QM-070: and that is the END
                        -- of the type difference -- the hierarchy is the accent
                        -- FILL, not a heavier string (the CTA used to carry
                        -- EUI's outline, 2 px of ink the ghost never had).
                        check(("[EUI %s] the CTA and the ghost share the 8 physical px label size"):format(tag),
                            near(gs, 8 / S) and near(size, 8 / S),
                            ("cta=%s ghost=%s"):format(tostring(size), tostring(gs)))
                        check(("[EUI %s] one text rule per band: the CTA's ink is the ghost's ink"):format(tag),
                            tonumber(btn.label:GetStringHeight()) == tonumber(ghost.label:GetStringHeight()),
                            ("cta=" .. tostring(btn.label:GetStringHeight()) .. " ghost="
                                .. tostring(ghost.label:GetStringHeight())))
                        check(("[EUI %s] one shape per band: the CTA's label box is the ghost's (a taller CTA box is the old defect)"):format(tag),
                            tonumber(btn.label:GetHeight()) == tonumber(ghost.label:GetHeight()),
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
                        check(("[plain %s] one shape per band: the CTA's label box is the ghost's"):format(tag),
                            tonumber(btn.label:GetHeight()) == tonumber(ghost.label:GetHeight()),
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

    -- ============================ [headroom] the OUTLINE pixels a label needs
    -- QM-062's own assertion, at every scale, on the window the addon really
    -- builds. QM-070 moved it off the CTA: the CTA no longer wears an outline
    -- (that was the defect), so what this block now pins on the REAL window is
    -- that both footer labels are plain and reserve nothing they do not draw --
    -- while the outline rule itself stays pinned on a synthetic outlined string
    -- in [rule] below, where an outlined band would still need it.
    for _, S in ipairs(SCALES) do
        local tag = tostring(S)
        local ns = world(files, 26, true, S)
        local win = _G.FacteurFrame
        local btn = findButton(win, function(t) return t:find("^FILL") ~= nil end)
        check((("[headroom %s] the CTA label states its 8 physical px"):format(tag)),
            btn ~= nil and tonumber(rawget(btn.label, "__qmPx")) == 8,
            btn and tostring(rawget(btn.label, "__qmPx")))
        if btn then
            local r = headroom(btn.label, S)
            check((("[headroom %s] the CTA wears the band's PLAIN face (no outline only it paid for)"):format(tag)),
                r ~= nil and r.outlined == false and r.head == 0, r and tostring(r.outlined))
            check((("[headroom %s] the CTA box >= ceil(PhysPx(8)) = %d (the line box, no +2)"):format(tag, r and r.line or 0)),
                r ~= nil and r.boxOk,
                r and ("box=%s need=%s"):format(tostring(r.box), tostring(r.line)))
            check((("[headroom %s] ...and its ink <= the box (nothing to give back)"):format(tag)),
                r ~= nil and r.inkOk,
                r and ("ink=%s box=%s"):format(tostring(r.ink), tostring(r.box)))
            check((("[headroom %s] the ink the suite measured carries no outline (the model matches the face)"):format(tag)),
                r ~= nil and r.inkRule,
                r and ("ink=%s ceil(size)=%s"):format(tostring(r.ink), tostring(math.ceil(r.size))))
        end
        -- The control: a plain 7 px meta label of the SAME window at the SAME
        -- scale. It reserves a line box and nothing more, so if the rule were
        -- "always +2" this is the check that would say so.
        local plain
        walk(win, function(w)
            if not plain and type(rawget(w, "label")) == "table" then
                local r = headroom(w.label, S)
                if r and r.px == 7 and not r.outlined then plain = r end
            end
        end)
        check((("[headroom %s] a plain 7 px meta label needs 0 outline px (control)"):format(tag)),
            plain ~= nil and plain.head == 0 and plain.boxOk and plain.inkOk,
            plain and ("px=%s box=%s ink=%s"):format(tostring(plain.px), tostring(plain.box), tostring(plain.ink)))
    end

    -- ================= [headroom] WHICH scales catch a box authored at 1.0 scale
    -- The card asked for the scales that catch a lost headroom, so the suite
    -- models the case instead of asserting it in prose: a label whose box is
    -- exactly the ink a 1.0-scale client needed (8 physical px -> ceil(8) + 2 =
    -- 10 UI px). At 1.0 and above that box is still enough; below it the scale
    -- made the line box taller than the box, so 0.5 / 0.64 / 0.75 must reject it.
    -- That is the "it may pass at 1.0" in the card, made permanent.
    do
        local REJECT = { ["0.5"] = true, ["0.64"] = true, ["0.75"] = true }
        for _, S in ipairs(SCALES) do
            local tag = tostring(S)
            local size = 8 / S
            local line, head = math.ceil(size - 1e-9), 2
            local short = {
                __qmPx = 8,
                GetFont = function() return "Fonts\\FAKE.TTF", size, "OUTLINE" end,
                GetHeight = function() return 10 end,                    -- authored at 1.0
                GetStringHeight = function() return line + head end,
            }
            local r = headroom(short, S)
            check((("[headroom %s] a 10 UI px box authored at 1.0 is %s"):format(tag,
                REJECT[tag] and "TOO SHORT at this scale" or "still enough at this scale")),
                r ~= nil and r.boxOk == (not REJECT[tag]),
                r and ("box=%s need=%s"):format(tostring(r.box), tostring(r.line + r.head)))
            -- The two halves together: the box has to hold the ink (line + 2)
            -- AND still leave the outline's own width free, so 2 * head above the
            -- line box. That is what a label authored with real slack has -- the
            -- real CTA clears it by 12 px at 0.5 (box 30, need 18).
            local fitted = {
                __qmPx = 8,
                GetFont = function() return "Fonts\\FAKE.TTF", size, "OUTLINE" end,
                GetHeight = function() return line + 2 * head end,       -- the scale's own
                GetStringHeight = function() return line + head end,
            }
            local ok = headroom(fitted, S)
            check((("[headroom %s] ...and the same label given the scale's headroom passes"):format(tag)),
                ok ~= nil and ok.boxOk and ok.inkOk and ok.inkRule,
                ok and ("box=%s ink=%s need=%s"):format(tostring(ok.box), tostring(ok.ink), tostring(line + 2 * head)))
        end
        -- The second half of the rule has to be able to say NO on its own: a box
        -- that is exactly the ink keeps the outline outside the box.
        local tight = {
            __qmPx = 7,
            GetFont = function() return "Fonts\\FAKE.TTF", 9, "OUTLINE" end,
            GetHeight = function() return 11 end,                        -- ink = 9 + 2 = 11
            GetStringHeight = function() return 11 end,
        }
        local t = headroom(tight, 1.0)
        check("[headroom] a box that is exactly the ink is rejected (the outline has no room)",
            t ~= nil and t.boxOk == true and t.inkOk == false,
            t and ("box=%s ink=%s head=%d"):format(tostring(t.box), tostring(t.ink), t.head))
    end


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
            check((("[fit %s] the step down preserved the face and the string's own (plain) flags"):format(tag)),
                select(1, fs:GetFont()) == "Fonts\\FAKE.TTF"
                and tostring(select(3, fs:GetFont())) == "",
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
        -- QM-063: the GOLD page used to be EXCLUDED here (QM-060 owned its file
        -- while QM-061 converted the rest of the window, so its labels were
        -- counted as `foreign` and the pass condition read `converted == seen -
        -- skipped`). It states its sizes in physical pixels now, so its labels
        -- are counted like every other one: `converted == seen`, and there is no
        -- skip list left for a later card to inherit.
        -- QM-176: the GOLD page retired; its chip labels are gone with it and
        -- `seen` below is the surviving window only.
        local seen, converted, fractional, clipped = 0, 0, 0, 0
        local badPx, badInk
        local headChecked, badBox, badInkFit, badModel = 0, 0, 0, 0
        local badHead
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
                local px = tonumber(rawget(fs, "__qmPx"))
                if px then converted = converted + 1 end
                local size = tonumber((select(2, fs:GetFont()))) or 0
                if not whole(size * S) then
                    fractional = fractional + 1
                    badPx = badPx or ((fs:GetText() or "?") .. (" size=%s px=%s")
                        :format(tostring(size), tostring(size * S)))
                end
                local ih, h = tonumber(fs:GetStringHeight()) or 0, tonumber(fs:GetHeight()) or 0
                if h > 0 and ih > h then
                    clipped = clipped + 1
                    badInk = badInk or ((fs:GetText() or "?") .. (" inkH=%s/%s"):format(ih, h))
                end
                -- QM-062: the same label, against the outline headroom its own
                -- face and this scale need. `h > ih` alone accepts a box that is
                -- exactly the ink, which is one outline pixel short of a glyph.
                local hr = headroom(fs, S)
                if hr and hr.atStated then
                    headChecked = headChecked + 1
                    badHead = badHead or (("%q px=%s size=%s box=%s ink=%s head=%d")
                        :format(fs:GetText() or "?", tostring(hr.px), tostring(hr.size),
                            tostring(hr.box), tostring(hr.ink), hr.head))
                    if not hr.boxOk then badBox = badBox + 1 end
                    if not hr.inkOk then badInkFit = badInkFit + 1 end
                    if not hr.inkRule then badModel = badModel + 1 end
                end
            end
        end)
        check(("[audit %s] every label the window builds was inspected (positive control)"):format(tag),
            seen > 8, seen)
        check((("[audit %s] every label the window builds states its size in PHYSICAL pixels"):format(tag)),
            converted == seen and converted > 8,
            ("%d of %d"):format(converted, seen))
        check(("[audit %s] every converted label's size * uiScale is a whole pixel"):format(tag),
            fractional == 0, badPx)
        check((("[audit %s] no label with an explicit box clips its ink"):format(tag)),
            clipped == 0, badInk)
        -- QM-062: the same walk, with the outline headroom in the rule.
        check((("[audit %s] every label with a stated physical size got the headroom rule (positive control)"):format(tag)),
            headChecked > 40, headChecked)
        check((("[audit %s] every box >= ceil(PhysPx(px)) + (outlined and 2 or 0)"):format(tag)),
            badBox == 0, ("%d short :: %s"):format(badBox, tostring(badHead)))
        check((("[audit %s] every ink <= box - (outlined and 2 or 0)"):format(tag)),
            badInkFit == 0, ("%d short :: %s"):format(badInkFit, tostring(badHead)))
        check((("[audit %s] the ink measured on every label carries the outline (the +2 is in the model)"):format(tag)),
            badModel == 0, ("%d off :: %s"):format(badModel, tostring(badHead)))
    end

    -- QM-176: the [gold] page-tree block (QM-063's 41 strings) retired with the
    -- GOLD page itself -- there is no page to walk.

    -- ===================== [pages] the two pages the player reported clipping on
    -- SETTINGS (22 strings) and VENDOR (7) handed their Blizzard template size
    -- (10 / 12 UI px) straight to SetFont: 6.4 and 7.68 DEVICE px at the
    -- player's 0.64 -- fractional, so the client dropped the bottom row. Both now
    -- state their size in PHYSICAL pixels through the page's own FS() wrapper, so
    -- the same rules are walked here. A page string usually owns no explicit box
    -- (the client sizes it from its text), so the headroom rule is applied only
    -- where a box exists, and the count of those is reported rather than assumed.
    for _, S in ipairs(SCALES) do
        local tag = tostring(S)
        local ns = world(files, 8, true, S)
        local okS = pcall(ns.Tabs.Select, "settings")
        -- The panel is built by the client's own MERCHANT_SHOW, not by an entry
        -- point we can call: fire the event the vendor boot frame listens for.
        local okV = pcall(fireEvent, "MERCHANT_SHOW")
        local sPage = rawget(_G, "FacteurSettings")
        local vPage = rawget(_G, "FacteurVendorPanel")
        check((("[pages %s] both pages build"):format(tag)),
            okS and okV and type(sPage) == "table" and type(vPage) == "table",
            ("settings=%s vendor=%s"):format(tostring(okS), tostring(okV)))
        local seen, stated, frac, boxed = 0, 0, 0, 0
        local headBad, inkBad, badPx, badStated = 0, 0, nil, nil
        local function auditPage(root, name)
            if type(root) ~= "table" then return end
            walk(root, function(w)
                if rawget(w, "__kind") ~= "FontString" then return end
                if type(w.GetFont) ~= "function" then return end
                local okF, face, size = pcall(w.GetFont, w)
                if not okF or type(face) ~= "string" or face == "" then return end
                seen = seen + 1
                size = tonumber(size) or 0
                local px = tonumber(rawget(w, "__qmPx"))
                if px then stated = stated + 1 else
                    badStated = badStated or ("%s %q size=%s"):format(name, tostring(w:GetText()), tostring(size))
                end
                if not whole(size * S) then
                    frac = frac + 1
                    badPx = badPx or ("%s %q size=%s -> %s device px"):format(name,
                        tostring(w:GetText()), tostring(size), tostring(size * S))
                end
                local hr = headroom(w, S)
                if hr and (tonumber(w:GetHeight()) or 0) > 0 then
                    boxed = boxed + 1
                    if not hr.boxOk then headBad = headBad + 1 end
                    if not hr.inkOk then inkBad = inkBad + 1 end
                end
            end)
        end
        auditPage(sPage, "settings")
        auditPage(vPage, "vendor")
        out(("[pages %s] settings+vendor: %d strings, %d state a physical size, %d own a box")
            :format(tag, seen, stated, boxed))
        check((("[pages %s] both pages build labels (positive control)"):format(tag)), seen >= 20, seen)
        check((("[pages %s] every page string states its size in PHYSICAL pixels"):format(tag)),
            stated == seen, ("%d of %d :: %s"):format(stated, seen, tostring(badStated)))
        check((("[pages %s] every page string's size * uiScale is a whole pixel"):format(tag)),
            frac == 0, tostring(badPx))
        check((("[pages %s] every page box that exists holds its ink plus the outline"):format(tag)),
            headBad == 0 and inkBad == 0,
            ("%d short box, %d short ink of %d boxed"):format(headBad, inkBad, boxed))
    end

    -- ============================ [routing] Skin.TextPx must go through Skin.Font
    -- A raw SetFont in the re-size path would skip the shadow read/restore that
    -- Skin.Font exists for (a face swap can drop a template's shadow and this
    -- text sits on a near-black ground). Wrap the field and count the calls: the
    -- re-size has to arrive through it.
    for _, S in ipairs(SCALES) do
        local tag = tostring(S)
        local ns = world(files, 8, true, S)
        local btn = findButton(_G.FacteurFrame, function(t) return t:find("^FILL") ~= nil end)
        check((("[routing %s] the probe label exists"):format(tag)), btn ~= nil)
        if btn then
            local real = ns.Skin.Font
            local calls = 0
            ns.Skin.Font = function(fs, size, flags)
                calls = calls + 1
                return real(fs, size, flags)
            end
            ns.Skin.TextPx(btn.label, 9)
            ns.Skin.Font = real
            check((("[routing %s] Skin.TextPx re-sizes THROUGH Skin.Font"):format(tag)),
                calls >= 1, calls)
            check((("[routing %s] ...and leaves the physical 9 on the string"):format(tag)),
                near((select(2, btn.label:GetFont())), 9 / S), tostring((select(2, btn.label:GetFont()))))
        end
    end

    -- ...and the round trip a stub can finally see: model the client DROPPING a
    -- string's shadow on SetFont, give the label one, re-size it, and demand the
    -- shadow came back. Before this model existed nothing in the harness could
    -- observe the regression at all.
    do
        local ns = world(files, 8, true, 0.64)
        local btn = findButton(_G.FacteurFrame, function(t) return t:find("^FILL") ~= nil end)
        check("[shadow] the probe label exists", btn ~= nil)
        if btn then
            local fs = btn.label
            rawset(fs, "SetFont", function(self, p, sz, fl)
                rawset(self, "__font", { p, tonumber(sz) or 12, fl or "" })
                rawset(self, "__shadow", nil)          -- the client: a swap drops it
            end)
            rawset(fs, "GetShadowColor", function() return 0, 0, 0, 1 end)
            rawset(fs, "GetShadowOffset", function() return 1, -1 end)
            rawset(fs, "SetShadowColor", function(self, r, g, b, a)
                local s = rawget(self, "__shadow") or {}
                rawset(self, "__shadow", { r, g, b, a, s[5], s[6] })
            end)
            rawset(fs, "SetShadowOffset", function(self, x, y)
                local s = rawget(self, "__shadow") or {}
                rawset(self, "__shadow", { s[1], s[2], s[3], s[4], x, y })
            end)
            rawset(fs, "__shadow", { 0, 0, 0, 1, 1, -1 })
            ns.Skin.TextPx(fs, 8)
            local sh = rawget(fs, "__shadow")
            check("[shadow] a re-size keeps the string's shadow (Skin.Font, not a raw SetFont)",
                type(sh) == "table" and sh[5] == 1 and sh[6] == -1,
                sh and ("offset=%s,%s"):format(tostring(sh[5]), tostring(sh[6])) or "shadow lost")
            check("[shadow] ...and the string was really re-sized",
                near((select(2, fs:GetFont())), 8 / 0.64), tostring((select(2, fs:GetFont()))))
        end
    end

    -- ================== [rule] the SIZE fallback is a whole pixel too (QM-252)
    -- QM-061's rule ("no size literal is a half pixel") was pinned only by the
    -- static scan below, so a `12.5` in Skin.Font's own fallback was invisible to
    -- every fixture: the scan caught it, no runtime behaviour did. Drive the
    -- fallback the way the client does -- a string whose GetFont answers no size,
    -- so Skin.Font has nothing to read and must use its own literal -- and demand
    -- the number that reaches SetFont is WHOLE. A .5 there is Polestar's bug:
    -- fractional at EVERY uiScale, so no scale can round it away.
    do
        local ns = world(files, 8, true, 0.64)
        local fs = { GetFont = function() return "Fonts\\FAKE.TTF", nil, nil end }
        rawset(fs, "SetFont", function(self, p, sz, fl)
            rawset(self, "__font", { p, tonumber(sz), fl })
        end)
        ns.Skin.Font(fs, nil, nil)
        local rec = rawget(fs, "__font")
        local got = rec and rec[2]
        check("[rule] Skin.Font's size fallback is a WHOLE physical pixel (never a .5 literal)",
            tonumber(got) ~= nil and tonumber(got) == math.floor(tonumber(got)),
            tostring(got))
    end

    -- ================== [rule] the OUTLINE box rule as PRODUCTION answers it
    -- Round 2: the +2 used to be a coincidence of the CTA's 30-unit box, which
    -- is why no mutant could "drop" it. It is now Skin.TextBox, and this pins its
    -- arithmetic per scale AND per face -- on a SYNTHETIC pair of strings since
    -- QM-070, because the real footer is plain on both sides now: an OUTLINED
    -- string needs ceil(PhysPx(px)) + PhysPx(2) UI units, a plain one exactly
    -- the line box. A band that ever wants the outline must still get this right
    -- on BOTH of its labels, so the rule is pinned independently of who wears it.
    for _, S in ipairs(SCALES) do
        local tag = tostring(S)
        local ns = world(files, 8, true, S)
        local btn = findButton(_G.FacteurFrame, function(t) return t:find("^FILL") ~= nil end)
        local ghost = findButton(_G.FacteurFrame, function(t) return t == "REFRESH" end)
        local line = math.ceil(8 / S - 1e-9)
        local want = line + 2 / S
        local outlinedFs = { GetFont = function() return "Fonts\\FAKE.TTF", 8 / S, "OUTLINE" end }
        local plainFs = { GetFont = function() return "Fonts\\FAKE.TTF", 8 / S, "" end }
        check((("[rule %s] Skin.TextBox(an outlined string, 8) is ceil(PhysPx(8)) + PhysPx(2) = %s"):format(tag, want)),
            near(ns.Skin.TextBox(outlinedFs, 8), want), tostring(ns.Skin.TextBox(outlinedFs, 8)))
        check((("[rule %s] ...an outlined string is genuinely asked for the +2"):format(tag)),
            ns.Skin.Outlined(outlinedFs) == true, tostring(ns.Skin.Outlined(outlinedFs)))
        check((("[rule %s] a PLAIN string's box is the line box and no more"):format(tag)),
            near(ns.Skin.TextBox(plainFs, 8), line), tostring(ns.Skin.TextBox(plainFs, 8)))
        -- QM-070: the real footer's two labels are PLAIN, so neither pays a
        -- per-button outline reserve -- the old "the CTA is the outlined one"
        -- pin was the defect written down as a rule.
        check((("[rule %s] the footer CTA's own box rule is the PLAIN line box (no per-button outline)"):format(tag)),
            btn ~= nil and near(ns.Skin.TextBox(btn.label, 8), line),
            btn and tostring(ns.Skin.TextBox(btn.label, 8)))
        check((("[rule %s] ...and so is the ghost's (one rule, two labels)"):format(tag)),
            ghost ~= nil and near(ns.Skin.TextBox(ghost.label, 8), line),
            ghost and tostring(ns.Skin.TextBox(ghost.label, 8)))
        check((("[rule %s] the CTA's own box clears the rule it states"):format(tag)),
            btn ~= nil and (tonumber(btn.label:GetHeight()) or 0) >= ns.Skin.TextBox(btn.label, 8),
            btn and ("box=%s need=%s"):format(tostring(btn.label:GetHeight()), tostring(ns.Skin.TextBox(btn.label, 8))))
    end

    -- ================================================ [band] QM-071 band parity
    -- QM-070's rule, one round further. The player, twice: "the CTA still looks
    -- weird" -- and then the decision: "Just make the FILL button like the
    -- refresh button but with the border color accented."
    --
    -- So the footer has ONE button shape: same ground, same 26 px height, same
    -- hover wash, same face / flags / physical size / spacing / ink -- and the
    -- primary is signalled by ONE thing: its border is C.accent, at an alpha
    -- that IS the state, while the ghost's border is C.borderControl and never
    -- moves. This block pins all of that, and it pins the thing the player asked
    -- to REMOVE: no filled accent surface anywhere behind the CTA.
    --
    -- QM-070's rule survives, stricter: inside a band, neighbouring controls may
    -- not differ in text SIZE, FACE or FLAGS -- and now not in SPACING either.
    local BAND_SCALES = { 0.5, 0.64, 0.75, 1.0 }
    local ASKIN = world(files, 0, true, 1.0)      -- tokens, read once
    local ACC, CTRL = ASKIN.Skin.T.accent, ASKIN.Skin.T.borderControl
    local ACT = ASKIN.Skin.ACTION
    local PANEL_ALT, WASH = ASKIN.Skin.T.panelAlt, ASKIN.Skin.T.hover

    --- Where a control's VERTICAL CENTRE sits, read from the anchor chain AS
    --- WRITTEN (QM-069's rule: the anchor's point decides whether the offset is
    --- a top edge, a bottom edge or a centre). Only the footer band's own idiom
    --- is understood -- CENTER / LEFT / RIGHT chains that bottom out at the
    --- footer -- and anything else answers nil, so a case fails by name instead
    --- of measuring a number the test invented.
    local function centreY(w, root, depth)
        depth = depth or 0
        if depth > 6 or type(w) ~= "table" then return nil end
        if w == root then return 0 end
        local pts = rawget(w, "__pts") or {}
        local p = pts[#pts]
        if type(p) ~= "table" then return nil end
        local point, rel = p[1], p[2]
        if point ~= "LEFT" and point ~= "RIGHT" and point ~= "CENTER" then return nil end
        local up = centreY(rel, root, depth + 1)
        if up == nil then return nil end
        return up + (tonumber(p[5]) or 0)
    end

    --- The ink box (line box + whatever outline reserve the string owns) inside
    --- its own button, with the footer's one-pixel padding: the stub has no
    --- PixelUtil, so Pixel() answered 1 when the window was built.
    local function boxFits(b)
        local px = 1
        local box = tonumber(b.label:GetHeight()) or 0
        local h = tonumber(b:GetHeight()) or 0
        return box > 0 and h > 0 and box <= h - 2 * px, box, h
    end

    --- The border colour of a button, or nil + an edge count when its four edges
    --- disagree (four edges of one outline must be one colour).
    local function borderOf(b)
        return layerColour(b, "BORDER")
    end

    for _, S in ipairs(BAND_SCALES) do
        local tag = tostring(S)
        local ns = world(files, 7, true, S)
        local win = _G.FacteurFrame
        local cta = findButton(win, function(t) return t:find("^FILL") ~= nil end)
        local ghost = findButton(win, function(t) return t == "REFRESH" end)
        check(("[band %s] both footer controls exist"):format(tag), cta ~= nil and ghost ~= nil)
        if cta and ghost then
            local cf, cs, cflags = cta.label:GetFont()
            local gf, gs, gflags = ghost.label:GetFont()
            local cpx = tonumber(rawget(cta.label, "__qmPx"))
            local gpx = tonumber(rawget(ghost.label, "__qmPx"))

            -- 1. PARITY, now complete: same face, flags, physical size, spacing
            -- and ink. These five ARE the text rule of the band.
            check(("[band %s] FILL and REFRESH wear the SAME face"):format(tag),
                type(cf) == "string" and cf ~= "" and cf == gf,
                ("cta=%s ghost=%s"):format(tostring(cf), tostring(gf)))
            check(("[band %s] ...the SAME flags (the outline belongs to the string, not to the CTA)"):format(tag),
                tostring(cflags) == tostring(gflags),
                ("cta=%q ghost=%q"):format(tostring(cflags), tostring(gflags)))
            check(("[band %s] ...and the SAME stated physical size (__qmPx)"):format(tag),
                cpx ~= nil and cpx == gpx, ("cta=%s ghost=%s"):format(tostring(cpx), tostring(gpx)))
            check(("[band %s] ...which is what SetFont was handed too (one rule, two numbers)"):format(tag),
                near(cs, gs) and whole(cs * S), ("cta=%s ghost=%s"):format(tostring(cs), tostring(gs)))
            check(("[band %s] ...the SAME letterspacing -- QM-071 retired the CTA's .06 em (both 0)"):format(tag),
                rawget(cta.label, "__spacing") ~= nil and rawget(ghost.label, "__spacing") ~= nil
                and near(tonumber(rawget(cta.label, "__spacing")), 0)
                and near(tonumber(rawget(ghost.label, "__spacing")), 0),
                ("cta=%s ghost=%s"):format(tostring(rawget(cta.label, "__spacing")),
                    tostring(rawget(ghost.label, "__spacing"))))
            local cinc, ginc = rawget(cta.label, "__tc"), rawget(ghost.label, "__tc")
            check(("[band %s] ...and the same ink colour (ghostInk, not the accent's onAccent)"):format(tag),
                sameCol(cinc, ginc) and cinc ~= nil
                and near(cinc[4], ACT.ghostInk) and near(ginc[4], ACT.ghostInk),
                ("cta=%s ghost=%s"):format(cinc and tostring(cinc[4]), ginc and tostring(ginc[4])))
            check(("[band %s] the CTA's ink is NOT the accent's near-black (that died with the fill)"):format(tag),
                cinc ~= nil and not (cinc[1] < 0.13 and cinc[2] < 0.13 and cinc[3] < 0.13),
                cinc and ("%s,%s,%s"):format(cinc[1], cinc[2], cinc[3]))

            -- 2. THE ONLY DIFFERENCE IS THE BORDER COLOUR.
            local cbc, cn = borderOf(cta)
            local gbc, gn = borderOf(ghost)
            check(("[band %s] the CTA's border is C.accent at ACT.fill (.75) -- four edges, one colour"):format(tag),
                cbc ~= nil and cn == 4 and sameCol(cbc, ACC) and near(cbc[4] or 1, ACT.fill),
                ("n=%s col=%s"):format(tostring(cn),
                    cbc and ("%s,%s,%s @%s"):format(cbc[1], cbc[2], cbc[3], cbc[4]) or "nil"))
            check(("[band %s] the REFRESH border is C.borderControl -- four edges, one colour"):format(tag),
                gbc ~= nil and gn == 4 and sameCol(gbc, CTRL) and near(gbc[4] or 1, CTRL[4]),
                ("n=%s col=%s"):format(tostring(gn),
                    gbc and ("%s,%s,%s @%s"):format(gbc[1], gbc[2], gbc[3], gbc[4]) or "nil"))
            check(("[band %s] ...so the border COLOUR is the only difference between them"):format(tag),
                cbc ~= nil and gbc ~= nil and sameCol(cbc, ACC) and sameCol(gbc, CTRL),
                ("cta=%s ghost=%s"):format(tostring(cbc and cbc[1]), tostring(gbc and gbc[1])))

            -- 3. ONE SHAPE: both 26 high, same ground, label centres within 1 px.
            check(("[band %s] the CTA is 132x26 and the ghost 92x26 (one height, no taller CTA)"):format(tag),
                near(cta:GetWidth(), 132) and near(cta:GetHeight(), 26)
                and near(ghost:GetWidth(), 92) and near(ghost:GetHeight(), 26),
                ("cta=%sx%s ghost=%sx%s"):format(tostring(cta:GetWidth()), tostring(cta:GetHeight()),
                    tostring(ghost:GetWidth()), tostring(ghost:GetHeight())))
            local cbg, cbn = layerColour(cta, "BACKGROUND")
            local gbg, gbn = layerColour(ghost, "BACKGROUND")
            check(("[band %s] both buttons stand on the SAME ground (one panelAlt fill)"):format(tag),
                cbg ~= nil and gbg ~= nil and cbn == 1 and gbn == 1
                and sameCol(cbg, PANEL_ALT) and sameCol(cbg, gbg),
                ("cta=%s ghost=%s"):format(tostring(cbg and cbg[1]), tostring(gbg and gbg[1])))

            local cOk, cBox, cH = boxFits(cta)
            local gOk, gBox, gH = boxFits(ghost)
            check(("[band %s] the CTA's label box fits its button (%.2f <= %s - 2)"):format(tag, cBox, tostring(cH)),
                cOk, ("box=%s h=%s"):format(tostring(cBox), tostring(cH)))
            check(("[band %s] the ghost's label box fits its button (%.2f <= %s - 2)"):format(tag, gBox, tostring(gH)),
                gOk, ("box=%s h=%s"):format(tostring(gBox), tostring(gH)))

            local band = rawget(cta, "__parent")     -- the footer frame both buttons hang off
            local cIdle = centreY(cta.label, band, 0)
            local gIdle = centreY(ghost.label, band, 0)
            check(("[band %s] the CTA's label sits on its button's vertical centre"):format(tag),
                cIdle ~= nil and near(cIdle, centreY(cta, band, 0)), ("label=%s btn=%s")
                :format(tostring(cIdle), tostring(centreY(cta, band, 0))))
            check(("[band %s] the ghost's label sits on its button's vertical centre"):format(tag),
                gIdle ~= nil and near(gIdle, centreY(ghost, band, 0)), ("label=%s btn=%s")
                :format(tostring(gIdle), tostring(centreY(ghost, band, 0))))
            check(("[band %s] the two text centres share a baseline (<= 1 px apart, no nudge)"):format(tag),
                cIdle ~= nil and gIdle ~= nil and math.abs(cIdle - gIdle) <= 1,
                ("cta=%s ghost=%s"):format(tostring(cIdle), tostring(gIdle)))
            cta.__scripts.OnMouseDown(cta)
            ghost.__scripts.OnMouseDown(ghost)
            local cPressed = centreY(cta.label, band, 0)
            local gPressed = centreY(ghost.label, band, 0)
            check(("[band %s] a press nudges BOTH labels down and nothing else"):format(tag),
                cPressed ~= nil and gPressed ~= nil and cPressed < cIdle and gPressed < gIdle,
                ("cta=%s ghost=%s"):format(tostring(cPressed), tostring(gPressed)))
            cta.__scripts.OnMouseUp(cta)
            ghost.__scripts.OnMouseUp(ghost)
            check(("[band %s] releasing puts both labels back on the centre"):format(tag),
                near(centreY(cta.label, band, 0), cIdle) and near(centreY(ghost.label, band, 0), gIdle),
                ("cta=%s ghost=%s"):format(tostring(centreY(cta.label, band, 0)),
                    tostring(centreY(ghost.label, band, 0))))
            if type(cta.__scripts.OnLeave) == "function" then cta.__scripts.OnLeave(cta) end
            if type(ghost.__scripts.OnLeave) == "function" then ghost.__scripts.OnLeave(ghost) end

            -- 4. STATE = BORDER ALPHA. .75 -> .90 (hover) -> .65 (press) ->
            -- .75 (leave). The ghost's border never moves, whatever the mouse
            -- does to it: it has no border table to repaint in the first place.
            local function alphaOf(b)
                local col = borderOf(b)
                return col and col[4] or nil
            end
            check(("[band %s] the CTA idles at ACT.fill (.75)"):format(tag),
                near(alphaOf(cta), ACT.fill), tostring(alphaOf(cta)))
            if type(cta.__scripts.OnEnter) == "function" then cta.__scripts.OnEnter(cta) end
            check(("[band %s] hover takes the BORDER to ACT.hover (.90)"):format(tag),
                near(alphaOf(cta), ACT.hover) and sameCol(borderOf(cta), ACC), tostring(alphaOf(cta)))
            cta.__scripts.OnMouseDown(cta)
            check(("[band %s] press takes the BORDER to ACT.press (.65)"):format(tag),
                near(alphaOf(cta), ACT.press) and sameCol(borderOf(cta), ACC), tostring(alphaOf(cta)))
            cta.__scripts.OnMouseUp(cta)
            if type(cta.__scripts.OnLeave) == "function" then cta.__scripts.OnLeave(cta) end
            check(("[band %s] leaving returns the BORDER to ACT.fill (.75)"):format(tag),
                near(alphaOf(cta), ACT.fill) and sameCol(borderOf(cta), ACC), tostring(alphaOf(cta)))
            local gBefore = alphaOf(ghost)
            if type(ghost.__scripts.OnEnter) == "function" then ghost.__scripts.OnEnter(ghost) end
            ghost.__scripts.OnMouseDown(ghost)
            ghost.__scripts.OnMouseUp(ghost)
            if type(ghost.__scripts.OnLeave) == "function" then ghost.__scripts.OnLeave(ghost) end
            check(("[band %s] hovering and pressing REFRESH moves its border NOT AT ALL"):format(tag),
                rawget(ghost, "__border") == nil and rawget(ghost, "__accentBorder") == nil
                and gBefore ~= nil and near(alphaOf(ghost), gBefore) and sameCol(borderOf(ghost), CTRL),
                ("before=%s after=%s"):format(tostring(gBefore), tostring(alphaOf(ghost))))

            -- 5. NO FILLED ACCENT SURFACE -- the thing the player asked to
            -- remove. Every texture the CTA owns is its panelAlt ground, its
            -- accent border or the white .07 hover wash; nothing else exists to
            -- paint a rectangle behind the label.
            local stray, seenTex = {}, 0
            for _, kid in ipairs(kids(cta)) do
                if rawget(kid, "__kind") == "Texture" then
                    seenTex = seenTex + 1
                    local v, layer = rawget(kid, "__vc"), rawget(kid, "__layer")
                    local isGround = layer == "BACKGROUND" and v ~= nil and sameCol(v, PANEL_ALT)
                    local isEdge = layer == "BORDER" and v ~= nil and sameCol(v, ACC)
                    local isWash = layer == "HIGHLIGHT" and v ~= nil and sameCol(v, WASH)
                    if not (isGround or isEdge or isWash) then
                        stray[#stray + 1] = ("%s@%s"):format(tostring(layer),
                            v and ("%s,%s,%s/%s"):format(v[1], v[2], v[3], v[4]) or "unpainted")
                    end
                end
            end
            check(("[band %s] there is no Solid behind the CTA in the accent (the removed fill)"):format(tag),
                #stray == 0, table.concat(stray, " | "))
            check(("[band %s] ...and the CTA really does own textures (positive control)"):format(tag),
                seenTex >= 6, seenTex)
            local fills = {}
            local function accentFillsIn(w)
                for _, kid in ipairs(kids(w)) do
                    local v = rawget(kid, "__vc")
                    if rawget(kid, "__kind") == "Texture" and v ~= nil
                        and sameCol(v, ACC) and (v[4] or 0) > 0.2
                        and rawget(kid, "__layer") ~= "BORDER" then
                        fills[#fills + 1] = tostring(rawget(kid, "__layer"))
                    end
                    accentFillsIn(kid)
                end
            end
            accentFillsIn(band)
            check(("[band %s] ...and no accent FILL above .2 exists anywhere in the footer (only borders)"):format(tag),
                #fills == 0, table.concat(fills, " | "))
        end

        -- 6. the theme's flag cannot reach a footer label. Build the SAME window
        -- with a theme that publishes a different flag and demand NOTHING moves:
        -- that is "Skin.ActionFont no longer reads Skin.FontFlags", made
        -- observable instead of asserted in prose.
        local ns2 = world(files, 7, true, S, "THICKOUTLINE")
        local win2 = _G.FacteurFrame
        local cta2 = findButton(win2, function(t) return t:find("^FILL") ~= nil end)
        local ghost2 = findButton(win2, function(t) return t == "REFRESH" end)
        check(("[band %s] the fixture's theme really publishes a flag (positive control)"):format(tag),
            ns2.Skin.FontFlags() == "THICKOUTLINE", tostring(ns2.Skin.FontFlags()))
        if cta2 and ghost2 then
            check(("[band %s] the theme's flag reaches NEITHER footer label"):format(tag),
                tostring((select(3, cta2.label:GetFont()))) == ""
                and tostring((select(3, ghost2.label:GetFont()))) == "",
                ("cta=%q ghost=%q"):format(tostring((select(3, cta2.label:GetFont()))),
                    tostring((select(3, ghost2.label:GetFont())))))
            -- ...and the call itself never hands a string a flag it did not wear,
            -- whatever the theme says (the contract ApplyPx keeps).
            local function fakeString(face, flags)
                local fs = {
                    GetShadowColor = function() return 0, 0, 0, 0 end,
                    GetShadowOffset = function() return 0, 0 end,
                }
                fs.GetFont = function(self)
                    local f = rawget(self, "__font") or { face, 10, flags }
                    return f[1], f[2], f[3]
                end
                fs.SetFont = function(self, p, sz, fl) rawset(self, "__font", { p, sz, fl }) end
                return fs
            end
            local probe = fakeString("Fonts\\FAKE.TTF", "")
            ns2.Skin.ActionFont(probe, 8)
            local _, psize, pflags = probe.GetFont(probe)
            check(("[band %s] Skin.ActionFont keeps a plain string plain (it does not read Skin.FontFlags)"):format(tag),
                tostring(pflags) == "" and near(psize, 8),
                ("flags=%q size=%s"):format(tostring(pflags), tostring(psize)))
            local marked = fakeString("Fonts\\FAKE.TTF", "OUTLINE")
            ns2.Skin.ActionFont(marked, 8)
            check(("[band %s] ...and keeps a string that DOES wear an outline wearing it"):format(tag),
                tostring((select(3, marked.GetFont(marked)))) == "OUTLINE",
                tostring((select(3, marked.GetFont(marked)))))
        end

        -- 7. DISABLED -> LIVE: the disabled CTA wears the control border and the
        -- .41 ink; when there is something to mail again it comes back to
        -- accent @ .75 (never a stale hover .90, never stuck on the control
        -- border). Driven through the player's own path: stacks land in the bags
        -- and the window repaints.
        do
            local nsd = world(files, 0, true, S)
            local cta = findButton(_G.FacteurFrame, function(t) return t:find("^FILL") ~= nil end)
            check(("[band %s] with nothing to mail the CTA is disabled"):format(tag),
                cta ~= nil and cta:IsEnabled() == false)
            if cta then
                local col, n = layerColour(cta, "BORDER")
                local ink = rawget(cta.label, "__tc")
                check(("[band %s] ...its border is C.borderControl (the accent is gone)"):format(tag),
                    col ~= nil and n == 4 and sameCol(col, CTRL) and near(col[4] or 1, CTRL[4]),
                    col and ("%s,%s,%s @%s"):format(col[1], col[2], col[3], col[4]) or "nil")
                check(("[band %s] ...and its ink is ACT.offInk (.41)"):format(tag),
                    ink ~= nil and near(ink[4], ACT.offInk), ink and tostring(ink[4]))
                -- make it live again, the way the game would
                installBags(3)
                for i = 1, 3 do nsd.Judge:SetOverride(ITEM_BASE + i, "mail", MAIL_TOON) end
                pcall(nsd.Main.Refresh)
                local col2, n2 = layerColour(cta, "BORDER")
                local ink2 = rawget(cta.label, "__tc")
                check(("[band %s] re-enabling restores the accent border at .75"):format(tag),
                    cta:IsEnabled() == true and col2 ~= nil and n2 == 4
                    and sameCol(col2, ACC) and near(col2[4] or 1, ACT.fill),
                    ("enabled=%s col=%s"):format(tostring(cta:IsEnabled()),
                        col2 and ("%s @%s"):format(tostring(col2[1]), tostring(col2[4])) or "nil"))
                check(("[band %s] ...and the ink goes back to ghostInk (.70)"):format(tag),
                    ink2 ~= nil and near(ink2[4], ACT.ghostInk), ink2 and tostring(ink2[4]))
            end
        end

        -- 8. FILL MAIL -- the string a disabled CTA draws -- still fits inside
        -- 132 minus the padding at this scale, at the band's own 8 physical px.
        do
            local nsd = world(files, 0, true, S)
            local cta = findButton(_G.FacteurFrame, function(t) return t:find("^FILL") ~= nil end)
            if cta then
                local fs = cta.label
                local ink = tonumber(fs:GetStringWidth()) or 0
                local box = tonumber(fs:GetWidth()) or 0
                check(("[band %s] FILL MAIL fits the CTA's label width (%.1f <= %s of 132)"):format(tag, ink, tostring(box)),
                    fs:GetText() == "FILL MAIL" and box > 0 and ink > 0 and ink <= box,
                    ("text=%q ink=%.1f box=%s"):format(tostring(fs:GetText()), ink, tostring(box)))
                check(("[band %s] ...at the band's own 8 physical px (no silent shrink)"):format(tag),
                    near((select(2, fs:GetFont())) * S, 8),
                    tostring((select(2, fs:GetFont())) * S))
                local b = boxOf(cta)
                check(("[band %s] ...and its ink box stays inside the 26 px button"):format(tag),
                    inside(b), nums(b))
            end
        end
    end

    -- ============================== the separator is ONE constant (QM-070)
    -- A middot in the footer and a bullet in the summary is the same defect as
    -- two font flags in one band, in miniature: Main.DOT is the constant both
    -- the CTA string and the summary line are built from, so the suite reads it
    -- back and refuses a second glyph in the tree.
    do
        local ns = world(files, 7, true, 0.64)
        check("[dot] Main.DOT is the one separator constant (U+00B7)", ns.Main.DOT == DOT, tostring(ns.Main.DOT))
        local cta = findButton(_G.FacteurFrame, function(t) return t:find("^FILL") ~= nil end)
        check("[dot] the CTA's drawn string is built from Main.DOT",
            cta ~= nil and cta.label:GetText() == "FILL " .. ns.Main.DOT .. " 7",
            cta and tostring(cta.label:GetText()))
        local note = cta and rawget(cta, "note")
        check("[dot] the footer note uses the SAME constant",
            type(note) == "table" and tostring(note:GetText()):find(ns.Main.DOT, 1, true) ~= nil,
            note and tostring(note:GetText()))
        -- Static: the bullet (U+2022) must not appear anywhere in src/. Its bytes
        -- are absent from the tree today, so a second separator cannot be added
        -- without this line going red.
        local BULLET = "\226\128\162"
        local found
        for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or files) do
            if not found and tostring(f.code):find(BULLET, 1, true) then found = f.name end
        end
        check("[dot] no second separator glyph (U+2022) exists in src/", found == nil, tostring(found))
    end

    -- ============================================ [scan] the static guard (QM-061)
    -- The card's own rule, checked on the shipped text so a future call site
    -- cannot quietly reintroduce the clip:
    --   1. no font SIZE literal is a half pixel (Polestar's nearest-0.5 bug: a
    --      .5 size is fractional at EVERY uiScale, so no scale can save it);
    --   2. SetFont is only called at the conversion choke points -- Skin's face
    --      swap and Main.FitLabel's step-down, both of which divide by the live
    --      scale -- so no page can hand the client a raw template size again.
    do
        local ALLOWED = { ["UI/Skin.lua"] = true, ["UI/Main.lua"] = true }
        local half, choke, sites = {}, {}, 0
        for _, f in ipairs(files) do
            local i = 0
            for line in (f.code .. "\n"):gmatch("([^\n]*)\n") do
                i = i + 1
                local code = line:gsub("%-%-.*$", "")
                -- Any font-size literal on a line that sets a font: `12.5`,
                -- `10.5`, `9.5` -- the half pixel that is fractional at every
                -- scale. Checked as a literal anywhere on the call's line, since
                -- the size is usually an expression (`tonumber(sz) or 12`).
                local setsFont = code:find("SetFont%s*%(") or code:find("FontString%s*%(")
                    or code:find("ActionFont%s*%(") or code:find("TextPx%s*%(")
                if setsFont then
                    local lit = code:match("[^%w_%.](%d+%.%d+)")
                    if lit and lit:match("%.5$") then
                        half[#half + 1] = f.name .. ":" .. i .. " " .. lit
                    end
                end
                local szLit = code:match("[Ss]ize%s*=%s*(%d+%.%d+)")
                if szLit and szLit:match("%.5$") then
                    half[#half + 1] = f.name .. ":" .. i .. " size=" .. szLit
                end
                if code:find(":SetFont%(") then
                    sites = sites + 1
                    if not ALLOWED[f.name] then choke[#choke + 1] = f.name .. ":" .. i end
                end
            end
        end
        check("[scan] no font size literal in src/ is a half pixel", #half == 0, table.concat(half, " "))
        check("[scan] SetFont is only called at the conversion choke points", #choke == 0, table.concat(choke, " "))
        check("[scan] ...and there really are call sites (positive control)", sites >= 3, sites)
    end

    -- ================= [hairline] QM-218: a thin mark is a DEVICE-pixel mark
    -- The player runs 3840x1600 at uiScale 0.64, so a rule stated as a bare 1
    -- UI unit draws 0.64 device px and one stated as a bare 2 draws 1.28: the
    -- rasteriser lands each on a different pixel row, so a rule reads 1 px thick
    -- in one place and 2 (or nothing) in the next -- the "2px on one side"
    -- report. Two of the marks are drawn on the built window, so they are
    -- measured here at three scales: the section header's underline (1 device
    -- px) and the active tab's underline (2 device px). Every other hairline is
    -- pinned by the source scan below.
    for _, s in ipairs({ 0.5, 0.64, 1.0 }) do
        local tag = ("%s"):format(tostring(s))
        local ns = world(files, 3, false, s)
        local win = _G.FacteurFrame
        local head, tab
        walk(win, function(w)
            if rawget(w, "__isSectionHeader") and not head then head = w end
            if rawget(w, "__key") and rawget(w, "rule") and not tab then tab = w end
        end)
        local hRule = head and rawget(head, "__qmRule")
        local hH = hRule and rawget(hRule, "__h")
        check((("[hairline %s] the section header's rule is ONE DEVICE pixel"):format(tag)),
            type(hH) == "number" and math.abs(hH * s - 1) < 1e-6,
            tostring(hH) .. " UI x " .. tag .. " = " .. tostring(hH and hH * s))
        local tRule = tab and rawget(tab, "rule")
        local tH = tRule and rawget(tRule, "__h")
        check((("[hairline %s] the active tab's underline is TWO DEVICE pixels"):format(tag)),
            type(tH) == "number" and math.abs(tH * s - 2) < 1e-6,
            tostring(tH) .. " UI x " .. tag .. " = " .. tostring(tH and tH * s))
        -- the item row's quality plate: (plate - icon) / 2 device px == 1
        local row
        walk(win, function(w)
            if rawget(w, "iconBorder") and rawget(w, "icon") and not row then row = w end
        end)
        local psz = row and rawget(rawget(row, "iconBorder"), "__w")
        local isz = row and rawget(rawget(row, "icon"), "__w")
        local ringDev = (psz and isz) and ((psz - isz) / 2) * s or nil
        check((("[hairline %s] the icon's quality ring is ONE DEVICE pixel a side"):format(tag)),
            type(ringDev) == "number" and math.abs(ringDev - 1) < 1e-6,
            tostring(ringDev) .. " device px (plate " .. tostring(psz)
                .. ", icon " .. tostring(isz) .. ")")
    end

    -- ============ [scan] no hairline is stated in UI units anywhere in src/
    -- A future `SetHeight(1)` is the same defect one release later, so the rule
    -- is a text scan over the loaded files: a bare 1/2 in SetHeight/SetWidth.
    do
        local hits = {}
        for _, f in ipairs(files) do
            local i = 0
            for line in (f.code .. "\n"):gmatch("([^\n]*)\n") do
                i = i + 1
                local code = line:gsub("%-%-.*$", "")
                local n = code:match("SetHeight%s*%(%s*([12])%s*%)")
                    or code:match("SetWidth%s*%(%s*([12])%s*%)")
                if n then hits[#hits + 1] = f.name .. ":" .. i .. " (" .. n .. ")" end
            end
        end
        check("[scan] every hairline is stated in DEVICE px (no bare 1/2 in SetHeight/SetWidth)",
            #hits == 0, table.concat(hits, " | "))
    end

    out((("\n%d passed, %d failure(s)"):format(passes, failures)))
    if failures > 0 then error("ctafit failures: " .. failures) end
end

_G.RUN = run
