-- UI/Skin.lua
-- QM-013: the display layer. Drawn with Blizzard's WHITE8X8 only (no external
-- art, no Polestar code runs here), so the look is the same in a mailbox queue
-- with or without EllesmereUI. Forever 16001 has no texture gradients
-- (SetGradientAlpha is not in the client), so "gradient or accent line" is a
-- flat band worn with hairlines.
--
-- QM-035: the palette is no longer ours. EllesmereUI hands every addon the
-- same four readers through EllesmereUI.RegisterSkin (UI/Eui.lua stores them
-- as ns.Eui.S): S.GetAccentColor, S.GetPanelColor, S.GetFont, S.OnLooksChanged.
-- This file reads them through Skin.Accent / Skin.Panel / Skin.FontPath /
-- Skin.TextAlpha (every read is a pcall plus a type check) and falls back to
-- FALLBACK -- the 0.24.0 look -- when a reader is missing or throws. The live
-- tokens in Skin.T are rewritten IN PLACE by Skin.Derive, and Skin:RefreshTheme
-- re-paints every widget that was painted from one (Skin.Tint / Skin.Text /
-- Solid remember them), so a change of the user's accent or panel shows
-- without a reload and without rebuilding a single frame.
--
-- ACCENT RULE (the only three jobs the accent colour has here):
--   1. selection      -- the active tab's bar, the selected row's outline, the
--                        drop-target outline while an item is dragged
--   2. on-states      -- an active mute chip, the active range chip
--   3. primary action -- the Fill mail button: an accent BORDER at a 26 px
--                        ghost's outline, and nothing else (QM-071; QM-037 had
--                        it as an accent fill with near-black ink, and before
--                        that an outline, but the fill read as a heavier
--                        control than its neighbour). The label is the ghost's
--                        own ink (ghostInk) -- no onAccent ink on the button.
--   4. "you are here" -- QM-039: the current character's segment in the gold
--                        chart's stacked bars (and its detail swatch): a chart
--                        of the whole account has to say which band is you
-- Nothing else is accent: not a section header, not a title rule, not text.
-- Section headers take textSection (white at TEXT_SECTION_A) and hairlines are
-- white at a low alpha, never a hue.
--
-- Nothing in this file decides, moves, mails or reads game state. Every
-- function only draws on a frame it is handed, and every one is safe to call
-- on nil.

local _, ns = ...   -- luacheck: ignore

local Skin = {}

local WHITE = "Interface\\Buttons\\WHITE8X8"

--- "#rrggbb" or "#rrggbbaa" -> { r, g, b, a } in 0..1 (alpha last, Polestar's
--- own notation: "#08090bd9").
local function hex(s)
    local h = tostring(s):gsub("^#", "")
    local a = 1
    if #h == 8 then
        a = (tonumber(h:sub(7, 8), 16) or 255) / 255
        h = h:sub(1, 6)
    end
    if #h ~= 6 then return { 1, 1, 1, 1 } end
    local r = tonumber(h:sub(1, 2), 16) or 0
    local g = tonumber(h:sub(3, 4), 16) or 0
    local b = tonumber(h:sub(5, 6), 16) or 0
    return { r / 255, g / 255, b / 255, a }
end

