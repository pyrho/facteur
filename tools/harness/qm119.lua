-- qm119.lua -- the header badge's ART, re-aimed by QM-229.
--
-- QM-119's subject (an accent plate + a serif italic F whose ink flips by WCAG
-- contrast) is RETIRED: the player looked at three 128px marks, picked the slab
-- F, and asked for it drawn 1:1 from that master. So the old pins ("the plate
-- wears the live accent", "the F is EB Garamond", "an unreadable face falls
-- back to MORPHEUS") describe a design that no longer ships, and this suite
-- asserts the NEW rule instead of keeping them:
--
--   node run.js <addonDir> harness.lua qm119.lua
--
-- Blocks:
--   [1] the badge is the MARK ART (ns.MarkIcon, the 128px master): named
--       texture, own host, OVERLAY/7, WHITE tint (the art owns its ink), and
--       drawn at 16 PHYSICAL px at uiScale 0.64 -- measured off the built quad.
--   [2] a live theme change repaints it WHITE and never recolours it to the
--       accent; a repaint, not a rebuild (same texture, same frame count).
--   [3] the 1:1 rule at 0.5 / 0.64 / 0.75 / 1.0: >= 16 device px (legible) and
--       <= 128 (the source is never upscaled), at every scale.
--   [4] headerMarkPose keeps every geometry key and records `art`; /fac debug's
--       header line carries the same file name and the pose's own top-left.
--   [5] ONE master, two draws: the badge and the collapsed mark ask for the
--       128px art, the minimap icon and the toc's IconTexture for the 64px one.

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

local MARK = "Interface\\AddOns\\Facteur\\Media\\FacteurIcon128"
local ICON = "Interface\\AddOns\\Facteur\\Media\\FacteurIcon64"
local SOURCE_PX = 128        -- the master's own width: a draw above this is an upscale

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
--- subject here.
local function instrument()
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

local function world(files, uiScale, accent)
    reset()
    frames = {}
    instrument()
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
    tol = tol or (1 / 255)
    for i = 1, 3 do
        if math.abs((a[i] or 0) - (b[i] or 0)) > tol then return false end
    end
    return true
end

local DARK = { 0.05, 0.35, 0.42 }
local LIGHT = { 1.00, 0.91, 0.66 }

local function run(files)
    -- ============================================ [1] the mark art, at 0.64
    local ns = world(files, 0.64, DARK)
    local okW, errW = pcall(ns.Main.Toggle, ns.Main)
    local win = _G.FacteurFrame
    local mark = win and findNamed(win, "FacteurHeaderMark")
    local host = mark and rawget(mark, "__parent")
    check("[1] the window builds with the badge on its own host (control)",
        okW and win ~= nil and mark ~= nil and host ~= nil,
        errW or ("mark=" .. tostring(mark) .. " host=" .. tostring(host)))
    check("[1] the badge asks for the 128px master (ns.MarkIcon), channel for channel",
        ns.MarkIcon == MARK and rawget(mark or {}, "__tex") == MARK,
        tostring(rawget(mark or {}, "__tex")))
    check("[1] ...and NOT a solid plate (the retired QM-119 design)",
        rawget(mark or {}, "__tex") ~= "Interface\\Buttons\\WHITE8X8",
        tostring(rawget(mark or {}, "__tex")))
    check("[1] it is painted WHITE (the art owns its ink)",
        same3(rawget(mark or {}, "__vc"), { 1, 1, 1 }),
        fmt3(rawget(mark or {}, "__vc")))
    check("[1] it sits OVERLAY/7 on a host that does not take the mouse",
        rawget(mark or {}, "__layer") == "OVERLAY" and rawget(mark or {}, "__sub") == 7
        and rawget(host or {}, "__mouse") == false,
        ("%s/%s mouse=%s"):format(tostring(rawget(mark or {}, "__layer")),
            tostring(rawget(mark or {}, "__sub")), tostring(rawget(host or {}, "__mouse"))))
    -- 16 PHYSICAL px at 0.64 is 25 UI units: the quad is the scale-derived
    -- number, and the master has 128 source px behind it (a downscale).
    local w = tonumber(rawget(mark or {}, "__w")) or 0
    local device = w * 0.64
    check("[1] drawn at 16 PHYSICAL px at uiScale 0.64 (25 UI units), from 128 source px",
        math.abs(device - 16) < 1e-6 and w <= SOURCE_PX,
        ("%.2f UI units -> %.4f device px, source %d"):format(w, device, SOURCE_PX))
    -- QM-229: the master is SQUARE, so its quad must be too -- a texture drawn
    -- wide would stretch the art even at 1:1.
    local h = tonumber(rawget(mark or {}, "__h")) or 0
    check("[1] the badge's quad is square (the master is 128x128)",
        w > 0 and math.abs(w - h) < 1e-6, ("%.2f x %.2f"):format(w, h))

    -- ========================== [2] a theme change repaints, never recolours
    local frameCount = #frames
    ns.Eui.S = {
        GetAccentColor = function() return LIGHT[1], LIGHT[2], LIGHT[3] end,
        GetPanelColor = function() return 0.07, 0.07, 0.07, 1 end,
    }
    local before = rawget(mark or {}, "__vcn") or 0
    local okR, errR = pcall(ns.Skin.RefreshTheme, ns.Skin)
    check("[2] the looks-changed path runs (control)", okR == true, errR)
    check("[2] a light accent does NOT recolour the badge (still white)",
        same3(rawget(mark or {}, "__vc"), { 1, 1, 1 }),
        fmt3(rawget(mark or {}, "__vc")))
    check("[2] ...the theme repainted it through the one paint entry point",
        (rawget(mark or {}, "__vcn") or 0) > before,
        ("paints %d -> %d"):format(before, rawget(mark or {}, "__vcn") or 0))
    local mark2 = findNamed(win, "FacteurHeaderMark")
    check("[2] ...a repaint, not a rebuild (same texture, same frame count)",
        mark2 == mark and #frames == frameCount,
        ("frames %d vs %d"):format(#frames, frameCount))

    -- ================================================ [3] the 1:1 rule
    for _, scale in ipairs({ 0.5, 0.64, 0.75, 1.0 }) do
        local nsS = world(files, scale, DARK)
        pcall(nsS.Main.Toggle, nsS.Main)
        local winS = _G.FacteurFrame
        local markS = winS and findNamed(winS, "FacteurHeaderMark")
        local wS = tonumber(rawget(markS or {}, "__w")) or 0
        local devS = wS * scale
        local label = ("[3] uiScale %.2f:"):format(scale)
        check(label .. " the badge draws >= 16 device px (legible)",
            markS ~= nil and devS >= 16 - 1e-6,
            ("%.2f UI units -> %.4f device px"):format(wS, devS))
        check(label .. " ...and never more than the 128px source (no upscale)",
            wS <= SOURCE_PX, ("%.2f UI units vs %d source px"):format(wS, SOURCE_PX))
        check(label .. " ...and it still asks for the master",
            rawget(markS or {}, "__tex") == MARK, tostring(rawget(markS or {}, "__tex")))
    end

    -- ============================================== [4] pose + /fac debug line
    local pose = ns.Main.headerMarkPose
    local keys = { "left", "top", "px", "layer", "sublevel", "hostLevel", "frameLevel",
        "mouse", "bandTop", "bandHeight", "art" }
    local missing = {}
    for _, k in ipairs(keys) do
        if type(pose) ~= "table" or pose[k] == nil then missing[#missing + 1] = k end
    end
    check("[4] headerMarkPose keeps every geometry key and records the art",
        #missing == 0, "missing: " .. table.concat(missing, ","))
    check("[4] ...and the recorded art IS the master",
        type(pose) == "table" and pose.art == MARK, type(pose) == "table" and tostring(pose.art))
    check("[4] ...and px is an integer, <= 128",
        type(pose) == "table" and tonumber(pose.px) ~= nil
        and pose.px == math.floor(pose.px) and pose.px <= SOURCE_PX,
        type(pose) == "table" and tostring(pose.px))
    -- QM-229: the number /fac debug prints IS the quad the client drew -- one
    -- source for both, so the pose cannot drift from the mark it describes.
    check("[4] ...and px IS the drawn quad's size (not a second copy of the maths)",
        type(pose) == "table" and math.abs((tonumber(pose.px) or -1) - w) < 1e-6,
        ("pose.px %s vs quad %.2f"):format(tostring(type(pose) == "table" and pose.px), w))
    local okD, dump = pcall(ns.Debug.Build)
    check("[4] /fac debug's header line names the art it draws",
        okD and type(dump) == "string" and has(dump, ", art=FacteurIcon128"),
        okD and tostring(dump) or "no dump")
    check("[4] ...and carries the pose's own top-left, not a literal",
        okD and type(dump) == "string" and type(pose) == "table"
        and has(dump, ("at (16.0, %.1f)"):format(pose.top)),
        okD and tostring(dump) or "no dump")

    -- ====================================== [5] ONE master, two shipped files
    local info = ns.Main.HeaderMarkInfo and ns.Main.HeaderMarkInfo()
    check("[5] HeaderMarkInfo answers the art (the dump's own reader)",
        type(info) == "table" and info.art == MARK, type(info) == "table" and tostring(info.art))
    local okB = pcall(ns.Main.BuildCollapseButton, ns.Main)
    local collapse = okB and ns.Main.collapseButton
    local cicon = collapse and collapse.icon
    check("[5] the collapsed mark draws the SAME master as the badge",
        cicon ~= nil and rawget(cicon, "__tex") == MARK,
        tostring(cicon and rawget(cicon, "__tex")))
    local mm = ns.MinimapButton and ns.MinimapButton()
    local micon = mm and mm.icon
    check("[5] the minimap button (and the toc's IconTexture) use the 64px derivate",
        micon ~= nil and rawget(micon, "__tex") == ICON and ns.MinimapIcon == ICON,
        micon and tostring(rawget(micon, "__tex")))
    local toc
    for _, f in ipairs(_G.SRC_TEXT or {}) do
        if f.name:find("%.toc$") then toc = f.code end
    end
    check("[5] ...and the toc's ## IconTexture is that same 64px file",
        type(toc) == "string" and toc:find("IconTexture:%s*" .. "Interface\\AddOns\\Facteur\\Media\\FacteurIcon64") ~= nil,
        "toc missing the IconTexture line")
    -- QM-229: the 32px icon and the 16px white glyph are gone from Media/; a
    -- path left behind would be a draw the player still sees at the old
    -- resolution. Scan the shipped text, so a resurrected reference is red.
    local stale = {}
    for _, f in ipairs(type(_G.SRC_TEXT) == "table" and _G.SRC_TEXT or files or {}) do
        local code = f.code or ""
        for _, name in ipairs({ "Media\\FacteurIcon32", "Media\\FacteurMark16" }) do
            if code:find(name, 1, true) then stale[#stale + 1] = (f.name or "?") .. ":" .. name end
        end
    end
    check("[5] no shipped file still draws the retired 32px icon or the 16px glyph",
        #stale == 0, table.concat(stale, " "))

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm119 failures: " .. failures) end
end

RUN = run
