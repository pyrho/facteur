-- qm245.lua -- QM-245: the SETTINGS page's VERTICAL LAYOUT.
--
-- The player's report (v0.29.46, screenshot): "the slider and the digest toggle
-- occupy the same place in the UI". They did: QM-239's digest switch anchored to
-- `top = 300` and QM-243's fade slider to `top = 306`, each computed from the
-- page as it looked before the other card merged, and nothing owned the vertical
-- position in between. Each card was right alone; the defect existed only in the
-- merged tree, so no branch gate could see it.
--
-- This suite is the PAGE-WIDE pin that catches the next one, not a snapshot of
-- these two rows. Every visible child of SETTINGS is measured (its own recorded
-- anchors + its own measured strings), at uiScale 0.64 AND 1.0, and asserted
-- clear of every other child with the page's own GAP between stacked blocks.
--
--   [1] the page builds at both scales and owns ONE cursor (Settings.LAYOUT.GAP)
--   [2] 0.64: EVERY visible child is clear of EVERY other child (same block
--       included); stacked blocks keep the page's GAP
--   [3] 1.0: the same page, the same rule
--   [4] the digest row and the fade row are two places, and no two CONTROLS on
--       the page share a top
--   [5] the fade slider's rect and the digest switch's rect do not intersect (a
--       click on the checkbox can never drag the slider)
--   [6] each hint's measured ink fits its box at 0.64 and 1.0, and the two
--       strings are the short ones (a settings hint is a summary, not a sentence)
--   [7] nothing else moved: the same controls, labels, switch values and save
--       readers, the same order, and the last row ends above the footer band
--
-- Mutants this suite is written to kill (tools/harness/mutate-qm245.py):
--   MA  the two rows are anchored to the same `top` again -> [2]/[4]
--   MB  the digest row reserves no height for its hint       -> [2]
--
-- Run AFTER harness.lua (it replaces RUN):
--   node run.js <addonDir> harness.lua qm245.lua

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
local function near(a, b)
    a, b = tonumber(a), tonumber(b)
    return a ~= nil and b ~= nil and math.abs(a - b) < EPS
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
    _G.FacteurDB = nil
end

local LoadFile = _G.LoadFile or function(file, ns)
    local chunk, err = load(file.code, "@" .. file.name)
    if not chunk then error("LOAD error: " .. file.name .. ": SYNTAX " .. tostring(err), 0) end
    local ok, e = pcall(chunk, "Facteur", ns)
    if not ok then error("LOAD error: " .. file.name .. ": " .. tostring(e), 0) end
    return true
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

local function settle()
    if type(_G.RUN_TIMERS) == "function" then _G.RUN_TIMERS(50) end
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do LoadFile(f, ns) end
    return ns
end

--- A built /fac window with SETTINGS selected, at `scale` (the player's own is
--- 0.64; 1.0 is the other end the card pins). `open` is Tabs' own path -- the
--- player's click -- so the page under test is the page he sees.
local function world(files, scale)
    reset()
    installEmptyBags()
    override("IsShiftKeyDown", function() return false end)
    override("C_CVar", {
        GetCVar = function(name)
            if name == "uiScale" then return scale end
            return nil
        end,
    })
    local ns = loadFresh(files)
    ns.db.roles = { bank = "Coppergate", enchanter = "Brinwen" }
    ns.db.known = { Amelia = true }
    ns.Main:Toggle()
    settle()
    ns.Tabs.Show("settings")
    settle()
    return ns
end

