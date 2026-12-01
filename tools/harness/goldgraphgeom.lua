-- goldgraphgeom.lua -- QM-073 evidence: the bar row is laid out in DEVICE pixels.
-- Run AFTER harness.lua (strict widget/API stub), alone:
--
--   node run.js <addonDir> harness.lua goldgraphgeom.lua
--
-- The player's report was "the gaps between the stacked bars is inconsistent".
-- The cause was a UNIT, not a taste: the slot was floored in UI units, so at his
-- uiScale 0.64 (1 UI unit = 1.5625 device px) the "1 px" gap was 1.5625 px and
-- the client snapped bar edges to 1 / 2 / 1 / 2 device columns. So every check
-- here CONVERTS the drawn frames back to device pixels and reasons there:
--
--   [1] the pure layout (`GoldGraph.RowLayout`): pitch, bar, gap, centre and the
--       bucket cap, at uiScale 0.5 / 0.64 / 0.75 / 1.0 for n = 1, 2, 3, 7, 12
--       and MAX_BARS -- plus the squeezed pitch a plot narrower than the design
--       floor gets (no gap, 1 px column, still inside the plot).
--   [2] the DRAWN row, at the same four scales and the same six bucket counts:
--       every hit frame's left edge and width is a whole device pixel, all
--       widths are equal, EVERY gap is exactly 1 device px (never 0, never 2),
--       the group is centred, the row never runs past the plot, and hit.__slot
--       is the pitch the bars were actually drawn on.
--   [3] the hover outline (QM-064's reader): the accent frame hugs the BAR --
--       pitch minus the gap -- so it still frames one bar at any scale.
--   [4] a range change (7d -> 30d -> all) re-lays the row on every draw.
--
-- What the ranges do NOT change on this tree, stated so nobody reads more into
-- [4] than it proves: `Gold.Bucket` caps the drawn hours at MAX_BARS (89) and
-- every window (7d = 168 h, 30d, all) is wider than that cap, so the drawn
-- bucket count is range-INDEPENDENT -- [2] is the sweep that moves n. There is
-- also no 24h range on Forever: `Gold.RANGES` is 7d / 30d / all (the card said
-- "24h"; that range does not exist in this client's own data layer).

unpack = unpack or table.unpack

local out = print
local failures, passes = 0, 0
local function check(name, cond, detail)
    if cond then
        passes = passes + 1
        out("PASS  " .. name)
    else
        failures = failures + 1
        out("FAIL  " .. name .. (detail and (" :: " .. tostring(detail)) or ""))
    end
end

local function near(a, b, eps)
    a, b = tonumber(a), tonumber(b)
    if not a or not b then return false end
    return math.abs(a - b) <= (eps or 1e-6)
end

--- One device pixel is `1/scale` UI units; a drawn coordinate converts back by
--- multiplying, and must land on a whole device pixel.
local function dev(v, scale)
    return (tonumber(v) or 0) * (tonumber(scale) or 1)
end

local function whole(v, eps)
    v = tonumber(v)
    if not v then return false end
    return math.abs(v - math.floor(v + 0.5)) <= (eps or 1e-6)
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
    local tip = _G.GameTooltip
    if tip then
        rawset(tip, "AddLine", nil); rawset(tip, "SetOwner", nil)
        rawset(tip, "Show", nil); rawset(tip, "Hide", nil)
    end
end

local frames = {}

local function wrapWidget(w)
    if rawget(w, "__qmWrapped") then return w end
    rawset(w, "__qmWrapped", true)
    local ct = w.CreateTexture
    w.CreateTexture = function(self, ...)
        local t = ct(self, ...)
        t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
        t.SetColorTexture = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
        t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }); rawset(s, "__h", hh) end
        t.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
        t.ClearAllPoints = function(s) rawset(s, "__pt", nil) end
        return t
    end
    local cfs = w.CreateFontString
    w.CreateFontString = function(self, ...)
        local fs = cfs(self, ...)
        fs.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
        fs.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
        fs.ClearAllPoints = function(s) rawset(s, "__pt", nil) end
        fs.SetHeight = function(s, h) rawset(s, "__h", h) end
        return fs
    end
    w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
    w.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
    return w
end

local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = wrapWidget(base(kind, name, parent, template))
        frames[#frames + 1] = w
        return w
    end)
    wrapWidget(_G.GameTooltip)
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

local DAY, HOUR = 86400, 3600
local T0 = math.floor(1796000000 / HOUR) * HOUR      -- an hour boundary

