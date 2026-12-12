-- qm230.lua -- QM-230: the resize grip is a SOLID STEPPED WEDGE, not three
-- dim hairlines, and it says it is a handle (hover feedback). Run AFTER
-- harness.lua (it replaces RUN):
--
--   node run.js <addonDir> harness.lua qm230.lua
--
-- QM-197 shipped the grip as its own Button with three 1-physical-px hairlines
-- at `C.borderControl` 0.30, stepped 5 px apart. At the player's 0.64 those
-- three rows read as debris beside the corner and nothing said "drag me"
-- (player report, 2026-12-11: "the drag handle to resize the window looks
-- weird"). This suite pins what replaced it and what must NOT have moved:
--
--   [1] the CONTROL is unchanged -- same FacteurResizeGrip Button on the
--       window, same 16 PHYSICAL px box, same BOTTOMRIGHT inset, still the
--       last child built (so it outranks the pages, pinned again in tabs.lua)
--   [2] the GLYPH is a wedge: three bars, 2 physical px tall, widths stepping
--       DOWN as they rise (12 / 8 / 4 in the 16 px box), right edges flush, no
--       rotation, all of it inside the grip box -- and NOT the old three 1 px
--       hairlines (a bar thinner than 2 px, or a row outside the box, fails)
--   [3] every edge is a WHOLE DEVICE PIXEL at 0.64 / 0.711 / 1.0 -- the whole
--       point of stating offsets in physical px. 0.711 is the discriminating
--       scale: a rect floored in UI units answers 11.376 device px there, so
--       the check also demands the UI-unit number is NOT an integer.
--   [4] the ALPHA pin: the ink is the control-border white with the title
--       band's own two states -- the dim step at rest (>= 0.45, the floor a
--       solid handle needs) and the primary step on OnEnter, back on OnLeave.
--       The RGB is asserted too: an alpha-only pin passes a recoloured bar.
--   [5] the QM-197 behaviour is untouched: StartSizing("BOTTOMRIGHT") on drag
--       start, the named refusal in combat (and no sizing at all), and the
--       immediate Relayout(true) on stop
--   [6] /fac debug still carries its one resize line, unchanged
--
-- It also prints one `QM230 @<scale> ...` line per scale, in DEVICE pixels
-- measured from the window's bottom-right corner. tools/media/render-grip.py
-- draws the before/after pictures from those numbers; none of them is invented
-- here or there.

unpack = unpack or table.unpack

local out = print           -- harness.lua's print; a scenario may capture _G.print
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
local function near(a, b)
    a, b = tonumber(a), tonumber(b)
    return a ~= nil and b ~= nil and math.abs(a - b) < EPS
end
local function whole(v)
    v = tonumber(v)
    return v ~= nil and math.abs(v - math.floor(v + 0.5)) < EPS
end
local function has(text, needle) return type(text) == "string" and text:find(needle, 1, true) ~= nil end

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
-- throws OR that loads and defines no module, and marks the run failed.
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

--- Keep every frame the addon creates while it LOADS (the skin's scale watcher
--- is only reachable through its own OnEvent script).
local function collectFrames()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        return w
    end)
end

--- What the stub does not keep: a texture's vertex colour, its size, its
--- anchors, and an alpha written by hand.
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        local ctex = w.CreateTexture
        w.CreateTexture = function(self, n, layer, tmpl, sub)
            local t = ctex(self, n, layer, tmpl, sub)
            rawset(t, "__layer", layer)
            rawset(t, "__sub", sub)
            t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            t.SetColorTexture = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            local stubSize = t.SetSize
            t.SetSize = function(s, ww, hh)
                rawset(s, "__size", { ww, hh })
                stubSize(s, ww, hh)       -- the stub keeps __w/__h too (GetWidth reads them)
            end
            t.SetPoint = function(s, ...)
                local pts = rawget(s, "__pts") or {}
                pts[#pts + 1] = { ... }
                rawset(s, "__pts", pts)
            end
            t.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
            t.SetAlpha = function(s, a) rawset(s, "__alpha", a) end
            t.GetAlpha = function(s) return rawget(s, "__alpha") or 1 end
            return t
        end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        w.SetAlpha = function(s, a) rawset(s, "__alpha", a) end
        w.GetAlpha = function(s) return rawget(s, "__alpha") or 1 end
        return w
    end)