-- ------------------------------------------------------------- the geometry
--- Every frame on the page that DRAWS something. Textures are ground, bands and
--- hairlines (the page's own wash covers every row by definition), so the pin is
--- about the controls and the strings.
local function isContent(f)
    local k = rawget(f, "__kind")
    return k == "Frame" or k == "Button" or k == "EditBox"
        or k == "Slider" or k == "FontString"
end

local function pointsOf(f)
    return rawget(f, "__points") or rawget(f, "__pts") or {}
end

local function pageFrame() return _G.FacteurSettings end
local function pageW()
    local f = pageFrame()
    return tonumber(f and rawget(f, "__w")) or 618
end
local function pageH()
    local f = pageFrame()
    return tonumber(f and rawget(f, "__h")) or 497
end

--- A widget's own box: what it was sized to, and -- for a fontstring with no
--- stated height -- the line box its face lays out times the lines its ink
--- needs in its stated width. That is the same rule UI/Settings.lua measures
--- with (Skin.TextBox x lines), read from the frame instead of trusted.
local function boxOf(f)
    local w = tonumber(rawget(f, "__w"))
    local h = tonumber(rawget(f, "__h"))
    if rawget(f, "__kind") == "FontString" then
        local ink = type(f.GetStringWidth) == "function" and tonumber(f:GetStringWidth()) or 0
        if not w then
            w = (type(f.GetWidth) == "function" and tonumber(f:GetWidth())) or ink
        end
        if not h then
            local line = (type(f.GetHeight) == "function" and tonumber(f:GetHeight())) or 11
            local lines = 1
            if w and w > 0 and ink > w then lines = math.ceil(ink / w) end
            h = line * lines
        end
    end
    return w, h
end

--- left, top, width, height in PAGE coordinates (top-down), resolved from the
--- frame's own first anchor. Parent-relative (SetPoint(point, x, y)) and
--- sibling-relative (SetPoint(point, frame, point, x, y)) are both read; an
--- anchor this cannot resolve is a FAIL, never a silent skip.
local function rectOf(f, depth)
    local cached = rawget(f, "__qmRect")
    if cached then return cached[1], cached[2], cached[3], cached[4] end
    depth = depth or 0
    if depth > 4 then return nil end
    local p = pointsOf(f)[1]
    if type(p) ~= "table" then return nil end
    local w, h = boxOf(f)
    if not w or not h then return nil end
    local left, top
    local x, y = tonumber(p.x) or 0, tonumber(p.y) or 0
    if type(p.rel) == "table" then
        local rl, rt, rw, rh = rectOf(p.rel, depth + 1)
        if not rl then return nil end
        if p.pt == "LEFT" and p.rpt == "RIGHT" then
            left, top = rl + rw + x, rt + rh / 2 - h / 2 - y
        elseif p.pt == "TOPLEFT" and p.rpt == "TOPRIGHT" then
            left, top = rl + rw + x, rt - y
        elseif p.pt == "TOPLEFT" and p.rpt == "TOPLEFT" then
            left, top = rl + x, rt - y
        elseif p.pt == "LEFT" and p.rpt == "LEFT" then
            left, top = rl + x, rt + rh / 2 - h / 2 - y
        elseif p.pt == "BOTTOMLEFT" and p.rpt == "TOPLEFT" then
            left, top = rl + x, rt - y - h
        else
            return nil
        end
    else
        -- SetPoint(point, x, y) against the page itself
        local W, H = pageW(), pageH()
        x, y = tonumber(p.rel) or 0, tonumber(p.rpt) or 0
        if p.pt == "TOPLEFT" then left, top = x, -y
        elseif p.pt == "TOP" then left, top = (W - w) / 2 + x, -y
        elseif p.pt == "TOPRIGHT" then left, top = W - w + x, -y
        elseif p.pt == "BOTTOM" then left, top = (W - w) / 2 + x, H - y - h
        elseif p.pt == "BOTTOMLEFT" then left, top = x, H - y - h
        elseif p.pt == "BOTTOMRIGHT" then left, top = W - w + x, H - y - h
        elseif p.pt == "LEFT" then left, top = x, (H - h) / 2 - y
        elseif p.pt == "RIGHT" then left, top = W - w + x, (H - h) / 2 - y
        elseif p.pt == "CENTER" then left, top = (W - w) / 2 + x, (H - h) / 2 - y
        else return nil end
    end
    rawset(f, "__qmRect", { left, top, w, h })
    return left, top, w, h
end

local function labelOf(f)
    local n = rawget(f, "__name")
    if type(n) == "string" and n ~= "" then return n end
    local t = rawget(f, "__text")
    if type(t) == "string" and t ~= "" then return "[" .. t:sub(1, 28) .. "]" end
    return "<" .. tostring(rawget(f, "__kind")) .. ">"
end

--- The page's content children, in creation order. The autocomplete popup is a
--- page child ONLY while a box has focus (never here): skipped by name so a
--- suite that opens one cannot poison the pin.
local function contentChildren()
    local out = {}
    for _, k in ipairs(rawget(pageFrame(), "__children") or {}) do
        if isContent(k) and rawget(k, "__name") ~= "FacteurAutoComplete" then
            out[#out + 1] = k
        end
    end
    return out
end

--- The two strings of the retired GOLD-history note are ONE paragraph drawn as
--- two strings (line 2 sits flush under line 1). That pair is exempted BY TEXT,
--- explicitly, rather than by weakening the rule for the whole page.
local function exemptPair(a, b)
    local function t(f) return rawget(f, "__text") end
    local note = { ["Gold history moved to Midas:"] = true, ["net worth + /midas trades"] = true }
    return t(a) ~= nil and t(b) ~= nil and note[t(a)] == true and note[t(b)] == true
end

--- The column a child draws in, from its own left edge (the two bands the page
--- declares). A child outside both bands is a defect the pin names.
local function columnOf(left, columns)
    for name, band in pairs(columns) do
        if left >= band.left - 0.5 and left < band.right then return name end
    end
    return nil
end

--- THE PAGE-WIDE PIN (acceptance 1). Four assertions, all from measured rects:
---   a) two blocks in one column keep the page's GAP between them
---   b) every content child lies INSIDE the box of a block (a row whose height
---      was under-reserved leaves a child sticking out -- that is the check)
---   c) EVERY two measured children do not intersect -- same block included:
---      acceptance 1 is pairwise over the whole page, so a label drawn through
---      its own row's control is caught here
---   d) a child that is in no block at all (the footer row, the Orders row --
---      both anchored to the page's bottom edge) intersects no block and no
---      other free child
---
--- KNOWN LIMIT (QM-245 review, not a defect today): a block that UNDER-reserves
--- its height and is the LAST one in its column gets reclassified "free" and is
--- not flagged, because nothing sits below it to collide with. The moment a row
--- is appended under it, its children overlap the floating one and (b)/(c) fire.
local function layoutReport(L)
    local GAP = tonumber(L and L.GAP) or 8
    local columns = (type(L) == "table" and L.columns) or {}
    local blocks, bad = {}, {}
    for _, b in ipairs((type(L) == "table" and L.blocks) or {}) do
        if tonumber(b.top) and tonumber(b.height) then
            blocks[#blocks + 1] = { col = b.col, t = b.top, b = b.top + b.height }
        else
            bad[#bad + 1] = "block without a top/height (" .. tostring(b.col) .. ")"
        end
    end
    local clashes, pairs = {}, {}

    -- (a) blocks vs blocks, in their own column
    for i = 1, #blocks do
        for j = i + 1, #blocks do
            local a, b = blocks[i], blocks[j]
            if a.col == b.col then
                local gap = math.max(b.t - a.b, a.t - b.b)
                if gap < GAP - EPS then
                    clashes[#clashes + 1] = ("%s %s blocks overlap/gap %.1f < %d"):format(
                        a.col, tostring(blocks[i].t) .. ".." .. tostring(blocks[i].b),
                        gap, GAP)
                end
            end
        end
    end

    -- (b)(c)(d) children
    local rects, unresolved, outside, free = {}, {}, {}, {}
    for _, k in ipairs(contentChildren()) do
        local l, t, w, h = rectOf(k)
        if not l then
            unresolved[#unresolved + 1] = labelOf(k)
        else
            local col = columnOf(l, columns)
            local r = { f = k, l = l, t = t, r = l + w, b = t + h, col = col, block = nil }
            if not col then
                outside[#outside + 1] = labelOf(k) .. " at x=" .. tostring(l)
            else
                for _, blk in ipairs(blocks) do
                    if blk.col == col and r.t >= blk.t - EPS and r.b <= blk.b + EPS then
                        r.block = blk
                        break
                    end
                end
                if r.block then
                    rects[#rects + 1] = r
                else
                    free[#free + 1] = r
                end
            end
        end
    end
    -- (b) a child that half-fits a block is a row whose height was under-reserved
    local stray = {}
    for _, r in ipairs(free) do
        local hit = nil
        for _, blk in ipairs(blocks) do
            if blk.col == r.col and r.t < blk.b - EPS and blk.t < r.b - EPS then
                hit = blk
                break
            end
        end
        if hit then
            stray[#stray + 1] = ("%s %s..%s sticks out of its block %s..%s"):format(
                tostring(r.col), tostring(r.t), tostring(r.b),
                tostring(hit.t), tostring(hit.b))
        end
    end
    -- (c) EVERY pair of measured children, same block included, and (d) free
    -- children. Acceptance 1 is pairwise over the whole page: a label or a hint
    -- drawn through its own row's control is exactly what a per-block exemption
    -- would let through, so there is no same-block skip here (QM-245 review).
    local function clash(a, b)
        local xo = (a.l < b.r - EPS) and (b.l < a.r - EPS)
        local yo = (a.t < b.b - EPS) and (b.t < a.b - EPS)
        return xo and yo
    end
    for i = 1, #rects do
        for j = i + 1, #rects do
            local a, b = rects[i], rects[j]
            if not exemptPair(a.f, b.f) and clash(a, b) then
                pairs[#pairs + 1] = labelOf(a.f) .. " x " .. labelOf(b.f) .. " OVERLAP"
            end
        end
    end
    for _, r in ipairs(free) do
        for i = 1, #rects do
            if clash(r, rects[i]) then
                pairs[#pairs + 1] = labelOf(r.f) .. " x " .. labelOf(rects[i].f)
                    .. " OVERLAP (row outside the stack)"
            end
        end
        for _, o in ipairs(free) do
            if o ~= r and clash(r, o) and not exemptPair(r.f, o.f) then
                pairs[#pairs + 1] = labelOf(r.f) .. " x " .. labelOf(o.f) .. " OVERLAP (both free)"
            end
        end
    end
    return clashes, pairs, #blocks, #rects + #free, unresolved, outside, stray, free
end

--- The first content child whose text is exactly `want`.
local function textFrame(want)
    for _, k in ipairs(contentChildren()) do
        if rawget(k, "__text") == want then return k end
    end
    return nil
end

local function topOf(f)
    local _, t = rectOf(f)
    return t
end

-- ---------------------------------------------------------------- the suite
local function run(files)
    -- ================================================== [1] the page, one cursor
    local ns = world(files, "0.64")
    local page = pageFrame()
    check("[1] the SETTINGS page builds at uiScale 0.64",
        type(page) == "table" and near(pageW(), 618) and near(pageH(), 497),
        ("page=%s %sx%s"):format(tostring(page), tostring(pageW()), tostring(pageH())))
    local L = ns.Settings and ns.Settings.LAYOUT
    check("[1] ...and the page owns ONE vertical rule (Settings.LAYOUT.GAP)",
        type(L) == "table" and tonumber(L.GAP) and L.GAP >= 4,
        tostring(L and L.GAP))
    local GAP = (type(L) == "table" and tonumber(L.GAP)) or 8

    -- =================================================== [2] no overlap at 0.64
    local clash64, pair64, blocks64, counted64, unresolved64, outside64, stray64, free64 =
        layoutReport(L)
    check("[2] every page child's anchor resolves (nothing is unmeasurable)",
        #unresolved64 == 0, table.concat(unresolved64, ", "))
    check("[2] every page child draws inside one of the page's declared columns",
        #outside64 == 0, table.concat(outside64, ", "))
    check("[2] 0.64: the page's blocks keep the page's GAP (no two rows can collide)",
        #clash64 == 0, table.concat(clash64, " | "))
    check("[2] 0.64: no two visible children intersect (same block included)",
        #pair64 == 0, table.concat(pair64, " | "))
    check("[2] 0.64: every child sits inside its block's own measured box",
        #stray64 == 0, table.concat(stray64, " | "))
    check("[2] ...and the pin really walked the page (>= 14 blocks, >= 36 children)",
        blocks64 >= 14 and counted64 >= 36,
        ("blocks=%d children=%d free=%d"):format(blocks64, counted64, #free64))

    -- ====================================================== [3] the same at 1.0
    local ns10 = world(files, "1.0")
    check("[3] the page builds at uiScale 1.0 too",
        type(pageFrame()) == "table" and near(pageH(), 497),
        tostring(pageFrame() and pageH()))
    local clash10, pair10, blocks10, counted10, unresolved10, outside10, stray10, free10 =
        layoutReport(ns10.Settings and ns10.Settings.LAYOUT)
    check("[3] 1.0: every anchor resolves", #unresolved10 == 0,
        table.concat(unresolved10, ", "))
    check("[3] 1.0: ...and every child draws inside a declared column",
        #outside10 == 0, table.concat(outside10, ", "))
    check("[3] 1.0: the page's blocks keep the page's GAP", #clash10 == 0,
        table.concat(clash10, " | "))
    check("[3] 1.0: no two visible children intersect (same block included)",
        #pair10 == 0, table.concat(pair10, " | "))
    check("[3] 1.0: every child sits inside its block's own measured box",
        #stray10 == 0, table.concat(stray10, " | "))
    check("[3] ...and it measured the same page (>= 14 blocks, >= 36 children)",
        blocks10 >= 14 and counted10 >= 36,
        ("blocks=%d children=%d free=%d"):format(blocks10, counted10, #free10))

    -- ============================== [4] two rows, two places -- back at 0.64
    ns = world(files, "0.64")
    local digest = _G.FacteurDigestToggle
    local slider = _G.FacteurFadeSlider
    local fadeLabel = textFrame("FADE")
    check("[4] the digest switch and the fade slider are both on the page",
        type(digest) == "table" and type(slider) == "table" and fadeLabel ~= nil,
        ("digest=%s slider=%s fade=%s"):format(tostring(digest), tostring(slider),
            tostring(fadeLabel)))
    local dTop, sTop = topOf(digest), topOf(slider)
    check("[4] the digest row and the fade row are at DIFFERENT tops",
        dTop ~= nil and sTop ~= nil and math.abs(dTop - sTop) >= GAP,
        ("digest y=%s fade y=%s"):format(tostring(dTop), tostring(sTop)))
    check("[4] ...in the page's own order: the digest row is ABOVE the fade row",
        dTop ~= nil and sTop ~= nil and dTop < sTop,
        ("digest y=%s fade y=%s"):format(tostring(dTop), tostring(sTop)))
    -- no two CONTROLS share a top *and a horizontal band*: two chips side by side
    -- on one row are a row, the digest switch and the fade slider at one top are
    -- the defect. This is the pin a third row appended by a future card trips.
    local seen, dup = {}, {}
    for _, k in ipairs(contentChildren()) do
        local kind = rawget(k, "__kind")
        if kind == "Button" or kind == "EditBox" or kind == "Slider" then
            local l, t, w = rectOf(k)
            if t then
                for _, o in ipairs(seen[t] or {}) do
                    local ol, _, ow = rectOf(o)
                    if ol and l and (l < ol + ow - EPS) and (ol < l + w - EPS) then
                        dup[#dup + 1] = ("%s and %s both at y=%s"):format(
                            labelOf(o), labelOf(k), tostring(t))
                    end
                end
                seen[t] = seen[t] or {}
                table.insert(seen[t], k)
            end
        end
    end
    check("[4] no two CONTROLS on the page share a top and a horizontal band",
        #dup == 0, table.concat(dup, " | "))

    -- ============================ [5] the two rects never share a hit area
    local dl, dt, dw, dh = rectOf(digest)
    local sl, st, sw, sh = rectOf(slider)
    local hit = dl and sl and (dl < sl + sw - EPS) and (sl < dl + dw - EPS)
        and (dt < st + sh - EPS) and (st < dt + dh - EPS)
    check("[5] the slider's rect does not intersect the digest button's rect",
        hit == false,
        ("digest %s,%s %sx%s / slider %s,%s %sx%s"):format(
            tostring(dl), tostring(dt), tostring(dw), tostring(dh),
            tostring(sl), tostring(st), tostring(sw), tostring(sh)))

    -- =============================================== [6] the two short hints
    local DIGEST_HINT = "one chat block after login"
    local FADE_HINT = "soft while idle, solid under the mouse"
    check("[6] the digest hint is the one-line summary",
        textFrame(DIGEST_HINT) ~= nil,
        tostring(textFrame(DIGEST_HINT) and rawget(textFrame(DIGEST_HINT), "__text")))
    check("[6] the fade hint is the one-line summary",
        textFrame(FADE_HINT) ~= nil,
        tostring(textFrame(FADE_HINT) and rawget(textFrame(FADE_HINT), "__text")))
    for _, scale in ipairs({ "0.64", "1.0" }) do
        local w = world(files, scale)
        for _, want in ipairs({ DIGEST_HINT, FADE_HINT }) do
            local f = textFrame(want)
            local width = f and tonumber(rawget(f, "__w"))
            local ink = f and tonumber(f:GetStringWidth()) or nil
            check(("[6] %s: the hint's ink (%s) fits its %s box at uiScale %s -- no wrap, no ellipsis")
                :format(scale, tostring(ink), tostring(width), scale),
                f ~= nil and ink ~= nil and width ~= nil and ink <= width,
                tostring(ink) .. " / " .. tostring(width))
            check(("[6] %s: ...and the box itself fits the left column (x 20 -> 318)"):format(scale),
                width ~= nil and 20 + width <= 318,
                tostring(width))
        end
    end

    -- ==================================== [7] nothing else on the page moved
    ns = world(files, "0.64")
    -- every string the page draws, including the labels inside its buttons (one
    -- level down), so a switch that lost its caption is caught here
    local labels = {}
    for _, k in ipairs(contentChildren()) do
        local t = rawget(k, "__text")
        if type(t) == "string" then labels[t] = true end
        for _, c in ipairs(rawget(k, "__children") or {}) do
            local ct = rawget(c, "__text")
            if type(ct) == "string" then labels[ct] = true end
        end
    end
    local function hasLabel(t) return labels[t] == true end
    check("[7] the two role boxes and the two keep boxes are still there",
        _G.FacteurRole_bank ~= nil and _G.FacteurRole_enchanter ~= nil
            and _G.FacteurKeepGold ~= nil and _G.FacteurKeepToon ~= nil,
        ("role=%s/%s keep=%s/%s"):format(tostring(_G.FacteurRole_bank),
            tostring(_G.FacteurRole_enchanter), tostring(_G.FacteurKeepGold),
            tostring(_G.FacteurKeepToon)))
    check("[7] ...and every switch and label the page carried still draws",
        hasLabel("GOLD") and hasLabel("WHO IS WHO") and hasLabel("keep on each toon")
            and hasLabel("keep on this toon") and hasLabel("Item tooltip")
            and hasLabel("Orders tab: off") and hasLabel("Posting enabled")
            and hasLabel("a priced shopping list for the bank alt")
            and hasLabel("Saved account wide - every toon reads the same list."),
        table.concat((function()
            local t = {}
            for k in pairs(labels) do t[#t + 1] = k end
            table.sort(t)
            return t
        end)(), " | "):sub(1, 300))
    local sw = _G.FacteurDigestToggle
    local dlabel = sw and sw.label and sw.label:GetText() or ""
    check("[7] the digest switch still reads the save through ns.Digest.Enabled()",
        type(dlabel) == "string" and dlabel:find("SESSION DIGEST", 1, true) ~= nil
            and ns.Digest.Enabled() == true,
        dlabel)
    local lo, hi
    if slider then lo, hi = slider:GetMinMaxValues() end
    check("[7] the fade slider is still 40-100 % on the client's own step",
        near(lo, 0.40) and near(hi, 1.00) and near(rawget(slider, "__step"), 0.05)
            and near(slider:GetValue(), 1.00),
        ("min=%s max=%s step=%s value=%s"):format(tostring(lo), tostring(hi),
            tostring(rawget(slider, "__step")), tostring(slider:GetValue())))
    -- the left column's stack ends above the footer band (LIVE_H - FOOT_H = 433):
    -- the column that grows is the one that must not run into the button row
    local lowest, lowestName = 0, ""
    for _, b in ipairs(ns.Settings and ns.Settings.LAYOUT and ns.Settings.LAYOUT.blocks or {}) do
        if b.col == "who" and tonumber(b.top) and tonumber(b.height) then
            local bottom = b.top + b.height
            if bottom > lowest then lowest, lowestName = bottom, b.col end
        end
    end
    check("[7] the left column's last row ends clear of the footer buttons (445)",
        lowest > 0 and lowest <= 445 - GAP,
        ("the stack ends at %.1f"):format(lowest))
    -- the evidence line the next card can compare against
    local dump = {}
    for _, k in ipairs(contentChildren()) do
        local _, t, _, h = rectOf(k)
        if t and h then dump[#dump + 1] = ("%s  %.0f-%.0f"):format(labelOf(k), t, t + h) end
    end
    out("QM245 geometry at 0.64: " .. table.concat(dump, " | "):sub(1, 900))

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm245 failures: " .. failures) end
end

_G.RUN = run