-- THE fallback table: every colour and every ramp number this file draws with
-- when EllesmereUI (or one of its readers) is not there. The accent is the
-- 0.24.0 look; the ground is QM-115's warm neutral; the ramps are
-- EllesmereUI's own STYLE numbers (EllesmereUI.lua:165-232, client-extracted),
-- the same white-plus-alpha language its windows speak. No other colour literal
-- lives in this file.
local FALLBACK = {
    -- QM-115: the ONE ground. Every other surface (title band, footer, and the
    -- control / dropdown / checkbox rungs of `ladder`) derives from the panel
    -- colour -- this one, or EllesmereUI's -- so there is no per-surface literal.
    ground      = { 0.069, 0.058, 0.047, 0.94 },
    -- QM-115: the rungs above the panel. Each ADDS its r,g,b to the panel (it is
    -- an offset, not a colour, so it holds on a warm panel and a cool one) and
    -- carries the alpha that surface is painted at. Skin.Ladder is the only reader.
    ladder      = {
        control  = { 0.020, 0.022, 0.025, 0.60 },   -- chips, buttons, input boxes
        dropdown = { 0.034, 0.036, 0.038, 0.90 },   -- menus and lists that open
        checkbox = { 0.043, 0.045, 0.047, 1.00 },   -- the switch squares
    },
    colors = {
        -- white washes (0.24.0)
        divider     = "#ffffff14",   -- rules between bands
        rowLine     = "#ffffff0d",
        hover       = "#ffffff12",   -- row / button hover wash (white .07)
        catch       = "#ffffff14",   -- catch-light on the top edge of a band
        badge       = "#ffffff10",   -- count pill behind a section count
        thumb       = "#ffffff38",
        thumbHi     = "#ffffff59",
        -- the one accent (0.24.0 blue); its alphas ride along to a live accent
        accent      = "#58a6ffe6",   -- selection outline
        accentPress = "#58a6ff2e",   -- chip pressed wash
    },
    -- text = white + alpha (EllesmereUI TEXT_WHITE / TEXT_DIM_A / TEXT_SECTION_A)
    -- QM-229: `dim` is 0.72 (was 0.53). The Orders page prints every VALUE in
    -- this step over a row ground that is the panel plus two black washes; at
    -- 0.53 the value ink measured ~2.6:1 against that ground and the player's
    -- screenshot read as one grey mass (QM-229's luminance pin needs >= 4.5:1).
    -- Same token, one number: no second alpha vocabulary was added.
    textAlpha   = { primary = 1.0, dim = 0.72, section = 0.41 },
    -- borders = white + alpha (BORDER_A, BTN_BRD_A)
    borderAlpha = { frame = 0.05, control = 0.30 },
    -- alternating rows = a black overlay at two strengths; a SELECTED row is a
    -- black overlay too (QM-115: darker than its stripe, never a white wash)
    stripeAlpha = { odd = 0.10, even = 0.20, sel = 0.25 },
    -- the bands that are not a ladder rung: + lerps toward white, - darkens
    surface     = { panel = 0.03, footer = -0.30 },
    -- one-off alphas the drawing helpers below use
    alpha       = { versionChip = 0.9, glyph = 0.95 },
}
Skin.FALLBACK = FALLBACK

-- Token names, in a fixed order. Each is ONE table {r, g, b, a} that
-- Skin.Derive rewrites in place: every file that copied a reference to
-- Skin.T.accent keeps the live value without asking again.
local NAMES = {
    "bg", "panel", "panelAlt", "footer",
    "text", "textDim", "textMuted", "textSection",
    "border", "borderControl", "divider", "rowLine",
    "stripeOdd", "stripeEven",
    "hover", "selBg", "catch", "badge", "thumb", "thumbHi",
    "accent", "accentPress", "onAccent",
}
local T = {}
local tokenOf = {}          -- token table -> its name
for _, name in ipairs(NAMES) do
    T[name] = { 1, 1, 1, 1 }
    tokenOf[T[name]] = name
end

-- QM-115: the ladder rungs a widget can paint from. "control" IS T.panelAlt (the
-- token every chip and button already wears); "dropdown" and "checkbox" are
-- tables of their own, rewritten in place by Skin.Derive and remembered by
-- Skin.Tint like a token -- but NOT members of NAMES, so the token set (and
-- Skin.tokenCount) stays the 23 the suites pin.
local R = { control = T.panelAlt, dropdown = { 1, 1, 1, 1 }, checkbox = { 1, 1, 1, 1 } }
tokenOf[R.dropdown] = "dropdown"
tokenOf[R.checkbox] = "checkbox"

-- the fallback colours, parsed once
local FB = {}
for name, h in pairs(FALLBACK.colors) do FB[name] = hex(h) end
-- the window ground is a number triple, not a hex (a hex byte would round it)
FB.bg = { FALLBACK.ground[1], FALLBACK.ground[2], FALLBACK.ground[3], FALLBACK.ground[4] }

Skin.T = T
Skin.name = "Hairline"
Skin.source = "EllesmereUI skin contract (RegisterSkin), Hairline fallback"
--- How many tokens the set carries (a test pins this, so a lost key is loud).
Skin.tokenCount = #NAMES
Skin.stats = { readerErrors = 0, refreshes = 0 }

-- ------------------------------------------------------- QM-061: the pixel rule
-- Text is stated in WHOLE PHYSICAL PIXELS and divided by the live UI scale
-- before it reaches SetFont. The client rasterises a string at
-- `size * uiScale` device pixels: when that product is fractional the glyph
-- quad is snapped to a whole pixel while the advance keeps the fraction, and
-- the bottom row of every glyph is dropped. The player runs 3840x1600 at
-- `uiScale 0.64` (WTF/Config.wtf), so 1 UI unit is 1.5625 device px and the old
-- 10.5 px CTA rendered 6.72 px tall -- clipped. The same clip showed up on
-- Polestar's labels, which is the tell that it is the client, not our layout.
--
-- Never hardcode the scale: it is the user's preference, the addon adapts.
local uiScale

local function ReadScale()
    -- 16001 has no bare `GetCVar` (wow_api_diff: NOT AVAILABLE on every
    -- flavor); the cvar is `C_CVar.GetCVar`, which is what Blizzard's own
    -- shipped UI calls. The legacy global stays as a fallback for shells that
    -- still publish it.
    local cvar = rawget(_G, "C_CVar")
    local get = type(cvar) == "table" and rawget(cvar, "GetCVar") or nil
    if type(get) ~= "function" then get = rawget(_G, "GetCVar") end
    if type(get) == "function" then
        local ok, v = pcall(get, "uiScale")
        local n = ok and tonumber(v) or nil
        if n and n > 0 then return n end
    end
    -- No readable cvar: the parent frame's own scale IS the UI scale.
    local ui = rawget(_G, "UIParent")
    if type(ui) == "table" and type(ui.GetScale) == "function" then
        local ok, n = pcall(ui.GetScale, ui)
        n = ok and tonumber(n) or nil
        if n and n > 0 then return n end
    end
    return 1
end

--- The live UI scale as a divisor. Cached because it is read on every string
--- QM sizes; `true` re-reads it (a scale change does not re-run our builders).
--- Clamped to a sane client range and rounded to 4 decimals so the divisor
--- stays exact -- 8 / 0.64 is 12.5, not 12.499999999.
function Skin.Scale(refresh)
    if refresh or not uiScale then
        local s = ReadScale()
        if s ~= s or s < 0.25 then s = 0.25 elseif s > 4 then s = 4 end
        uiScale = math.floor(s * 10000 + 0.5) / 10000
    end
    return uiScale
end

--- `n` PHYSICAL pixels as the UI-unit size SetFont wants at the live scale.
function Skin.PhysPx(n)
    return (tonumber(n) or 0) / Skin.Scale()
end

--- QM-061: the window's type scale, in PHYSICAL pixels. One place, so the
--- RELATIVE sizes (title > header > action/body > meta) survive the unit
--- change instead of drifting site by site.
Skin.PX = {
    title  = 10,   -- the window title (was the template's 16 UI px)
    header = 9,    -- section headers, popup titles, the empty state
    body   = 8,    -- item names, ghost / button / tab labels
    meta   = 7,    -- reasons, hints, counts, chips, summary and footer note
}
-- The primary action's label is its own rule (Skin.ACTION.size, same unit).

--- Every string sized through TextPx, re-applied on a UI scale change. Weak
--- keys: a string the window drops does not stay alive in here.
local pxed = setmetatable({}, { __mode = "k" })

local function ApplyPx(fs, px)
    local ok, face, _, flags = pcall(fs.GetFont, fs)
    if not ok or type(face) ~= "string" or face == "" then return false end
    flags = type(flags) == "string" and flags or ""
    local size = Skin.PhysPx(px)
    -- QM-061 round 2: the re-size goes through Skin.Font, not a raw SetFont. A
    -- face swap can drop the template's shadow (Skin.Font reads it before the
    -- SetFont and re-applies it after), and a raw SetFont here would leave the
    -- 29 page strings unshadowed on a near-black ground -- a regression no stub
    -- that ignores shadow state could see. Without EllesmereUI there is no path
    -- to swap in, so the string keeps its own face and only the size moves.
    if Skin.FontPath() then
        Skin.Font(fs, size, flags)
    else
        pcall(fs.SetFont, fs, face, size, flags)
    end
    return true
end

--- QM-061: state ONE string's size in PHYSICAL pixels, on the face and flags it
--- already wears (EUI's or the template's), and remember it so a UI scale
--- change re-applies it without a rebuild.
function Skin.TextPx(fs, px)
    if type(fs) ~= "table" or type(fs.SetFont) ~= "function" then return fs end
    local n = tonumber(px) or 0
    if n <= 0 then return fs end
    rawset(fs, "__qmPx", n)   -- what the string states, so a suite can audit it
    pxed[fs] = n
    ApplyPx(fs, n)
    return fs
end

--- Re-apply every physical-pixel size at the current scale (QM-061,
--- UI_SCALE_CHANGED). Returns how many strings moved.
function Skin.RefreshSizes()
    local moved = 0
    for fs, px in pairs(pxed) do
        if type(fs) == "table" and type(fs.SetFont) == "function" and ApplyPx(fs, px) then
            moved = moved + 1
        end
    end
    return moved
end

--- QM-061: does this string's face carry OUTLINE? An outlined glyph draws one
--- pixel ABOVE and one BELOW its line box, so a box that is exactly the line
--- height cuts the bottom row -- which is the report. This is a property of the
--- STRING's own flags (QM-070: no band hands the outline to one control only),
--- so a plain string gets no extra room however the theme is configured.
--- When the flags cannot be read at all (no GetFont, or the call fails) the
--- answer is "outlined" whenever the skin supplies the face, because that is
--- the flag the skin would pass -- reserving nothing on a guess is the bug.
function Skin.Outlined(fs)
    if type(fs) == "table" and type(fs.GetFont) == "function" then
        local ok, _, _, flags = pcall(fs.GetFont, fs)
        if ok and type(flags) == "string" then
            -- "" is a real answer (a plain template face), not a missing one.
            return flags:find("OUTLINE", 1, true) ~= nil
        end
    end
    return Skin.FontPath() ~= nil
end

--- QM-061: the box height a label needs for `px` PHYSICAL pixels on its own
--- face, in UI units (the unit SetHeight takes): the line box the client lays
--- out, rounded UP to a whole UI unit, plus the outline's pixel a side for a
--- string that actually wears the outline (QM-070: a plain string answers its
--- line box and no more -- the +2 is the outlined face's cost, never a CTA's).
--- The outline is a DEVICE-pixel cost and does not scale, so the +2 is stated
--- in physical pixels and converted like everything else: at the player's 0.64
--- that is 3.125 UI units, not 2 -- which is exactly why uiScale 0.5 made his
--- small outlined text worse instead of better.
function Skin.TextBox(fs, px)
    local line = math.ceil(Skin.PhysPx(px) - 1e-9)
    if line < 1 then line = 1 end
    return line + (Skin.Outlined(fs) and Skin.PhysPx(2) or 0)
end

-- A UI scale change does not rebuild our frames, so the sizes are re-applied
-- here. UI_SCALE_CHANGED is a real 16001 event (wow_api_event_search, flavor
-- forever, no payload); Blizzard's own shipped UI registers it too.
do
    local watch = CreateFrame("Frame", "FacteurScaleWatch", rawget(_G, "UIParent"))
    watch:RegisterEvent("UI_SCALE_CHANGED")
    watch:SetScript("OnEvent", function()
        Skin.Scale(true)
        Skin.RefreshSizes()
    end)
    Skin.scaleWatch = watch
end

-- QM-037: the numbers of the primary action (the Fill mail button), in one
-- place. QM-071: `fill` / `hover` / `press` are the accent BORDER's alphas now
-- (the surface they used to tint went away with the filled CTA); `off` is the
-- retired disabled surface, kept because a theme may still publish it; `offInk`
-- is the disabled ink; `ghostInk` is the band's one live-control ink (BOTH
-- footer buttons wear it); `size` is the band's label in PHYSICAL pixels
-- (QM-061). `em` is retired (QM-071: no letterspacing in the band) and stays
-- only so a theme that states it cannot crash a call site. No colour lives
-- here: the hues come from the tokens.
local ACTION_INK = 0.086
Skin.ACTION = {
    fill = 0.75, hover = 0.90, press = 0.65,
    off = 0.11, offInk = 0.41, ghostInk = 0.70,
    size = 8, em = 0.06,
}

