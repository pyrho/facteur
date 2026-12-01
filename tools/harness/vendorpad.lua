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
local function openVendor(files, n, scale)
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

    out(("== vendorpad.lua :: %d PASS / %d FAIL =="):format(passes, failures))
    if failures > 0 then error("vendorpad failures: " .. failures) end
end
_G.RUN = run