end

local function installEmptyBags()
    override("C_Container", {
        GetContainerNumSlots = function() return 0 end,
        GetContainerItemLink = function() return nil end,
        GetContainerItemInfo = function() return nil end,
        PickupContainerItem = function() return nil end,
        SplitContainerItem = function() return nil end,
        UseContainerItem = function() return nil end,
    })
end

--- A built window at `scale`. Skin caches the live scale per LOAD, so the
--- scale is set before the files load and the window is re-opened for each one
--- (the pattern ctafit.lua and ux1.lua's scale blocks use).
local function world(files, scale)
    reset()
    scaleCvar = tostring(scale or 1)
    installEmptyBags()
    override("IsShiftKeyDown", function() return false end)
    override("C_CVar", {
        GetCVar = function(name)
            if name == "uiScale" then return scaleCvar end
            return nil
        end,
    })
    collectFrames()
    local ns = loadFresh(files)
    ns.db.roles = { bank = "Coppergate" }
    -- QM-232: this suite pins the QM-197 resize path itself, so it runs with the
    -- kill switch ON (`ns.db.flags.resize = true` = the one line a player would
    -- run). The shipped default -- no grip frame at all -- is qm232.lua's job.
    ns.db.flags = ns.db.flags or {}
    ns.db.flags.resize = true
    instrument()
    ns.Main:Toggle()
    return ns
end

-- ---------------------------------------------------------------- geometry
-- A rect resolver over the recorded anchors, the anchor-family rules the QM-064
-- / QM-113 lessons put in writing: LEFT-family means the edge's x IS the left,
-- RIGHT-family IS the right, CENTER is the middle (same on y, where TOP is the
-- top edge and BOTTOM the bottom). Comparing RESOLVED rects is the only reading
-- that cannot pass a CENTER offset off as a corner.
local GM
local function geoReset() GM = {} end

local function sizeAs(w)
    local ww = rawget(w, "__w") or (rawget(w, "__size") or {})[1]
    local hh = rawget(w, "__h") or (rawget(w, "__size") or {})[2]
    if ww == nil and type(w.GetWidth) == "function" then ww = w:GetWidth() end
    if hh == nil and type(w.GetHeight) == "function" then hh = w:GetHeight() end
    return tonumber(ww), tonumber(hh)
end

local function ptAs(p)
    if type(p) ~= "table" then return nil end
    if p.pt ~= nil then return p.pt, p.rel, p.rpt, tonumber(p.x) or 0, tonumber(p.y) or 0 end
    return p[1], p[2], p[3], tonumber(p[4]) or 0, tonumber(p[5]) or 0
end

local function anchXY(r, rpt, x, y)
    rpt = rpt or "CENTER"
    local ax, ay
    if rpt:find("LEFT", 1, true) then ax = r.left
    elseif rpt:find("RIGHT", 1, true) then ax = r.right
    else ax = (r.left + r.right) / 2 end
    if rpt:find("TOP", 1, true) then ay = r.top
    elseif rpt:find("BOTTOM", 1, true) then ay = r.bottom
    else ay = (r.top + r.bottom) / 2 end
    return ax + (x or 0), ay + (y or 0)
end

local function rectIn(w)
    if w == nil then return nil end
    if GM[w] ~= nil then return GM[w] or nil end
    if w == _G.UIParent then
        GM[w] = { left = 0, bottom = 0, right = _G.STUB_SCREEN_W or 1280,
            top = _G.STUB_SCREEN_H or 720, w = _G.STUB_SCREEN_W or 1280,
            h = _G.STUB_SCREEN_H or 720 }
        return GM[w]
    end
    local pts = rawget(w, "__pts") or rawget(w, "__points") or {}
    if #pts == 0 then
        local pr = rectIn(rawget(w, "__parent"))
        GM[w] = pr and { left = pr.left, right = pr.right, top = pr.top, bottom = pr.bottom,
            w = pr.w, h = pr.h } or false
        return GM[w] or nil
    end
    local gw, gh = sizeAs(w)
    gw, gh = gw or 0, gh or 0
    local pt, rel, rpt, x, y = ptAs(pts[1])
    -- A bare `frame:SetPoint("CENTER")` names its PARENT implicitly: the client
    -- treats a missing relativeTo as the parent, so the resolver must too (the
    -- window anchors itself that way and the whole chain hangs off it).
    if rel == nil then rel = rawget(w, "__parent") end
    local rr = rectIn(rel)
    if not rr or not pt then GM[w] = false; return nil end
    local ax, ay = anchXY(rr, rpt, x, y)
    local left, top
    if pt:find("LEFT", 1, true) then left = ax
    elseif pt:find("RIGHT", 1, true) then left = ax - gw
    else left = ax - gw / 2 end
    if pt:find("TOP", 1, true) then top = ay
    elseif pt:find("BOTTOM", 1, true) then top = ay + gh
    else top = ay + gh / 2 end
    GM[w] = { left = left, right = left + gw, top = top, bottom = top - gh, w = gw, h = gh }
    return GM[w]
end

-- ---------------------------------------------------------------- the suite
local function run(files)
    local S = 0.64
    local ns = world(files, S)
    local win = _G.FacteurFrame
    local grip = _G.FacteurResizeGrip
    local scale = ns.Main.Scale()

    -- ============================================ 1 the control is unchanged
    local gpt = grip and ptAs((rawget(grip, "__pts") or {})[1])
    check("[1] the grip is still its own Button on the window's bottom-right corner",
        grip ~= nil and rawget(grip, "__parent") == win and gpt == "BOTTOMRIGHT"
            and select(2, ptAs((rawget(grip, "__pts") or {})[1])) == win,
        tostring(gpt))
    local boxW, boxH
    if grip then boxW, boxH = sizeAs(grip) end
    check("[1] the HIT AREA is unchanged: a 16 PHYSICAL px box, same corner",
        near(boxW, 16 / scale) and near(boxH, 16 / scale),
        ("box=%sx%s scale=%s"):format(tostring(boxW), tostring(boxH), tostring(scale)))
    local inset = select(4, ptAs((rawget(grip, "__pts") or {})[1]))
    local insetY = select(5, ptAs((rawget(grip, "__pts") or {})[1]))
    -- `Pixel(frame)` is the window's own one-unit border (PixelUtil is absent in
    -- this stub, so it answers 1): the grip has always sat one border inside the
    -- window's corner, and QM-230 did not move it.
    check("[1] ...at the same one-pixel BOTTOMRIGHT inset (-1, +1 in UI units)",
        near(inset, -1) and near(insetY, 1),
        ("x=%s y=%s"):format(tostring(inset), tostring(insetY)))
    -- last child built: nothing is created after it, so it outranks the pages
    local kids = rawget(win, "__children") or {}
    check("[1] the grip is still the LAST child built (it outranks the pages)",
        #kids > 0 and kids[#kids] == grip, tostring(#kids))

    -- ================================================== 2 the wedge's shape
    local rows = grip and rawget(grip, "__rows") or {}
    check("[2] the glyph is THREE bars (not one block, not a hairline set)", #rows == 3,
        tostring(#rows))
    geoReset()
    local box = rectIn(grip)
    local geo, bad = {}, {}
    local widths, heights = {}, {}
    for i = 1, #rows do
        local r = rectIn(rows[i])
        if not r then
            bad[#bad + 1] = "row" .. i .. "=no rect"
        else
            local devW, devH = r.w * scale, r.h * scale
            widths[i], heights[i] = devW, devH
            geo[#geo + 1] = ("r%d dev=%sx%s"):format(i, tostring(devW), tostring(devH))
            if not near(devH, 2) then bad[#bad + 1] = ("r%d h=%s (a solid bar is TWO physical px)"):format(i, tostring(devH)) end
            if devW < 2 then bad[#bad + 1] = ("r%d w=%s (a hairline)"):format(i, tostring(devW)) end
            if box and (r.left < box.left - EPS or r.right > box.right + EPS
                or r.bottom < box.bottom - EPS or r.top > box.top + EPS) then
                bad[#bad + 1] = ("r%d outside the grip box"):format(i)
            end
        end
    end
    -- widths step DOWN as they rise out of the corner: r1 (bottom) widest
    for i = 2, #widths do
        if not (widths[i] < widths[i - 1]) then
            bad[#bad + 1] = ("r%d %s is not narrower than r%d %s"):format(
                i, tostring(widths[i]), i - 1, tostring(widths[i - 1]))
        end
    end
    check("[2] the wedge is three SOLID bars, 2 physical px tall, widths stepping down upward",
        #bad == 0, table.concat(bad, " | ") .. "  " .. table.concat(geo, " "))
    check("[2] ...the shipped widths are 12 / 8 / 4 physical px (a 45-degree staircase)",
        near(widths[1], 12) and near(widths[2], 8) and near(widths[3], 4),
        ("%s / %s / %s"):format(tostring(widths[1]), tostring(widths[2]), tostring(widths[3])))
    -- one flush right edge: a stepped wedge, not a centred stair
    local rightEdges, sameRight = {}, true
    for i = 1, #rows do
        local r = rectIn(rows[i])
        if r then
            rightEdges[#rightEdges + 1] = tostring(r.right * scale)
            if not near(r.left + r.w, box and (box.right - ns.Main.PhysPx(2)) or r.right) then
                sameRight = false
            end
        end
    end
    check("[2] ...the three bars share ONE right edge 2 physical px inside the box",
        #rightEdges == 3 and sameRight, table.concat(rightEdges, ","))
    local rotated
    for i = 1, #rows do
        if rawget(rows[i], "__rot") then rotated = i end
    end
    check("[2] ...and nothing is rotated (QM-061: a turned hairline is filtered to mush)",
        rotated == nil, tostring(rotated))

    -- ============================== 3 whole DEVICE pixels at three scales
    -- The invariant is the bar's SIZE and its OFFSET INSIDE THE GRIP BOX (the
    -- absolute screen position depends on where the player parked the window and
    -- is nobody's invariant). 0.711 is the discriminating scale: a rect floored
    -- in UI units draws 11.376 device px there, so the check demands BOTH sides
    -- of the conversion -- the device rect whole AND the UI-unit width not.
    do
        local scales = { 0.64, 0.711, 1.0 }
        local report, failed = {}, {}
        for _, s in ipairs(scales) do
            local nsS = (near(s, scale) and ns) or world(files, s)
            local g = _G.FacteurResizeGrip
            local rs = g and rawget(g, "__rows") or {}
            local sScale = nsS.Main.Scale()
            geoReset()
            local boxS = g and rectIn(g)
            local bits = {}
            if #rs ~= 3 or not boxS then
                failed[#failed + 1] = ("@%s grip/rows missing"):format(tostring(s))
            else
                for i = 1, #rs do
                    local r = rectIn(rs[i])
                    if not r then
                        failed[#failed + 1] = ("@%s r%d no rect"):format(tostring(s), i)
                    else
                        local devW, devH = r.w * sScale, r.h * sScale
                        local dx = (boxS.right - r.right) * sScale    -- inset inside the box
                        local dy = (r.bottom - boxS.bottom) * sScale  -- lift inside the box
                        for _, pair in ipairs({ { "w", devW }, { "h", devH },
                            { "right-inset", dx }, { "bottom-inset", dy } }) do
                            if not whole(pair[2]) then
                                failed[#failed + 1] = ("@%s r%d %s not whole: %s"):format(
                                    tostring(s), i, pair[1], tostring(pair[2]))
                            end
                        end
                        bits[#bits + 1] = ("r%d %sx%s+%s,%s"):format(i, tostring(devW),
                            tostring(devH), tostring(dx), tostring(dy))
                    end
                    -- the UI-unit numbers at 0.711 are NOT integers: the
                    -- conversion rounds in PHYSICAL space, never by flooring
                    -- the UI value (which is the 11.376 px bug).
                    if near(s, 0.711) then
                        local r1 = rectIn(rs[1])
                        if r1 and whole(r1.w) then
                            failed[#failed + 1] = ("@0.711 the UI width is itself an integer (" ..
                                tostring(r1.w) .. ") -- the physical value was floored in UI units")
                        end
                    end
                end
            end
            report[#report + 1] = ("@%s %s"):format(tostring(s), table.concat(bits, " "))
        end
        check("[3] every bar is a WHOLE DEVICE px rect (size AND box offset) at 0.64 / 0.711 / 1.0",
            #failed == 0, table.concat(failed, " | ") .. "  " .. table.concat(report, " ; "))
    end

    -- =========================================== 4 the ink and its two states
    do
        local nsA = world(files, 0.64)
        local g = _G.FacteurResizeGrip
        local rs = g and rawget(g, "__rows") or {}
        local rest = rawget(g, "__rest")
        local hot = rawget(g, "__hot")
        local vc1 = rs[1] and rawget(rs[1], "__vc")
        check("[4] the wedge's ink at rest is the control-border white at >= 0.45",
            type(vc1) == "table" and near(vc1[1], 1) and near(vc1[2], 1) and near(vc1[3], 1)
                and tonumber(vc1[4]) ~= nil and vc1[4] >= 0.45 - EPS and near(vc1[4], rest),
            vc1 and ("rgba=%s,%s,%s,%s rest=%s"):format(tostring(vc1[1]), tostring(vc1[2]),
                tostring(vc1[3]), tostring(vc1[4]), tostring(rest)))
        -- every bar carries the SAME ink: a repaint that touches one row is the
        -- flicker the single PaintRows pass exists to prevent
        local same = #rs == 3
        for i = 2, #rs do
            local v = rawget(rs[i], "__vc")
            if type(v) ~= "table" or not near(v[4], vc1 and vc1[4]) then same = false end
        end
        check("[4] ...and all three bars carry that one ink", same)
        check("[4] the grip wears the header pair: dim at rest, primary on hover",
            rest ~= nil and hot ~= nil and hot > rest and near(hot, 1.0)
                and near(rest, nsA.Skin.TextAlpha("dim")),
            ("rest=%s hot=%s skinDim=%s"):format(tostring(rest), tostring(hot),
                tostring(nsA.Skin.TextAlpha("dim"))))
        local onEnter = g and rawget(g, "__scripts").OnEnter
        local onLeave = g and rawget(g, "__scripts").OnLeave
        check("[4] the grip owns BOTH hover scripts (feedback is a state, not a one-way flip)",
            type(onEnter) == "function" and type(onLeave) == "function",
            ("enter=%s leave=%s"):format(type(onEnter), type(onLeave)))
        if type(onEnter) == "function" then
            onEnter(g)
            local hovered = rawget(rs[1], "__vc")
            local up = #rs == 3
            for i = 1, #rs do
                local v = rawget(rs[i], "__vc")
                if type(v) ~= "table" or not near(v[4], hot) then up = false end
            end
            check("[4] OnEnter brightens the whole wedge to the hover step",
                up and type(hovered) == "table" and near(hovered[4], hot),
                hovered and tostring(hovered[4]))
        else
            check("[4] OnEnter brightens the whole wedge to the hover step", false, "no OnEnter script")
        end
        if type(onLeave) == "function" then
            onLeave(g)
            local down = #rs == 3
            for i = 1, #rs do
                local v = rawget(rs[i], "__vc")
                if type(v) ~= "table" or not near(v[4], rest) then down = false end
            end
            check("[4] OnLeave puts the resting ink back", down,
                rs[1] and tostring((rawget(rs[1], "__vc") or {})[4]))
        else
            check("[4] OnLeave puts the resting ink back", false, "no OnLeave script")
        end

        -- ================================ 5 the QM-197 behaviour, untouched
        local winA = _G.FacteurFrame
        local gptA = ptAs((rawget(g, "__pts") or {})[1])
        check("[5] the grip is still a separate frame from the window (never the MOVE drag)",
            g ~= nil and g ~= winA and gptA == "BOTTOMRIGHT")
        local ri = nsA.Main.resizeInfo
        local dragsBefore = ri.drags
        rawget(g, "__scripts").OnDragStart(g)
        check("[5] a grip drag starts SIZING the window from its bottom-right corner",
            type(rawget(winA, "__sizing")) == "table"
                and rawget(winA, "__sizing").point == "BOTTOMRIGHT"
                and ri.drags == dragsBefore + 1,
            ("sizing=%s drags=%s->%s"):format(tostring(type(rawget(winA, "__sizing"))),
                tostring(dragsBefore), tostring(ri.drags)))
        -- combat: a NAMED refusal, and no sizing attempt at all
        local said = {}
        override("C_ChatInfo", { Print = function(msg) said[#said + 1] = tostring(msg) end })
        override("InCombatLockdown", function() return true end)
        local dragsInCombat = ri.drags
        rawset(winA, "__sizing", nil)          -- forget the pre-combat drag's call
        rawget(g, "__scripts").OnDragStart(g)
        local printed = table.concat(said, " ")
        check("[5] in combat the grip REFUSES with its named line and does not size",
            has(printed, "resize: refused in combat")
                and ri.drags == dragsInCombat and rawget(winA, "__sizing") == nil,
            ("said=%q drags=%s->%s sizing=%s"):format(printed, tostring(dragsInCombat),
                tostring(ri.drags), tostring(rawget(winA, "__sizing"))))
        -- the drag's release: the engine stops and the layout is applied NOW.
        -- The pre-combat drag was forgotten, so this is a fresh sizing call --
        -- the client's StartSizing is what the STOP answers to.
        local okSizing = rawget(winA, "__resizable") == true
        override("InCombatLockdown", function() return false end)
        rawget(g, "__scripts").OnDragStart(g)
        local layoutsBefore = ri.layouts
        rawget(g, "__scripts").OnDragStop(g)
        check("[5] releasing the grip stops the sizing and re-runs the layout immediately",
            okSizing and rawget(winA, "__sizingStopped") == true and ri.layouts > layoutsBefore,
            ("resizable=%s stopped=%s layouts=%s->%s"):format(tostring(okSizing),
                tostring(rawget(winA, "__sizingStopped")),
                tostring(layoutsBefore), tostring(ri.layouts)))

        -- ============================================ 6 /fac debug still says it
        local dump = nsA.Debug.Build()
        check("[6] /fac debug still carries its one resize line, with the grip in it",
            has(dump, "window 620x560 min 620x560 max 1264x704")
                and has(dump, "resizable=yes bounds=yes grip=yes"),
            tostring(dump:match("resize     : [^\n]*")))
    end

    -- ==================== the render's numbers: DEVICE px off the window corner
    -- Each bar as (x from the window's right edge, y above its bottom edge, w, h)
    -- and both alphas, so tools/media/render-grip.py has nothing to guess.
    do
        local scales = { 0.64, 1.0 }
        for _, s in ipairs(scales) do
            local nsR = world(files, s)
            local g = _G.FacteurResizeGrip
            local winR = _G.FacteurFrame
            local rs = g and rawget(g, "__rows") or {}
            local sScale = nsR.Main.Scale()
            geoReset()
            local wr = winR and rectIn(winR)
            local parts = {}
            for i = 1, #rs do
                local r = rectIn(rs[i])
                if r and wr then
                    parts[#parts + 1] = ("r%d=%s,%s,%s,%s"):format(i,
                        tostring((wr.right - r.right) * sScale),     -- right edge, inward
                        tostring((r.bottom - wr.bottom) * sScale),   -- bottom, upward
                        tostring(r.w * sScale), tostring(r.h * sScale))
                end
            end
            out(("QM230 @%s win=%s,%s scale=%s rest=%s hot=%s %s"):format(tostring(s),
                tostring(wr and (wr.right - wr.left) * sScale),
                tostring(wr and (wr.top - wr.bottom) * sScale), tostring(sScale),
                tostring(rawget(g, "__rest")), tostring(rawget(g, "__hot")),
                table.concat(parts, " ")))
        end
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm230 failures: " .. failures) end
end

_G.RUN = run