-- ------------------------------------------------------------ the reader layer
-- ns.Eui.S is the facade EllesmereUI handed UI/Eui.lua's skin callback. Every
-- reader below pcalls it and type-checks what came back; anything else answers
-- the fallback. A throwing reader is counted (Skin.stats) and never printed.
local function Facade()
    local eui = ns.Eui
    local s = type(eui) == "table" and eui.S or nil
    if type(s) == "table" then return s end
    return nil
end

local function IsNum(v)
    return type(v) == "number" and v == v
end

--- r, g, b of the accent: EllesmereUI's, else the 0.24.0 blue.
function Skin.Accent()
    local s = Facade()
    if s and type(s.GetAccentColor) == "function" then
        local ok, r, g, b = pcall(s.GetAccentColor)
        if ok and IsNum(r) and IsNum(g) and IsNum(b) then return r, g, b end
        if not ok then Skin.stats.readerErrors = Skin.stats.readerErrors + 1 end
    end
    return FB.accent[1], FB.accent[2], FB.accent[3]
end

--- QM-119: the same reader under the name a caller that must not touch the
--- token tables asks for -- the header mark paints its plate from the LIVE
--- accent on every theme change, and /fac debug/suites stub this one. Kept as
--- a thin alias of Skin.Accent so the two can never disagree.
function Skin.GetAccentColor()
    return Skin.Accent()
end

--- r, g, b, a of the panel surface, and whether it is EllesmereUI's.
local function ReadPanel()
    local s = Facade()
    if s and type(s.GetPanelColor) == "function" then
        local ok, r, g, b, a = pcall(s.GetPanelColor)
        if ok and IsNum(r) and IsNum(g) and IsNum(b) then
            return r, g, b, IsNum(a) and a or FB.bg[4], true
        end
        if not ok then Skin.stats.readerErrors = Skin.stats.readerErrors + 1 end
    end
    return FB.bg[1], FB.bg[2], FB.bg[3], FB.bg[4], false
end

--- r, g, b, a of the panel: EllesmereUI's, else the 0.24.0 window ground.
function Skin.Panel()
    local r, g, b, a = ReadPanel()
    return r, g, b, a
end

