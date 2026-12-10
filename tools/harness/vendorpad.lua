-- vendorpad.lua -- QM-078 evidence: the vendor list's padding is a POSITION,
-- not just a width.
--
-- The player's report: "The list is missing some padding." It was not missing --
-- it was ASYMMETRIC. The shipped build padded the WIDTH
-- (`content:SetSize(PANEL_W - 2 * PAD, 1)`) and left the POSITION at the
-- scroll's top-left, so the first row's left edge sat 1 unit from the panel
-- border while its right edge sat 19 units in. Vertically the first row began
-- straight under the header divider, with the trailing gap missing at the end
-- of a scrolled list.
--
-- What this suite measures, in DEVICE pixels (UI unit * the live uiScale, the
-- same conversion Skin.TextPx/PhysPx use), at uiScale 0.5 / 0.64 / 0.75 / 1.0
-- and with 1, 3 and 40 rows:
--   [1] the first row's left inset and its right inset (from the scroll's own
--       box) are equal within 1 device px          <- the reported bug
--   [2] both of them are PAD (10 UI units) within 1 device px   <- not fatter
--   [3] measured from the PANEL border both are EDGE + PAD (11) within 1 px
--   [4] the first row's top is PAD below the scroll's top   <- the vertical pad
--   [5] the last row's bottom is PAD above the content's bottom, which is what
--       gives the scrolled list room before the footer divider
--   [6] a row still fills `content` exactly (no dead strip on either side)
--   [7] 1 and 3 rows need no scroll; 40 rows do (the trailing pad did not eat
--       the window)
--   [8] the empty state and the footer hint share the row box's left inset
--   [9] clicking a row still sells one stack (the row moved, it did not die)
--  [10] the hover wash covers the row and the quality border keeps its own
--       in-row offset (PAD - 2), so the inside of the row did not move
--
-- Geometry comes from the anchors the addon SET, recorded by the instrumented
-- CreateFrame wrapper below and resolved against UIParent and the fake merchant
-- rectangle -- the strict stub keeps sizes and metrics, not positions.
--
-- Mutants this suite is written to kill (tools/harness/mutate-vendorpad.py):
--   A the shipped asymmetry: content at the scroll's top-left, width padded
--   B width padded, position not (the same thing reached the other way round)
--   C no vertical pad: the first row under the divider
--   D padding applied twice: left inset 20 instead of 10
--   E trailing pad missing: the last row meets the footer divider
--
-- Run after harness.lua (it replaces RUN, so it runs on its own):
--   cd tools/harness && node run.js <addonDir> harness.lua vendorpad.lua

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

-- ------------------------------------------------------------------ the world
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

