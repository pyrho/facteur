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

local MARK = "Interface\\AddOns\\Facteur\\Media\\FacteurIcon32"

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
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            t.SetTexture = function(s, path) rawset(s, "__tex", path) end
            t.SetTexCoord = function(s, ...) rawset(s, "__tc", { ... }) end
            t.SetAllPoints = function(s, target) rawset(s, "__all", target) end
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

local function world(files)
    reset()
    frames = {}
    instrument()
    override("C_ChatInfo", { Print = function() end })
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
        check("[1] the icon texture asks for the addon's own mark",
            icon and rawget(icon, "__tex") == MARK, icon and tostring(rawget(icon, "__tex")))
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
        -- drawn 1:1: the art is 32x32 and the button is 32x32
        local bsz = { rawget(button, "__w"), rawget(button, "__h") }
        local isz = { icon and rawget(icon, "__w"), icon and rawget(icon, "__h") }
        check("[1] the mark is drawn 1:1 at 32x32 (no shrinking inside the button)",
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
                if p == MARK then drawnMark = drawnMark + 1 end
            end
        end
        check("[2] one visible border owner: the mark, never a Blizzard ring on top of it",
            drawnMark == 1 and drawnBlizzard == 1,
            ("mark=%d blizzard(glow only)=%d"):format(drawnMark, drawnBlizzard))
    end

    -- ============================================== [3] the shipped file
    do
        local hex = (_G.MEDIA_HEX or {})["Media/FacteurIcon32.tga"]
        check("[3] src/Facteur/Media/FacteurIcon32.tga is shipped", type(hex) == "string" and #hex > 0,
            tostring(hex == nil and "missing" or #tostring(hex)))
        local h = tgaHeader(hex)
        check("[3] its TGA header parses", h ~= nil)
        if h then
            check("[3] ...imageType 2 (uncompressed true colour)", h.imageType == 2, h.imageType)
            check("[3] ...no colour map, no image id", h.colorMapType == 0 and h.idLength == 0,
                h.colorMapType .. "/" .. h.idLength)
            check("[3] ...32x32 pixels", h.width == 32 and h.height == 32,
                h.width .. "x" .. h.height)
            check("[3] ...32 bits per pixel (BGRA)", h.bits == 32, h.bits)
            check("[3] ...descriptor 0x28 (top-left origin, 8 alpha bits)", h.descriptor == 0x28,
                ("0x%02X"):format(h.descriptor))
            check("[3] ...and a body of exactly 32*32*4 = 4096 bytes after the header",
                h.body == 4096 and h.body == h.expectedBody,
                ("body=%d expected=%d total=%d"):format(h.body, h.expectedBody, h.bytes))
        end
        -- (a) and (b) meet: the path the code asks for is the file that ships.
        local rel = MARK:gsub("^Interface\\AddOns\\[^\\]+\\", ""):gsub("\\", "/") .. ".tga"
        check("[3] ...and it is the very file the icon path names",
            rel == "Media/FacteurIcon32.tga" and (_G.MEDIA_HEX or {})[rel] ~= nil, rel)
        -- the 64px is optional; if it ever ships, it must be a valid one too
        local hex64 = (_G.MEDIA_HEX or {})["Media/FacteurIcon64.tga"]
        if hex64 then
            local h64 = tgaHeader(hex64)
            check("[3] the optional 64x64 mark is a 64x64/32-bit type-2 TGA too",
                h64 ~= nil and h64.imageType == 2 and h64.width == 64 and h64.height == 64
                and h64.bits == 32 and h64.body == 64 * 64 * 4,
                h64 and (h64.width .. "x" .. h64.height .. "/" .. h64.bits))
        end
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
            check("[4] the toc's own list icon is the mark as well",
                iconLine == MARK, tostring(iconLine))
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

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("media failures: " .. failures) end
end

_G.RUN = run
