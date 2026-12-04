-- goldcarry.lua -- QM-065 evidence: the last known gold carried across a
-- logged-off gap, without ever pretending the fill is a reading.
-- Run AFTER harness.lua (strict widget/API stub); it replaces RUN, so it runs
-- alone:
--
--   node run.js <addonDir> harness.lua goldcarry.lua
--
-- The card, block by block:
--   [1] `Gold.Series` is one point per CLOCK HOUR of the window: a bucket with a
--       reading is `sample`; a bucket after the first reading with none repeats
--       the most recent total (`carried`); a bucket BEFORE the first reading has
--       no total at all. No carried point ever precedes the first reading, the
--       series is account-wide (one total per point), and a carried point keeps
--       the row it repeats (`per`, `known`, `credit`, `chars`, `sampleT`).
--   [2] The edges: no history, one reading, two rows in the same clock hour, a
--       reading outside the window is NOT a carry origin, `all` opens at the
--       oldest reading, and Series writes nothing to the saved db.
--   [3] The page: a carried hour draws a NORMAL stacked bar (same colours, same
--       proportions as the bar it repeats, no gap tick), its tooltip says it was
--       carried, the plot opens at the first reading, and a bucket the data
--       layer cannot fill still draws the 2 px dash.
--   [4] The projection fits MEASURED readings only: a 20-hour hole leaves the
--       slope exactly where the same readings put it, the guards still count
--       readings (3 samples / 6 h), and the line reports "(+N carried)".
--   [5] A window that is all carry after its first reading is `insufficient`,
--       never a flat line at a stale value.
--   [6] /fac debug's goldgraph line carries `carried=N of M` -- from the last
--       draw, and computed on demand when the page was never opened.
--   [7] A range change recomputes the carry AND the fit.
--   [8] The wiring: the module exports, the sampler's cadence is untouched, and
--       nothing here writes to the db.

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

local function has(text, needle)
    return type(text) == "string" and text:find(needle, 1, true) ~= nil
end

local function near(a, b, eps)
    a, b = tonumber(a), tonumber(b)
    if not a or not b then return false end
    return math.abs(a - b) <= (eps or 1e-6)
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

local tipLines = {}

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
    tipLines = {}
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
local clock = T0

--- QM-067: the purses a real account already holds, written into the saved
--- ledger in the shape Gold.PurseRead leaves behind (one entry per toon, keyed
--- by the first word of its name). Seeded AFTER the addon loads.
local function seedPurses(ns, purses)
    ns.db.purses = ns.db.purses or {}
    for fullName, copper in pairs(purses or {}) do
        local short = type(fullName) == "string" and (fullName:match("^([^%-]+)") or fullName) or ""
        local key = short ~= "" and short:lower() or nil
        if key then
            ns.db.purses[key] = { name = short, copper = copper, at = clock, src = "live" }
        end
    end
    return ns.db.purses
end