--- The world at ONE uiScale: the cvar is what Skin.Scale (and therefore
--- Main.Scale, and therefore the layout) reads, and it must be set after
--- `reset()` because that wipes the override table.
local function world(files, scale)
    reset()
    frames = {}
    instrument()
    override("time", function() return T0 end)
    override("date", function(_, t) return "stamp@" .. tostring(t) end)
    override("GetMoney", function() return 100000 end)
    override("C_ChatInfo", { Print = function() end })
    override("UnitName", function(unit)
        if unit == "player" then return "Brinwen", "Stonecursed" end
        return nil
    end)
    override("C_CVar", {
        GetCVar = function(name)
            if name == "uiScale" then return tostring(scale) end
            return nil
        end,
    })
    local ns = loadFresh(files)
    -- QM-061/QM-073: the skin CACHES the scale; the override landed after the
    -- first read, so the cache has to be dropped or the layout runs at 1.0 while
    -- the strings run at `scale`.
    if type(ns.Skin) == "table" and type(ns.Skin.Scale) == "function" then
        ns.Skin.Scale(true)
    end
    ns.db.purses = {
        ["Brinwen-Forever"] = { name = "Brinwen", copper = 100000, at = T0, src = "live" },
    }
    return ns
end

--- A history that draws EXACTLY `n` hourly buckets in the 7d window: the first
--- reading is n-1 hours old, so SeriesDrawn keeps n hours (the leading
--- no-reading hours are trimmed). Two rows, because the page calls a series
--- "empty" under two samples -- for n = 1 both rows share the last hour.
local function seed(ns, n, n0)
    local rows = {
        { t = T0 - (n - 1) * HOUR, total = 100000, chars = 1 },
        { t = T0, total = 110000, chars = 1 },
    }
    if n <= 1 then
        rows = {
            -- two readings INSIDE the same clock hour: one hourly bucket (and a
            -- series of two rows, so the page does not call it "not enough
            -- history" -- that refusal is not a layout question)
            { t = T0, total = 100000, chars = 1 },
            { t = T0, total = 110000, chars = 1 },
        }
    end
    if n0 and n0 > n then rows[2].total = 110000 + (n0 - n) * 1000 end
    ns.db.goldHistory = rows
    return rows
end

--- The drawn bars, in slot order: the x Paint gave each hit frame and its width.
local function drawnBars(ns)
    local list = {}
    local n = ns.GoldGraph.Info().bars or 0
    for i = 1, n do
        local hit = _G["FacteurGoldBar" .. i]
        if type(hit) ~= "table" then return list, n end
        local pt = rawget(hit, "__pt") or {}
        local sz = rawget(hit, "__size") or {}
        list[#list + 1] = { hit = hit, x = tonumber(pt[4]) or 0, w = tonumber(sz[1]) or 0, slot = rawget(hit, "__slot") }
    end
    table.sort(list, function(a, b) return a.x < b.x end)
    return list, n
end

--- One row's device-pixel geometry, checked the card's way. Returns ok, detail.
local function rowGeom(ns, scale, wantN)
    local GG = ns.GoldGraph
    local bars, n = drawnBars(ns)
    if #bars ~= n or n ~= wantN then
        return false, ("drew %d/%d bars, wanted %d"):format(#bars, n, wantN)
    end
    local plotDev = math.floor(GG.PLOT_W * scale + 1e-6)
    local bad = {}
    -- every left edge and width is a WHOLE device pixel: quantise once, then all
    -- the geometry below is integer arithmetic (a float 177.0000000000003 must
    -- not read as a 2 px centring error).
    local xs, ws = {}, {}
    local w0 = math.floor(dev(bars[1].w, scale) + 0.5)
    for i, b in ipairs(bars) do
        local w, x = dev(b.w, scale), dev(b.x, scale)
        if not whole(x) then bad[#bad + 1] = ("left[%d]=%.4f"):format(i, x) end
        if not whole(w) then bad[#bad + 1] = ("w[%d]=%.4f"):format(i, w) end
        xs[i], ws[i] = math.floor(x + 0.5), math.floor(w + 0.5)
        if not near(ws[i], w0, 1e-6) then bad[#bad + 1] = ("w[%d]=%d~%d"):format(i, ws[i], w0) end
    end
    -- EVERY gap is exactly one device pixel -- no 2s, no 0s
    for i = 1, #bars - 1 do
        local gap = xs[i + 1] - (xs[i] + ws[i])
        if gap ~= GG.GAP_DEV then
            bad[#bad + 1] = ("gap[%d]=%d"):format(i, gap)
            if #bad > 6 then break end
        end
    end
    -- centred, and inside the plot
    local left = xs[1]
    local right = xs[#bars] + ws[#bars]
    if math.abs(left - (plotDev - right)) > 1 then
        bad[#bad + 1] = ("centre %d vs %d"):format(left, plotDev - right)
    end
    if right > plotDev then bad[#bad + 1] = ("overflow %d > %d"):format(right, plotDev) end
    -- hit.__slot is the pitch the bars were actually drawn on
    local pitchDev = (#bars > 1) and (xs[2] - xs[1]) or nil
    local slotDev = math.floor(dev(bars[1].slot or 0, scale) + 0.5)
    for i, b in ipairs(bars) do
        if not b.slot or not near(dev(b.slot, scale), slotDev, 1e-6) then
            bad[#bad + 1] = ("__slot[%d]=%s differs"):format(i, tostring(b.slot))
            break
        end
        if slotDev ~= w0 + GG.GAP_DEV then
            bad[#bad + 1] = ("__slot %d ~ bar %d + gap"):format(slotDev, w0)
            break
        end
        if pitchDev and slotDev ~= pitchDev then
            bad[#bad + 1] = ("__slot %d ~ pitch %d"):format(slotDev, pitchDev)
            break
        end
    end
    return #bad == 0, ("n=%d plotDev=%d barDev=%d left=%d right=%d %s")
        :format(n, plotDev, w0, left, right, table.concat(bad, " "))
end

local GB = {}

do
    GB.run = function()
        local files = _G.FILES
        check("[0] the suite got the shipped tree", type(files) == "table" and #files > 0, files and #files)

        -- ================================================ [1] the pure layout
        -- The arithmetic the card asks for, without a page: the pitch is a whole
        -- device pixel count, the bar is the pitch MINUS a 1 device px gap, the
        -- group is centred on the slack, and nothing sticks out of the plot.
        local ns = world(files, 0.64)
        local GG = ns.GoldGraph
        check("[1] SLOT_MIN/MAX and GAP_DEV are DEVICE pixels (3 / 16 / 1)",
            GG.SLOT_MIN == 3 and GG.SLOT_MAX == 16 and GG.GAP_DEV == 1,
            ("%s/%s/%s"):format(tostring(GG.SLOT_MIN), tostring(GG.SLOT_MAX), tostring(GG.GAP_DEV)))
        check("[1] the bucket cap is unchanged at 89 -- derived from the smallest supported scale",
            GG.MAX_BARS == 89 and GG.MIN_SCALE == 0.5, tostring(GG.MAX_BARS))

        local NS = { 1, 2, 3, 7, 12, GG.MAX_BARS }
        local SCALES = { 0.5, 0.64, 0.75, 1.0 }
        for _, scale in ipairs(SCALES) do
            for _, n in ipairs(NS) do
                local L = GG.RowLayout(n, scale)
                local plotDev = math.floor(GG.PLOT_W * scale + 1e-6)
                local right = L.startDev + (n - 1) * L.slotDev + L.barDev
                local ok = L.n == n and whole(L.slotDev) and whole(L.barDev)
                    and L.barDev == L.slotDev - L.gapDev and L.gapDev == GG.GAP_DEV
                    and L.slotDev <= GG.SLOT_MAX and L.slotDev >= GG.SLOT_MIN
                    and L.usedDev <= plotDev and right <= plotDev
                    and L.startDev == math.floor((plotDev - L.extentDev) / 2)
                    and math.abs(L.startDev - (plotDev - right)) <= 1
                    and near(L.pitch, L.slotDev / scale, 1e-9) and near(L.barW, L.barDev / scale, 1e-9)
                check(("[1 @%s n=%d] pitch %d = %d bar + 1 gap, centred, inside the plot")
                    :format(tostring(scale), n, L.slotDev, L.barDev), ok,
                    ("slot %s bar %s start %s used %s right %s plot %d")
                        :format(tostring(L.slotDev), tostring(L.barDev), tostring(L.startDev),
                            tostring(L.usedDev), tostring(right), plotDev))
            end
        end

        -- the design floor is guaranteed by the cap, not hoped for
        local floorOK = true
        for _, scale in ipairs(SCALES) do
            if GG.RowLayout(GG.MAX_BARS, scale).slotDev < GG.SLOT_MIN then floorOK = false end
        end
        check("[1] at every supported scale (>= MIN_SCALE) MAX_BARS still gets a slot of >= SLOT_MIN",
            floorOK, "a slot below the floor at one of the four scales")

        -- below the design floor the row gives up the gap, then the bar: never
        -- overflows (at uiScale 0.25 the plot is only 134 device px, so 89 bars
        -- cannot have a 3 px slot -- the layout asks for 1 px columns, no gap).
        local squeezeOK = true
        for _, scale in ipairs({ 0.25, 0.3 }) do
            local L = GG.RowLayout(GG.MAX_BARS, scale)
            local plotDev = math.floor(GG.PLOT_W * scale + 1e-6)
            if L.slotDev >= GG.SLOT_MIN or L.gapDev ~= 0 or L.barDev ~= 1 or L.slotDev ~= 1
                or L.extentDev > plotDev then
                squeezeOK = false
            end
        end
        check("[1] a plot too narrow for the floor squeezes (1 px column, no gap) instead of overflowing",
            squeezeOK, "squeeze path did not hold at uiScale 0.25 / 0.3")

        -- ============================================= [2] the DRAWN row
        -- Every hit frame converted back to device pixels. This is the player's
        -- screenshot as an assertion: the gap is 1 at EVERY scale, never 1/2/1/2.
        for _, scale in ipairs(SCALES) do
            for _, n in ipairs(NS) do
                local w = world(files, scale)
                seed(w, n)
                w.Tabs.Show("gold")
                local ok, detail = rowGeom(w, scale, n)
                check(("[2 @%s n=%d] the drawn row: whole device px, equal widths, EVERY gap 1 px, centred, inside")
                    :format(tostring(scale), n), ok, detail)
            end
        end

        -- the three constants that made the alternating gaps, measured: at 0.64,
        -- 1 UI unit is 1.5625 device px, so an old UI-unit gap would have been
        -- 1.56 px -- and a mutant with the old floor is what [2] catches.
        local w064 = world(files, 0.64)
        seed(w064, 89)
        w064.Tabs.Show("gold")
        local bars064 = drawnBars(w064)
        local gaps = {}
        for i = 1, math.min(#bars064 - 1, 8) do
            gaps[#gaps + 1] = ("%.0f"):format(dev(bars064[i + 1].x, 0.64) - (dev(bars064[i].x, 0.64) + dev(bars064[i].w, 0.64)))
        end
        out("[2 @0.64 n=89] first gaps in device px: " .. table.concat(gaps, ","))
        check("[2 @0.64 n=89] ...the first gaps read 1,1,1,1,1,1,1,1 -- not 1,2,1,2",
            #gaps == 8 and table.concat(gaps, "") == "11111111", table.concat(gaps, ","))

        -- ============================================ [3] the hover outline
        -- QM-064's reader: the accent frame is the BAR (pitch - gap), so it still
        -- frames exactly one bar at a fractional scale.
        for _, scale in ipairs(SCALES) do
            local w = world(files, scale)
            seed(w, 12)
            w.Tabs.Show("gold")
            local bars = drawnBars(w)
            local hit = bars[3] and bars[3].hit
            local scripts = type(hit) == "table" and rawget(hit, "__scripts") or {}
            local onEnter = type(scripts.OnEnter) == "function" and scripts.OnEnter or nil
            local okEnter, err = false, nil
            if onEnter then okEnter, err = pcall(onEnter, hit) end
            local box, boxW
            for _, kid in ipairs(rawget(hit or {}, "__children") or {}) do
                local sz = rawget(kid, "__size")
                if rawget(kid, "__kind") == "Frame" and type(sz) == "table" then box, boxW = kid, sz[1] end
            end
            local pitch = dev(bars[3] and bars[3].slot or 0, scale)
            local barDev = dev(bars[3] and bars[3].w or 0, scale)
            check(("[3 @%s] the hover outline hugs the BAR: %.0f device px (pitch %.0f - gap 1)")
                :format(tostring(scale), barDev, pitch),
                okEnter and box ~= nil and near(dev(boxW, scale), barDev, 1e-6)
                and near(pitch - dev(boxW, scale), w.GoldGraph.GAP_DEV, 1e-6),
                ("onEnter=%s box=%s w=%s bar=%s pitch=%s %s")
                    :format(tostring(okEnter), tostring(box ~= nil), tostring(boxW), tostring(barDev),
                        tostring(pitch), tostring(err)))
        end

        -- ========================================= [4] a range change re-lays it
        local wr = world(files, 0.64)
        seed(wr, 40)
        wr.Tabs.Show("gold")
        local draws0 = wr.GoldGraph.Info().draws
        local rangeOK, rangeDetail = true, {}
        for _, key in ipairs({ "7d", "30d", "all" }) do
            wr.GoldGraph.SetRange(key)
            local info = wr.GoldGraph.Info()
            local ok, detail = rowGeom(wr, 0.64, wr.GoldGraph.Info().bars)
            rangeDetail[#rangeDetail + 1] = key .. ":" .. tostring(info.bars) .. " bars " .. tostring(ok)
            if not ok then rangeOK = false; rangeDetail[#rangeDetail + 1] = detail end
        end
        check("[4] 7d -> 30d -> all each re-lay the row and still pass the device-pixel geometry",
            rangeOK and wr.GoldGraph.Info().draws >= draws0 + 3,
            table.concat(rangeDetail, " | "))
        out("[4] the drawn bucket count per range: " .. table.concat(rangeDetail, " | "))
        out("[4] note: MIN(hours drawn, MAX_BARS) is range-independent here (every window is wider than the 89-bar cap), so [2] is the sweep that moves n")

        reset()
        out(("(%d PASS / %d FAIL)"):format(passes, failures))
        if failures > 0 then error(("%d FAILED"):format(failures), 0) end
    end
end

RUN = GB.run
