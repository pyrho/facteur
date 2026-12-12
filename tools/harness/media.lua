-- media.lua -- QM-056 evidence: the minimap button wears the addon's own mark.
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN,
-- so it runs on its own:
--
--   node run.js <addonDir> harness.lua media.lua
--
--   [1]  the button draws the mark: its icon texture path is exactly
--        Interface\AddOns\Facteur\Media\FacteurIcon32 -- forward-slashed data
--        path, no extension, the addon's OWN folder name (taken from the toc
--        that ships beside it, not typed in twice) -- drawn 1:1 at 32x32 with
--        no SetTexCoord crop (the old 0.07 inset would eat the rim).
--   [2]  one border, one owner: the art carries its own black rim, so the two
--        Blizzard overlays (minimap ring, tracking border) are HIDDEN while the
--        HIGHLIGHT glow is still drawn and still covers the icon. Exactly two
--        textures of the button are visible, and one of them is the mark.
--   [3]  the shipped file: Media/FacteurIcon32.tga exists in src/, and the real
--        bytes parse as a TGA -- idLength 0, imageType 2 (uncompressed true
--        colour), 32x32, 32 bits per pixel, descriptor 0x28 (top-left origin,
--        8 alpha bits), body of exactly 32*32*4 = 4096 bytes. The path the code
--        asks for is the file that ships (no dangling texture).
--   [4]  no Blizzard icon is borrowed anywhere: no Interface\Icons\ path in ANY
--        text file of the tree (lua or toc), the toc's ## IconTexture names the
--        mark, and the toc lists no Media\ line -- textures are loaded by path,
--        and a Media line in the toc breaks the addon's load.
--   [5]  nothing else about the button moved: 32x32, placed on the minimap ring
--        at radius 80 from the remembered angle, left-click opens the bag
--        verdicts, right-click the settings page, drag and tooltip handlers
--        still installed.
--   [6]  QM-059/QM-064/QM-069: the WINDOW's title band carries the same mark,
--        16x16 at uiScale 1.0 (>= 16 PHYSICAL px at every scale), anchored by
--        its CENTRE 16 px in from the window's left edge and centred in the
--        band Skin.HeaderBar built; its vertex colour is WHITE -- brand art
--        with its own palette, never the live accent (a theme change must not
--        paint it flat blue) -- the title starts to the RIGHT of it with its
--        6 px gap intact, and the shipped file is a 16x16 / 32-bit / type-2 TGA.
--   [7]  QM-069: the mark's WHOLE rect lies inside that band at uiScale
--        0.5 / 0.64 / 0.75 / 1.0 -- the band read from HeaderBar's own anchor
--        and height, the rect read from the anchor AS WRITTEN (a wrongly
--        anchored mark is measured where it is drawn, which is what the
--        pre-QM-069 check could not do) -- it does not overlap the title's
--        anchor (right + 6 <= left), it paints OVERLAY/7 on a host frame above
--        the window, it is centred in the band rather than merely inside it,
--        and /fac debug's `header` line states the same rect and device px.
--   [8]  QM-075: the mark is UNCOVERABLE. A texture on the window's own
--        ARTWORK layer is under anything a skin paints on a child frame one
--        level up (EllesmereUI installs exactly that and re-sketches on every
--        show), which is why the player reported "still no logo" three times.
--        The mark now has its own host frame -- a Frame child of the window,
--        frame level + 6, inset to the header band, EnableMouse(false) -- and
--        paints OVERLAY at sublevel 7. These checks pin each of those facts,
--        run a real hit test at the centre of the title band (the window must
--        still win, or the drag dies), build the synthetic EUI sheet at
--        window+1 over the band and assert the mark still draws above it, and
--        read /fac debug's coverability line (layer/sublevel, both frame
--        levels, host mouse state, shown) with real numbers.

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

-- QM-229: TWO shipped files, one master. MARK is the 128px master the header
-- badge and the collapsed mark draw (never upscaled); ICON is the 64px
-- minimap icon, box-filtered down from that same master (the client draws it at
-- 32 device px, and a 64px source is the smallest that survives that draw).
local MARK = "Interface\\AddOns\\Facteur\\Media\\FacteurIcon128"
local ICON = "Interface\\AddOns\\Facteur\\Media\\FacteurIcon64"
-- QM-064 -> QM-229: the window header's badge is the MARK ART now (the player
-- picked it), drawn at >= 16 PHYSICAL pixels and never larger than its source.
-- QM-119's solid accent plate + serif F is retired; SOLID stays here only as
-- the NEGATIVE control (a badge that went back to a plain plate must fail).
local SOLID = "Interface\\Buttons\\WHITE8X8"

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