--- Record where every widget is PUT: the stub keeps sizes and metrics, but the
--- whole card is about an anchor, so the anchors are the evidence. Textures get
--- the same treatment (the wash and the quality border live in the row).
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        local function put(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        local function clear(s) rawset(s, "__pts", {}) end
        w.SetPoint = put
        w.ClearAllPoints = clear
        local cfs = w.CreateFontString
        w.CreateFontString = function(self, ...)
            local fs = cfs(self, ...)
            fs.SetPoint = put
            fs.ClearAllPoints = clear
            return fs
        end
        local ct = w.CreateTexture
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            t.SetPoint = put
            t.SetAllPoints = function(s, rel)
                rawset(s, "__all", rel)
            end
            t.ClearAllPoints = clear
            -- the stub's SetSize records __w/__h; the suite reads __size too so a
            -- texture and a frame are read the same way
            t.SetSize = function(s, ww, hh) rawset(s, "__w", ww); rawset(s, "__h", hh) end
            return t
        end
        -- QM-198: which frames accept a drag is part of the feature (the header
        -- hit-area's own pair), so record it the way ahpanel.lua does.
        w.RegisterForDrag = function(s, ...)
            local list = rawget(s, "__drags") or {}
            for i = 1, select("#", ...) do list[#list + 1] = tostring((select(i, ...))) end
            rawset(s, "__drags", list)
        end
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

local function fireEvent(event, ...)
    for _, f in ipairs(frames) do
        local cb = rawget(f, "__scripts") and rawget(f, "__scripts").OnEvent
        if cb then pcall(cb, f, event, ...) end
    end
end

--- Give a frame (or a plain fake) the rectangle the panel measures.
local function rect(f, l, b, w, h)
    if type(f) ~= "table" then return end
    rawset(f, "GetLeft", function() return l end)
    rawset(f, "GetBottom", function() return b end)
    rawset(f, "GetWidth", function() return w end)
    rawset(f, "GetHeight", function() return h end)
    rawset(f, "GetRight", function() return l + w end)
    rawset(f, "GetTop", function() return b + h end)
end

-- Vendor trash: classID 15 (Miscellaneous), no bind, no quest, a sell price.
-- Judge's own rule sends every one of these to "vendor" (Logic/Judge.lua:609),
-- and each itemID is its own row, so n rows is n itemIDs.
local ROWS = 40
local ITEMS = {}
for i = 1, ROWS do
    local id = 7000 + i
    ITEMS[id] = { name = ("Tattered Rag %02d"):format(i), classID = 15, sub = 0,
        ilvl = 1, q = 0, sell = 40 + i, stack = 5 }
end

local sells = {}

local function installBags(n)
    local contents = { [0] = {}, [1] = {}, [2] = {}, [3] = {} }
    local bag = 0
    for i = 1, n do
        local id = 7000 + i
        if #contents[bag] >= 10 then bag = bag + 1 end
        contents[bag][#contents[bag] + 1] = id
    end
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
    end
    override("C_Container", {
        GetContainerNumSlots = function(b) return #(contents[b] or {}) end,
        GetContainerItemLink = function(b, slot)
            local id = (contents[b] or {})[slot]
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(b, slot)
            local id = (contents[b] or {})[slot]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.stack or 1, quality = it.q,
                isBound = false, hasNoValue = false, hyperlink = link(id) }
        end,
        UseContainerItem = function(b, slot)
            sells[#sells + 1] = { bag = b, slot = slot }
            local list = contents[b]
            if list and list[slot] then table.remove(list, slot) end
        end,
        PickupContainerItem = function() end,
    })
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[tonumber(id)]
        if not it then return nil end
        return it.name, link(tonumber(id)), it.q, it.ilvl, 1, "Miscellaneous", "Junk",
            it.stack or 1, "", "Interface\\Icons\\INV_Misc_Bag_08", it.sell,
            it.classID, it.sub, 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[tonumber(id)]
        if not it then return nil end
        return id, "x", "x", "", "icon", it.classID, it.sub
    end)
    override("UnitClass", function() return "Hunter", "HUNTER" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
    return contents
end

local function fakeMerchant()
    local mf = { shop = true, selectedTab = 1, shown = true }
    mf.IsShown = function(self) return rawget(self, "shown") and true or false end
    rect(mf, 400, 300, 308, 400)
    override("MerchantFrame", mf)
    return mf
end

--- A fresh addon + world: `n` vendor stacks, `scale` as the client's uiScale.
--- `files` is FILES (run.js hands it in) with UI/Vendor.lua among them.
--- QM-198: `saved` is the SAVED VARIABLES table the client restores on a
--- /reload; nil = a fresh install (openVendor has already reset the world).
local function openVendor(files, n, scale, saved)
    reset()
    frames = {}
    sells = {}
    override("C_CVar", {
        GetCVar = function(name)
            if name == "uiScale" then return tostring(scale) end
            return nil
        end,
    })
    installBags(n)
    override("IsShiftKeyDown", function() return false end)
    override("print", function() end)
    instrument()
    rect(_G.UIParent, 0, 0, 1920, 1080)
    fakeMerchant()
    if saved ~= nil then _G.FacteurDB = saved end
    local ns = loadFresh(files)
    fireEvent("MERCHANT_SHOW")
    return ns
end

-- ---------------------------------------------------------------- the geometry
-- Resolve a widget's box in UI units from the anchors it was given. Only the
-- anchor shapes this panel uses are modelled (TOPLEFT / TOPRIGHT / BOTTOMLEFT /
-- BOTTOMRIGHT / centre), against UIParent, the fake merchant, or another widget.
local function box(w)
    if type(w) ~= "table" then return nil end
    local gl = rawget(w, "GetLeft")
    if type(gl) == "function" then
        return { left = w:GetLeft(), bottom = w:GetBottom(), right = w:GetRight(),
            top = w:GetTop(), width = w:GetWidth(), height = w:GetHeight() }
    end
    local W, H = tonumber(rawget(w, "__w")), tonumber(rawget(w, "__h"))
    local r = {}
    for _, p in ipairs(rawget(w, "__pts") or {}) do
        local point, rel, relPoint = p[1], p[2], p[3]
        local dx, dy = tonumber(p[4]) or 0, tonumber(p[5]) or 0
        local pr = rel and box(rel) or nil
        if pr then
            local rx = pr.left
            if relPoint == "TOPRIGHT" or relPoint == "BOTTOMRIGHT" or relPoint == "RIGHT" then
                rx = pr.right
            elseif relPoint ~= "TOPLEFT" and relPoint ~= "BOTTOMLEFT" and relPoint ~= "LEFT" then
                rx = (pr.left + pr.right) / 2
            end
            local ry = pr.top
            if relPoint == "BOTTOMLEFT" or relPoint == "BOTTOMRIGHT" or relPoint == "BOTTOM" then
                ry = pr.bottom
            elseif relPoint ~= "TOPLEFT" and relPoint ~= "TOPRIGHT" and relPoint ~= "TOP" then
                ry = (pr.bottom + pr.top) / 2
            end
            if point == "TOPLEFT" or point == "BOTTOMLEFT" or point == "LEFT" then
                r.left = rx + dx
            elseif point == "TOPRIGHT" or point == "BOTTOMRIGHT" or point == "RIGHT" then
                r.right = rx + dx
            else
                r.cx = rx + dx
            end
            if point == "TOPLEFT" or point == "TOPRIGHT" or point == "TOP" then
                r.top = ry + dy
            elseif point == "BOTTOMLEFT" or point == "BOTTOMRIGHT" or point == "BOTTOM" then
                r.bottom = ry + dy
            else
                r.cy = ry + dy
            end
        end
    end
    if r.cx and not r.left then r.left = r.cx - (W or 0) / 2; r.right = r.cx + (W or 0) / 2 end
    if r.cy and not r.top then r.top = r.cy + (H or 0) / 2; r.bottom = r.cy - (H or 0) / 2 end
    if r.left and not r.right and W then r.right = r.left + W end
    if r.right and not r.left and W then r.left = r.right - W end
    if r.top and not r.bottom and H then r.bottom = r.top - H end
    if r.bottom and not r.top and H then r.top = r.bottom + H end
    if (not r.left and not r.right) or (not r.top and not r.bottom) then return nil end
    -- a fontstring answers its ink box when it was never given a height; its
    -- LEFT edge is what this suite compares, so the vertical is padded out.
    r.top = r.top or r.bottom or 0
    r.bottom = r.bottom or r.top or 0
    return r
end

-- ------------------------------------------------------------------- readers
local function panel() return _G.FacteurVendorPanel end
local function scroll() return _G.FacteurVendorScroll end
local function content() return _G.FacteurVendorContent end

local function rows()
    local list = {}
    for _, k in ipairs(rawget(content(), "__children") or {}) do
        if rawget(k, "__shown") and rawget(k, "__itemID") then list[#list + 1] = k end
    end
    table.sort(list, function(a, b) return rawget(a, "__itemID") < rawget(b, "__itemID") end)
    return list
end

local function findByText(needle)
    local hit
    for _, k in ipairs(rawget(panel(), "__children") or {}) do
        if rawget(k, "__kind") == "FontString" then
            local t = rawget(k, "__text")
            if type(t) == "string" and t:find(needle, 1, true) then hit = k end
        end
    end
    return hit
end

-- --------------------------------------------------------------- the numbers
-- Vendor.lua's own constants (UI/Vendor.lua: PAD, EDGE). They are DESIGN units:
-- the client multiplies them by uiScale to reach device pixels, and this suite
-- states every result in device px the same way (Skin.PhysPx's divisor).
local PAD = 10
local EDGE = 1
local ROW_H, ROW_GAP = 30, 2

local SCALES = { 0.5, 0.64, 0.75, 1.0 }
local COUNTS = { 1, 3, 40 }

local function tag(scale, n) return ("@%.2f n=%d"):format(scale, n) end

-- ONE measurement pass per (scale, n), so every assertion reads the same world.
local function measure(files, scale, n)
    local ns = openVendor(files, n, scale)
    local p, s, c = panel(), scroll(), content()
    if not (p and s and c) then
        return nil, "the panel did not build"
    end
    local rs = rows()
    if #rs ~= n then
        return nil, ("%d rows for %d stacks"):format(#rs, n)
    end
    local pb, sb, cb = box(p), box(s), box(c)
    local r1, rN = box(rs[1]), box(rs[#rs])
    if not (pb and sb and cb) then
        return nil, "a box did not resolve"
    end
    if n > 0 and not (r1 and rN) then
        return nil, "a row box did not resolve"
    end
    local M = {
        ns = ns, scale = scale, n = n, panel = pb, scroll = sb, content = cb,
        row1 = r1, rowN = rN, row = rs[1], rows = rs,
        contentW = cb.right - cb.left,
        contentH = cb.top - cb.bottom,
        scrollH = sb.top - sb.bottom,
        scrollW = sb.right - sb.left,
    }
    if r1 then
        -- insets in UI units, from the SCROLL's own box (the acceptance's frame)
        M.left = r1.left - sb.left
        M.right = sb.right - r1.right
        M.top = sb.top - r1.top
        M.bottom = rN.bottom - cb.bottom
        -- from the PANEL border
        M.panelLeft = r1.left - pb.left
        M.panelRight = pb.right - r1.right
        M.width = r1.right - r1.left
    end
    return M
end

-- ====================================================================== 1..6
-- The inset itself, in device px, at every scale the player might run.
local function run(files)
for _, scale in ipairs(SCALES) do
    for _, n in ipairs(COUNTS) do
        local T = tag(scale, n)
        local M, why = measure(files, scale, n)
        if not M then
            check("[1] " .. T .. " the panel builds with " .. n .. " rows", false, why)
        else
            local s = scale
            local L, R = M.left * s, M.right * s
            local want = PAD * s

            check(("[1] %s the first row's left and right insets are equal (%.2f vs %.2f device px)")
                :format(T, L, R), math.abs(L - R) <= 1, ("%.3f vs %.3f UI"):format(M.left, M.right))

            check(("[2] %s ...and both are PAD (%.2f device px, 10 UI x %.2f)")
                :format(T, want, s),
                math.abs(L - want) <= 1 and math.abs(R - want) <= 1,
                ("L=%.3f R=%.3f want=%.3f"):format(L, R, want))

            check(("[3] %s ...which is EDGE + PAD from the panel border (%.2f device px)")
                :format(T, (EDGE + PAD) * s),
                math.abs(M.panelLeft * s - (EDGE + PAD) * s) <= 1
                and math.abs(M.panelRight * s - (EDGE + PAD) * s) <= 1,
                ("left=%.3f right=%.3f"):format(M.panelLeft * s, M.panelRight * s))

            check(("[4] %s the first row's top is PAD below the scroll's top (%.2f device px)")
                :format(T, want), math.abs(M.top * s - want) <= 1,
                ("%.3f UI"):format(M.top))

            check(("[5] %s the last row's bottom is PAD above the content's bottom (%.2f device px)")
                :format(T, want), math.abs(M.bottom * s - want) <= 1,
                ("content %.2f..%.2f (h %.2f), last row bottom %.2f, inset %.3f UI")
                    :format(M.content.bottom, M.content.top, M.contentH, M.rowN.bottom, M.bottom))

            check(("[6] %s a row fills `content` exactly (%.1f vs %.1f UI)")
                :format(T, M.width, M.contentW),
                math.abs(M.width - M.contentW) <= 0.01,
                ("row %.3f content %.3f"):format(M.width, M.contentW))

            -- [7] the trailing pad must not have eaten the window: a short list
            -- fits without a scroll, a long one still scrolls.
            local footprint = M.contentH + PAD      -- the content plus its top offset
            if n == 40 then
                check(("[7] %s 40 rows still scroll (content %.0f > viewport %.0f UI)")
                    :format(T, footprint, M.scrollH), footprint > M.scrollH + 1,
                    ("%.1f vs %.1f"):format(footprint, M.scrollH))
                -- At the end of the scroll the content's bottom IS the scroll's
                -- bottom, so the last row stands exactly M.bottom above the
                -- footer divider -- which [5] and this both say must be PAD.
                check(("[7] %s ...so the end of the scroll still leaves the last row a pad")
                    :format(T), math.abs(M.bottom * s - want) <= 1,
                    ("%.3f device px"):format(M.bottom * s))
            else
                check(("[7] %s %d rows fit without a scroll (footprint %.0f <= viewport %.0f UI)")
                    :format(T, n, footprint, M.scrollH), footprint <= M.scrollH,
                    ("%.1f vs %.1f"):format(footprint, M.scrollH))
            end
        end
    end
end

-- ====================================================================== 8
-- The empty state and the footer hint share the row box's left inset.
for _, scale in ipairs(SCALES) do
    local T = tag(scale, 0)
    local M, why = measure(files, scale, 0)
    if not M then
        check("[8] " .. T .. " the empty panel builds", false, why)
    else
        local pb = M.panel
        local empty = box(findByText("Nothing to sell"))
        local hint = box(findByText("Click a row to sell"))
        check("[8] " .. T .. " the empty state exists", empty ~= nil)
        check("[8] " .. T .. " the footer hint exists", hint ~= nil)
        if empty and hint then
            local want = (EDGE + PAD) * scale
            check(("[8] %s the empty state sits on the row box's left inset (%.2f device px)")
                :format(T, (empty.left - pb.left) * scale),
                math.abs((empty.left - pb.left) * scale - want) <= 1,
                ("%.3f UI"):format(empty.left - pb.left))
            check(("[8] %s the footer hint shares it (%.2f device px)")
                :format(T, (hint.left - pb.left) * scale),
                math.abs((hint.left - pb.left) * scale - want) <= 1,
                ("%.3f UI"):format(hint.left - pb.left))
        end
    end
end

-- ====================================================================== 9..10
-- The row still sells, and its inside did not move.
do
    local M = measure(files, 1.0, 3)
    local ns = M and M.ns or nil
    check("[9] a three-row panel builds for the click", ns ~= nil)
    if ns then
        local row = M.rows[1]
        local id = rawget(row, "__itemID")
        sells = {}
        row:Click("LeftButton")
        check("[9] clicking a row still sells exactly one stack",
            #sells == 1, ("%d sale(s) for item %s"):format(#sells, tostring(id)))
        check("[9] ...the sale names that row's bag and slot",
            sells[1] ~= nil and type(sells[1].bag) == "number" and type(sells[1].slot) == "number",
            sells[1] and (tostring(sells[1].bag) .. "/" .. tostring(sells[1].slot)))
        check("[9] ...and the row is still the button's own hit area",
            math.abs((M.row1.right - M.row1.left) - M.contentW) <= 0.01,
            ("row %.1f content %.1f"):format(M.row1.right - M.row1.left, M.contentW))

        -- [10] the wash covers the row (no strip left unpainted at either edge)
        local wash
        for _, k in ipairs(rawget(M.row, "__children") or {}) do
            if rawget(k, "__all") ~= nil then wash = k end
        end
        check("[10] the hover wash still covers the row", wash ~= nil)
        local border
        for _, k in ipairs(rawget(M.row, "__children") or {}) do
            local pts = rawget(k, "__pts")
            if type(pts) == "table" and tonumber(rawget(k, "__w")) == 18 then border = k end
        end
        local bpts = border and rawget(border, "__pts") or nil
        local bdx = bpts and tonumber(bpts[1][4]) or nil
        check("[10] the quality border keeps its PAD - 2 offset inside the row",
            bdx ~= nil and math.abs(bdx - (PAD - 2)) < 0.01, tostring(bdx))
    end
end

    -- ================================================== 11 QM-127 content rows
    -- The vendor panel's rows take Main.RowBox's CONTENT height (QM-095, the
    -- shape QM-120 gave UI/Auction.lua): the two-line block hangs from the
    -- row's TOP (topPad), the icon and its quality border ride the NAME line,
    -- the stack's value rides the NAME line right-aligned with the label's
    -- right bound at the value's box, and the "N items" count sits in the
    -- header band. Every number here is a RESOLVED panel-local rect read from
    -- the anchors AS WRITTEN (LEFT/RIGHT name the vertical MIDDLE, TOP family
    -- the top edge, BOTTOM family the bottom edge), at 1 row, 2 rows and a
    -- scrolling count, at four scales. QM-078's checks [1]-[10] above keep
    -- their own resolver (`box`); this block needs the STRINGS' verticals (the
    -- line box), so it carries its own resolver with the stub's measured ink.
    do
        local SC = { 0.50, 0.64, 0.75, 1.00 }
        local HEAD_H, FOOT_H, EDGE, PAD, LIST_MAX, ROW_GAP = 30, 22, 1, 10, 380, 2

        -- The stub's vertical-scroll methods are nil-returning no-ops, so the
        -- wheel proof below shadows them on the scroll object and reads what
        -- the handler would have set. The world: a 2-row list at 0.64.
        local nsW = openVendor(files, 2, 0.64)
        local sc = scroll()
        local stepped, wheelErr = nil, nil
        sc.SetVerticalScroll = function(s, v) stepped = v end
        sc.GetVerticalScroll = function() return 0 end
        sc.GetVerticalScrollRange = function() return 500 end
        sc.GetHeight = function() return 200 end
        local wRowH = nsW.Main.RowBox()
        -- delta -1 (a wheel-down notch): from scroll 0 the step is +one pitch;
        -- a delta of +1 at scroll 0 clamps straight to 0 and proves nothing.
        local okWheel, werr = pcall(function() return sc.__scripts.OnMouseWheel(sc, -1) end)
        wheelErr = werr
        check("[11] the wheel handler runs without error (nothing drove the wheel before)",
            okWheel, tostring(wheelErr))
        check("[11] ...one wheel notch moves exactly one pitch (2 rows)",
            okWheel and stepped ~= nil
                and math.abs(stepped - (wRowH + ROW_GAP) * 2) < 0.01,
            ("stepped %s vs pitch %s"):format(tostring(stepped), tostring((wRowH + ROW_GAP) * 2)))
        okWheel = pcall(function() return sc.__scripts.OnMouseWheel(sc, -100) end)
        check("[11] ...a big notch clamps at the scroll range",
            okWheel and stepped == 500, tostring(stepped))

        -- A resolver for the anchors AS WRITTEN (ahpanel block [9]'s shape):
        -- memoised, panel-local (the panel's top-left is the origin, y
        -- downward NEGATIVE). Reads the instrument's {pt, rel, rpt, x, y}
        -- arrays first, the base stub's {pt=, ...} dicts second.
        local RM = {}
        local function rinClear() RM = {} end
        local function rinSize(w)
            local ww, hh = w:GetWidth(), w:GetHeight()
            if type(ww) ~= "number" or type(hh) ~= "number" then
                local sz = rawget(w, "__size")
                if type(sz) == "table" then
                    if type(ww) ~= "number" then ww = tonumber(sz[1]) end
                    if type(hh) ~= "number" then hh = tonumber(sz[2]) end
                end
            end
            return tonumber(ww), tonumber(hh)
        end
        local function rinPt(p)
            if p[1] ~= nil then return p[1], p[2], p[3], tonumber(p[4]) or 0, tonumber(p[5]) or 0 end
            return p.pt, p.rel, p.rpt, tonumber(p.x) or 0, tonumber(p.y) or 0
        end
        local function rinAnchor(r, rpt, x, y)
            local ax, ay
            if rpt:find("LEFT", 1, true) then ax = r.left + x
            elseif rpt:find("RIGHT", 1, true) then ax = r.right + x
            else ax = (r.left + r.right) / 2 + x end
            if rpt:find("TOP", 1, true) then ay = r.top + y
            elseif rpt:find("BOTTOM", 1, true) then ay = r.bottom + y
            else ay = (r.top + r.bottom) / 2 + y end
            return ax, ay
        end
        local function rinRect(w)
            if w == nil then return nil end
            if RM[w] ~= nil then return RM[w] or nil end
            if w == _G.FacteurVendorPanel then
                local ph = select(2, rinSize(w)) or 240
                RM[w] = { left = 0, top = 0, right = 300, bottom = -ph, w = 300, h = ph }
                return RM[w]
            end
            local pts = rawget(w, "__pts") or rawget(w, "__points") or {}
            if #pts == 0 then
                local pr = rinRect(rawget(w, "__parent"))
                RM[w] = pr and { left = pr.left, top = pr.top, right = pr.right,
                    bottom = pr.bottom, w = pr.w, h = pr.h } or false
                return RM[w] or nil
            end
            local gw, gh = rinSize(w)
            gw, gh = gw or 0, gh or 0
            local pt, rel, rpt, x, y = rinPt(pts[1])
            local rr = rinRect(rel)
            if not rr then RM[w] = false; return nil end
            local ax, ay = rinAnchor(rr, rpt, x, y)
            local left, top
            if pt:find("LEFT", 1, true) then left = ax
            elseif pt:find("RIGHT", 1, true) then left = ax - gw
            else left = ax - gw / 2 end
            if pt:find("TOP", 1, true) then top = ay
            elseif pt:find("BOTTOM", 1, true) then top = ay + gh
            else top = ay + gh / 2 end
            local right, bottom = left + gw, top - gh
            for i = 2, #pts do
                local pt2, rel2, rpt2, x2, y2 = rinPt(pts[i])
                local r2 = rinRect(rel2)
                if r2 then
                    local ax2, ay2 = rinAnchor(r2, rpt2, x2, y2)
                    if pt2:find("LEFT", 1, true) then left = ax2
                    elseif pt2:find("RIGHT", 1, true) then right = ax2 end
                    if pt2:find("TOP", 1, true) then top = ay2
                    elseif pt2:find("BOTTOM", 1, true) then bottom = ay2 end
                end
            end
            RM[w] = { left = left, right = right, top = top, bottom = bottom,
                w = right - left, h = top - bottom }
            return RM[w]
        end
        local function rinInside(p, r)
            return p <= r.top + 0.01 and p >= r.bottom - 0.01
        end
        local function rinOverlap(a, b)
            return (a and b and a.left < b.right and b.left < a.right
                and a.bottom < b.top and b.bottom < a.top) or false
        end
        local function rinSub()
            for _, k in ipairs(rawget(panel(), "__children") or {}) do
                if rawget(k, "__kind") == "FontString" then
                    local t = k:GetText()
                    if type(t) == "string" and t:match("%d+ items?") then return k end
                end
            end
        end

        -- (a)-(f) on one drawn state; `tag` names the fixture in the detail.
        local function checkGeometry(ns, scale, tag)
            rinClear()
            local rows = rows()
            local rowH, labelBox, lineGap, hintBox, topPad = ns.Main.RowBox()
            for i, r in ipairs(rows) do
                local rr = rinRect(r)
                -- (a) the row is the CONTENT height (the 30 floor stands only
                -- where the content is smaller).
                check(("[11] row height == RowBox at %s (row %d, scale %.2f)")
                        :format(tag, i, scale),
                    rr and math.abs(rr.h - rowH) < 0.01,
                    ("row h %.3f vs RowBox h %.3f"):format(rr and rr.h or -1, rowH))
                -- (b) the block hangs from the row's TOP: the label's top is
                -- topPad below the row's top, the hint's bottom stays inside
                -- the row, and the two lines never overlap.
                local lr, hr = rinRect(r.label), rinRect(r.hint)
                check(("[11] block hangs from the row top at %s (row %d, scale %.2f)")
                        :format(tag, i, scale),
                    lr and hr and rr
                        and lr.top <= rr.top + 0.01
                        and hr.bottom >= rr.bottom - 0.01
                        and hr.top <= lr.bottom + 0.01,
                    ("label.top %.2f vs row.top %.2f; hint.bottom %.2f vs row.bottom %.2f; "
                        .. "hint.top %.2f vs label.bottom %.2f")
                        :format(lr and lr.top or -999, rr and rr.top or -999,
                            hr and hr.bottom or -999, rr and rr.bottom or -999,
                            hr and hr.top or -999, lr and lr.bottom or -999))
                -- (c) icon and quality border are centred on the NAME line
                -- (the label's own resolved mid) and inside the row.
                local ir, br = rinRect(r.icon), rinRect(r.iconBorder)
                local labelMid = lr and (lr.top + lr.bottom) / 2 or 0
                local iconMid = ir and (ir.top + ir.bottom) / 2 or 0
                local borderMid = br and (br.top + br.bottom) / 2 or 0
                check(("[11] name line at %s (row %d, scale %.2f)"):format(tag, i, scale),
                    math.abs(iconMid - labelMid) < 0.05
                        and math.abs(borderMid - labelMid) < 0.05
                        and ir and rinInside(iconMid, rr),
                    ("icon mid %.2f border mid %.2f vs label mid %.2f (row %.2f..%.2f)")
                        :format(iconMid, borderMid, labelMid,
                            rr and rr.top or -999, rr and rr.bottom or -999))
                -- (d) the value rides the NAME line, right-aligned, inside the
                -- row, and the label's box stops short of it (6 units of air).
                local vr = rinRect(r.value)
                local valueMid = vr and (vr.top + vr.bottom) / 2 or 0
                check(("[11] value on the name line at %s (row %d, scale %.2f)")
                        :format(tag, i, scale),
                    vr and math.abs(valueMid - labelMid) < 0.05
                        and rinInside(valueMid, rr)
                        and lr and (vr.left - lr.right) >= 5.99,
                    ("value mid %.2f vs label mid %.2f; gap %.3f (want >= 6); "
                        .. "value y %.2f..%.2f in %.2f..%.2f")
                        :format(valueMid, labelMid, (lr and vr) and (vr.left - lr.right) or -1,
                            vr and vr.top or -999, vr and vr.bottom or -999,
                            rr and rr.top or -999, rr and rr.bottom or -999))
            end
            -- (e) consecutive rows are exactly rowH + ROW_GAP apart, and the
            -- content and the panel carry the same rowH.
            for i = 2, #rows do
                local a, b = rinRect(rows[i - 1]), rinRect(rows[i])
                check(("[11] pitch/viewport at %s (rows %d-%d, scale %.2f)")
                        :format(tag, i - 1, i, scale),
                    a and b and math.abs((a.top - b.top) - (rowH + ROW_GAP)) < 0.01,
                    ("pitch %.3f vs rowH %s + gap %d")
                        :format(a and b and (a.top - b.top) or -1, tostring(rowH), ROW_GAP))
            end
            local n = #rows
            local blocks = (n > 0) and (n * rowH + (n - 1) * ROW_GAP) or 0
            local viewH = math.min(math.max(blocks, rowH), LIST_MAX)
            local _, ch = rinSize(content())
            check(("[11] pitch/viewport at %s (content, scale %.2f)"):format(tag, scale),
                math.abs((ch or -1) - (blocks + PAD)) < 0.01,
                ("content h %.3f vs blocks %s + pad %d")
                    :format(ch or -1, tostring(blocks), PAD))
            local fr = rinRect(panel())
            check(("[11] pitch/viewport at %s (panel, scale %.2f)"):format(tag, scale),
                fr and math.abs((fr.h or -1)
                    - (HEAD_H + FOOT_H + 2 * EDGE + 2 * PAD + viewH)) < 0.01,
                ("panel h %.3f vs %d+%d+%d+%d+view %s"):format(fr and fr.h or -1,
                    HEAD_H, FOOT_H, 2 * EDGE, 2 * PAD, tostring(viewH)))
            -- (f) the count lives in the header band, clear of every row/value.
            local sub = rinSub()
            local sr = sub and rinRect(sub) or nil
            local bandOK = sr and sr.top <= 0.01 and sr.bottom >= -HEAD_H - 0.01
                and sr.top >= -HEAD_H - 0.01 and sr.bottom <= 0.01
            local clash = nil
            for _, r in ipairs(rows) do
                local rr, vr = rinRect(r), rinRect(r.value)
                if sr and (rinOverlap(sr, rr) or rinOverlap(sr, vr)) then
                    clash = r
                end
            end
            check(("[11] count label in the header at %s (scale %.2f)"):format(tag, scale),
                bandOK and not clash,
                ("sub y %.2f..%.2f band 0..-%d; clash=%s"):format(sr and sr.top or -999,
                    sr and sr.bottom or -999, HEAD_H,
                    clash and tostring(rawget(clash, "__name")) or "no"))
        end

        -- Two rows: the pair the player sees on any vendor pile.
        for _, scale in ipairs(SC) do
            local ns = openVendor(files, 2, scale)
            check(("fixture [11]: two rows drawn at scale %.2f"):format(scale),
                #rows() == 2, tostring(#rows()))
            checkGeometry(ns, scale, "2 rows")
        end

        -- One row.
        for _, scale in ipairs(SC) do
            local ns = openVendor(files, 1, scale)
            check(("fixture [11]: one row drawn at scale %.2f"):format(scale),
                #rows() == 1, tostring(#rows()))
            checkGeometry(ns, scale, "1 row")
        end

        -- A scrolling count: 13 vendor rows -> blocks 414 > LIST_MAX 380, so
        -- the viewport caps and the last row must still be laid out whole.
        local nsM = openVendor(files, 13, 0.64)
        check("fixture [11]: 13 scrolling rows drawn at 0.64", #rows() == 13, tostring(#rows()))
        checkGeometry(nsM, 0.64, "13 rows")

        -- (g) a uiScale change re-lays the POOLED rows: draw at 0.64, switch
        -- the cvar to 0.5, fire UI_SCALE_CHANGED, and the SAME frames carry
        -- 0.5 geometry (Skin's own watcher refreshed the scale + fonts first;
        -- the panel had NO UI_SCALE_CHANGED branch before QM-127).
        local nsG = openVendor(files, 2, 0.64)
        local pooled = rows()
        check("fixture [11] scale change: two pooled rows at 0.64",
            #pooled == 2 and math.abs((select(2, rinSize(pooled[1]))) - 30) < 0.01,
            ("rows %d, row h %.1f"):format(#pooled,
                (pooled[1] and select(2, rinSize(pooled[1]))) or -1))
        override("C_CVar", { GetCVar = function(k)
            if k == "uiScale" then return "0.5" end
            return nil
        end })
        for _, r in ipairs(pooled) do
            for _, c in ipairs({ r.icon, r.iconBorder, r.label, r.value, r.hint }) do
                rawset(c, "__pts", nil)
            end
        end
        fireEvent("UI_SCALE_CHANGED")
        local gRowH, gLabel = nsG.Main.RowBox()
        check("[11] scale change re-lays the pool (RowBox follows the new scale)",
            math.abs(gRowH - 35) < 0.01 and math.abs(gLabel - 16) < 0.01,
            ("RowBox h %.3f label %.3f (want 35 / 16 at 0.5)")
                :format(gRowH, gLabel))
        for i, r in ipairs(pooled) do
            rinClear()
            local rr, lr, hr = rinRect(r), rinRect(r.label), rinRect(r.hint)
            local ir, br, vr = rinRect(r.icon), rinRect(r.iconBorder), rinRect(r.value)
            local labelMid = lr and (lr.top + lr.bottom) / 2 or 0
            local iconMid = ir and (ir.top + ir.bottom) / 2 or 0
            local valueMid = vr and (vr.top + vr.bottom) / 2 or 0
            check(("[11] scale change re-lays pooled row %d (h, block, name line, value)")
                    :format(i),
                rr and math.abs(rr.h - gRowH) < 0.01
                    and hr and rr and hr.bottom >= rr.bottom - 0.01
                    and math.abs(iconMid - labelMid) < 0.05
                    and math.abs(valueMid - labelMid) < 0.05,
                ("row h %.2f (want %.2f) hint.bottom %.2f vs %.2f icon mid %.2f vs %.2f "
                    .. "value mid %.2f vs %.2f")
                    :format(rr and rr.h or -1, gRowH, hr and hr.bottom or -999,
                        rr and rr.bottom or -999, iconMid, labelMid, valueMid, labelMid))
        end
    end

    -- ================================================================== 12
    -- QM-198: a parked vendor panel is remembered across /reload, on its OWN
    -- key, with the same nearest-corner anchor the AH panel writes.
    do
        local function ptsOf(w) return rawget(w, "__pts") or {} end
        local function anchorOf(w)
            local first = ptsOf(w)[1]
            if not first then return "" end
            local parts = {}
            for i = 1, #first do parts[i] = tostring(first[i]) end
            return table.concat(parts, ",")
        end
        local function frameOf(w)
            local first = ptsOf(w)[1]
            return first and first[2] or nil
        end
        local function scriptOf(w, name)
            return type(w) == "table" and rawget(w, "__scripts") and rawget(w, "__scripts")[name] or nil
        end
        local function has(text, needle)
            return type(text) == "string" and text:find(needle, 1, true) ~= nil
        end

        -- (a) the body drag parks on the near corner AND saves that anchor.
        local nsD = openVendor(files, 3, 0.5)
        local pv = panel()
        rawset(pv, "StopMovingOrSizing", function() end)      -- the strict stub has none
        rect(pv, 60, 700, 300, 200)                          -- dropped at the top-left
        local dragS, stopS = scriptOf(pv, "OnDragStart"), scriptOf(pv, "OnDragStop")
        if dragS then pcall(dragS, pv) end
        if stopS then pcall(stopS, pv) end
        local savedV = _G.FacteurDB and _G.FacteurDB.panelPos and _G.FacteurDB.panelPos.vendor
        check("[12] a body drag saves ONE corner anchor under panelPos.vendor",
            type(savedV) == "table" and savedV.point == "TOPLEFT"
                and savedV.x == 60 and savedV.y == -180,
            savedV and ("%s,%s,%s"):format(tostring(savedV.point), tostring(savedV.x), tostring(savedV.y)))
        check("[12] ...and it never writes the OTHER panel's key",
            _G.FacteurDB.panelPos.ah == nil, tostring(_G.FacteurDB.panelPos.ah))
        local infD = nsD.VendorPanel.Info()
        check("[12] ...the live word says the drag owns the spot",
            infD.moved == true and infD.anchored == "player" and infD.posFrom == "player",
            tostring(infD.anchored) .. "/" .. tostring(infD.posFrom))
        check("[12] ...and the panel is anchored by that ONE corner on UIParent",
            has(anchorOf(pv), "TOPLEFT") and frameOf(pv) == _G.UIParent, anchorOf(pv))

        -- (b) the HEADER drag saves too (its own hit-area, same call).
        openVendor(files, 3, 0.5)
        local ph = panel()
        rawset(ph, "StopMovingOrSizing", function() end)
        local hdrH
        for _, ch in ipairs(rawget(ph, "__children") or {}) do
            local dr = rawget(ch, "__drags") or {}
            if scriptOf(ch, "OnDragStop") and dr[1] == "LeftButton" then hdrH = ch break end
        end
        check("[12] fixture: the panel has a header drag hit-area", hdrH ~= nil)
        rect(ph, 1560, 300, 300, 200)                        -- dropped at the bottom-right
        if hdrH then
            local d, s = scriptOf(hdrH, "OnDragStart"), scriptOf(hdrH, "OnDragStop")
            if d then pcall(d, hdrH) end
            if s then pcall(s, hdrH) end
        end
        local savedH = _G.FacteurDB and _G.FacteurDB.panelPos and _G.FacteurDB.panelPos.vendor
        check("[12] a HEADER drag saves the same shape (BOTTOMRIGHT, near corner)",
            type(savedH) == "table" and savedH.point == "BOTTOMRIGHT"
                and savedH.x == -60 and savedH.y == 300,
            savedH and ("%s,%s,%s"):format(tostring(savedH.point), tostring(savedH.x), tostring(savedH.y)))
        check("[12] ...and the panel follows the header drag's anchor",
            has(anchorOf(ph), "BOTTOMRIGHT"), anchorOf(ph))

        -- (c) /reload: the same saved table, a fresh chunk -- the panel opens on
        -- the saved corner and never auto-places beside the merchant.
        local savedDB = _G.FacteurDB
        local nsR = openVendor(files, 3, 0.5, savedDB)
        local pv2 = panel()
        local infR = nsR.VendorPanel.Info()
        check("[12] a /reload opens the vendor panel at the SAVED corner/offsets",
            infR.moved == true and infR.anchored == "saved" and infR.posFrom == "saved"
                and infR.posWhy == nil and has(anchorOf(pv2), "BOTTOMRIGHT,-60,300")
                and frameOf(pv2) == _G.UIParent,
            tostring(infR.anchored) .. " " .. anchorOf(pv2))
        check("[12] ...so the auto-placer (which anchors to the merchant) never ran",
            frameOf(pv2) ~= _G.MerchantFrame and infR.side == "RIGHT",
            tostring(infR.side))
        fireEvent("UI_SCALE_CHANGED")
        check("[12] a uiScale change re-derives from the SAVED spot, not from auto-placement",
            has(anchorOf(pv2), "BOTTOMRIGHT,-60,300") and frameOf(pv2) == _G.UIParent
                and nsR.VendorPanel.Info().anchored == "saved", anchorOf(pv2))
        local okDump, dump = pcall(nsR.Debug.Build, "vendor")
        check("[12] ...and the vendor: dump says where the spot came from (pos=saved)",
            okDump and type(dump) == "string" and has(dump, "pos=saved"),
            okDump and dump or tostring(dump))

        -- (d) a corrupt entry is a NO-OP with a named reason, never an error and
        -- never an off-screen panel.
        local nsC = openVendor(files, 3, 0.5, { panelPos = { vendor = { point = "NOWHERE", x = 1, y = 2 } } })
        local infC = nsC.VendorPanel.Info()
        check("[12] a corrupt corner fails closed to today's auto-placement",
            infC.moved == false and infC.anchored == "merchant" and infC.posFrom == nil
                and infC.posWhy == "saved entry has no usable corner",
            tostring(infC.anchored) .. " " .. tostring(infC.posWhy))
        local nsB = openVendor(files, 3, 0.5, { panelPos = { vendor = { point = "TOPLEFT", x = 0 / 0, y = 4 } } })
        local infB = nsB.VendorPanel.Info()
        check("[12] a NaN offset fails closed with its own reason",
            infB.moved == false and infB.anchored == "merchant"
                and infB.posWhy == "saved entry has no usable offsets",
            tostring(infB.posWhy))
    end

    out(("== vendorpad.lua :: %d PASS / %d FAIL =="):format(passes, failures))
    if failures > 0 then error("vendorpad failures: " .. failures) end
end
_G.RUN = run