-- QM-119: which ink a plate of a given colour wears. WCAG 2.1 relative
-- luminance (sRGB linearised, then 0.2126 R + 0.7152 G + 0.0722 B) and the two
-- contrast ratios against white and black:
--     white: (1.00 + 0.05) / (L + 0.05)      black: (L + 0.05) / (0.00 + 0.05)
-- The two meet where (L + 0.05)^2 = 0.0525, i.e. L = 0.1791: below it white is
-- the better ink, above it black. An EXACT tie goes to black (the ratios are
-- equal there, and a mid-grey plate reads darker than it measures). Pure: the
-- answer depends on the colour and nothing else -- no cached per-character
-- state, no "if it is the teal preset" table.
local function Lin(c)
    c = tonumber(c) or 0
    if c <= 0.04045 then return c / 12.92 end
    return ((c + 0.055) / 1.055) ^ 2.4
end

--- "white" or "black", plus both contrast ratios (tests and /fac debug).
function Skin.InkOn(r, g, b)
    local L = 0.2126 * Lin(r) + 0.7152 * Lin(g) + 0.0722 * Lin(b)
    local onWhite = 1.05 / (L + 0.05)
    local onBlack = (L + 0.05) / 0.05
    if onWhite > onBlack then return "white", onWhite, onBlack end
    return "black", onWhite, onBlack
end

-- EllesmereUI publishes two of the text alphas as constants
-- (EllesmereUI.lua:1830-1834); the primary step is plain white.
local EUI_ALPHA = { dim = "TEXT_DIM_A", section = "TEXT_SECTION_A" }