--- Wrap CreateFrame BEFORE the load. The strict stub records size and shown
--- state; what it forgets is what the mark is made of: the texture each
--- SetTexture asked for, and what SetTexCoord / SetAllPoints were given.
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        local ct = w.CreateTexture
        w.CreateTexture = function(self, n, layer, ...)
            local t = ct(self, n, layer, ...)
            rawset(t, "__texname", n)
            rawset(t, "__layer", layer)
            -- QM-075: the 4th argument of CreateTexture is the SUBLEVEL on 16001
            -- (SimpleFrameAPI: CreateTexture(name?, drawLayer?, templateName?,
            -- subLevel?)), and a region answers both back through
            -- SimpleRegionAPI:GetDrawLayer. Both are recorded so the suite can
            -- prove the mark out-paints anything the page creates.
            local _tmpl, sub = ...
            rawset(t, "__sub", sub)
            t.GetDrawLayer = function(s) return rawget(s, "__layer"), rawget(s, "__sub") end
            t.SetDrawLayer = function(s, l, sb)
                rawset(s, "__layer", l)
                if sb ~= nil then rawset(s, "__sub", sb) end
            end
            t.SetTexture = function(s, path) rawset(s, "__tex", path) end
            t.SetTexCoord = function(s, ...) rawset(s, "__tc", { ... }) end
            t.SetAllPoints = function(s, target) rawset(s, "__all", target) end
            -- QM-059: the mark's anchor has to be readable -- a texture's methods
            -- come off its own __index, not the frame's, so wrap it here.
            t.SetPoint = function(s, ...)
                local pts = rawget(s, "__pts") or {}
                pts[#pts + 1] = { ... }
                rawset(s, "__pts", pts)
            end
            -- QM-059: what the header mark is TINTED with, and how many times a
            -- refresh repainted it.
            t.SetVertexColor = function(s, r, g, b, a)
                rawset(s, "__vc", { r, g, b, a })
                rawset(s, "__vcn", (rawget(s, "__vcn") or 0) + 1)
            end
            return t
        end
        -- QM-059: the title has to sit to the RIGHT of the mark, so the suite
        -- needs the points the fontstring was anchored with (the strict stub
        -- records none).
        local cfs = w.CreateFontString
        w.CreateFontString = function(self, ...)
            local f = cfs(self, ...)
            f.SetPoint = function(s, ...)
                local pts = rawget(s, "__pts") or {}
                pts[#pts + 1] = { ... }
                rawset(s, "__pts", pts)
            end
            return f
        end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        -- QM-075: EnableMouse/IsMouseEnabled are real on 16001
        -- (SimpleScriptRegionAPI); the strict stub drops the state. The mark's
        -- host MUST be mouse-transparent or the title band stops dragging, so
        -- the state has to be observable. SetAllPoints is recorded for the same
        -- reason: the synthetic EUI sheet is sized with it.
        w.EnableMouse = function(s, v) rawset(s, "__mouse", v and true or false) end
        w.IsMouseEnabled = function(s) return rawget(s, "__mouse") ~= false end
        w.SetAllPoints = function(s, target) rawset(s, "__all", target) end
        -- QM-075: the strict stub hides a frame's CHILDREN when the frame is
        -- hidden, but never shows them again (`Hide` cascades, `Show` does not),
        -- so after one Toggle every child of the window reads "hidden" for the
        -- rest of the load. A client does not work that way: Hide/Show set the
        -- frame's OWN flag and IsShown walks the parent chain. Model that here,
        -- or the hit test below measures a stale flag instead of the window the
        -- player sees.
        w.Hide = function(s)
            rawset(s, "__shown", false)
            local cb = rawget(s, "__scripts").OnHide
            if cb then pcall(cb, s) end
        end
        w.Show = function(s)
            rawset(s, "__shown", true)
            local cb = rawget(s, "__scripts").OnShow
            if cb then pcall(cb, s) end
        end
        w.IsShown = function(s)
            local f = s
            while f do
                if rawget(f, "__shown") == false then return false end
                f = rawget(f, "__parent")
            end
            return true
        end
        w.IsVisible = w.IsShown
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

local function world(files, uiScale)
    reset()
    frames = {}
    instrument()
    override("C_ChatInfo", { Print = function() end })
    -- QM-064: Skin.Scale reads C_CVar.GetCVar("uiScale") (that is how 16001
    -- publishes it), so a per-world cvar is how the badge's physical size gets
    -- measured at 0.5 / 0.64 / 1.0. With no cvar the stub answers 1.0.
    if uiScale then
        override("C_CVar", { GetCVar = function() return tostring(uiScale) end })
    end
    local ns = loadFresh(files)
    ns.db.roles = { bank = "Coppergate" }
    return ns
end

-- ------------------------------------------------------------------- readers
local function texturesOf(button)
    local found = {}
    for _, kid in ipairs(rawget(button, "__children") or {}) do
        if rawget(kid, "__kind") == "Texture" then found[#found + 1] = kid end
    end
    return found
end

local function shownTextures(button)
    local n = 0
    for _, t in ipairs(texturesOf(button)) do
        if t:IsShown() then n = n + 1 end
    end
    return n
end

--- The texture the button actually draws the mark into, found by name: the
--- ARTWORK texture whose path is not a Blizzard Interface\Minimap\ one.
local function markTexture(button)
    for _, t in ipairs(texturesOf(button)) do
        local p = rawget(t, "__tex")
        if type(p) == "string" and p:find("Interface\\AddOns\\", 1, true) then return t end
    end
    return button.icon
end

--- Hex from run.js -> a 1-based byte array. (fengari has no io.open, so the
--- suite cannot read the .tga itself; run.js hands the real bytes over.)
local function bytesOf(hex)
    local n = math.floor(#hex / 2)
    local b = {}
    for i = 0, n - 1 do
        b[i + 1] = tonumber(hex:sub(i * 2 + 1, i * 2 + 2), 16)
    end
    return b, n
end

local function u16(b, at) return b[at] + b[at + 1] * 256 end

--- Everything a .tga header says on 16001's image loader.
local function tgaHeader(hex)
    if type(hex) ~= "string" or #hex == 0 or #hex % 2 ~= 0 then return nil end
    local b, n = bytesOf(hex)
    if n < 18 then return nil end
    local h = {
        bytes = n,
        idLength = b[1],
        colorMapType = b[2],
        imageType = b[3],
        width = u16(b, 13),
        height = u16(b, 15),
        bits = b[17],
        descriptor = b[18],
    }
    h.body = n - 18 - h.idLength
    h.expectedBody = h.width * h.height * math.floor(h.bits / 8)
    return h
end

local function srcText(name)
    for _, f in ipairs(_G.SRC_TEXT or {}) do
        if f.name == name then return f.code end
    end
    return nil
end

--- QM-069: the rect a region OCCUPIES, from the point the strict stub recorded
--- and the size it was given. An anchor is read AS WRITTEN -- a TOPLEFT pair IS
--- the top-left corner, a CENTER pair is the middle -- which is what lets a
--- wrongly-anchored mark be measured as DRAWN instead of as intended. (The old
--- block [7] took the anchor's Y as the top unconditionally: exactly the
--- assumption the bug made, which is why it stayed green.)
local function rectOf(pt, w, h)
    if type(pt) ~= "table" then return nil end
    w, h = tonumber(w) or 0, tonumber(h) or 0
    local x, y = tonumber(pt[4]) or 0, tonumber(pt[5]) or 0
    local point = tostring(pt[1])
    local left, top
    if point:find("LEFT", 1, true) then left = x
    elseif point:find("RIGHT", 1, true) then left = x - w
    else left = x - w / 2 end                   -- CENTER / TOP / BOTTOM
    if point:find("TOP", 1, true) then top = y
    elseif point:find("BOTTOM", 1, true) then top = y - h
    else top = y + h / 2 end                    -- CENTER / LEFT / RIGHT
    return { point = point, w = w, h = h, x = x, y = y,
        left = left, right = left + w, top = top, bottom = top - h }
end

--- QM-069: the title band AS Skin.HeaderBar BUILT IT -- its own anchor and its
--- own height off the frame it drew on, never HEAD_H re-derived here. The band
--- starts at the anchor's Y (one physical pixel down: `px`) and is `h` tall.
local function bandRect(win)
    local bar = win and rawget(win, "__qmHeaderBar")
    if not bar then return nil end
    local pt = (rawget(bar, "__pts") or {})[1]
    local h = rawget(bar, "__h")
    if type(pt) ~= "table" or type(h) ~= "number" then return nil end
    local top = tonumber(pt[5]) or 0
    return { top = top, bottom = top - h, h = h, px = -top,
        layer = rawget(bar, "__layer"), point = tostring(pt[1]) }
end

--- QM-075: every region under a frame, depth first. The mark no longer hangs
--- off the window directly -- it hangs off its own host frame -- so "the
--- window's children" is no longer where it lives.
local function descendants(f, acc)
    acc = acc or {}
    for _, kid in ipairs(rawget(f, "__children") or {}) do
        acc[#acc + 1] = kid
        descendants(kid, acc)
    end
    return acc
end

local function findNamed(root, name)
    for _, kid in ipairs(descendants(root)) do
        if rawget(kid, "__name") == name then return kid end
    end
    return nil
end

local LAYER_RANK = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5 }

--- Where a texture actually draws: its frame's level first (a higher frame
--- level covers anything below it, whatever the layer), then its draw layer,
--- then its sublevel inside that layer.
local function drawKey(tex)
    local parent = rawget(tex or {}, "__parent")
    return rawget(parent or {}, "__frameLevel") or 1,
        LAYER_RANK[rawget(tex or {}, "__layer") or ""] or 0,
        rawget(tex or {}, "__sub") or 0
end

local function drawsAbove(a, b)
    local la, ya, sa = drawKey(a)
    local lb, yb, sb = drawKey(b)
    if la ~= lb then return la > lb end
    if ya ~= yb then return ya > yb end
    return sa >= sb
end

--- QM-075: a frame's rect in WINDOW-LOCAL units (0,0 = the window's top-left,
--- y negative downwards), from the anchor it was given. A frame sized by
--- SetAllPoints takes its parent's rect. Only the anchors this window uses are
--- resolved (TOPLEFT/TOPRIGHT pairs, RIGHT, CENTER); anything else is "unknown"
--- and a hit test skips it rather than guess.
local function localRect(f, win)
    if f == win then
        local w, h = rawget(win, "__w"), rawget(win, "__h")
        if not w or not h then return nil end
        return { left = 0, top = 0, right = w, bottom = -h }
    end
    local parent = rawget(f or {}, "__parent")
    local pr = parent and localRect(parent, win)
    if not pr then return nil end
    local all = rawget(f, "__all")
    if all then
        local ar = localRect(all, win)
        if ar then return { left = ar.left, right = ar.right, top = ar.top, bottom = ar.bottom } end
    end
    local pts = rawget(f, "__pts") or {}
    local p, q = pts[1], pts[2]
    if type(p) ~= "table" then return nil end
    local point = tostring(p[1])
    local x, y = tonumber(p[4]) or 0, tonumber(p[5]) or 0
    local w, h = rawget(f, "__w") or 0, rawget(f, "__h") or 0
    local left
    if point:find("LEFT", 1, true) then left = pr.left + x
    elseif point:find("RIGHT", 1, true) then left = pr.right + x - w
    else left = pr.left + x - w / 2 end
    local top
    if point:find("TOP", 1, true) then top = pr.top + y
    elseif point:find("BOTTOM", 1, true) then top = pr.top + y + h
    else top = pr.top + y + h / 2 end
    local right = left + w
    if q and tostring(q[1]):find("RIGHT", 1, true) then
        right = pr.right + (tonumber(q[4]) or 0)
    end
    return { left = left, right = right, top = top, bottom = top - (h > 0 and h or 0) }
end

--- QM-075: the REAL hit test, as far as a stub can model it: the topmost SHOWN,
--- mouse-enabled frame whose rect contains the point wins (frame level, then
--- nothing else the window uses here). If the mark's host ever took the mouse,
--- this returns the host instead of the window -- and the title band would stop
--- dragging in game.
local function hitTest(win, x, y)
    local cands = { win }
    for _, f in ipairs(descendants(win)) do
        local kind = rawget(f, "__kind")
        if kind == "Frame" or kind == "Button" or kind == "EditBox" then cands[#cands + 1] = f end
    end
    local best, bestLevel = nil, -math.huge
    for _, f in ipairs(cands) do
        local r = localRect(f, win)
        if r and rawget(f, "__shown") ~= false and rawget(f, "__mouse") ~= false
            and x >= r.left - 1e-6 and x <= r.right + 1e-6
            and y <= r.top + 1e-6 and y >= r.bottom - 1e-6 then
            local lvl = rawget(f, "__frameLevel") or 1
            if lvl > bestLevel then best, bestLevel = f, lvl end
        end
    end
    return best, bestLevel
end

-- ===========================================================================
local function run(files)
    -- ============================================== [1] the mark is drawn
    do
        local ns = world(files)
        local button = ns.MinimapButton()
        check("[1] the minimap button builds", button ~= nil)
        local icon = markTexture(button)
        check("[1] (positive control: the button carries textures at all)",
            #texturesOf(button) >= 3, #texturesOf(button))
        check("[1] the icon texture asks for the addon's minimap icon (the 64px art)",
            icon and rawget(icon, "__tex") == ICON, icon and tostring(rawget(icon, "__tex")))
        check("[1] ...forward slashed path, addon folder Facteur, Media\\ subdirectory",
            icon and (function(p)
                return type(p) == "string" and not p:find("/", 1, true)
                    and p:find("AddOns\\Facteur\\", 1, true) ~= nil
                    and p:find("\\Media\\", 1, true) ~= nil
            end)(rawget(icon, "__tex")), icon and tostring(rawget(icon, "__tex")))
        check("[1] ...and no file extension (the client appends it)",
            icon and (function(p)
                return type(p) == "string" and not p:lower():find("%.tga$")
                    and not p:lower():find("%.blp$")
            end)(rawget(icon, "__tex")), icon and tostring(rawget(icon, "__tex")))
        -- the folder in the path is the folder the toc ships in: read it from
        -- the tree instead of trusting the constant twice.
        local tocName
        for _, f in ipairs(_G.SRC_TEXT or {}) do
            if f.name:find("%.toc$") then tocName = f.name end
        end
        local folder = tocName and tocName:gsub("%.toc$", "")
        check("[1] ...which is the folder this addon is installed as (from the toc name)",
            folder == "Facteur" and icon ~= nil
            and rawget(icon, "__tex"):find("AddOns\\" .. folder .. "\\", 1, true) ~= nil,
            tostring(tocName))
        -- drawn at 32: the art is 64x64 and the button is 32x32, so the client
        -- box-filters DOWN to the quad -- a downscale always has pixels to spare.
        -- (The 32px icon it replaced was drawn 1:1; QM-229's 64 source is the
        -- smallest that survives the draw, and an UPSCALE is what the card bans.)
        local bsz = { rawget(button, "__w"), rawget(button, "__h") }
        local isz = { icon and rawget(icon, "__w"), icon and rawget(icon, "__h") }
        check("[1] the mark is drawn at 32x32 from a bigger source (downscale, never an upscale)",
            isz[1] == 32 and isz[2] == 32 and bsz[1] == 32 and bsz[2] == 32,
            ("icon %sx%s, button %sx%s"):format(tostring(isz[1]), tostring(isz[2]),
                tostring(bsz[1]), tostring(bsz[2])))
        check("[1] ...with no SetTexCoord crop (the old inset would eat the rim)",
            icon ~= nil and rawget(icon, "__tc") == nil,
            icon and rawget(icon, "__tc") and "cropped")
    end

    -- ============================================== [2] one border, one owner
    do
        local ns = world(files)
        local button = ns.MinimapButton()
        local ring, border, glow
        for _, t in ipairs(texturesOf(button)) do
            local p = rawget(t, "__tex") or ""
            if p:find("UI-Minimap-Background", 1, true) then ring = t end
            if p:find("MiniMap-TrackingBorder", 1, true) then border = t end
            if p:find("ZoomButton-Highlight", 1, true) then glow = t end
        end
        check("[2] (positive control: the Blizzard ring, border and glow are all built)",
            ring ~= nil and border ~= nil and glow ~= nil)
        check("[2] Blizzard's minimap ring is hidden (the mark owns its rim)",
            ring ~= nil and ring:IsShown() == false)
        check("[2] Blizzard's tracking border is hidden",
            border ~= nil and border:IsShown() == false)
        check("[2] the HIGHLIGHT glow stays (mouse-over still lights the button)",
            glow ~= nil and glow:IsShown() == true and rawget(glow, "__tex") ~= nil,
            glow and tostring(rawget(glow, "__tex")))
        check("[2] ...and it still covers the icon it belongs to",
            glow ~= nil and rawget(glow, "__all") == markTexture(button),
            glow and tostring(rawget(glow, "__all")))
        check("[2] exactly two textures of the button are drawn: the mark and the glow",
            shownTextures(button) == 2, shownTextures(button))
        local drawnBlizzard, drawnMark = 0, 0
        for _, t in ipairs(texturesOf(button)) do
            if t:IsShown() then
                local p = rawget(t, "__tex") or ""
                if p:find("Interface\\Minimap\\", 1, true) then drawnBlizzard = drawnBlizzard + 1 end
                if p == ICON then drawnMark = drawnMark + 1 end
            end
        end
        check("[2] one visible border owner: the mark, never a Blizzard ring on top of it",
            drawnMark == 1 and drawnBlizzard == 1,
            ("mark=%d blizzard(glow only)=%d"):format(drawnMark, drawnBlizzard))
    end

    -- ============================================== [3] the shipped files
    do
        local hex = (_G.MEDIA_HEX or {})["Media/FacteurIcon128.tga"]
        check("[3] src/Facteur/Media/FacteurIcon128.tga is shipped", type(hex) == "string" and #hex > 0,
            tostring(hex == nil and "missing" or #tostring(hex)))
        local h = tgaHeader(hex)
        check("[3] its TGA header parses", h ~= nil)
        if h then
            check("[3] ...imageType 2 (uncompressed true colour)", h.imageType == 2, h.imageType)
            check("[3] ...no colour map, no image id", h.colorMapType == 0 and h.idLength == 0,
                h.colorMapType .. "/" .. h.idLength)
            check("[3] ...128x128 pixels (the master)", h.width == 128 and h.height == 128,
                h.width .. "x" .. h.height)
            check("[3] ...32 bits per pixel (BGRA)", h.bits == 32, h.bits)
            check("[3] ...descriptor 0x28 (top-left origin, 8 alpha bits)", h.descriptor == 0x28,
                ("0x%02X"):format(h.descriptor))
            check("[3] ...and a body of exactly 128*128*4 = 65536 bytes after the header",
                h.body == 65536 and h.body == h.expectedBody,
                ("body=%d expected=%d total=%d"):format(h.body, h.expectedBody, h.bytes))
        end
        -- (a) and (b) meet: the path the code asks for is the file that ships.
        local rel = MARK:gsub("^Interface\\AddOns\\[^\\]+\\", ""):gsub("\\", "/") .. ".tga"
        check("[3] ...and it is the very file the badge path names",
            rel == "Media/FacteurIcon128.tga" and (_G.MEDIA_HEX or {})[rel] ~= nil, rel)
        -- the minimap icon: the same master, downsampled -- a real 64x64 file
        local hex64 = (_G.MEDIA_HEX or {})["Media/FacteurIcon64.tga"]
        check("[3] src/Facteur/Media/FacteurIcon64.tga is shipped (the minimap icon)",
            type(hex64) == "string" and #hex64 > 0,
            tostring(hex64 == nil and "missing" or #tostring(hex64)))
        local h64 = tgaHeader(hex64)
        check("[3] the 64x64 mark is a 64x64/32-bit type-2 TGA with a full body",
            h64 ~= nil and h64.imageType == 2 and h64.width == 64 and h64.height == 64
            and h64.bits == 32 and h64.descriptor == 0x28 and h64.body == 64 * 64 * 4,
            h64 and (h64.width .. "x" .. h64.height .. "/" .. h64.bits .. "/" .. h64.body))
        local rel64 = ICON:gsub("^Interface\\AddOns\\[^\\]+\\", ""):gsub("\\", "/") .. ".tga"
        check("[3] ...and it is the very file the minimap icon names",
            rel64 == "Media/FacteurIcon64.tga" and (_G.MEDIA_HEX or {})[rel64] ~= nil, rel64)
        check("[3] (positive control: the header reader is not vacuous)",
            (function()
                local bad = tgaHeader("000003000000000000000000100010002020")
                return bad ~= nil and bad.imageType == 3 and bad.width == 16
            end)())
    end

    -- ============================================== [4] no borrowed Blizzard icon
    do
        local hits = {}
        for _, f in ipairs(_G.SRC_TEXT or {}) do
            local code = f.code
            if has(code, "Interface\\Icons\\") or has(code, "Interface/Icons/") then
                hits[#hits + 1] = f.name
            end
        end
        check("[4] no shipped text file borrows a Blizzard Interface\\Icons\\ path",
            #hits == 0, table.concat(hits, ", "))
        check("[4] (positive control: the tree the scan read is the real one)",
            (#(_G.SRC_TEXT or {}) >= 20) and srcText("UI/Minimap.lua") ~= nil,
            #(_G.SRC_TEXT or {}))
        local toc = srcText("Facteur.toc")
        check("[4] the toc was read too (it is part of the shipped tree)", toc ~= nil)
        if toc then
            local iconLine = toc:match("##[ \t]*IconTexture:[ \t]*([^\r\n]*)")
            check("[4] the toc's own list icon is the minimap icon (64px art)", iconLine == ICON, tostring(iconLine))
            local medium
            for line in toc:gmatch("[^\r\n]+") do
                -- load lines only: the ## IconTexture header legitimately names
                -- a Media path; it is metadata, not something the client loads.
                if line:sub(1, 1) ~= "#" and line:find("[Mm]edia[\\/]", 1) then medium = line end
            end
            check("[4] and the toc lists NO Media LOAD line (textures load by path; a line breaks the load)",
                medium == nil, tostring(medium))
        end
    end

    -- ============================================== [5] the button did not move
    do
        local ns = world(files)
        ns.db.minimapAngle = 0
        local button = ns.MinimapButton()
        local pts = rawget(button, "__pts") or {}
        local p = pts[#pts]
        check("[5] the button is still 32x32",
            rawget(button, "__w") == 32 and rawget(button, "__h") == 32)
        check("[5] it is still placed on the minimap ring at radius 80 from the saved angle",
            p ~= nil and p[1] == "CENTER" and p[2] == _G.Minimap
            and math.abs((p[4] or 0) - 80) < 0.001 and math.abs((p[5] or 0)) < 0.001,
            p and ("%s %s %s %s"):format(tostring(p[1]), tostring(p[2]), tostring(p[4]), tostring(p[5])))
        check("[5] drag and tooltip handlers are still installed",
            type(button.__scripts.OnDragStart) == "function"
            and type(button.__scripts.OnDragStop) == "function"
            and type(button.__scripts.OnEnter) == "function"
            and type(button.__scripts.OnLeave) == "function")
        local okL = pcall(button.__scripts.OnClick, button, "LeftButton")
        check("[5] left-click still opens the bag verdicts",
            okL and _G.FacteurFrame ~= nil and _G.FacteurFrame:IsShown() == true, okL)
        local okR = pcall(button.__scripts.OnClick, button, "RightButton")
        check("[5] right-click still opens the settings page",
            okR and ns.Tabs.Current() == "settings", okR and ns.Tabs.Current() or okR)
        local okT = pcall(button.__scripts.OnEnter, button)
        check("[5] the tooltip handler still runs", okT, okT)
    end

    -- =============================== [6] the window header carries the badge
    do
        local ns = world(files)
        local okW, errW = pcall(ns.Main.Toggle, ns.Main)
        local win = _G.FacteurFrame
        check("[6] the window builds (control)", okW and win ~= nil and win:IsShown() == true,
            errW or tostring(win))
        local kids = win and rawget(win, "__children") or {}
        check("[6] ...and it has children to search (positive control)", #kids >= 10, #kids)
        -- QM-075: the mark lives on its OWN host frame now (that is the fix for
        -- "still no logo": a texture on the window's ARTWORK layer is under
        -- anything a skin paints one level up), so the search is the whole
        -- subtree, not the window's direct children.
        local mark = win and findNamed(win, "FacteurHeaderMark")
        local title = win and findNamed(win, "FacteurTitle")
        check("[6] the title fontstring is on the header (control)", title ~= nil)
        check("[6] the header carries a named mark texture (FacteurHeaderMark)", mark ~= nil)
        -- nil-safe: a mutant that never creates the mark must be a named FAIL, not
        -- a RUN error on the first rawget.
        local m = mark or {}
        local tfs = title or {}
        -- QM-229: the window mark is the MARK ART now -- the 128px master the
        -- player picked, drawn at 16 physical px (a downscale, never an upscale).
        -- QM-119's solid accent plate and its serif F are RETIRED: SOLID is the
        -- negative control here (a badge that went back to a plain plate fails).
        check("[6] it asks for the 128px mark art, not a plain plate",
            mark ~= nil and rawget(m, "__tex") == MARK and rawget(m, "__tex") ~= SOLID,
            tostring(rawget(m, "__tex")))
        check("[6] ...and no SetTexCoord crop (the rim is part of the art)",
            mark ~= nil and rawget(m, "__tc") == nil)
        check("[6] it sits on OVERLAY, sublevel 7, of its own host frame (QM-075)",
            mark ~= nil and rawget(m, "__layer") == "OVERLAY" and rawget(m, "__sub") == 7,
            ("%s/%s on %s"):format(tostring(rawget(m, "__layer")), tostring(rawget(m, "__sub")),
                tostring(rawget(rawget(m, "__parent") or {}, "__kind"))))
        -- 16 PHYSICAL pixels: at the harness scale of 1.0 that is 16 UI units; the
        -- per-scale ladder lives in block [7].
        check("[6] it is drawn at 16x16 UI units at uiScale 1.0 (16 physical px)",
            mark ~= nil and rawget(m, "__w") == 16 and rawget(m, "__h") == 16,
            (tostring(rawget(m, "__w")) .. "x" .. tostring(rawget(m, "__h"))))
        local mp = (rawget(m, "__pts") or {})[1]
        local mw, mh = rawget(m, "__w") or 0, rawget(m, "__h") or 0
        local mr = rectOf(mp, mw, mh) or {}
        local band = bandRect(win) or {}
        -- QM-069: the pair is the quad's CENTRE (that is what the old
        -- "-(HEAD_H/2 + markPx/2)" offset was computing all along); the left
        -- edge lands on the title's own 16 px inset.
        check("[6] anchored by its CENTRE, 16 px in from the window's left edge",
            mp ~= nil and mp[1] == "CENTER" and mp[2] == win and mp[3] == "TOPLEFT"
            and mr.left ~= nil and math.abs(mr.left - 16) < 1e-6,
            mp and ("%s/%s %s,%s -> left %s"):format(tostring(mp[1]), tostring(mp[3]),
                tostring(mp[4]), tostring(mp[5]), tostring(mr.left)))
        -- QM-069: centred in the BAND Skin.HeaderBar drew (which insets by px),
        -- not on the frame's own midline: at uiScale 1.0 that is -11.5 .. -27.5.
        check("[6] ...vertically centred in the band HeaderBar built (-11.5 .. -27.5 at 1.0)",
            band.top ~= nil and mr.top ~= nil
            and math.abs(((mr.top + mr.bottom) / 2) - ((band.top + band.bottom) / 2)) < 1e-6,
            band.top and ("mark centre %.2f, band centre %.2f"):format(
                (mr.top + mr.bottom) / 2, (band.top + band.bottom) / 2) or "no band recorded")
        -- QM-229: the art carries its own ink (white, on transparent), so the
        -- texture is painted WHITE and a live accent change cannot recolour it.
        -- That IS the rule now: a plate that followed the accent would be the
        -- retired design creeping back.
        local vc = rawget(m, "__vc")
        local function same3(a, b, tol)
            if type(a) ~= "table" or type(b) ~= "table" then return false end
            for i = 1, 3 do
                if math.abs((a[i] or 0) - (b[i] or 0)) > (tol or 0.004) then return false end
            end
            return true
        end
        check("[6] its vertex colour is WHITE (the art owns its ink, no accent plate)",
            vc ~= nil and same3(vc, { 1, 1, 1 }),
            vc and table.concat({ vc[1], vc[2], vc[3] }, ",") or "nil")
        -- (c) a live accent change does NOT recolour the badge
        local GREEN = { 0.10, 0.90, 0.40 }
        local before = rawget(m, "__vcn") or 0
        ns.Eui.S = {
            GetAccentColor = function() return GREEN[1], GREEN[2], GREEN[3] end,
            GetPanelColor = function() return 0.07, 0.07, 0.07, 1 end,
        }
        local okR, errR = pcall(ns.Skin.RefreshTheme, ns.Skin)
        local after = rawget(m, "__vc")
        check("[6] a live accent change repaints the badge WHITE (never the accent)",
            okR and after ~= nil and same3(after, { 1, 1, 1 })
            and (rawget(m, "__vcn") or 0) > before
            and rawget(m, "__tex") == MARK,
            errR or (after and table.concat({ after[1], after[2], after[3] }, ",")))
        -- (d) no overlap: the title starts to the right of the mark
        local tp = (rawget(tfs, "__pts") or {})[1]
        local titleLeft = tp and tonumber(tp[4]) or nil
        check("[6] the title starts to the RIGHT of the mark (no overlap)",
            tp ~= nil and tp[1] == "LEFT" and tp[2] == win and titleLeft ~= nil
            and mr.right ~= nil and titleLeft >= mr.right,
            tp and ("title left=%s, mark right=%s"):format(tostring(titleLeft), tostring(mr.right)))
        check("[6] ...on the mark's line, and both inside the band",
            tp ~= nil and tp[5] ~= nil and band.top ~= nil
            and math.abs(tp[5] - (mr.top + mr.bottom) / 2) <= band.px + 1e-6
            and tp[5] <= band.top + 1e-6 and tp[5] >= band.bottom - 1e-6,
            tp and ("title y=%s, mark centre=%.2f, band %.2f..%.2f"):format(
                tostring(tp[5]), (mr.top + mr.bottom) / 2, band.top or 0, band.bottom or 0))
        -- (e) the shipped file: the badge art is the 128px master
        local hex = (_G.MEDIA_HEX or {})["Media/FacteurIcon128.tga"]
        check("[6] src/Facteur/Media/FacteurIcon128.tga is shipped",
            type(hex) == "string" and #hex > 0,
            tostring(hex == nil and "missing" or #tostring(hex)))
        local h = tgaHeader(hex)
        check("[6] its TGA header parses", h ~= nil)
        if h then
            check("[6] ...imageType 2 (uncompressed true colour)", h.imageType == 2, h.imageType)
            check("[6] ...128x128 pixels (downscaled to 16 by the client)",
                h.width == 128 and h.height == 128, h.width .. "x" .. h.height)
            check("[6] ...32 bits per pixel (BGRA), descriptor 0x28",
                h.bits == 32 and h.descriptor == 0x28, h.bits .. "/" .. ("0x%02X"):format(h.descriptor))
            check("[6] ...body of exactly 128*128*4 = 65536 bytes",
                h.body == 65536 and h.body == h.expectedBody,
                ("body=%d expected=%d"):format(h.body, h.expectedBody))
        end
    end

    -- ============ [7] QM-069: the badge is INSIDE the band, at every ui scale
    -- QM-064 asked only how BIG the mark was, so the suite stayed green while
    -- the mark sat half its own height too low (TOPLEFT anchor fed a centre
    -- offset) and the player reported the logo missing for the second time.
    -- These checks measure the rect the anchor ACTUALLY produces against the
    -- band Skin.HeaderBar ACTUALLY built -- its own anchor and height, never
    -- HEAD_H re-derived here -- at the four scales the card names.
    --
    -- The player runs uiScale 0.64 on a 3840x1600 panel: 1 UI unit is 1.5625
    -- device px there, so a 16 UI-UNIT draw was 10 px of nothing. The mark is
    -- sized in PHYSICAL pixels, so 0.5 / 0.64 / 0.75 / 1.0 all land at >= 16
    -- device px AND inside the band. Each scale needs its own world: Skin.Scale
    -- is cached per load and the header is built once.
    local LAYERS = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5 }
    for _, scale in ipairs({ 0.5, 0.64, 0.75, 1.0 }) do
        local nsS = world(files, scale)
        local okS, errS = pcall(nsS.Main.Toggle, nsS.Main)
        local winS = _G.FacteurFrame
        local markS, titleS
        local hostS
        markS = winS and findNamed(winS, "FacteurHeaderMark")
        titleS = winS and findNamed(winS, "FacteurTitle")
        hostS = markS and rawget(markS, "__parent")
        local label = ("[7] uiScale %.2f:"):format(scale)
        local bandS = bandRect(winS)
        check(label .. " the window builds with the badge and the band (control)",
            okS and winS ~= nil and markS ~= nil and bandS ~= nil and bandS.top ~= nil,
            errS or ("mark=" .. tostring(markS) .. " band=" .. tostring(bandS)))
        local w = markS and rawget(markS, "__w") or 0
        local h = markS and rawget(markS, "__h") or 0
        local physical = w * scale
        check(label .. " the badge is drawn at >= 16 PHYSICAL px", physical >= 16 - 1e-6,
            ("%.2f UI units -> %.2f device px"):format(w, physical))
        -- (1) CONTAINMENT: the whole quad inside the band HeaderBar drew. The
        -- band's top edge is `px` below the frame's, its bottom is -(HEAD_H).
        local mpS = markS and (rawget(markS, "__pts") or {})[1]
        local mrS = rectOf(mpS, w, h) or {}
        local bandTop = bandS and bandS.top or -1
        local bandBottom = bandS and bandS.bottom or -39
        check(label .. " the whole badge rect is INSIDE the header band",
            mrS.top ~= nil and mrS.top <= bandTop + 1e-6 and mrS.bottom >= bandBottom - 1e-6,
            ("mark %.2f..%.2f, band %.2f..%.2f (%s anchor)"):format(
                mrS.top or 99, mrS.bottom or 99, bandTop, bandBottom, tostring(mrS.point)))
        check(label .. " ...and it is centred in that band, not merely overlapping it",
            mrS.top ~= nil and math.abs(((mrS.top + mrS.bottom) / 2) - ((bandTop + bandBottom) / 2)) < 1e-6,
            ("mark centre %.3f, band centre %.3f"):format(
                ((mrS.top or 0) + (mrS.bottom or 0)) / 2, (bandTop + bandBottom) / 2))
        check(label .. " ...and it is inside the window horizontally",
            mrS.left ~= nil and mrS.left >= 0
            and mrS.right <= (rawget(winS, "__w") or 620) + 1e-6,
            ("left %.2f right %.2f"):format(mrS.left or -99, mrS.right or 999))
        -- (2) NO OVERLAP: the 6 px gap the title's own anchor leaves stays 6 px.
        local tpS = titleS and (rawget(titleS, "__pts") or {})[1] or {}
        local titleLeft = tonumber(tpS[4])
        check(label .. " mark right edge + 6 <= title left edge (text clear of the badge)",
            titleS ~= nil and titleLeft ~= nil and mrS.right ~= nil
            and mrS.right + 6 <= titleLeft + 1e-6,
            ("mark right %.2f + 6 vs title left %s"):format(mrS.right or 999, tostring(titleLeft)))
        -- (3) LAYER + LEVEL: QM-075 moved the mark off the window's own ARTWORK
        -- (under anything a skin paints one level up) onto a host frame above
        -- the window, painting OVERLAY at sublevel 7. A future skin could paint
        -- the band after Build and swallow an ARTWORK mark again -- the host's
        -- frame level, not the drawing order, is what this pins.
        local markLayer = markS and rawget(markS, "__layer")
        local bandLayer = bandS and bandS.layer
        local winLevelS = rawget(winS or {}, "__frameLevel") or 1
        local hostLevelS = rawget(hostS or {}, "__frameLevel") or 1
        check(label .. " the badge paints OVERLAY/7 on a host frame ABOVE the window",
            markLayer == "OVERLAY" and (rawget(markS or {}, "__sub") or 0) == 7
            and bandLayer == "BACKGROUND" and hostS ~= nil and hostS ~= winS
            and hostLevelS > winLevelS
            and (LAYERS[markLayer] or 0) > (LAYERS[bandLayer] or 0),
            ("mark=%s/%s band=%s host level %s vs window %s"):format(
                tostring(markLayer), tostring(rawget(markS or {}, "__sub")),
                tostring(bandLayer), tostring(hostLevelS), tostring(winLevelS)))
        -- (4) THE DUMP: /fac debug answers the next "I can't see it" with these
        -- numbers -- size in UI units, top-left in window coordinates, size in
        -- device px -- and it must agree with the rect measured above.
        local okD, dump = pcall(nsS.Debug.Build)
        -- same rounding rule the dump uses: whole device px print as "16",
        -- a uiScale that leaves a half pixel prints as "16.5" (0.75 here).
        local function devicePx(v)
            local whole = math.floor(v + 0.5)
            if math.abs(v - whole) < 0.05 then return ("%d"):format(whole) end
            return ("%.1f"):format(v)
        end
        local want = ("mark %.1fx%.1f UI at (%.1f, %.1f) -> %s device px"):format(
            w, h, mrS.left or 0, mrS.top or 0, devicePx(physical))
        check(label .. " /fac debug prints " .. want,
            okD and type(dump) == "string" and has(dump, "\nheader     : " .. want),
            okD and tostring(dump:match("header     : ([^\n]*)")) or dump)
    end

    -- ============ [8] QM-075: the mark is UNCOVERABLE and does not eat clicks
    -- Three reports of "still no logo". QM-069 fixed WHERE the quad sits; what
    -- it did not fix is that a plain Texture on the WINDOW's ARTWORK layer is
    -- under anything a skin paints on a child frame one level up. EllesmereUI
    -- does exactly that -- `bf:SetAllPoints(parent)` +
    -- `bf:SetFrameLevel(parent:GetFrameLevel() + 1)` -- and re-sketches on every
    -- show. The title survives because a FontString is OVERLAY; a texture is
    -- not. So the mark now has its own host frame, six levels up, painting
    -- OVERLAY/7, inset to the header band, with the mouse OFF. Each of those
    -- four facts is one mutant.
    do
        local ns = world(files)
        local okW, errW = pcall(ns.Main.Toggle, ns.Main)
        local win = _G.FacteurFrame
        local mark = win and findNamed(win, "FacteurHeaderMark")
        local host = mark and rawget(mark, "__parent")
        local title = win and findNamed(win, "FacteurTitle")
        check("[8] the window builds with the badge on its own host (control)",
            okW and win ~= nil and mark ~= nil and host ~= nil, errW)
        check("[8] the mark's host is a FRAME child of the window (not the window itself)",
            host ~= nil and host ~= win and rawget(host, "__parent") == win
            and rawget(host, "__kind") == "Frame",
            host and ("%s parent=%s"):format(tostring(rawget(host, "__kind")),
                tostring(rawget(host, "__parent") == win)))
        local winLevel = rawget(win or {}, "__frameLevel") or 1
        local hostLevel = rawget(host or {}, "__frameLevel") or 1
        check("[8] ...whose frame level is GREATER than the window's",
            host ~= nil and hostLevel > winLevel,
            ("host level %s vs window level %s"):format(hostLevel, winLevel))
        check("[8] ...and the mark paints OVERLAY at sublevel 7 on it",
            rawget(mark or {}, "__layer") == "OVERLAY" and rawget(mark or {}, "__sub") == 7,
            ("%s/%s"):format(tostring(rawget(mark or {}, "__layer")),
                tostring(rawget(mark or {}, "__sub"))))
        -- (1b) ABOVE EVERYTHING ELSE THE PAGE CREATES: no other texture at or
        -- below the host's level may draw above the mark. The positive control
        -- keeps the scan honest (the window paints dozens of textures).
        local seen, above = 0, nil
        for _, t in ipairs(descendants(win)) do
            if rawget(t, "__kind") == "Texture" and t ~= mark then
                local lvl = rawget(rawget(t, "__parent") or {}, "__frameLevel") or 1
                if lvl <= hostLevel then
                    seen = seen + 1
                    if drawsAbove(t, mark) then above = t end
                end
            end
        end
        check("[8] nothing already painted at or below that level draws over the mark",
            seen >= 20 and above == nil,
            ("%d textures scanned, over=%s"):format(seen,
                above and tostring(rawget(above, "__tex") or rawget(above, "__name")) or "none"))
        -- (2) THE BAND, not the whole window: the host is inset to the rect
        -- Skin.HeaderBar drew. A whole-window host is 620x560 of transparent
        -- surface -- more to explain, and one EnableMouse slip from a dead UI.
        local pts = rawget(host or {}, "__pts") or {}
        local tl, tr = pts[1], pts[2]
        local hostH = rawget(host or {}, "__h")
        local winW, winH = rawget(win or {}, "__w"), rawget(win or {}, "__h")
        local band = bandRect(win)
        local hostTop = tl and tonumber(tl[5])
        local hostLeft = tl and tonumber(tl[4])
        local hostRight = (tr and winW) and (winW + (tonumber(tr[4]) or 0))
        check("[8] the host is inset to the header band, not stretched over the window",
            tl ~= nil and tr ~= nil and hostH ~= nil and band ~= nil and winW ~= nil and winH ~= nil
            and hostTop ~= nil and math.abs(hostTop - band.top) < 1e-6
            and math.abs((hostH) - band.h) < 1e-6
            and hostH < winH
            and hostLeft ~= nil and math.abs(hostLeft - band.px) < 1e-6
            and hostRight ~= nil and math.abs(hostRight - (winW - band.px)) < 1e-6,
            ("host top=%s h=%s left=%s right=%s; band top=%.2f h=%.2f px=%.2f; window %sx%s"):format(
                tostring(hostTop), tostring(hostH), tostring(hostLeft), tostring(hostRight),
                band and band.top or 0, band and band.h or 0, band and band.px or 0,
                tostring(winW), tostring(winH)))
        -- (3) NO MOUSE: EnableMouse(false) on the host, and the real question --
        -- can a click in the middle of the title band still reach the window?
        -- (The window is what carries the drag scripts.)
        check("[8] the host does not take the mouse (EnableMouse(false))",
            host ~= nil and rawget(host, "__mouse") == false,
            tostring(rawget(host or {}, "__mouse")))
        local bx = (winW or 620) / 2
        local by = band and (band.top - band.h / 2) or -19
        local hit, hitLevel = hitTest(win, bx, by)
        check("[8] a click at the centre of the title band still reaches the WINDOW",
            hit ~= nil and hit == win,
            ("hit=%s level %s (window level %s)"):format(
                hit and (rawget(hit, "__name") or rawget(hit, "__kind")) or "nothing",
                tostring(hitLevel), tostring(winLevel)))
        -- (4) THE EUI SHAPE: a synthetic sheet at window + 1 covering the whole
        -- window with an ARTWORK texture -- built AFTER the mark, the way EUI
        -- re-sketches on every show. It must no longer hide the badge.
        local cover = CreateFrame("Frame", nil, win)
        cover:SetAllPoints(win)
        cover:SetFrameLevel(winLevel + 1)
        local coverTex = cover:CreateTexture(nil, "ARTWORK")
        coverTex:SetAllPoints(cover)
        local coverRect = localRect(cover, win)
        local mp = (rawget(mark or {}, "__pts") or {})[1]
        local markRect = rectOf(mp, rawget(mark or {}, "__w"), rawget(mark or {}, "__h")) or {}
        check("[8] ...the synthetic EUI sheet really is over the mark's rect (not vacuous)",
            coverRect ~= nil and markRect.left ~= nil
            and coverRect.left <= markRect.left and coverRect.right >= markRect.right
            and coverRect.top >= markRect.top and coverRect.bottom <= markRect.bottom,
            ("sheet %.0f..%.0f / mark %.0f..%.0f"):format(
                coverRect and coverRect.left or 0, coverRect and coverRect.right or 0,
                markRect.left or 0, markRect.right or 0))
        check("[8] ...and the mark still draws ABOVE it (frame level + layer, in order)",
            drawsAbove(mark, coverTex) and not drawsAbove(coverTex, mark),
            ("mark %s/%s@%s vs sheet %s/%s@%s"):format(
                tostring(rawget(mark or {}, "__layer")), tostring(rawget(mark or {}, "__sub")),
                tostring(hostLevel),
                tostring(rawget(coverTex, "__layer")), tostring(rawget(coverTex, "__sub")),
                tostring(rawget(cover, "__frameLevel"))))
        -- (5) THE DUMP: one line, real numbers, and the fields a fourth report
        -- would otherwise have to be guessed at.
        local okD, dump = pcall(ns.Debug.Build)
        local shown = rawget(host or {}, "__shown") ~= false
        local want = ("mark 16.0x16.0 UI at (16.0, -11.5) -> 16 device px, OVERLAY/7, level %d (frame %d), host mouse=off, shown=%s"):format(
            hostLevel, winLevel, tostring(shown))
        check("[8] /fac debug prints the coverability line: " .. want,
            okD and type(dump) == "string" and has(dump, "\nheader     : " .. want),
            okD and tostring(dump:match("header     : ([^\n]*)")) or dump)
        -- (5c) QM-229: the art the badge draws is on the line -- the plate and
        -- the serif face are retired, so an ink/font pair would answer about a
        -- badge that no longer exists.
        check("[8] ...and names the art it draws (art=FacteurIcon128)",
            okD and type(dump) == "string" and has(dump, ", art=FacteurIcon128"),
            okD and tostring(dump) or "no dump")
        check("[8] ...and it is the file the badge texture asks for",
            type(ns.Main.headerMarkPose) == "table"
            and ns.Main.headerMarkPose.art == MARK
            and rawget(mark or {}, "__tex") == MARK,
            tostring(type(ns.Main.headerMarkPose) == "table" and ns.Main.headerMarkPose.art))
        -- (5b) ...and that line is not a constant: it follows the pose the
        -- window actually recorded (a moved mark must move the line).
        local pose = ns.Main.headerMarkPose
        check("[8] ...and the line carries the mark's real top-left, not a literal",
            okD and type(dump) == "string" and pose ~= nil
            and has(dump, ("at (16.0, %.1f)"):format(pose.top)),
            okD and tostring(dump:match("header     : ([^\n]*)")) or dump)
    end

    out((("\n%d passed, %d failure(s)"):format(passes, failures)))
    if failures > 0 then error("media failures: " .. failures) end
end

_G.RUN = run
