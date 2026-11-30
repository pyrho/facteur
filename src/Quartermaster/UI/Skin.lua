-- UI/Skin.lua
-- QM-013: the display layer. The tokens below are copied from Polestar's
-- Hairline skin (Polestar_Skins/Skins/Hairline/Hairline.lua, v0.4.3.1, GPL):
-- near-black glass grounds, one-pixel light hairlines instead of panels, one
-- blue accent, room round the text. No Polestar code runs here and no
-- Polestar file is required -- everything is drawn with Blizzard's WHITE8X8,
-- so the look is the same in a mailbox queue with or without EllesmereUI.
--
-- Forever 16001 has no texture gradients (SetGradientAlpha is not in the
-- client), so "gradient or accent line" is the accent line: flat bands worn
-- with hairlines.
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

-- The token set. Names match the keys UI/Main.lua already reads (bg, panel,
-- panelAlt, footer, text, textDim, textMuted, border, hover, selBg, accent,
-- catch, thumb, thumbHi) so the palette can be swapped wholesale, plus the
-- extra washes this pass draws with (stripe, rowLine, divider, accentRule,
-- accentPress, badge).
local T = {
    -- grounds: near-black glass
    bg        = hex("#0a0b0ef0"),  -- window ground at 0.94
    panel     = hex("#0d0f13"),    -- title band, bulk bar
    panelAlt  = hex("#12151a"),    -- chips, buttons, input boxes
    footer    = hex("#07080a"),    -- footer band
    -- type
    text      = hex("#f4f5f7"),
    textDim   = hex("#c2c5cc"),
    textMuted = hex("#91959e"),
    -- hairlines and washes
    border    = hex("#ffffff2e"),  -- the window's one-pixel light outline
    divider   = hex("#ffffff14"),  -- rules between bands
    rowLine   = hex("#ffffff0d"),
    stripe    = hex("#ffffff0a"),  -- alternate row band
    hover     = hex("#ffffff12"),  -- row / button hover wash
    selBg     = hex("#ffffff17"),  -- selected row wash
    catch     = hex("#ffffff14"),  -- catch-light on the top edge of a band
    badge     = hex("#ffffff10"),  -- count pill behind a section count
    thumb     = hex("#ffffff38"),
    thumbHi   = hex("#ffffff59"),
    -- the one accent
    accent      = hex("#58a6ffe6"),  -- selection outline
    accentRule  = hex("#58a6ff8c"),  -- header / section underline
    accentPress = hex("#58a6ff2e"),  -- chip pressed wash
}

Skin.T = T
Skin.name = "Hairline"
Skin.source = "Polestar_Skins/Skins/Hairline (tokens only)"
--- How many tokens the set carries (a test pins this, so a lost key is loud).
Skin.tokenCount = 20

-- --------------------------------------------------------------- the type face
-- QM-033: draw QM's text in the face the player's UI already uses. When
-- EllesmereUI is installed it owns the game's UI font:
--   * `EllesmereUI.EXPRESSWAY` is its default face -- locale-aware, set at
--     EllesmereUI.lua:1051 and again at :2607 (`LOCALE_FONT_FALLBACK or
--     MEDIA_PATH.."fonts\\EUI Highway.ttf"`);
--   * `EllesmereUI.GetFontPath(key)` resolves a per-module override on top of
--     that (EllesmereUI_Fonts.lua:410) -- the same call EUI's own minimap uses
--     in EUI_Minimap_Tooltips.lua:142. It answers the global font when no
--     override exists and nil only when the font DB is not up yet.
-- QM already owns every fontstring it draws, so this RE-FONTS them: family
-- only. Size and flags are read back off the string and passed straight
-- through unless the caller names its own, and colour is never touched.
-- No EllesmereUI at all: nothing happens, the Blizzard template font survives
-- and the addon looks exactly as it did before this pass.
local fontPath          -- the cached answer; nil = no EUI (or not resolvable yet)
local fontResolved = false
local fonted = {}       -- every string handed to Skin.Font, in creation order

local function ResolveFontPath()
    local eui = rawget(_G, "EllesmereUI")
    if type(eui) ~= "table" then return nil end
    local get = eui.GetFontPath
    if type(get) == "function" then
        local ok, path = pcall(get, "quartermaster")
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

local function Solid(parent, layer, sub, col, alpha)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, math.max(-8, math.min(7, sub or 0)))
    t:SetTexture(WHITE)
    local a = alpha
    if a == nil then a = col[4] or 1 end
    t:SetVertexColor(col[1], col[2], col[3], a)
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
--- wash, not a glow.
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

--- A one-pixel accent rule across the window at `y` units below its top.
function Skin.AccentRule(frame, y, px)
    if not frame then return end
    px = px or Pixel(frame)
    local rule = Solid(frame, "BORDER", 7, T.accentRule)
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

    local bg = Solid(chip, "BACKGROUND", -3, T.panelAlt, 0.9)
    bg:SetAllPoints(chip)
    Skin.Border(chip, T.rowLine, Pixel(chip))

    local label = ns.FontString(chip, nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("CENTER", chip, "CENTER", 0, 0)
    label:SetJustifyH("CENTER")
    label:SetWordWrap(false)
    label:SetText("v" .. tostring(ns.version or "?"))
    label:SetTextColor(T.textMuted[1], T.textMuted[2], T.textMuted[3])
    chip.label = label
    parent.__qmVersionChip = chip
    return chip
end

--- Alternate-row band. `index` is the row's 1-based draw position; even rows
--- carry the faint band. Creates the texture on first use.
function Skin.RowStripe(row, index)
    if not row then return end
    local t = row.__qmStripe
    if not t then
        t = Solid(row, "BACKGROUND", -6, T.stripe)
        t:SetAllPoints(row)
        row.__qmStripe = t
    end
    if (tonumber(index) or 0) % 2 == 0 then t:Show() else t:Hide() end
    return t
end

--- Section header polish: an accent underline under the whole header and a
--- soft pill behind the count. Call once, after the header's count exists.
function Skin.HeaderPolish(h)
    if not h or h.__qmPolished then return h end
    h.__qmPolished = true
    local rule = Solid(h, "BORDER", 9, T.accentRule, 0.55)
    rule:SetPoint("BOTTOMLEFT", h, "BOTTOMLEFT", 10, 0)
    rule:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", -10, 0)
    rule:SetHeight(1)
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

--- A one-pixel accent underline under a section title (a FontString), drawn on
--- the window so it never depends on the FontString being able to parent a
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
    local rule = Solid(frame, "BORDER", 9, T.accentRule, 0.55)
    rule:SetPoint("BOTTOMLEFT", fs, "BOTTOMLEFT", 0, -3)
    rule:SetWidth(w)
    rule:SetHeight(px)
    fs.__qmUnderline = rule
    return rule
end

--- The window ground: a full-frame wash plus the one-pixel light outline --
--- the same pair UI/Main.lua draws for /qm, reused by the settings page so the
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

--- Selected/active state for a chip that is a toggle (the mute chips): a
--- one-pixel accent box, no colour change.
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
    if glyph then glyph:SetTextColor(T.text[1], T.text[2], T.text[3], 0.95) end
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
--- QM-030: the small turned square inside the apex ("the dart") is gone. At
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

ns.Skin = Skin