--- The alpha of one text step: "primary", "dim" or "section".
--- QM-229: a FLOOR, not a passthrough. EllesmereUI's TEXT_DIM_A is tuned for
--- EUI's own panels; Facteur's rows sit on `panelAlt` plus two black washes, so
--- the same alpha measures far darker here (the player's dim rows, QM-229).
--- The theme may ask for MORE than the fallback and gets it; it can never drag
--- the dim ink under the readability floor this addon's own grounds need.
function Skin.TextAlpha(step)
    local base = FALLBACK.textAlpha[step] or FALLBACK.textAlpha.primary
    local key = EUI_ALPHA[step]
    local eui = rawget(_G, "EllesmereUI")
    if key and type(eui) == "table" then
        local ok, v = pcall(function() return eui[key] end)
        if ok and IsNum(v) and v >= 0 and v <= 1 then
            if step == "dim" and v < base then return base end
            return v
        end
    end
    return base
end

-- ------------------------------------------------------- deriving the tokens
local function Put(name, r, g, b, a)
    local t = T[name] or R[name]
    t[1], t[2], t[3], t[4] = r, g, b, a
end

local function PutFallback(name)
    local c = FB[name]
    Put(name, c[1], c[2], c[3], c[4])
end

--- QM-115: THE surface derivation. One rung of the ladder above a panel colour:
--- the panel's r, g, b plus the rung's offset (clamped to 1), and the alpha that
--- surface is painted at. `rung` is "control", "dropdown" or "checkbox"
--- (FALLBACK.ladder). The offset is added to WHATEVER panel it is handed -- the
--- warm fallback, EllesmereUI's, a cool one -- so no widget carries a literal of
--- its own. An unknown rung or a non-number panel answers the control rung over
--- the fallback ground, never nil (a nil colour aborts a whole Build).
--- Signature: Skin.Ladder(panelR, panelG, panelB, rung) -> r, g, b, a
function Skin.Ladder(r, g, b, rung)
    local step = FALLBACK.ladder[rung] or FALLBACK.ladder.control
    r = IsNum(r) and r or FB.bg[1]
    g = IsNum(g) and g or FB.bg[2]
    b = IsNum(b) and b or FB.bg[3]
    return math.min(1, r + step[1]), math.min(1, g + step[2]),
        math.min(1, b + step[3]), step[4]
end

--- QM-115: the LIVE table of one ladder rung ("control" = Skin.T.panelAlt,
--- "dropdown", "checkbox"), for a widget that paints from a rung through
--- ns.PaintTex / Skin.Tint so a theme change repaints it. nil for an unknown rung.
function Skin.Rung(rung)
    return R[rung]
end

--- Re-read every reader and rewrite Skin.T in place. Idempotent; called at
--- load (fallbacks) and by RefreshTheme (live values).
function Skin.Derive()
    -- grounds: one panel colour (EllesmereUI's, else the warm fallback), the
    -- other surfaces derived off it -- the bands by a lerp, the rungs by Ladder
    local pr, pg, pb, pa = ReadPanel()
    Put("bg", pr, pg, pb, pa)
    for name, step in pairs(FALLBACK.surface) do
        if step >= 0 then
            Put(name, pr + (1 - pr) * step, pg + (1 - pg) * step, pb + (1 - pb) * step, 1)
        else
            local k = 1 + step
            Put(name, pr * k, pg * k, pb * k, 1)
        end
    end
    Put("panelAlt", Skin.Ladder(pr, pg, pb, "control"))
    Put("dropdown", Skin.Ladder(pr, pg, pb, "dropdown"))
    Put("checkbox", Skin.Ladder(pr, pg, pb, "checkbox"))

    -- accent: the live hue, the 0.24.0 alphas
    local ar, ag, ab = Skin.Accent()
    Put("accent", ar, ag, ab, FB.accent[4])
    Put("accentPress", ar, ag, ab, FB.accentPress[4])
    -- QM-037: the ink that rides ON the accent fill -- near-black carrying the
    -- accent's own hue (#04120e over the 0cd29d accent is the accent's channels
    -- x 0.086), at full opacity. Derived, not a literal, so a live accent moves
    -- both together and a pale accent can never get light-on-light text.
    Put("onAccent", ar * ACTION_INK, ag * ACTION_INK, ab * ACTION_INK, 1)

    -- text ramp: white + alpha
    Put("text", 1, 1, 1, Skin.TextAlpha("primary"))
    Put("textDim", 1, 1, 1, Skin.TextAlpha("dim"))
    Put("textMuted", 1, 1, 1, Skin.TextAlpha("dim"))
    Put("textSection", 1, 1, 1, Skin.TextAlpha("section"))

    -- borders: white + alpha; alternate rows: black + alpha
    Put("border", 1, 1, 1, FALLBACK.borderAlpha.frame)
    Put("borderControl", 1, 1, 1, FALLBACK.borderAlpha.control)
    Put("stripeOdd", 0, 0, 0, FALLBACK.stripeAlpha.odd)
    Put("stripeEven", 0, 0, 0, FALLBACK.stripeAlpha.even)
    -- QM-115: a selected row is black at .25 -- darker than its stripe
    Put("selBg", 0, 0, 0, FALLBACK.stripeAlpha.sel)

    -- the white washes never change
    for _, name in ipairs({ "divider", "rowLine", "hover", "catch",
        "badge", "thumb", "thumbHi" }) do
        PutFallback(name)
    end
    return T
end

-- ------------------------------------------------- painting + the repaint list
-- Every texture / fontstring painted from a token goes through Skin.Tint /
-- Skin.Text, which paint it AND remember which token (and which alpha
-- override) it wears. RefreshTheme walks the lists once. The tables are weak:
-- a frame nobody holds any more is not kept alive by its colour.
local boundTex = setmetatable({}, { __mode = "k" })
local boundText = setmetatable({}, { __mode = "k" })
local refreshHooks = {}
local refreshing = false

--- Paint `tex` with token table `col` (alpha overridden by `alpha` when given)
--- and remember it. A colour that is not one of the tokens (a verdict colour, a
--- quality border) paints once and is NOT remembered -- it is not the theme's.
function Skin.Tint(tex, col, alpha)
    if type(tex) ~= "table" or type(col) ~= "table" then return tex end
    tex:SetVertexColor(col[1], col[2], col[3], alpha or col[4] or 1)
    local name = tokenOf[col]
    boundTex[tex] = name and { name, alpha } or nil
    return tex
end

--- Same for a fontstring's text colour.
function Skin.Text(fs, col, alpha)
    if type(fs) ~= "table" or type(fs.SetTextColor) ~= "function" or type(col) ~= "table" then
        return fs
    end
    fs:SetTextColor(col[1], col[2], col[3], alpha or col[4] or 1)
    local name = tokenOf[col]
    boundText[fs] = name and { name, alpha } or nil
    return fs
end

--- Forget a widget's theme binding (it is about to be painted by hand).
function Skin.Unbind(w)
    boundTex[w] = nil
    boundText[w] = nil
end

--- How many widgets RefreshTheme repaints (tests, /fac debug).
function Skin.BoundCount()
    local n = 0
    for _ in pairs(boundTex) do n = n + 1 end
    for _ in pairs(boundText) do n = n + 1 end
    return n
end

--- Register a function RefreshTheme calls last, once per refresh: for state a
--- token cannot carry (a colour chosen per state at draw time).
function Skin.OnRefresh(fn)
    if type(fn) == "function" then refreshHooks[#refreshHooks + 1] = fn end
end

-- --------------------------------------------------------------- the type face
-- QM-033/035: draw QM's text in the face the player's UI already uses.
--   * S.GetFont() is the contract reader (path, flag); its flag is ignored --
--     every string keeps the flags it was created with;
--   * with no facade, EllesmereUI.GetFontPath(key) / EllesmereUI.EXPRESSWAY
--     (EllesmereUI.lua:1051/:2607, EllesmereUI_Fonts.lua:410) answer the same
--     question from the global side.
-- QM already owns every fontstring it draws, so this RE-FONTS them: family
-- only. Size and flags are read back off the string and passed straight
-- through unless the caller names its own, and colour is never touched.
-- No EllesmereUI at all: nothing happens, the Blizzard template font survives
-- and the addon looks exactly as it did before this pass.
local fontPath          -- the cached answer; nil = no EUI (or not resolvable yet)
local fontResolved = false
local fonted = {}       -- every string handed to Skin.Font, in creation order

local function ResolveFontPath()
    local s = Facade()
    if s and type(s.GetFont) == "function" then
        local ok, path = pcall(s.GetFont)
        if ok and type(path) == "string" and path ~= "" then return path end
        if not ok then Skin.stats.readerErrors = Skin.stats.readerErrors + 1 end
    end
    local eui = rawget(_G, "EllesmereUI")
    if type(eui) ~= "table" then return nil end
    local get = eui.GetFontPath
    if type(get) == "function" then
        local ok, path = pcall(get, "facteur")
        if ok and type(path) == "string" and path ~= "" then return path end
    end
    local exp = eui.EXPRESSWAY
    if type(exp) == "string" and exp ~= "" then return exp end
    return nil
end

--- The font path QM draws with, or nil when EllesmereUI is not installed.
--- Resolved once and cached; `refresh` re-reads EUI (a theme or font change
--- moves it) -- Skin.RefreshFonts does that for every string QM owns.
function Skin.FontPath(refresh)
    if refresh or not fontResolved then
        fontPath = ResolveFontPath()
        fontResolved = true
    end
    return fontPath
end

--- Re-font ONE fontstring in the UI's face. Size (and flags) come off the
--- string itself unless the caller passes them; returns the string so a
--- creation site stays one line. A no-op without EllesmereUI.
function Skin.Font(fs, size, flags)
    if type(fs) ~= "table" or type(fs.SetFont) ~= "function" then return fs end
    if not rawget(fs, "__qmFonted") then
        rawset(fs, "__qmFonted", true)
        fonted[#fonted + 1] = fs
    end
    local path = Skin.FontPath()
    if not path then return fs end
    local sz, fl = size, flags
    if (sz == nil or fl == nil) and type(fs.GetFont) == "function" then
        local ok, _, curSize, curFlags = pcall(fs.GetFont, fs)
        if ok then
            if sz == nil then sz = curSize end
            if fl == nil then fl = curFlags end
        end
    end
    -- Read the shadow BEFORE the swap: a face change can drop the template's
    -- shadow, and the text sits on a near-black ground. Both getters are on
    -- 16001 (wow_api_diff), and both are pcall'd so a string without one is
    -- simply left alone.
    local shadow
    if type(fs.GetShadowColor) == "function" then
        local okC, r, g, b, a = pcall(fs.GetShadowColor, fs)
        local okO, x, y = pcall(fs.GetShadowOffset, fs)
        if okC and okO and r ~= nil and x ~= nil then shadow = { r, g, b, a, x, y } end
    end
    fs:SetFont(path, tonumber(sz) or 12, fl or "")
    if shadow then
        pcall(fs.SetShadowColor, fs, shadow[1], shadow[2], shadow[3], shadow[4])
        pcall(fs.SetShadowOffset, fs, shadow[5], shadow[6])
    end
    return fs
end

--- QM-037 + QM-070: EUI's flag for the user's UI font (S.GetFont's 2nd return).
--- 16001 has no font-weight API, so this is the only "heavier" lever the skin
--- contract offers; nil when EUI is absent or publishes none.
--- QM-070: NO band applies this PER CONTROL. It made the Fill CTA draw an
--- outline while the REFRESH ghost beside it stayed plain -- 10 px of ink next
--- to 8 px at the same stated 8 physical px -- and every box "fix" that
--- followed tuned the outlined string instead of asking why only it was
--- outlined. A band that wants the outline gives it to every label in the
--- band; a single control inside a band does not get a flag of its own.
function Skin.FontFlags()
    local s = Facade()
    if s and type(s.GetFont) == "function" then
        local ok, _, flags = pcall(s.GetFont)
        if ok and type(flags) == "string" and flags ~= "" then return flags end
        if not ok then Skin.stats.readerErrors = Skin.stats.readerErrors + 1 end
    end
    return nil
end

--- QM-037 + QM-070: re-font ONE string as a label of its BAND: the theme FACE
--- at `size`, on the string's OWN flags. The face and the size are the band's
--- rules; the FLAGS belong to the string -- the same contract `ApplyPx` keeps
--- for every other string QM sizes. Forcing EUI's `Skin.FontFlags()` here is
--- what made the CTA 25 % heavier than the ghost beside it at an identical 8
--- physical px (QM-070), so it no longer reads that reader at all. Without
--- EllesmereUI the template's face is kept and only the size moves.
function Skin.ActionFont(fs, size)
    if type(fs) ~= "table" or type(fs.SetFont) ~= "function" then return fs end
    -- Read the string's own face and flags exactly as ApplyPx does: "" is a
    -- real answer (a plain template face), not a missing one.
    local face, flags
    if type(fs.GetFont) == "function" then
        local ok, f, _, fl = pcall(fs.GetFont, fs)
        if ok then
            face = (type(f) == "string" and f ~= "") and f or nil
            flags = type(fl) == "string" and fl or ""
        end
    end
    flags = type(flags) == "string" and flags or ""
    if not Skin.FontPath() then
        if face then fs:SetFont(face, size, flags) end
        return fs
    end
    return Skin.Font(fs, size, flags)
end

--- QM-033: re-read EUI's face and re-apply it to every string QM owns. EUI can
--- register or re-theme after load, and a skin that repaints its own children
--- can leave our path stale -- UI/Eui.lua calls this from the skin replay.
--- Returns how many strings it re-fonted.
function Skin.RefreshFonts()
    Skin.FontPath(true)
    for i = 1, #fonted do
        local fs = fonted[i]
        if fs then Skin.Font(fs) end
    end
    return #fonted
end

--- QM-035: the one entry point a theme change comes through. Re-reads the
--- readers into the tokens, repaints every remembered widget, re-fonts every
--- string, then runs the OnRefresh hooks -- once, however many properties the
--- user changed. Nothing is destroyed or re-created: the same frames keep their
--- names, parents, scroll positions and scripts. A refresh that is already
--- running swallows a re-entry. Returns how many refreshes have run.
function Skin.RefreshTheme()
    if refreshing then return Skin.stats.refreshes end
    refreshing = true
    pcall(function()
        Skin.Derive()
        for tex, rec in pairs(boundTex) do
            local t = T[rec[1]] or R[rec[1]]
            if t then pcall(tex.SetVertexColor, tex, t[1], t[2], t[3], rec[2] or t[4]) end
        end
        for fs, rec in pairs(boundText) do
            local t = T[rec[1]] or R[rec[1]]
            if t then pcall(fs.SetTextColor, fs, t[1], t[2], t[3], rec[2] or t[4]) end
        end
        Skin.RefreshFonts()
        for i = 1, #refreshHooks do pcall(refreshHooks[i]) end
    end)
    refreshing = false
    Skin.stats.refreshes = Skin.stats.refreshes + 1
    return Skin.stats.refreshes
end

local function Solid(parent, layer, sub, col, alpha)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, math.max(-8, math.min(7, sub or 0)))
    t:SetTexture(WHITE)
    Skin.Tint(t, col, alpha)
    return t
end

local function Pixel(frame)
    local util = rawget(_G, "PixelUtil")
    if util and type(util.GetNearestPixelSize) == "function"
        and frame and frame.GetEffectiveScale then
        local ok, v = pcall(util.GetNearestPixelSize, 1, frame:GetEffectiveScale() or 1, 1)
        if ok and type(v) == "number" and v > 0 then return v end
    end
    return 1
end

--- The nearest real device pixel at `frame`'s scale (1 without PixelUtil).
function Skin.Px(frame)
    return Pixel(frame)
end

--- QM-218: an item icon's quality ring, in UI units. The ring is ONE DEVICE
--- pixel on every side, so it cannot be a 1-UI-unit margin: at the player's
--- uiScale 0.64 one DEVICE pixel is 1.5625 UI units (0.64 device px per UI
--- unit), and a bare 1 UI unit draws 0.64 px -- the client snaps that to 1 px
--- on one edge and to nothing (or 2) on the other.
--- Returns `rim` (UI units between the icon's edge and the plate's) and the
--- plate's edge, both derived from the icon's own size in UI units.
function Skin.IconRing(iconPx)
    local rim = Skin.PhysPx(1)
    return rim, (tonumber(iconPx) or 16) + 2 * rim
end

--- A one-pixel hairline on all four edges of `target`. Returns the edges.
function Skin.Border(target, col, px)
    if not target then return {} end
    px = px or Pixel(target)
    local edges = {}
    local function edge(anchor, x1, y1)
        local t = Solid(target, "BORDER", 8, col)
        t:SetPoint(anchor, target, anchor, x1, y1)
        t:SetHeight(px)
        edges[#edges + 1] = t
        return t
    end
    local top = edge("TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", target, "TOPRIGHT", 0, 0)
    local bottom = edge("BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", target, "BOTTOMRIGHT", 0, 0)
    for _, side in ipairs({ "LEFT", "RIGHT" }) do
        local t = Solid(target, "BORDER", 8, col)
        t:SetPoint("TOP" .. side, target, "TOP" .. side, 0, 0)
        t:SetPoint("BOTTOM" .. side, target, "BOTTOM" .. side, 0, 0)
        t:SetWidth(px)
        edges[#edges + 1] = t
    end
    return edges
end

--- QM-018: the "you can drop an item here" state for a section header. A
--- one-pixel accent outline (Skin.Border) plus a faint accent wash, built once
--- per header and toggled after that -- the tokens are accent / accentPress, so
--- a palette move carries the highlight with it. 16001 has no texture
--- gradients (SetGradientAlpha is absent on every flavor), so this is a flat
--- wash, not a glow. (Accent job 1: selection -- the drop target is picked.)
function Skin.DropTarget(target, on)
    if not target then return end
    local box = target.__qmDropBox
    if not box then
        box = { edges = Skin.Border(target, T.accent, Pixel(target)) }
        local wash = Solid(target, "BACKGROUND", 1, T.accentPress)
        wash:SetAllPoints(target)
        box.wash = wash
        target.__qmDropBox = box
    end
    for _, edge in ipairs(box.edges) do
        if on then edge:Show() else edge:Hide() end
    end
    if box.wash then
        if on then box.wash:Show() else box.wash:Hide() end
    end
    target.__dropOn = on and true or false
    return target.__dropOn
end

--- The title band: a panel ground across the top `height` of the window and a
--- one-pixel catch-light on its top edge. Call once, at build time.
function Skin.HeaderBar(frame, height, px)
    if not frame or frame.__qmHeaderBar then return frame and frame.__qmHeaderBar end
    px = px or Pixel(frame)
    height = tonumber(height) or 38
    local bar = Solid(frame, "BACKGROUND", -6, T.panel)
    bar:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -px)
    bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -px, -px)
    bar:SetHeight(height - px)
    local catch = Solid(frame, "BORDER", 5, T.catch)
    catch:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
    catch:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 0, 0)
    catch:SetHeight(px)
    frame.__qmHeaderBar = bar
    frame.__qmHeaderCatch = catch
    return bar
end

--- A one-pixel rule across the window at `y` units below its top. (QM-035: a
--- hairline, not an accent -- the accent has three jobs and this is none.)
--- The function keeps its QM-013 name; the stored frame field is __qmAccentRule.
function Skin.AccentRule(frame, y, px)
    if not frame then return end
    px = px or Pixel(frame)
    local rule = Solid(frame, "BORDER", 7, T.divider)
    rule:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -(tonumber(y) or 0))
    rule:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -px, -(tonumber(y) or 0))
    rule:SetHeight(px)
    frame.__qmAccentRule = rule
    return rule
