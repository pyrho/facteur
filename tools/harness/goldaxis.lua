-- goldaxis.lua -- QM-074 evidence: the GOLD page's graded y-axis.
-- Run AFTER harness.lua (strict widget/API stub):
--
--   node run.js <addonDir> harness.lua goldaxis.lua
--
-- The player asked for "y axis marks every 10g". The page drew exactly two
-- labels (ceiling + base) and nothing between. This suite holds the answer to
-- the card's seven acceptances:
--
--   [1] the PURE rule (GoldGraph.AxisMarks): round 10g values at 0..90g, 10g/20g
--       at 0..30g, a 100g step at 0..900g with <= 8 marks, the span that has to
--       step down (1g), and the tiny-plot case where the 14-device-px rule forces
--       the step UP. Never equal divisions: every mark is a multiple of the step
--       and no mark sits on floor or ceiling.
--   [2] the DRAWN page at the three card fixtures: the labels are exactly the
--       round values (printed), the count is right and the max/min labels still
--       own the two ends (90g / 0).
--   [3] MIN mode: a span 2% under a 21g 78s minimum. What a 21g 78s minimum
--       actually produces is stated by the code, not copied from the card -- and
--       the second fixture (5g..21g 78s) shows the 10g/20g marks the card asks
--       for, with no mark at 21g 78s and none at the padded floor.
--   [4] every hairline is 1 DEVICE px and every label 7 physical px at uiScale
--       0.5 / 0.64 / 0.75 / 1.0, the label is centred on its hairline, and no
--       two labels are closer than 14 device px (the card's acceptance 7).
--   [5] the draw ORDER, in layers: marks are BACKGROUND textures of the PLOT;
--       the bars are ARTWORK textures of child FRAMES of the plot (so a gridline
--       cannot cover a bar); the target's dashes are ARTWORK of the plot, above
--       the marks -- the card's preferred "the dashes win" answer.
--   [6] the pool: built once, 8 textures + 8 strings, reused by 7d -> 30d -> all.
--       (Forever's Gold.RANGES is 7d / 30d / all -- there is no 24h range.)
--
-- The card's fixture 3 is arithmetically impossible as written and this suite
-- says so out loud: with floor = 21g78s * 0.98 = 213444 and ceiling = 222156,
-- the round multiples strictly inside are NOT 10g and 20g (they are below the
-- floor) -- only 22g. The rule is followed, the answer is printed, and a second
-- MIN fixture shows the 10g/20g grid the card was describing. See the card
-- comment.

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

local function dev(v, scale)
    return (tonumber(v) or 0) * (tonumber(scale) or 1)
end

local function whole(v, eps)
    v = tonumber(v)
    if not v then return false end
    return math.abs(v - math.floor(v + 0.5)) <= (eps or 1e-6)
end

--- QM-113: a recorded SetPoint names an ORIGIN, not only a side. Given a
--- widget's `__pt` = {point, relativeTo, relativePoint, x, y} and the plot's
--- height in the SAME units as y, answer the distance from the plot's BOTTOM
--- where the client actually puts the widget's anchor:
---   BOTTOM family -> 0        (the foot)
---   TOP family    -> plotH    (the top edge)
---   LEFT / RIGHT / CENTER -> plotH / 2  (the edge's vertical MIDDLE)
--- then + y. Comparing `pt[5]` to `mp[5]` is not a row match: both can hold the
--- same number while the client resolves them against two different origins --
--- exactly how the y-axis labels shipped PLOT_H / 2 high (0.28.2).
local function resolvedRow(pt, plotH)
    pt = type(pt) == "table" and pt or {}
    local rel = tostring(pt[3] or "")
    local base = 0
    if rel:sub(1, 6) == "BOTTOM" then
        base = 0
    elseif rel:sub(1, 3) == "TOP" then
        base = tonumber(plotH) or 0
    else
        base = (tonumber(plotH) or 0) / 2
    end
    return base + (tonumber(pt[5]) or 0)
end

local function bottomAnchored(pt)
    local rel = type(pt) == "table" and tostring(pt[3] or "") or ""
    return rel:sub(1, 6) == "BOTTOM"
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

--- QM-073/QM-074: the strict stub records no draw layer, so this suite wraps
--- CreateFrame's widgets and keeps what each CreateTexture was CREATED with
--- (`__tex = {name, layer, sub}`). That is the only honest way to assert the
--- ORDER of the marks (QM-073's suite did the same for SetSize/SetPoint).
local frames = {}
local function wrapWidget(w)
    if rawget(w, "__qmWrapped") then return w end
    rawset(w, "__qmWrapped", true)
    local ct = w.CreateTexture
    w.CreateTexture = function(self, n, layer, tmpl, sub)
        local t = ct(self, n, layer, tmpl, sub)
        rawset(t, "__tex", { name = n, layer = layer, sub = sub })
        rawset(t, "__vcAt", 0)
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

local HOUR, DAY = 3600, 86400
local T0 = math.floor(1796000000 / HOUR) * HOUR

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
    if type(ns.Skin) == "table" and type(ns.Skin.Scale) == "function" then
        ns.Skin.Scale(true)        -- the skin caches the cvar; drop the cache
    end
    ns.db.purses = {
        ["Brinwen-Forever"] = { name = "Brinwen", copper = 100000, at = T0, src = "live" },
    }
    return ns
end

--- Two hourly readings whose TOTALS are exactly `lo` then `hi`. Gold.Bucket
--- keeps one hourly bucket per reading (7d window, 2 hours drawn), so the model's
--- lo / hi are exactly these two numbers -- and with GoldGraph.AXIS_PAD = 0 the
--- axis span is exactly hi - lo, which is what the card's fixtures state.
local function seed(ns, lo, hi)
    ns.db.goldHistory = {
        { t = T0 - HOUR, total = lo, chars = 1 },
        { t = T0, total = hi, chars = 1 },
    }
end

-- ------------------------------------------------------------ reading a page
local function page()
    return rawget(_G, "FacteurGoldGraph")
end

local function walkAll(f, fn)
    for _, kid in ipairs(rawget(f, "__children") or {}) do
        fn(kid)
        walkAll(kid, fn)
    end
end

--- Every widget under the page whose name starts with `prefix`, indexed by the
--- number in its name (the pool is named at creation for exactly this reason).
local function named(root, prefix)
    local list = {}
    if type(root) ~= "table" then return list end
    walkAll(root, function(k)
        local n = rawget(k, "__name")
        if type(n) == "string" and n:sub(1, #prefix) == prefix then
            list[tonumber(n:sub(#prefix + 1)) or 0] = k
        end
    end)
    return list
end

local function shownMarks()
    local list = {}
    for i, t in ipairs(named(page(), "FacteurGoldAxisMark")) do
        if rawget(t, "__shown") ~= false then list[i] = t end
    end
    return list
end

local function shownLabels()
    local list = {}
    for i, t in ipairs(named(page(), "FacteurGoldAxisLabel")) do
        if rawget(t, "__shown") ~= false then list[i] = t end
    end
    return list
end

local function labelTexts()
    local list = {}
    for i, fs in ipairs(shownLabels()) do list[i] = rawget(fs, "__text") or "" end
    return list
end

local function markYs()                         -- UI-unit y of each shown hairline
    local list = {}
    for i, t in ipairs(shownMarks()) do
        local pt = rawget(t, "__pt") or {}
        list[i] = tonumber(pt[5]) or 0
    end
    return list
end

local function texCount(root)
    local n = 0
    walkAll(root, function(k) if rawget(k, "__kind") == "Texture" then n = n + 1 end end)
    return n
end

--- The page's FontStrings, counted the same way: acceptance 6 is about BOTH
--- halves of the pool, and a label created per redraw would only show here.
local function fsCount(root)
    local n = 0
    walkAll(root, function(k) if rawget(k, "__kind") == "FontString" then n = n + 1 end end)
    return n
end

--- The one audio-visual of the page we need by position: the plot frame is the
--- parent of the named mark textures (and of the named bar frames).
local function plotFrame()
    local marks = named(page(), "FacteurGoldAxisMark")
    return marks[1] and rawget(marks[1], "__parent") or nil
end

local function barHit(i)
    return rawget(_G, "FacteurGoldBar" .. tostring(i))
end

local function sameList(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end

local function join(list)
    local s = {}
    for i, v in ipairs(list) do s[i] = tostring(v) end
    return table.concat(s, ",")
end

local GA = {}
do
    GA.run = function()
        local files = _G.FILES
        check("[0] the suite got the shipped tree", type(files) == "table" and #files > 0, files and #files)

        -- ================================================= [1] the pure rule
        local ns0 = world(files, 0.64)
        local GG = ns0.GoldGraph
        check("[1] GOLD_STEP is 10g of copper (100000)", GG.GOLD_STEP == 100000, tostring(GG.GOLD_STEP))
        check("[1] the pool / label cap is 8 and the label gap 14 DEVICE px",
            GG.AXIS_MAX_MARKS == 8 and GG.AXIS_MIN_GAP == 14,
            tostring(GG.AXIS_MAX_MARKS) .. "/" .. tostring(GG.AXIS_MIN_GAP))
        check("[1] the candidate steps are 100g/50g/20g/10g/5g/1g",
            type(GG.AXIS_STEPS) == "table" and #GG.AXIS_STEPS == 6
            and GG.AXIS_STEPS[1] == 1000000 and GG.AXIS_STEPS[2] == 500000
            and GG.AXIS_STEPS[3] == 200000 and GG.AXIS_STEPS[4] == 100000
            and GG.AXIS_STEPS[5] == 50000 and GG.AXIS_STEPS[6] == 10000,
            GG.AXIS_STEPS and join(GG.AXIS_STEPS))

        local SCALES = { 0.5, 0.64, 0.75, 1.0 }
        local WANT90 = { 100000, 200000, 300000, 400000, 500000, 600000, 700000, 800000 }
        for _, scale in ipairs(SCALES) do
            local m = GG.AxisMarks(0, 900000, GG.PLOT_H, scale)
            local same = m.count == 8
            for i = 1, 8 do if m.values[i] ~= WANT90[i] then same = false end end
            local labels = {}
            for i = 1, m.count do labels[i] = GG.AxisLabel(m.values[i]) end
            check(("[1 @%s] span 0..90g: step 10g, marks at 10g..80g (8), labels exact")
                :format(tostring(scale)),
                m.step == 100000 and same
                and table.concat(labels, "|") == "10g|20g|30g|40g|50g|60g|70g|80g",
                ("step=%s count=%s %s"):format(tostring(m.step), tostring(m.count),
                    table.concat(labels, "|")))
            -- the ends belong to the axis labels: no mark duplicates them
            local dup = false
            for i = 1, m.count do
                if m.values[i] == 0 or m.values[i] == 900000 then dup = true end
            end
            check(("[1 @%s] ...and no mark sits on floor (0) or ceiling (90g)"):format(tostring(scale)),
                not dup, join(m.values))
            -- every mark is a multiple of the chosen step (round values, not
            -- equal divisions of a padded span)
            local round = true
            for i = 1, m.count do
                if math.abs(m.values[i] / m.step - math.floor(m.values[i] / m.step + 0.5)) > 1e-9 then
                    round = false
                end
            end
            check(("[1 @%s] ...every mark is k * step -- never span / N"):format(tostring(scale)),
                round, join(m.values))
            -- the label spacing rule, on the pure answer
            local gapOK, worst = true, nil
            for i = 2, m.count do
                local d = m.ys[i] - m.ys[i - 1]
                if not worst or d < worst then worst = d end
                if d < GG.AXIS_MIN_GAP then gapOK = false end
            end
            check(("[1 @%s] ...no two labels closer than 14 device px (%s)"):format(tostring(scale),
                tostring(worst)), gapOK, tostring(worst))
        end

        local m30 = GG.AxisMarks(0, 300000, GG.PLOT_H, 0.64)
        check("[1] span 0..30g: step 10g and only 10g / 20g",
            m30.step == 100000 and m30.count == 2 and m30.values[1] == 100000 and m30.values[2] == 200000,
            ("step=%s count=%s %s"):format(tostring(m30.step), tostring(m30.count), join(m30.values)))

        local m900 = GG.AxisMarks(0, 9000000, GG.PLOT_H, 0.64)
        local m900labels = {}
        for i = 1, m900.count do m900labels[i] = GG.AxisLabel(m900.values[i]) end
        check("[1] span 0..900g: the step becomes 100g (10g would draw 89 labels), <= 8 marks",
            m900.step == 1000000 and m900.count <= 8 and m900.count == 8,
            ("step=%s count=%s %s"):format(tostring(m900.step), tostring(m900.count),
                table.concat(m900labels, "|")))
        out("[1] 0..900g reads: " .. table.concat(m900labels, " "))

        -- a 10g grid would draw 9 labels here: the rule must step up, not print
        -- a 9th mark nobody can read
        local m9 = GG.AxisMarks(0, 910000, GG.PLOT_H, 0.64)
        check("[1] span 0..91g: 10g would print 9 marks, so the step steps UP to 20g",
            m9.step == 200000 and m9.count <= 8,
            ("step=%s count=%s"):format(tostring(m9.step), tostring(m9.count)))

        -- a span the 10g grid cannot label: step DOWN, and pick the round value
        -- that is actually inside (22g here) -- never an equal division
        local tiny = GG.AxisMarks(213444, 222156, GG.PLOT_H, 0.64)
        check("[1] a 0g87s span steps DOWN to 1g and marks the one round gold inside it (22g)",
            tiny.step == 10000 and tiny.count == 1 and tiny.values[1] == 220000,
            ("step=%s count=%s %s"):format(tostring(tiny.step), tostring(tiny.count), join(tiny.values)))
        check("[1] ...and that mark is neither the padded floor nor the 21g78s reading",
            tiny.values[1] ~= 213444 and tiny.values[1] ~= 217800 and tiny.values[1] ~= 222156,
            join(tiny.values))

        -- a span with NO round gold in it gets no mark at all (honest, not invented)
        local none = GG.AxisMarks(213444, 215444, GG.PLOT_H, 0.64)
        check("[1] a 2g span with no round gold inside draws NO mark (it invents none)",
            none.count == 0, join(none.values))

        -- the 14-px rule, isolated: a 60-UI-tall plot at 0.5 is 30 device px, too
        -- short for a 10g grid -- the step must climb until the labels clear
        local short = GG.AxisMarks(0, 900000, 60, 0.5)
        check("[1] a short plot (30 device px) forces the step UP until labels clear 14 px",
            short.count <= 1 and short.step >= 500000,
            ("step=%s count=%s"):format(tostring(short.step), tostring(short.count)))

        -- ============================================ [2] the DRAWN fixtures
        local function draw(scale, lo, hi, pad)
            local w = world(files, scale)
            w.GoldGraph.AXIS_PAD = pad or 0
            seed(w, lo, hi)
            local ok, err = pcall(w.Tabs.Show, "gold")
            return w, ok, err
        end

        local w90, ok90, err90 = draw(0.64, 0, 900000)
        local texts90 = labelTexts()
        local marks90 = shownMarks()
        local info90 = w90.GoldGraph.Info()
        out("[2] 0..90g draws: " .. table.concat(texts90, " "))
        check("[2] span 0..90g DRAWS 8 marks labelled 10g..80g",
            ok90 == true and #marks90 == 8
            and table.concat(texts90, "|") == "10g|20g|30g|40g|50g|60g|70g|80g",
            ("ok=%s marks=%d %s %s"):format(tostring(ok90), #marks90, table.concat(texts90, "|"), tostring(err90)))
        check("[2] ...and the axis step it chose is on the model (Info().axisStep = 10g)",
            info90.axisStep == 100000, "axisStep=" .. tostring(info90.axisStep))
        -- the axis labels are S.maxFS / S.minFS; read them off the page's own
        -- strings by their text (they are the only '90g' / '0' pair in the plot)
        local maxText, minText
        walkAll(page(), function(k)
            if rawget(k, "__kind") ~= "FontString" then return end
            local pt = rawget(k, "__pt") or {}
            local txt = rawget(k, "__text") or ""
            if pt[1] == "TOPRIGHT" and txt == "90g" then maxText = txt end
            if pt[1] == "BOTTOMRIGHT" and txt == "0" then minText = txt end
        end)
        check("[2] ...the ceiling label reads '90g' and the base label reads '0'",
            maxText == "90g" and minText == "0",
            tostring(maxText) .. " / " .. tostring(minText))
        check("[2] Info() reports the chosen step (100000) and 8 marks from a pool of 8",
            info90.axisStep == 100000 and info90.axisMarks == 8 and info90.axisShown == 8,
            ("step=%s pool=%s shown=%s"):format(tostring(info90.axisStep),
                tostring(info90.axisMarks), tostring(info90.axisShown)))

        local w30 = draw(0.64, 0, 300000)
        check("[2] span 0..30g DRAWS exactly 10g and 20g",
            table.concat(labelTexts(), "|") == "10g|20g"
            and w30.GoldGraph.Info().axisStep == 100000,
            table.concat(labelTexts(), "|") .. " step=" .. tostring(w30.GoldGraph.Info().axisStep))
        out("[2] 0..30g draws: " .. table.concat(labelTexts(), " "))

        local w900 = draw(0.64, 0, 9000000)
        local texts900 = labelTexts()
        check("[2] span 0..900g DRAWS the 100g grid, <= 8 marks",
            #texts900 == 8 and texts900[1] == "100g" and texts900[8] == "800g"
            and w900.GoldGraph.Info().axisStep == 1000000,
            table.concat(texts900, "|") .. " step=" .. tostring(w900.GoldGraph.Info().axisStep))
        out("[2] 0..900g draws: " .. table.concat(texts900, " "))

        -- ================================================== [3] MIN-mode spans
        -- The card's fixture, exactly as it states it: floor = 2% under a 21g78s
        -- minimum and the ceiling at 21g78s * 1.02 = 22g21s. The round golds
        -- inside are NOT 10g and 20g (both are under the floor) -- the rule's
        -- answer is printed, and asserted.
        local wmin = world(files, 0.64)
        seed(wmin, 217800, 217800)
        wmin.Tabs.Show("gold")
        local minInfo = wmin.GoldGraph.Info()
        local minTexts = labelTexts()
        local pureMin = wmin.GoldGraph.AxisMarks(minInfo.floor, minInfo.ceiling,
            wmin.GoldGraph.PLOT_H, 0.64)
        out(("[3] MIN-mode floor=%s ceiling=%s: the rule's marks %s, the page draws %s"):format(
            tostring(minInfo.floor), tostring(minInfo.ceiling),
            pureMin.count > 0 and join(pureMin.values) or "(none)",
            #minTexts > 0 and table.concat(minTexts, " ") or "(none)"))
        check("[3] MIN-mode, 21g78s flat: the 10g grid has nothing inside, so the step steps "
            .. "DOWN to 1g -- whose one round gold (22g) lands just under the top edge",
            minInfo.axisStep == 10000 and pureMin.count == 1 and pureMin.values[1] == 220000,
            ("step=%s count=%s"):format(tostring(minInfo.axisStep), tostring(pureMin.count)))
        check("[3] ...and the page draws NO mark there: that '22g' is the ceiling label's own "
            .. "text (the axis has always truncated 22g21s to 22g), so the end keeps it",
            #minTexts == 0, table.concat(minTexts, "|"))
        check("[3] ...and nothing is ever marked at the 21g78s reading or at the padded floor",
            pureMin.count == 1 and pureMin.values[1] ~= 217800 and pureMin.values[1] ~= 213444,
            join(pureMin.values))
        out("[3] note: the card's 'marks at 10g and 20g' cannot exist inside 21g44s..22g21s "
            .. "-- both are BELOW the floor. The 10g/20g grid it describes is the next fixture.")

        -- ...the MIN-mode span the card was describing (a minimum under 10g, a
        -- 21g78s maximum -> 4g90s..22g21s, 16.9g wide). The card's own rule 2
        -- says a span under 3 * 10g steps DOWN to 5g, so the grid is 5g/10g/15g/
        -- 20g -- it CONTAINS the card's 10g and 20g marks, and no mark sits on
        -- the 4g90s padded floor or on the 21g78s reading.
        local wide = world(files, 0.64)
        seed(wide, 50000, 217800)
        wide.Tabs.Show("gold")
        local wtexts = labelTexts()
        check("[3] MIN-mode 5g..21g78s (4g90s..22g21s, 16.9g wide): the 5g grid, with the "
            .. "card's 10g and 20g among it",
            table.concat(wtexts, "|") == "5g|10g|15g|20g", table.concat(wtexts, "|"))
        check("[3] ...and neither the 4g90s padded floor nor the 21g78s reading owns a mark",
            wtexts[1] ~= "4g" and wtexts[1] ~= "21g" and wtexts[#wtexts] ~= "21g",
            table.concat(wtexts, "|"))
        check("[3] ...every label is a whole gold, so no two lines wear the same number",
            #wtexts == 4 and wtexts[1] == "5g" and wtexts[2] == "10g"
            and wtexts[3] == "15g" and wtexts[4] == "20g", table.concat(wtexts, "|"))

        -- ============================== [4] device pixels at the four scales
        -- Acceptance 4: every hairline 1 DEVICE px, every label 7 PHYSICAL px, at
        -- uiScale 0.5 / 0.64 / 0.75 / 1.0 -- and the label centred on its line.
        for _, scale in ipairs(SCALES) do
            local w = draw(scale, 0, 900000)
            local marks, labels = shownMarks(), shownLabels()
            local plotDev = math.floor(w.GoldGraph.PLOT_W * scale + 1e-6)
            -- QM-076 re-pin: the count is what AxisMarks answers for the LIVE plot
            -- height, not the literal 8. The foot band is measured now, so at
            -- uiScale 0.5 the plot is ~106 device px tall and the 14-device-px rule
            -- steps up to 4 marks -- the rule working, not a lost mark. The count
            -- below is printed so the reader sees which grid each scale gets.
            local info = w.GoldGraph.Info()
            local rule = w.GoldGraph.AxisMarks(info.floor, info.ceiling, w.GoldGraph.PLOT_H, scale)
            local want = rule.count
            -- QM-113: resolve against the height the PLOT FRAME was given, not the
            -- module's copy of it. If the two ever disagree, every row below is
            -- measured against a stale origin -- that is a second defect, so it
            -- is its own check (and printed), never silently substituted.
            local plot = plotFrame()
            local psz = rawget(plot or {}, "__size") or {}
            local plotH = tonumber(psz[2]) or w.GoldGraph.PLOT_H
            local plotHDev = dev(plotH, scale)
            check(("[4 @%s] the axis is resolved against the drawn plot's own height (module PLOT_H=%.2f UI, frame=%.2f UI)"):format(
                tostring(scale), w.GoldGraph.PLOT_H, plotH),
                plot ~= nil and near(w.GoldGraph.PLOT_H, plotH, 1e-6),
                ("PLOT_H=%s frame=%s"):format(tostring(w.GoldGraph.PLOT_H), tostring(plotH)))
            local bad, anchorBad = {}, {}
            for i, t in ipairs(marks) do
                local sz = rawget(t, "__size") or {}
                local pt = rawget(t, "__pt") or {}
                -- the hairline's own row, RESOLVED: it is anchored BOTTOMLEFT to the
                -- plot's BOTTOMLEFT, so a TOP/LEFT relative point would move the
                -- grid too -- the resolver audits both halves of the pair.
                local y = dev(resolvedRow(pt, plotH), scale)
                local h, wd, x = dev(sz[2], scale), dev(sz[1], scale), dev(pt[4], scale)
                if not near(h, 1, 1e-9) then bad[#bad + 1] = ("h[%d]=%.4f"):format(i, h) end
                if not near(wd, plotDev, 1e-9) then bad[#bad + 1] = ("w[%d]=%.2f"):format(i, wd) end
                if not whole(y) then bad[#bad + 1] = ("y[%d]=%.4f"):format(i, y) end
                if not near(x, 0, 1e-9) then bad[#bad + 1] = ("x[%d]=%.2f"):format(i, x) end
                if not bottomAnchored(pt) then anchorBad[#anchorBad + 1] = tostring(pt[3]) end
                if #bad > 6 then break end
            end
            check(("[4 @%s] every hairline is 1 device px tall, whole-row, plot-wide (%d drawn, %d by the rule)"):format(
                tostring(scale), #marks, want),
                want >= 1 and #marks == want and #bad == 0, table.concat(bad, " "))
            check(("[4 @%s] every hairline is anchored to a BOTTOM relative point"):format(tostring(scale)),
                #marks == want and #anchorBad == 0, table.concat(anchorBad, " "))
            local pxBad, centreBad, labelAnchorBad, rows = {}, {}, {}, {}
            for i, fs in ipairs(labels) do
                local _, size = fs.GetFont(fs)
                local sz = dev(size, scale)
                if not near(sz, 7, 1e-9) then pxBad[#pxBad + 1] = ("%s=%.3f"):format(i, sz) end
                local pt = rawget(fs, "__pt") or {}
                local mp = rawget(marks[i] or {}, "__pt") or {}
                local rl, rm = dev(resolvedRow(pt, plotH), scale), dev(resolvedRow(mp, plotH), scale)
                rows[#rows + 1] = ("%s=%.1f/%.1f"):format(tostring(rawget(fs, "__text")), rl, rm)
                if pt[1] ~= "RIGHT" or not near(rl, rm, 1e-6) then
                    centreBad[#centreBad + 1] = ("%s %s@%s resolves %.2f, hairline %.2f"):format(
                        tostring(rawget(fs, "__text")), tostring(pt[1]), tostring(pt[3]), rl, rm)
                end
                if not bottomAnchored(pt) then
                    labelAnchorBad[#labelAnchorBad + 1] = (("%s@%s"):format(
                        tostring(rawget(fs, "__text")), tostring(pt[3])))
                end
            end
            check(("[4 @%s] every label is 7 PHYSICAL px (%d labels)"):format(tostring(scale), #labels),
                #labels == want and #pxBad == 0, table.concat(pxBad, " "))
            -- QM-113: the re-pin. `pt[5] == mp[5]` is true for the 0.28.2 defect
            -- too; only the RESOLVED rows tell a row match from two different
            -- origins. The label's right-middle must land on the hairline's row.
            check(("[4 @%s] every label RESOLVES to its hairline's row (not the plot's middle)"):format(tostring(scale)),
                #labels == want and #centreBad == 0, table.concat(centreBad, " | "))
            check(("[4 @%s] every label's relative point is a BOTTOM one"):format(tostring(scale)),
                #labels == want and #labelAnchorBad == 0, table.concat(labelAnchorBad, " "))
            out(("[4 @%s] resolved rows from the plot's bottom, label/hairline px: %s")
                :format(tostring(scale), table.concat(rows, " ")))
            -- acceptance 7, on the DRAWN page
            local ys, gapOK, worst = markYs(), true, nil
            for i = 2, #ys do
                local d = math.floor((ys[i] - ys[i - 1]) * scale + 0.5)
                if not worst or d < worst then worst = d end
                if d < w.GoldGraph.AXIS_MIN_GAP then gapOK = false end
            end
            check(("[4 @%s] no two drawn labels are closer than 14 device px (%s)")
                :format(tostring(scale), tostring(worst)), #ys >= 2 and gapOK, tostring(worst))
        end

        -- ========================== [4] nothing resolves OUTSIDE the plot
        -- QM-113: the player's screenshot is "40g" painted over the window header
        -- -- a label resolved above the plot's top edge. The end labels are
        -- anchored to the plot's own TOPLEFT / BOTTOMLEFT corners, so the marks
        -- are the only rows that can leave it. Every shown label's box (its
        -- resolved centre +/- half the string) must sit inside 0..PLOT_H, and
        -- its resolved centre must equal its hairline's, at the player's 0.64
        -- and 0.7 scales.
        for _, scale in ipairs({ 0.64, 0.7 }) do
            local w = draw(scale, 0, 900000)
            local plot = plotFrame()
            local psz = rawget(plot or {}, "__size") or {}
            local plotH = tonumber(psz[2]) or w.GoldGraph.PLOT_H
            local plotHDev = dev(plotH, scale)
            local labels, marks = shownLabels(), shownMarks()
            local above, below, mism = 0, 0, {}
            local rows = {}
            for i, fs in ipairs(labels) do
                local pt = rawget(fs, "__pt") or {}
                local mp = rawget(marks[i] or {}, "__pt") or {}
                local _, size = fs.GetFont(fs)
                local half = dev(size, scale) / 2
                local centre = dev(resolvedRow(pt, plotH), scale)
                local mrow = dev(resolvedRow(mp, plotH), scale)
                local txt = tostring(rawget(fs, "__text"))
                rows[#rows + 1] = ("%s=%.1f/%.1f"):format(txt, centre, mrow)
                if not near(centre, mrow, 1e-6) then
                    mism[#mism + 1] = ("%s %.1f vs %.1f"):format(txt, centre, mrow)
                end
                if centre + half > plotHDev + 1e-6 then above = above + 1 end
                if centre - half < -1e-6 then below = below + 1 end
            end
            check(("[4 @%s] no label resolves outside the plot: %d above, %d below (plot %.1f px tall)"):format(
                tostring(scale), above, below, plotHDev),
                #labels > 0 and #mism == 0 and above == 0 and below == 0,
                ("above=%d below=%d mismatched=%s rows=%s"):format(
                    above, below, table.concat(mism, " "), table.concat(rows, " ")))
            out(("[4 @%s] resolved rows from the plot's bottom, label/hairline px: %s | above the plot = %d, below = %d")
                :format(tostring(scale), table.concat(rows, " "), above, below))
        end

        -- the 30g and 900g fixtures must hold the 14 px rule too
        for _, scale in ipairs(SCALES) do
            for _, hi in ipairs({ 300000, 9000000 }) do
                local w = draw(scale, 0, hi)
                local ys = markYs()
                local gapOK, worst = true, nil
                for i = 2, #ys do
                    local d = math.floor((ys[i] - ys[i - 1]) * scale + 0.5)
                    if not worst or d < worst then worst = d end
                    if d < w.GoldGraph.AXIS_MIN_GAP then gapOK = false end
                end
                check(("[4 @%s hi=%dg] label spacing still >= 14 device px (%s)")
                    :format(tostring(scale), hi // 10000, tostring(worst)),
                    #ys <= 1 or gapOK, tostring(worst))
            end
        end

        -- ============================================ [5] the draw ORDER
        local w5 = draw(0.64, 0, 900000)
        local plot = plotFrame()
        local hit = barHit(1)
        local marks = shownMarks()
        local layersOK, subOK, parentOK = #marks == 8, #marks == 8, #marks == 8
        local badLayer = {}
        for i, t in ipairs(marks) do
            local meta = rawget(t, "__tex") or {}
            if meta.layer ~= "BACKGROUND" then layersOK = false; badLayer[#badLayer + 1] = tostring(meta.layer) end
            if not (tonumber(meta.sub) == 0) then subOK = false; badLayer[#badLayer + 1] = "sub " .. tostring(meta.sub) end
            if rawget(t, "__parent") ~= plot then parentOK = false end
        end
        check("[5] every mark is a BACKGROUND texture, sublevel 0, ON THE PLOT",
            layersOK and subOK and parentOK, table.concat(badLayer, " "))
        -- the page ground is BACKGROUND -7 on the page frame: 0 is ABOVE it
        local groundSub = nil
        walkAll(page(), function(k)
            if rawget(k, "__kind") == "Texture" and rawget(k, "__parent") == page() then
                local meta = rawget(k, "__tex") or {}
                if meta.layer == "BACKGROUND" and tonumber(meta.sub) == -7 then groundSub = -7 end
            end
        end)
        check("[5] ...above the plot ground (the page's BACKGROUND -7 band)",
            groundSub == -7 and 0 > groundSub, tostring(groundSub))
        -- the bars: ARTWORK textures of CHILD FRAMES of the plot -- a child frame
        -- draws above its parent's every layer, so a gridline cannot cover it
        local segLayer, segParent = 0, 0
        for _, kid in ipairs(rawget(hit or {}, "__children") or {}) do
            local meta = rawget(kid, "__tex") or {}
            if meta.layer == "ARTWORK" then
                segLayer = segLayer + 1
                if rawget(kid, "__parent") == hit then segParent = segParent + 1 end
            end
        end
        check("[5] ...and under the bars: they are ARTWORK textures of child FRAMES of the plot",
            hit ~= nil and rawget(hit, "__parent") == plot and rawget(hit, "__kind") == "Frame"
            and segLayer > 0 and segParent == segLayer,
            ("hit parent==plot %s, %d artwork segs"):format(tostring(hit ~= nil and rawget(hit, "__parent") == plot), segLayer))
        -- the target's dashes are ARTWORK -1 on the plot: they win against a mark
        local dashes, dashBad = 0, 0
        walkAll(plot or {}, function(k)
            if rawget(k, "__kind") ~= "Texture" then return end
            local meta = rawget(k, "__tex") or {}
            if meta.layer == "ARTWORK" and tonumber(meta.sub) == -1 then
                dashes = dashes + 1
                if rawget(k, "__parent") ~= plot then dashBad = dashBad + 1 end
            end
        end)
        check("[5] the target's dashes sit ABOVE the marks (ARTWORK -1 on the same plot): the dash wins",
            dashes == w5.GoldGraph.TARGET_DASH_COUNT and dashBad == 0,
            ("%d dashes of %d"):format(dashes, w5.GoldGraph.TARGET_DASH_COUNT))

        -- ============================================== [6] the pooled draw
        local w6 = draw(0.64, 0, 900000)
        local tex0 = texCount(page())
        local fs0 = fsCount(page())
        local pool0 = named(page(), "FacteurGoldAxisMark")
        local labels0 = named(page(), "FacteurGoldAxisLabel")
        check("[6] the pool is built once: 8 mark textures + 8 labels",
            #pool0 == 8 and #labels0 == 8, ("%d/%d"):format(#pool0, #labels0))
        local reuseOK, detail = true, {}
        -- Forever's Gold.RANGES is 7d / 30d / all -- the card's "24h" does not
        -- exist on this tree, so the sweep is the three ranges that do.
        for _, key in ipairs({ "7d", "30d", "all" }) do
            w6.GoldGraph.SetRange(key)
            local now = texCount(page())
            local nowFs = fsCount(page())
            local poolN = named(page(), "FacteurGoldAxisMark")
            local labelsN = named(page(), "FacteurGoldAxisLabel")
            local ok = now == tex0 and nowFs == fs0 and sameList(poolN, pool0) and sameList(labelsN, labels0)
                and w6.GoldGraph.Info().axisMarks == 8
            detail[#detail + 1] = ("%s: tex %d (was %d) strings %d (was %d) same-pool %s"):format(
                key, now, tex0, nowFs, fs0, tostring(sameList(poolN, pool0)))
            if not ok then reuseOK = false end
        end
        check("[6] 7d -> 30d -> all reuse the SAME texture / string pool (nothing created)",
            reuseOK and w6.GoldGraph.Info().draws >= 4, table.concat(detail, " | "))
        out("[6] " .. table.concat(detail, " | "))

        -- ======================================== [7] empty and no-source
        local we = world(files, 0.64)
        we.db.goldHistory = { { t = T0, total = 100000, chars = 1 } }
        we.Tabs.Show("gold")
        check("[7] an empty page shows no marks and hides the whole pool",
            we.GoldGraph.Info().axisShown == 0 and #shownMarks() == 0,
            tostring(we.GoldGraph.Info().axisShown))
        local wo = world(files, 0.64)
        wo.db.purses = {}
        seed(wo, 0, 900000)
        wo.Tabs.Show("gold")
        check("[7] a no-source page shows no marks either",
            wo.GoldGraph.Info().axisShown == 0 and #shownMarks() == 0,
            tostring(wo.GoldGraph.Info().axisShown))

        reset()
        out(("%d PASS / %d FAIL"):format(passes, failures))
        if failures > 0 then error(("%d FAILED"):format(failures), 0) end
    end
end

RUN = GA.run