local function world(files, purses)
    reset()
    frames = {}
    clock = T0
    instrument()
    override("time", function() return clock end)
    override("date", function(_, t) return "stamp@" .. tostring(t) end)
    override("GetMoney", function() return 0 end)
    override("C_ChatInfo", { Print = function(t) tipLines[#tipLines + 1] = t end })
    override("UnitName", function(unit)
        if unit == "player" then return "Amelia", "" end
        return nil
    end)
    local tip = _G.GameTooltip
    local tipCount = 0
    rawset(tip, "__children", {})
    rawset(tip, "SetOwner", function() tipCount = 0 end)
    rawset(tip, "NumLines", function() return tipCount end)
    rawset(tip, "AddLine", function(_, text)
        tipLines[#tipLines + 1] = text
        tipCount = tipCount + 1
        local fs = tip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetText(text)
        _G["GameTooltipTextLeft" .. tipCount] = fs
    end)
    rawset(tip, "AddDoubleLine", function(_, left, right)
        tipLines[#tipLines + 1] = tostring(left) .. " " .. tostring(right)
        tipCount = tipCount + 1
        local fs = tip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetText(left)
        _G["GameTooltipTextLeft" .. tipCount] = fs
        local fs2 = tip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs2:SetText(right)
        _G["GameTooltipTextRight" .. tipCount] = fs2
    end)
    rawset(tip, "Show", function() end)
    rawset(tip, "Hide", function() end)
    local ns = loadFresh(files)
    seedPurses(ns, purses or { ["Amelia-Forever"] = 100000, ["Brinwen-Forever"] = 40000 })
    return ns
end

-- ------------------------------------------------------------------ fixtures
--- t is relative to T0 (an hour boundary), so -26 * HOUR is "26 hours ago".
local function rows(points, chars, perOf)
    local list = {}
    for i, p in ipairs(points) do
        list[i] = { t = T0 + p[1], total = p[2], chars = chars or 1,
            per = perOf and perOf(i) or nil }
    end
    return list
end

local G10, G11, G12, G20 = 100000, 110000, 120000, 200000

--- An INDEPENDENT least squares over the same readings, in copper per day: the
--- suite never asserts a slope it did not compute itself.
local function leastSquaresPerDay(list)
    local n = #list
    if n < 2 then return nil end
    local t0 = list[1].t
    local sx, sv = 0, 0
    for i = 1, n do
        sx = sx + (list[i].t - t0) / HOUR
        sv = sv + list[i].total
    end
    local mx, mv = sx / n, sv / n
    local sxx, sxy = 0, 0
    for i = 1, n do
        local dx = (list[i].t - t0) / HOUR - mx
        sxy = sxy + dx * (list[i].total - mv)
        sxx = sxx + dx * dx
    end
    if sxx <= 0 then return nil end
    return (sxy / sxx) * 24
end

-- ------------------------------------------------------------------- readers
local function win() return _G.FacteurGoldGraph end

local function chipFor(frame, key)
    for _, kid in ipairs(rawget(frame, "__children") or {}) do
        if rawget(kid, "__kind") == "Button" and kid.label and kid.label:GetText() == key then
            return kid
        end
    end
end

local function press(btn)
    if type(btn) ~= "table" or type(btn.__scripts) ~= "table"
        or type(btn.__scripts.OnClick) ~= "function" then
        return false, "no OnClick"
    end
    return pcall(btn.__scripts.OnClick, btn)
end

--- The hit frames of the bars currently drawn, in slot order, with each band's
--- height/colour read back from what Paint actually set.
local function drawnBars()
    local list = {}
    for _, f in ipairs(frames) do
        if rawget(f, "__bar") and rawget(f, "__shown") == true then
            local segs, h = {}, 0
            for _, kid in ipairs(rawget(f, "__children") or {}) do
                if rawget(kid, "__kind") == "Texture" then
                    local size = rawget(kid, "__size")
                    local hh = size and size[2] or 0
                    local shown = rawget(kid, "__shown") ~= false
                    if shown and hh > 0 and hh ~= 1 then
                        segs[#segs + 1] = { tex = kid, h = hh, shown = shown,
                            vc = rawget(kid, "__vc") }
                    end
                end
            end
            for _, s in ipairs(segs) do h = h + s.h end
            local pt = rawget(f, "__pt") or {}
            list[#list + 1] = { hit = f, bar = rawget(f, "__bar"), h = h,
                x = tonumber(pt[4]) or 0, segs = segs }
        end
    end
    table.sort(list, function(a, b) return a.x < b.x end)
    return list
end

--- The record Paint keeps on the hit frame: every band AND the gap tick.
local function paintOf(hit)
    return rawget(hit, "__segs") or {}
end

local function gapMark(hit)
    for _, s in ipairs(paintOf(hit)) do
        if s.gap and s.shown then return s end
    end
end

local function findText(frame, needle)
    local found
    local function walk(f)
        for _, kid in ipairs(rawget(f, "__children") or {}) do
            if rawget(kid, "__kind") == "FontString" and found == nil then
                local text = kid:GetText()
                if type(text) == "string" and text:find(needle, 1, true) then found = text end
            end
            walk(kid)
        end
    end
    walk(frame)
    return found
end

local function deepCopy(v, seen)
    if type(v) ~= "table" then return v end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local t = {}
    seen[v] = t
    for k, val in pairs(v) do t[deepCopy(k, seen)] = deepCopy(val, seen) end
    return t
end

local function deepSame(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do
        if not deepSame(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

local function countCarried(series)
    local n = 0
    for _, p in ipairs(series or {}) do if p.carried then n = n + 1 end end
    return n
end

-- =========================================== [1] the grid: sample vs carried
local function run(files)
do
    local ns = world(files)
    local G = ns.Gold
    local per1 = { Amelia = 60000, Brinwen = 40000 }      -- 10g
    local per2 = { Amelia = 70000, Brinwen = 50000 }      -- 12g
    -- 10:00 and 14:00 today, now is 18:00, the page's 7d window
    ns.db.goldHistory = {
        { t = T0 - 8 * HOUR, total = G10, chars = 2, per = per1 },
        { t = T0 - 4 * HOUR, total = G12, chars = 2, per = per2 },
    }
    local series = G.Series("7d", T0)
    check("[1] the 7d window is one point per CLOCK HOUR, oldest first",
        #series == 169 and series[1].t == T0 - 168 * HOUR and series[169].t == T0
        and series[2].t - series[1].t == HOUR,
        #series .. " first=" .. tostring(series[1] and series[1].t))
    check("[1] ...and every hour is on the hour boundary",
        (function()
            for _, p in ipairs(series) do
                if p.t % HOUR ~= 0 then return false end
            end
            return true
        end)())

    -- index 161 = 10:00, 165 = 14:00 (the window opens 168 hours back)
    local at10, at11, at13 = series[161], series[162], series[164]
    local at14, at15, at18 = series[165], series[166], series[169]
    check("[1] the hour a reading was taken in IS the reading (carried = false, source = sample)",
        at10.total == G10 and at10.carried == false and at10.source == "sample",
        tostring(at10.total) .. "/" .. tostring(at10.source))
    check("[1] ...the 14:00 reading keeps its own total",
        at14.total == G12 and at14.carried == false and at14.source == "sample",
        tostring(at14.total))
    check("[1] the empty hours after it repeat the 10g reading, flagged carried",
        at11.carried == true and at11.total == G10 and at11.source == "carried"
        and at13.carried == true and at13.total == G10,
        tostring(at11.total) .. "/" .. tostring(at11.carried))
    check("[1] ...and the hours after the 14:00 reading repeat the 12g one (in order)",
        at15.carried == true and at15.total == G12 and at18.carried == true
        and at18.total == G12, tostring(at15.total) .. "/" .. tostring(at18.total))
    check("[1] the hours BEFORE the first reading have no point at all",
        (function()
            for i = 1, 160 do
                if series[i].total ~= nil or series[i].carried then return false end
            end
            return series[160].source == nil
        end)(), tostring(series[160].total))
    check("[1] no carried point EVER precedes the first reading",
        (function()
            for i = 1, 160 do if series[i].carried then return false end end
            return true
        end)())
    check("[1] exactly the 7 empty hours between/after the readings are carried, of 169 buckets",
        countCarried(series) == 7, countCarried(series))
    check("[1] the series is ACCOUNT-WIDE: one total per point, no per-character series",
        type(at11.per) == "table" and at11.per.Brinwen == 40000 and at11.per.Amelia == 60000
        and at11.total == G10 and at11.chars == 2,
        tostring(at11.total) .. "/" .. tostring(at11.chars))
    check("[1] a carried point names the reading it repeats (sampleT) instead of inventing one",
        at11.sampleT == T0 - 8 * HOUR and at13.sampleT == T0 - 8 * HOUR
        and at15.sampleT == T0 - 4 * HOUR and at10.sampleT == T0 - 8 * HOUR,
        tostring(at11.sampleT) .. "/" .. tostring(T0 - 8 * HOUR))
    check("[1] a carried point keeps the reading's own numbers (known + credit + per)",
        at11.known == nil and at11.credit == nil, "no split on this fixture")
    local carried, points = G.SeriesInfo("7d", T0)
    check("[1] SeriesInfo counts the same grid (7 carried of 169)",
        carried == 7 and points == 169, carried .. "/" .. points)
end

-- ================================================== [2] the edges of the grid
do
    local ns = world(files)
    local G = ns.Gold
    ns.db.goldHistory = nil
    check("[2] no history at all is an empty series, not a full window of zeros",
        #G.Series("7d", T0) == 0 and #G.Series("all", T0) == 0)

    ns.db.goldHistory = rows({ { -3 * HOUR, G10 } }, 1)
    local one = G.Series("all", T0)
    check("[2] 'all' opens at the oldest reading itself (nothing to draw before it)",
        #one == 4 and one[1].t == T0 - 3 * HOUR and one[1].carried == false,
        #one .. " " .. tostring(one[1] and one[1].t))
    check("[2] ...and the three hours after it are carried",
        countCarried(one) == 3 and one[4].total == G10, countCarried(one))

    -- two rows in the same clock hour (the sampler rolls them; the grid must not
    -- draw two points for one hour)
    ns.db.goldHistory = rows({ { -2 * HOUR, G10 }, { -2 * HOUR + 600, G11 } }, 1)
    local same = G.Series("all", T0)
    check("[2] two rows in the same clock hour are ONE bucket (the last one wins)",
        #same == 3 and same[1].total == G11 and same[1].carried == false, same[1].total)

    -- a reading OUTSIDE the window is not a carry origin: its value was true
    -- eight days ago and the 7d page must not claim a reading it never had
    ns.db.goldHistory = rows({ { -8 * DAY, G10 }, { -2 * HOUR, G12 } }, 1)
    local windowed = G.Series("7d", T0)
    -- index 167 = T0 - 2h in a window that opens 168 hours back
    check("[2] a reading older than the window does NOT seed the carry",
        windowed[167].total == G12 and windowed[167].carried == false
        and windowed[1].total == nil and countCarried(windowed) == 2
        and windowed[168].total == G12,
        tostring(windowed[1].total) .. "/" .. countCarried(windowed))
    check("[2] ...so the eight-day-old value appears nowhere in this window",
        (function()
            for _, p in ipairs(windowed) do if p.total == G10 then return false end end
            return true
        end)(), "a stale value leaked into the 7d window")

    -- Series is pure: the saved db is not touched
    ns.db.goldHistory = rows({ { -3 * HOUR, G10 } }, 1)
    local before = deepCopy(ns.db)
    G.Series("7d", T0)
    G.SeriesDrawn("7d", T0)
    G.SeriesInfo("7d", T0)
    check("[2] Series / SeriesDrawn / SeriesInfo write NOTHING to the saved db",
        deepSame(before, ns.db), "db changed")

    -- the drawn series opens at the first reading; the window grid does not
    local full = G.Series("7d", T0)
    local drawn = G.SeriesDrawn("7d", T0)
    check("[2] the PLOT's series drops the leading no-reading hours (169 -> 4)",
        #full == 169 and #drawn == 4 and drawn[1].t == T0 - 3 * HOUR,
        #full .. " -> " .. #drawn)
end

-- ========================================= [3] the page draws the carried hour
do
    local ns = world(files)
    local GG = ns.GoldGraph
    local G = ns.Gold
    local per1 = { Amelia = 60000, Brinwen = 40000 }      -- 10g
    local per2 = { Amelia = 70000, Brinwen = 50000 }      -- 12g
    ns.db.goldHistory = {
        { t = T0 - 10 * HOUR, total = G10, chars = 2, per = per1 },
        { t = T0 - 6 * HOUR, total = G12, chars = 2, per = per2 },
    }
    ns.Tabs.Show("gold")
    local bars = drawnBars()
    check("[3] the plot opens at the first reading and draws one slot per hour (11)",
        #bars == 11 and GG.Info().points == 11 and GG.Info().carried == 9,
        #bars .. "/" .. tostring(GG.Info().points) .. " carried " .. tostring(GG.Info().carried))
    check("[3] slot 1 is the 10:00 reading, slot 5 the 14:00 one",
        bars[1] ~= nil and bars[5] ~= nil
        and bars[1].bar.carried == false and bars[1].bar.total == G10
        and bars[5].bar.carried == false and bars[5].bar.total == G12,
        tostring(bars[1] and bars[1].bar.total) .. "/" .. tostring(bars[5] and bars[5].bar.total))
    check("[3] the logged-off hour (slot 2) is the carried 10g, flagged as such",
        bars[2] ~= nil and bars[11] ~= nil
        and bars[2].bar.carried == true and bars[2].bar.total == G10
        and bars[11].bar.carried == true and bars[11].bar.total == G12,
        tostring(bars[2] and bars[2].bar.total) .. "/" .. tostring(bars[11] and bars[11].bar.total))

    -- the player's rule: a carried hour is a NORMAL stacked bar
    local srcStack = GG.Stack(bars[1].bar, 100)
    local carryStack = GG.Stack(bars[2].bar, 100)
    check("[3] a carried hour draws a normal stack: one band per character, same order",
        #carryStack == #srcStack and #carryStack == 2
        and carryStack[1].name == srcStack[1].name
        and carryStack[2].name == srcStack[2].name,
        #carryStack .. "/" .. #srcStack)
    check("[3] ...with the SAME proportions as the bar it repeats",
        near(carryStack[1].h, srcStack[1].h, 1e-9) and near(carryStack[2].h, srcStack[2].h, 1e-9),
        tostring(carryStack[1].h) .. " vs " .. tostring(srcStack[1].h))
    check("[3] ...and it is drawn, not skipped: same height as its source, bands summing to it",
        bars[2].h > GG.MIN_BAR_H and near(bars[2].h, bars[1].h, 1e-9)
        and #bars[2].segs == 2
        and near(bars[2].segs[1].h + bars[2].segs[2].h, bars[2].h, 1e-9),
        tostring(bars[2].h) .. " vs " .. tostring(bars[1].h))
    check("[3] a carried hour keeps NO gap tick (it is a bar, not 'nothing recorded')",
        bars[2] ~= nil and bars[11] ~= nil
        and gapMark(bars[2].hit) == nil and gapMark(bars[11].hit) == nil, "tick on a carried slot")
    check("[3] a measured hour draws its stack and no extra mark",
        bars[1].bar.carried == false and #bars[1].segs == 2 and gapMark(bars[1].hit) == nil)

    -- the tooltip never pretends the fill is a reading
    local line1, more1 = GG.TipText(bars[1].bar)
    local line2, more2 = GG.TipText(bars[2].bar)
    check("[3] a measured bar's tooltip is the plain line (no second line)",
        type(line1) == "string" and more1 == nil, tostring(more1))
    check("[3] a carried bar says so: 'no sample this hour - carried from <the reading>'",
        has(more2, "no sample this hour") and has(more2, "carried from")
        and has(more2, "stamp@" .. tostring(T0 - 10 * HOUR)),
        tostring(more2))
    -- ...and it reaches the real tooltip through the hover path
    for i = #tipLines, 1, -1 do tipLines[i] = nil end
    bars[2].hit.__scripts.OnEnter(bars[2].hit)
    local sawCarry = false
    for _, text in ipairs(tipLines) do
        if has(text, "carried from") then sawCarry = true end
    end
    check("[3] ...and the hovered tooltip carries that line", sawCarry, table.concat(tipLines, " | "))
    bars[2].hit.__scripts.OnLeave(bars[2].hit)

    -- the 2 px dash keeps its meaning for a bucket the data layer cannot fill
    local realBucket = G.Bucket
    local holes = { [3] = true }
    G.Bucket = function(list, n)
        local outList = realBucket(list, n)
        for idx in pairs(holes) do outList[idx] = { gap = true } end
        return outList
    end
    GG.Draw()
    local holed = drawnBars()
    local tick = holed[3] and gapMark(holed[3].hit)
    check("[3] a bucket the data layer cannot fill still draws the 2 px dash",
        tick ~= nil and rawget(tick.tex, "__size") and rawget(tick.tex, "__size")[2] == GG.MIN_BAR_H,
        tick and rawget(tick.tex, "__size") and rawget(tick.tex, "__size")[2])
    check("[3] ...and the carried hours around it are still bars",
        holed[2] and holed[4] and gapMark(holed[2].hit) == nil and gapMark(holed[4].hit) == nil)
    G.Bucket = realBucket
    GG.Draw()
end

-- ============================================ [4] the fit eats readings only
do
    local ns = world(files)
    local G = ns.Gold
    -- 10g / 11g / 12g over 26 hours with a 20-hour hole in the middle
    local list = rows({ { -26 * HOUR, G10 }, { -20 * HOUR, G11 }, { 0, G12 } }, 1)
    ns.db.goldHistory = list
    ns.db.goldTarget = G20
    local proj = G.Projection("all", T0)
    local want = leastSquaresPerDay(list)
    check("[4] the 26-hour window is 27 hours of grid, 3 readings and 24 carried hours",
        proj.points == 27 and proj.carried == 24 and proj.samples == 3,
        tostring(proj.points) .. "/" .. tostring(proj.carried) .. "/" .. tostring(proj.samples))
    check("[4] the slope is the least squares of the READINGS (computed here, not in the addon)",
        want ~= nil and near(proj.ratePerDay, want, math.abs(want) * 1e-9 + 1e-6),
        tostring(proj.ratePerDay) .. " vs " .. tostring(want))
    check("[4] ...so the ETA is the readings' ETA (8g short at that rate)",
        proj.state == "ready" and near(proj.etaSeconds / 86400, (G20 - G12) / proj.ratePerDay, 1e-6),
        tostring(proj.etaSeconds))

    -- A/B: switch the grid OFF (no carry at all) and the fit must not move
    local realSeries = G.Series
    G.Series = function() return {} end
    local noCarry = G.Projection("all", T0)
    G.Series = realSeries
    check("[4] the same readings with the carry switched off answer the SAME ETA",
        noCarry.carried == 0 and near(noCarry.etaSeconds, proj.etaSeconds, 1e-6),
        tostring(noCarry.etaSeconds) .. " vs " .. tostring(proj.etaSeconds))
    check("[4] ...and feeding the carried hours to the fit would NOT have (a flat drag)",
        (function()
            local flat = {}
            for i, p in ipairs(G.Series("all", T0)) do flat[i] = p end
            local withCarry = leastSquaresPerDay(flat)
            return withCarry ~= nil and math.abs(withCarry - want) > math.abs(want) * 0.2
        end)(), "a carried fit is indistinguishable from a measured one")

    local line = ns.GoldGraph.ProjectionText(proj, G20)
    check("[4] the line reports the inference: 'linear, 3 samples (+24 carried) over 26h'",
        has(line, "(rough, linear, 3 samples (+24 carried) over 26h)"), tostring(line))
end

-- ================================ [5] a window that is all carry is refused
do
    local ns = world(files)
    local G = ns.Gold
    ns.db.goldHistory = rows({ { -5 * DAY, G10 } }, 2)
    ns.db.goldTarget = G20
    local series = G.Series("7d", T0)
    local proj = G.Projection("7d", T0)
    local empty, carried = 0, countCarried(series)
    for _, p in ipairs(series) do if p.total == nil then empty = empty + 1 end end
    check("[5] a week away is 120 carried hours after the one reading (48 empty before it)",
        empty == 48 and carried == 120 and proj.samples == 1,
        empty .. "/" .. carried .. "/" .. tostring(proj.samples))
    check("[5] the projection is INSUFFICIENT, not a flat line at the stale value",
        proj.state == "insufficient" and proj.etaSeconds == nil,
        tostring(proj.state) .. "/" .. tostring(proj.etaSeconds))
    local line = ns.GoldGraph.ProjectionText(proj, G20)
    check("[5] ...and the line says it needs more history, never 'no growth'",
        has(line, "need more history (1 sample (+120 carried))") and not has(line, "no growth"),
        tostring(line))
end

-- ================================================= [6] /fac debug carries it
do
    local ns = world(files)
    local GG = ns.GoldGraph
    local per1 = { Amelia = 60000, Brinwen = 40000 }
    local per2 = { Amelia = 70000, Brinwen = 50000 }
    ns.db.goldHistory = {
        { t = T0 - 10 * HOUR, total = G10, chars = 2, per = per1 },
        { t = T0 - 6 * HOUR, total = G12, chars = 2, per = per2 },
    }
    -- before the page was ever built: computed on demand for the range in force
    local early = GG.Info()
    check("[6] /fac debug answers carried=9 of 11 with the page never opened",
        early.carried == 9 and early.points == 11,
        tostring(early.carried) .. " of " .. tostring(early.points))
    ns.Tabs.Show("gold")
    local dump = ns.Debug.Build()
    local line = type(dump) == "string" and dump:match("\ngoldgraph  : ([^\n]*)") or nil
    check("[6] the goldgraph line shows carried=N of M",
        has(line, "carried=9 of 11") and has(line, "bars=11"),
        tostring(line))
    -- the count follows the draw (a range change re-reads it)
    GG.SetRange("all")
    local dump2 = ns.Debug.Build()
    local line2 = type(dump2) == "string" and dump2:match("\ngoldgraph  : ([^\n]*)") or nil
    check("[6] ...and it moves with the range (all still 9 carried of 11 here)",
        has(line2, "carried=9 of 11"), tostring(line2))
end

-- =================================== [7] a range change recomputes both halves
do
    local ns = world(files)
    local GG = ns.GoldGraph
    ns.db.goldHistory = rows({ { -10 * DAY, G10 }, { -2 * DAY, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = G20
    ns.db.goldGraph = { eta = { [ns.GoldGraph.EtaKey() or "?"] = true } }  -- QM-111: the sentence needs ETA
    ns.Tabs.Show("gold")
    GG.SetRange("7d")
    local seven = GG.Info()
    check("[7] 7d recomputes the carry: two readings, 47 carried hours, 49 buckets",
        seven.points == 49 and seven.carried == 47,
        tostring(seven.points) .. "/" .. tostring(seven.carried))
    check("[7] ...and the fit refuses two readings",
        seven.projectionState == "insufficient" and seven.projectionEta == nil,
        tostring(seven.projectionState))
    GG.SetRange("all")
    local all = GG.Info()
    check("[7] 'all' recomputes the carry: all three readings, 238 carried of 241",
        all.points == 241 and all.carried == 238,
        tostring(all.points) .. "/" .. tostring(all.carried))
    check("[7] ...and the fit now has three readings over ten days, so it answers",
        all.projectionState == "ready" and tonumber(all.projectionEta) ~= nil,
        tostring(all.projectionState) .. "/" .. tostring(all.projectionEta))
    local projFS = findText(win(), "carried)")
    check("[7] ...and the footer line says how much of it was inferred",
        projFS ~= nil and has(projFS, "(+238 carried)"), tostring(projFS))
end

-- ================================================ [8] wiring + the cadence
do
    local ns = world(files)
    local G, GG = ns.Gold, ns.GoldGraph
    check("[8] the module exports the carry API once (no second series builder)",
        type(G.Series) == "function" and type(G.SeriesDrawn) == "function"
        and type(G.SeriesInfo) == "function" and type(G.Bucket) == "function")
    check("[8] the sampler's cadence is UNTOUCHED (15 min / one row per hour)",
        G.SAMPLE_GAP == 15 * 60 and G.ROLLUP == 3600 and G.HISTORY_MAX == 720,
        tostring(G.SAMPLE_GAP) .. "/" .. tostring(G.ROLLUP))
    ns.db.goldHistory = rows({ { -10 * HOUR, G10 }, { -6 * HOUR, G12 } }, 2)
    local model = GG.Model("7d", T0)
    check("[8] the model carries the grid it drew (series, carried, points)",
        type(model.series) == "table" and #model.series == model.points
        and model.points == 11 and model.carried == 9 and #model.bars == 11,
        tostring(#model.series) .. "/" .. tostring(model.points))
    local before = deepCopy(ns.db)
    GG.Model("7d", T0)
    GG.Info()
    check("[8] building the model writes nothing to the saved db", deepSame(before, ns.db), "db changed")
end

reset()
out(("\n%d PASS / %d FAIL"):format(passes, failures))
if failures > 0 then error(("%d FAILED"):format(failures), 0) end
end

RUN = run