end

--- The version chip in the title band: "v0.15.3" on a hairline box. It never
--- takes a click, so a drag on the band still moves the window.
function Skin.VersionChip(parent, anchorTo)
    if not parent or parent.__qmVersionChip then return parent and parent.__qmVersionChip end
    local chip = CreateFrame("Frame", nil, parent)
    chip:SetSize(58, 16)
    if anchorTo then
        chip:SetPoint("RIGHT", anchorTo, "LEFT", -8, 0)
    else
        chip:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -40, -11)
    end
    if chip.EnableMouse then chip:EnableMouse(false) end

    local bg = Solid(chip, "BACKGROUND", -3, T.panelAlt, FALLBACK.alpha.versionChip)
    bg:SetAllPoints(chip)
    Skin.Border(chip, T.rowLine, Pixel(chip))

    local label = ns.FontString(chip, nil, "OVERLAY", "GameFontNormalSmall")
    -- QM-061: the version chip is small text in the title band, so it states
    -- its size in PHYSICAL pixels like the rest of the window.
    Skin.TextPx(label, Skin.PX.meta)
    label:SetPoint("CENTER", chip, "CENTER", 0, 0)
    label:SetJustifyH("CENTER")
    label:SetWordWrap(false)
    label:SetText("v" .. tostring(ns.version or "?"))
    Skin.Text(label, T.textMuted)
    chip.label = label
    parent.__qmVersionChip = chip
    return chip
