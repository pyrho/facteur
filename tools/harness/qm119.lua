-- qm119.lua -- QM-119 evidence: the header mark is DRAWN, not painted.
--
-- The player's ask, verbatim: "Use a serif font, italics, thick, match the logo
-- background to the EUI accent color. One subtlety is that the 'F' should be
-- white or black depending on the accent color."
--
-- The mark is now an accent plate + an italic F whose ink is ARITHMETIC: WCAG
-- relative luminance of the live accent, then whichever of white/black has the
-- higher contrast ratio. One rule, two accents, no per-character tables.
--
--   node run.js <addonDir> harness.lua qm119.lua
--
-- Blocks:
--   [1] a DARK accent at uiScale 0.64: the plate's painted RGB IS that accent
--       (channel for channel), and the F's ink is white -- the higher-contrast
--       choice, and >= 4.5:1.
--   [2] a LIGHT accent through the looks-changed path (Skin.RefreshTheme, the
--       entry point EUI's OnLooksChanged calls): the ink flips to black, and it
--       is the SAME texture/fontstring/frame count -- a repaint, not a rebuild.
--   [3] a THIRD accent: the plate follows it, so the colour cannot be a literal
--       or a preset table; plus the rule's own ends and purity.
--   [4] the face: the shipped EB Garamond Bold Italic at the SAME device size
--       at uiScale 0.64 and 0.7 (measured off the built string, not re-derived),
--       with no OUTLINE flag and not the MORPHEUS fallback.
--   [5] fallback is honest: SetFont answering false draws MORPHEUS and records
--       markFont="fallback" in the pose and on /fac debug's header line.
--   [6] coverability unchanged: host frame at +6, mouse off, OVERLAY/7, the
--       name, and every 0.28.4 pose key plus markInk/markFont.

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

local FACE      = "Interface\\AddOns\\Facteur\\Media\\EBGaramond-BoldItalic.ttf"
local FALLBACK  = "Fonts\\MORPHEUS.TTF"
local SOLID     = "Interface\\Buttons\\WHITE8X8"
local BADGE     = "Interface\\AddOns\\Facteur\\Media\\FacteurIcon32"

-- The two accents the card names, plus a third the code has never seen: a
-- literal or a "teal preset" table cannot answer all three.
local DARK  = { 0.05, 0.35, 0.42 }
local LIGHT = { 1.00, 0.91, 0.66 }
local GREEN = { 0.10, 0.90, 0.40 }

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

local frames = {}

--- Wrap CreateFrame BEFORE the load, the way media.lua does: the strict stub
--- records no anchor, no texture path and no tint, and those are the whole
--- subject here. `failFace` makes every SetFont on the shipped face answer
--- false, which is exactly what an unreadable file looks like.
local function instrument(failFace)
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        local ct = w.CreateTexture
        w.CreateTexture = function(self, n, layer, tmpl, sub)
            local t = ct(self, n, layer, tmpl, sub)
            rawset(t, "__texname", n)
            rawset(t, "__layer", layer)
            rawset(t, "__sub", sub)
            t.SetTexture = function(s, path) rawset(s, "__tex", path) end
            t.SetTexCoord = function(s, ...) rawset(s, "__tc", { ... }) end
            t.SetAllPoints = function(s, target) rawset(s, "__all", target) end
            t.SetPoint = function(s, ...)
                local pts = rawget(s, "__pts") or {}
                pts[#pts + 1] = { ... }
                rawset(s, "__pts", pts)
            end
            t.SetVertexColor = function(s, r, g, b, a)
                rawset(s, "__vc", { r, g, b, a })
                rawset(s, "__vcn", (rawget(s, "__vcn") or 0) + 1)
            end
            return t
        end
        local cfs = w.CreateFontString
        w.CreateFontString = function(self, n, layer, tmpl)
            local f = cfs(self, n, layer, tmpl)
            local realSetFont = f.SetFont
            f.SetFont = function(s, path, size, flags)
                local calls = rawget(s, "__fontCalls") or {}
                calls[#calls + 1] = { path, size, flags }
                rawset(s, "__fontCalls", calls)
                if failFace and path == FACE then return false end
                return realSetFont(s, path, size, flags)
            end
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
        w.EnableMouse = function(s, v) rawset(s, "__mouse", v and true or false) end
        w.IsMouseEnabled = function(s) return rawget(s, "__mouse") ~= false end
        w.SetAllPoints = function(s, target) rawset(s, "__all", target) end
        return w
    end)
end

local function world(files, uiScale, accent, failFace)
    reset()
    frames = {}
    instrument(failFace)
    override("C_ChatInfo", { Print = function() end })
    if uiScale then
        override("C_CVar", { GetCVar = function() return tostring(uiScale) end })
    end
    local ns = loadFresh(files)
    ns.db.roles = { bank = "Coppergate" }
    -- The look EllesmereUI would have handed us before the window builds.
    ns.Eui.S = {
        GetAccentColor = function() return accent[1], accent[2], accent[3] end,
        GetPanelColor = function() return 0.07, 0.07, 0.07, 1 end,
    }
    return ns
end

-- ------------------------------------------------------------------- readers
local function kidList(w)
    return rawget(w, "__children") or {}
end

local function findNamed(w, name)
    if type(w) ~= "table" then return nil end
    if rawget(w, "__name") == name then return w end
    for _, k in ipairs(kidList(w)) do
        local found = findNamed(k, name)
        if found then return found end
    end
end

local function fmt3(c)
    if type(c) ~= "table" then return tostring(c) end
    return ("%.4f,%.4f,%.4f"):format(c[1] or 0, c[2] or 0, c[3] or 0)
end

local function same3(a, b, tol)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    -- 1/255: the accent is stored as 8-bit colour by the client's picker.
    tol = tol or (1 / 255)
    for i = 1, 3 do
        if math.abs((a[i] or 0) - (b[i] or 0)) > tol then return false end
    end
    return true
end

--- WCAG 2.1, computed HERE from the accent the fixture set -- never from the
--- addon's own answer, so a rule that always says "white" cannot satisfy the
--- >= 4.5 check on a light plate.
local function lin(c)
    if c <= 0.04045 then return c / 12.92 end
    return ((c + 0.055) / 1.055) ^ 2.4
end
local function lum(c)
    return 0.2126 * lin(c[1]) + 0.7152 * lin(c[2]) + 0.0722 * lin(c[3])
end
local function onWhite(c) return 1.05 / (lum(c) + 0.05) end
local function onBlack(c) return (lum(c) + 0.05) / 0.05 end

-- The ink the rule must choose, and the numbers a reviewer reads.
local function inkOf(c)
    if onWhite(c) > onBlack(c) then return "white", onWhite(c), onBlack(c) end
    return "black", onWhite(c), onBlack(c)
end

local function inkIsWhite(fs)
    local col = rawget(fs or {}, "__col")
    return type(col) == "table" and (col[1] or 0) > 0.999 and (col[2] or 0) > 0.999
        and (col[3] or 0) > 0.999
end
local function inkIsBlack(fs)
    local col = rawget(fs or {}, "__col")
    return type(col) == "table" and (col[1] or 1) < 0.001 and (col[2] or 1) < 0.001
        and (col[3] or 1) < 0.001
end

local function run(files)
    -- ================================================== [1] the DARK accent
    local ns = world(files, 0.64, DARK)
    local okW, errW = pcall(ns.Main.Toggle, ns.Main)
    local win = _G.FacteurFrame
    local mark = win and findNamed(win, "FacteurHeaderMark")
    local ink = win and findNamed(win, "FacteurHeaderInk")
    local host = mark and rawget(mark, "__parent")
    check("[1] the window builds with the mark and its F (control)",
        okW and win ~= nil and mark ~= nil and ink ~= nil,
        errW or ("mark=" .. tostring(mark) .. " ink=" .. tostring(ink)))
    check("[1] the plate is the named texture FacteurHeaderMark on its own host",
        mark ~= nil and host ~= nil and host ~= win and rawget(mark, "__kind") == "Texture"
        and rawget(mark, "__name") == "FacteurHeaderMark",
        mark and tostring(rawget(mark, "__name")))
    -- QM-119: the plate is a SOLID tint plate. The badge art stays the toc
    -- icon and the minimap button; the in-window mark is not that file any more.
    check("[1] the plate is a solid white plate, not the badge art",
        mark ~= nil and rawget(mark, "__tex") == SOLID and rawget(mark, "__tex") ~= BADGE,
        mark and tostring(rawget(mark, "__tex")))
    local vc1 = rawget(mark or {}, "__vc")
    check("[1] the plate wears the LIVE accent, channel for channel",
        same3(vc1, DARK), ("got %s want %s"):format(fmt3(vc1), fmt3(DARK)))
    local want1, w1, b1 = inkOf(DARK)
    check("[1] a dark accent gets WHITE ink",
        want1 == "white" and inkIsWhite(ink),
        ("got %s want %s"):format(rawget(ink or {}, "__col") and fmt3(rawget(ink, "__col")) or "nil", want1))
    check("[1] ...and white is the HIGHER contrast (WCAG, computed here)",
        w1 > b1, ("white %.2f vs black %.2f"):format(w1, b1))
    check("[1] ...contrast(white, plate) >= 4.5",
        w1 >= 4.5, ("%.2f:1"):format(w1))
    local ip = (rawget(ink or {}, "__pts") or {})[1]
    check("[1] the F is the letter F, centred on the plate",
        ink ~= nil and rawget(ink, "__text") == "F" and ip ~= nil
        and ip[1] == "CENTER" and ip[2] == mark and ip[3] == "CENTER",
        ip and ("%s/%s"):format(tostring(ip[1]), tostring(ip[2] == mark)))
    check("[1] headerMarkPose records the ink the rule chose",
        type(ns.Main.headerMarkPose) == "table" and ns.Main.headerMarkPose.markInk == "white",
        tostring(type(ns.Main.headerMarkPose) == "table" and ns.Main.headerMarkPose.markInk))

    -- ============================ [2] the LIGHT accent, through the real path
    local frameCount = #frames
    ns.Eui.S = {
        GetAccentColor = function() return LIGHT[1], LIGHT[2], LIGHT[3] end,
        GetPanelColor = function() return 0.07, 0.07, 0.07, 1 end,
    }
    local okR, errR = pcall(ns.Skin.RefreshTheme, ns.Skin)
    check("[2] the looks-changed path runs (control)", okR == true, errR)
    local vc2 = rawget(mark or {}, "__vc")
    check("[2] the plate moved to the light accent, channel for channel",
        same3(vc2, LIGHT), ("got %s want %s"):format(fmt3(vc2), fmt3(LIGHT)))
    local want2, w2, b2 = inkOf(LIGHT)
    check("[2] a light accent gets BLACK ink",
        want2 == "black" and inkIsBlack(ink),
        ("got %s want %s"):format(rawget(ink or {}, "__col") and fmt3(rawget(ink, "__col")) or "nil", want2))
    check("[2] ...and black is the HIGHER contrast (WCAG, computed here)",
        b2 > w2, ("white %.2f vs black %.2f"):format(w2, b2))
    check("[2] ...contrast(black, plate) >= 4.5",
        b2 >= 4.5, ("%.2f:1"):format(b2))
    check("[2] headerMarkPose.markInk followed the theme",
        ns.Main.headerMarkPose.markInk == "black", tostring(ns.Main.headerMarkPose.markInk))
    -- REPAINT, not rebuild: the same tables, no frame created, and the plate
    -- was actually painted again on the way (a rebuild-free "nothing happened"
    -- would satisfy the table identity alone).
    local mark2 = findNamed(win, "FacteurHeaderMark")
    local ink2 = findNamed(win, "FacteurHeaderInk")
    local vcn = rawget(mark or {}, "__vcn") or 0
    check("[2] the repaint did not rebuild (same texture, same F, same frame count)",
        mark2 == mark and ink2 == ink and #frames == frameCount and vcn >= 2,
        ("frames %d vs %d, paints %d"):format(#frames, frameCount, vcn))

    -- ================================= [3] a THIRD accent: no literal survives
    ns.Eui.S = {
        GetAccentColor = function() return GREEN[1], GREEN[2], GREEN[3] end,
        GetPanelColor = function() return 0.07, 0.07, 0.07, 1 end,
    }
    pcall(ns.Skin.RefreshTheme, ns.Skin)
    local vc3 = rawget(mark or {}, "__vc")
    check("[3] a third accent repaints the plate (the colour is not a literal)",
        same3(vc3, GREEN), ("got %s want %s"):format(fmt3(vc3), fmt3(GREEN)))
    local want3 = inkOf(GREEN)
    check("[3] ...and its ink is the rule's answer",
        (want3 == "white") == inkIsWhite(ink) and (want3 == "black") == inkIsBlack(ink),
        ("want %s, got %s"):format(want3, fmt3(rawget(ink or {}, "__col") or {})))
    -- Purity: the same colour answers the same word, twice, from the module.
    -- nil-safe: on the PRE-fix tree there is no rule to ask, and that must read
    -- as a named FAIL, never as a RUN error that swallows blocks [4]-[6].
    local InkOn = type(ns.Skin.InkOn) == "function" and ns.Skin.InkOn or function() return "?" end
    local a1 = InkOn(DARK[1], DARK[2], DARK[3])
    local a2 = InkOn(DARK[1], DARK[2], DARK[3])
    check("[3] Skin.InkOn is a PURE function of the colour",
        a1 == a2 and a1 == "white", tostring(a1) .. "/" .. tostring(a2))
    local e1 = InkOn(0, 0, 0)
    local e2 = InkOn(1, 1, 1)
    check("[3] the rule's ends: black plate -> white, white plate -> black",
        e1 == "white" and e2 == "black", tostring(e1) .. "/" .. tostring(e2))
    local _, lw, lb = inkOf(LIGHT)
    local _, gw, gb = inkOf(GREEN)
    out(("      contrast: dark(%.4f,%.4f,%.4f) white %.2f:1 / black %.2f:1; "):format(
        DARK[1], DARK[2], DARK[3], w1, b1)
        .. ("light white %.2f:1 / black %.2f:1; green white %.2f:1 / black %.2f:1"):format(
            lw, lb, gw, gb))

    -- ==================================================== [4] the face itself
    local f = rawget(ink or {}, "__font")
    check("[4] the F wears the shipped EB Garamond Bold Italic",
        type(f) == "table" and f[1] == FACE, type(f) == "table" and tostring(f[1]))
    check("[4] ...with no OUTLINE flag (the 700 weight is the thickness)",
        type(f) == "table" and (f[3] or "") == "", type(f) == "table" and tostring(f[3]))
    local dev1 = type(f) == "table" and (tonumber(f[2]) or 0) * 0.64 or -1
    check("[4] ...sized 16 device px at uiScale 0.64 (measured off the built string)",
        math.abs(dev1 - 16) < 1e-6, ("%.4f device px"):format(dev1))
    check("[4] ...and NOT the MORPHEUS fallback in the normal case",
        type(f) == "table" and f[1] ~= FALLBACK, type(f) == "table" and tostring(f[1]))
    -- A NEW world per scale: Skin.Scale is cached per load, and this is the
    -- check that the size is PHYSICAL (UI units differ, device px do not).
    local ns7 = world(files, 0.7, DARK)
    pcall(ns7.Main.Toggle, ns7.Main)
    local ink7 = _G.FacteurFrame and findNamed(_G.FacteurFrame, "FacteurHeaderInk")
    local f7 = rawget(ink7 or {}, "__font")
    local dev7 = type(f7) == "table" and (tonumber(f7[2]) or 0) * 0.7 or -2
    check("[4] the SAME 16 device px at uiScale 0.7 (measured, not re-derived)",
        math.abs(dev7 - dev1) < 1e-6 and math.abs(dev7 - 16) < 1e-6,
        ("0.64 -> %.4f px, 0.7 -> %.4f px"):format(dev1, dev7))

    -- ============================================= [5] the fallback is honest
    local nsF = world(files, 0.64, DARK, true)
    pcall(nsF.Main.Toggle, nsF.Main)
    local winF = _G.FacteurFrame
    local inkF = winF and findNamed(winF, "FacteurHeaderInk")
    local markF = winF and findNamed(winF, "FacteurHeaderMark")
    local ff = rawget(inkF or {}, "__font")
    check("[5] an unreadable face falls back to MORPHEUS (serif, upright)",
        markF ~= nil and type(ff) == "table" and ff[1] == FALLBACK,
        type(ff) == "table" and tostring(ff[1]))
    check("[5] headerMarkPose.markFont says fallback",
        type(nsF.Main.headerMarkPose) == "table" and nsF.Main.headerMarkPose.markFont == "fallback",
        tostring(type(nsF.Main.headerMarkPose) == "table" and nsF.Main.headerMarkPose.markFont))
    local okDF, dumpF = pcall(nsF.Debug.Build)
    check("[5] /fac debug's header line says font=fallback",
        okDF and type(dumpF) == "string" and has(dumpF, "font=fallback"),
        okDF and tostring(dumpF:match("header     : ([^\n]*)")) or tostring(dumpF))

    -- ========================================== [6] coverability, unchanged
    local winLevel = rawget(win or {}, "__frameLevel") or 1
    local hostLevel = rawget(host or {}, "__frameLevel") or 1
    check("[6] the host frame is still +6 above the window",
        host ~= nil and hostLevel == winLevel + 6,
        ("host %s vs window %s"):format(hostLevel, winLevel))
    check("[6] ...and still mouse-transparent",
        host ~= nil and rawget(host, "__mouse") == false, tostring(rawget(host or {}, "__mouse")))
    check("[6] the plate is still OVERLAY at sublevel 7",
        rawget(mark or {}, "__layer") == "OVERLAY" and rawget(mark or {}, "__sub") == 7,
        ("%s/%s"):format(tostring(rawget(mark or {}, "__layer")), tostring(rawget(mark or {}, "__sub"))))
    local pose = ns.Main.headerMarkPose
    local keys = { "left", "top", "px", "layer", "sublevel", "hostLevel", "frameLevel",
        "mouse", "bandTop", "bandHeight", "markInk", "markFont" }
    local missing = {}
    for _, k in ipairs(keys) do
        if type(pose) ~= "table" or pose[k] == nil then missing[#missing + 1] = k end
    end
    check("[6] headerMarkPose keeps every 0.28.4 key plus markInk/markFont",
        #missing == 0, "missing: " .. table.concat(missing, ","))
    -- ...and the /fac debug line answers the two new facts. Back to the DARK
    -- accent first, so the line is the one the player at a dark accent reads
    -- (a live accent change is also one more repaint, never a rebuild).
    ns.Eui.S = {
        GetAccentColor = function() return DARK[1], DARK[2], DARK[3] end,
        GetPanelColor = function() return 0.07, 0.07, 0.07, 1 end,
    }
    pcall(ns.Skin.RefreshTheme, ns.Skin)
    local okD, dump = pcall(ns.Debug.Build)
    check("[6] /fac debug's line carries ink=white font=EBGaramond",
        okD and type(dump) == "string" and has(dump, "ink=white font=EBGaramond"),
        okD and tostring(dump:match("header     : ([^\n]*)")) or tostring(dump))

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm119 failures: " .. failures) end
end

RUN = run