end

--- Alternate-row band: a black overlay, stronger on even rows (QM-035:
--- EllesmereUI's 0.1 / 0.2 pair, replacing a single faint white band on even
--- rows). `index` is the row's 1-based draw position. Creates the texture on
--- first use.
function Skin.RowStripe(row, index)
    if not row then return end
    local tok = ((tonumber(index) or 0) % 2 == 0) and T.stripeEven or T.stripeOdd
    local t = row.__qmStripe
    if not t then
        t = Solid(row, "BACKGROUND", -6, tok)
        t:SetAllPoints(row)
        row.__qmStripe = t
    else
        Skin.Tint(t, tok)
    end
    t:Show()
    return t
end

--- Section header polish: a hairline under the whole header and a soft pill
--- behind the count. Call once, after the header's count exists. (QM-035: the
--- underline is no longer accent-coloured; the header text is textSection.)
function Skin.HeaderPolish(h)
    if not h or h.__qmPolished then return h end
    h.__qmPolished = true
    local rule = Solid(h, "BORDER", 9, T.divider)
    rule:SetPoint("BOTTOMLEFT", h, "BOTTOMLEFT", 10, 0)
    rule:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", -10, 0)
    -- QM-218: one DEVICE pixel, stated through the scale. A bare 1 is 1.56
    -- device px at uiScale 0.64 and the client snaps it to 2 on some rows.
    rule:SetHeight(Skin.PhysPx(1))
    h.__qmRule = rule

    if h.count then
        local badge = Solid(h, "BACKGROUND", -2, T.badge)
        badge:SetPoint("LEFT", h.count, "LEFT", -5, 0)
        badge:SetPoint("RIGHT", h.count, "RIGHT", 5, 0)
        badge:SetHeight(14)
        h.__qmBadge = badge
    end
    return h
end

--- Pressed state for a clickable chip: an accent wash while the mouse is
--- down. The verdict colours themselves are never touched, so PaintChip can
--- repaint over this at any time.
function Skin.ChipPress(chip)
    if not chip or chip.__qmPress then return end
    -- Below the label: the wash tints the chip, never the text on it.
    local press = Solid(chip, "BACKGROUND", -1, T.accentPress)
    press:SetAllPoints(chip)
    press:Hide()
    chip.__qmPress = press
    chip:SetScript("OnMouseDown", function(self)
        local p = self.__qmPress
        if p then p:Show() end
    end)
    chip:SetScript("OnMouseUp", function(self)
        local p = self.__qmPress
        if p then p:Hide() end
    end)
    chip:SetScript("OnHide", function(self)
        local p = self.__qmPress
        if p then p:Hide() end
    end)
end

--- A one-pixel hairline under a section title (a FontString), drawn on the
--- window so it never depends on the FontString being able to parent a
--- texture. `width` defaults to the title's own measured width.
function Skin.TitleRule(frame, fs, width, px)
    if not frame or not fs or fs.__qmUnderline then return fs and fs.__qmUnderline end
    px = px or Pixel(frame)
    local w = tonumber(width)
    if not w or w <= 0 then
        local ok, v = pcall(function() return fs:GetStringWidth() end)
        w = (ok and tonumber(v)) or 0
        if w <= 0 then w = 80 end
    end
    local rule = Solid(frame, "BORDER", 9, T.divider)
    rule:SetPoint("BOTTOMLEFT", fs, "BOTTOMLEFT", 0, -3)
    rule:SetWidth(w)
    rule:SetHeight(px)
    fs.__qmUnderline = rule
    return rule
end

--- The window ground: a full-frame wash plus the one-pixel light outline --
--- the same pair UI/Main.lua draws for /fac, reused by the settings page so the
--- two windows read as one addon. `col` defaults to the window ground token.
function Skin.Ground(frame, px, col)
    if not frame then return end
    if frame.__qmGround then return frame.__qmGround end
    px = px or Pixel(frame)
    local ground = Solid(frame, "BACKGROUND", -7, col or T.bg)
    ground:SetAllPoints(frame)
    frame.__qmGround = ground
    frame.__qmGroundEdges = Skin.Border(frame, T.border, px)
    return ground
end

--- A popup/list ground: the panel token instead of the window ground, with the
--- same hairline outline. Same idempotence as Ground.
function Skin.Popup(frame, px)
    if not frame then return end
    if frame.__qmPopup then return frame.__qmPopup end
    local t = Solid(frame, "BACKGROUND", -7, T.panel)
    t:SetAllPoints(frame)
    frame.__qmPopup = t
    frame.__qmPopupEdges = Skin.Border(frame, T.border, px or Pixel(frame))
    return t
end

--- A footer band across the bottom `height` of the window, closed by a
--- one-pixel divider on its top edge. Call once, at build time.
function Skin.FooterBar(frame, height, px)
    if not frame or frame.__qmFooterBar then return frame and frame.__qmFooterBar end
    px = px or Pixel(frame)
    height = tonumber(height) or 56
    local bar = Solid(frame, "BACKGROUND", -6, T.footer)
    bar:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", px, px)
    bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -px, px)
    bar:SetHeight(height - px)
    local div = Solid(frame, "BORDER", 6, T.divider)
    div:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
    div:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 0, 0)
    div:SetHeight(px)
    frame.__qmFooterBar = bar
    frame.__qmFooterDiv = div
    return bar
end

--- Selected/active state for a chip that is a toggle (the mute chips, the
--- range chips): a one-pixel accent box, no colour change. (Accent job 2.)
function Skin.ChipActive(chip, on)
    if not chip then return end
    local edges = chip.__qmActive
    if not edges then
        edges = Skin.Border(chip, T.accent, Pixel(chip))
        chip.__qmActive = edges
    end
    for _, e in ipairs(edges) do
        if on then e:Show() else e:Hide() end
    end
end

--- QM-030: one control, one glyph. The plain button comes from ns.CloseButton
--- (Core/Core.lua), wears the skin's type colour here, and is then handed to
--- EllesmereUI's house close skin. That skin paints its own X texture over the
--- button (EllesmereUIBlizzardSkin_WindowEngine.lua: WSkin.CloseButton ->
--- atlas "uitools-icon-close"), so Eui hides our fontstring the moment the skin
--- lands: with EUI and without it the player sees exactly one glyph, never two.
function Skin.CloseButton(parent, size, x, y)
    local btn = ns.CloseButton(parent, size, x, y)
    if not btn then return end
    local glyph = btn.__qmGlyph
    if glyph then Skin.Text(glyph, T.text, FALLBACK.alpha.glyph) end
    local eui = ns.Eui
    if type(eui) == "table" and type(eui.CloseButton) == "function" then
        pcall(eui.CloseButton, btn)
    end
    return btn
end

--- QM-017: the fold caret -- Polestar Hairline's open-chevron FORM, drawn from
--- Blizzard's WHITE8X8 so the look is the same with or without Polestar and no
--- GPL art ships inside this addon. Polestar's own 128px dart.tga (an open
--- chevron with a second, smaller chevron nested in it) reads as grey mush at
--- 12px, so the whole glyph here is two 7-unit hairlines.
---
--- QM-030: the small turned square inside the apex (the dart) is gone. At
--- CARET_ARM = 7 it clumped at the tip and the player read the caret as a third
--- mark next to the two arms; two hairlines alone are the glyph.
---
--- Closed points right, open points down (the old ">" / "v"). Both poses use the
--- same pair of bars, at +45 and -45: only their centres move round the apex, so
--- the shape comes out right whichever sign the client gives a positive angle.
local CARET_CX = 16      -- the caret box's centre, from the header's left edge
local CARET_APEX = 2.6   -- apex, from the box centre, along the pointing axis
local CARET_ARM = 7      -- one hairline's length

--- A two-hairline open chevron drawn on `parent` (a section header). Returns a
--- table with:SetOpen(open); safe to call on nil. The header
--- gets one, built once and turned on every draw.
function Skin.Caret(parent, col)
    if not parent then return end
    local c = parent.__qmCaret
    if c then return c end
    local px = Pixel(parent)
    col = col or T.textDim
    local H = CARET_ARM / 2 / math.sqrt(2)   -- an arm's half-length per axis
    local A = CARET_APEX

    local function bar(w, h)
        local t = Solid(parent, "ARTWORK", 1, col)
        t:SetSize(w, h)
        return t
    end
    local up, down = bar(CARET_ARM, px), bar(CARET_ARM, px)
    up:SetRotation(math.rad(45))
    down:SetRotation(math.rad(-45))

    c = { arms = { up, down }, open = true }

    local function put(t, x, y)
        t:ClearAllPoints()
        t:SetPoint("CENTER", parent, "LEFT", CARET_CX + x, y)
    end

    function c:SetOpen(open)
        self.open = open and true or false
        if self.open then
            -- apex down: both arms rise away from it
            put(up, H, -A + H)
            put(down, -H, -A + H)
        else
            -- apex right: both arms fall away to the left
            put(up, A - H, -H)
            put(down, A - H, H)
        end
        return self
    end

    c:SetOpen(true)
    parent.__qmCaret = c
    return c
end

Skin.Derive()
ns.Skin = Skin
