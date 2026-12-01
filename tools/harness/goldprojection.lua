-- goldprojection.lua -- QM-063 evidence: time to target from the REAL timestamps.
-- Run AFTER harness.lua (strict widget/API stub); it replaces RUN, so it runs
-- alone:
--
--   node run.js <addonDir> harness.lua goldprojection.lua
--
-- The card asks for one pure function and one line of text, and the evidence is
-- built the same way:
--   [1] the fit: `Gold.Projection` is a least-squares fit of the sampled TOTAL
--       against the real `t` -- the card's 1g/day fixture (8 days), the
--       irregular 0h / 1h / 25h fixture asserted against the HAND-COMPUTED
--       slope (not against a bucket count), and the same fixture checked
--       against the answer an index fit would give.
--   [2] the guards: three samples and six hours minimum, the one-silver-per-
--       character-per-day noise floor (1 silver/day is ABOVE it, 2c over three
--       days is not), "reached", "falling", a series with a hole in it, an
--       empty history and no target at all.
--   [3] the words: `GoldGraph.ProjectionText` -- the "~", "rough" under five
--       samples, days above two days / hours below, "over a year" instead of
--       5,000 days, and one sentence per state.
--   [4] the page: the line exists ONLY with a target, sits in the footer band
--       in the meta role, is recomputed when the range changes / a new sample
--       lands / the theme refreshes, never draws a second line on the plot, and
--       fits beside the sample stats with a six-toon six-figure account.
--   [5] purity: the call writes nothing (the db is deep-compared before and
--       after), and it is the shipped tree's own function.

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

--- A nil ETA is a FAIL, not a crash: a broken tree must print a FAIL line for
--- every check, or the suite reads as "did not run" instead of "caught it".
local function days(v)
    v = tonumber(v)
    if not v then return -1 end
    return v / 86400
end

--- Every texture the page built, however deep: a projection line would have to
--- add some (the card's "do not draw a new line" is observable this way).
local function countTextures(frame)
    local n = 0
    local function walk(f)
        for _, kid in ipairs(rawget(f, "__children") or {}) do
            if rawget(kid, "__kind") == "Texture" then n = n + 1 end
            walk(kid)
        end
    end
    walk(frame)
    return n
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

local tipLines, tipCalls = {}, { owner = 0, show = 0, hide = 0 }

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
    tipCalls = { owner = 0, show = 0, hide = 0 }
end

local frames = {}

--- The recorders a widget needs so the suite can read back what was drawn.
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

local DAY, HOUR, MIN = 86400, 3600, 60
local T0 = math.floor(1796000000 / HOUR) * HOUR      -- an hour boundary
local clock = T0
local purse = 0
local chat = {}

--- QM-067: the purses a real account already holds, written into the saved
--- ledger in the shape Gold.PurseRead leaves behind.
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

--- `opts.nosource` = nothing has ever been read (an empty ledger and no
--- GetMoney): the page must draw no line at all (QM-067, inheriting QM-046's
--- "never a guess" rule).
local function world(files, purses, opts)
    opts = opts or {}
    reset()
    frames = {}
    clock = T0
    purse = 0
    chat = {}
    instrument()
    override("time", function() return clock end)
    override("date", function(_, t) return "stamp@" .. tostring(t) end)
    override("GetMoney", function() return purse end)
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = t end })
    override("UnitName", function(unit)
        if unit == "player" then return "Brinwen", "Stonecursed" end
        return nil
    end)
    local tip = _G.GameTooltip
    local tipCount = 0
    rawset(tip, "__children", {})
    rawset(tip, "SetOwner", function() tipCalls.owner = tipCalls.owner + 1; tipCount = 0 end)
    rawset(tip, "NumLines", function() return tipCount end)
    rawset(tip, "AddLine", function(_, text)
        tipLines[#tipLines + 1] = text
        tipCount = tipCount + 1
        local fs = tip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetText(text)
        _G["GameTooltipTextLeft" .. tipCount] = fs
    end)
    rawset(tip, "Show", function() tipCalls.show = tipCalls.show + 1 end)
    rawset(tip, "Hide", function() tipCalls.hide = tipCalls.hide + 1 end)
    local ns = loadFresh(files)
    local book
    if not opts.nosource then
        book = seedPurses(ns, purses or {
            ["Brinwen-Forever"] = 172800, ["Amelia-Forever"] = 3801,
            ["Nocturne-Forever"] = 41100,
        })
    else
        ns.db.purses = {}
        override("GetMoney", function() return nil end)
    end
    return ns, book
end

-- ------------------------------------------------------------------ fixtures
-- t = T0 + offset, so "24 hours ago" is -1 * DAY and the window is [T0 - span, T0].
local function rows(points, chars)
    local list = {}
    for i, p in ipairs(points) do
        list[i] = { t = T0 + p[1], total = p[2], chars = chars or 1 }
    end
    return list
end

local G10, G11, G12 = 100000, 110000, 120000        -- 10g / 11g / 12g
local G20 = 200000

-- ------------------------------------------------------------------- readers
local function texts(frame, acc)
    acc = acc or {}
    if type(frame) ~= "table" then return acc end
    for _, kid in ipairs(rawget(frame, "__children") or {}) do
        if rawget(kid, "__kind") == "FontString" then
            acc[#acc + 1] = { fs = kid, text = kid:GetText() }
        end
        texts(kid, acc)
    end
    return acc
end

local function findText(frame, needle)
    for _, t in ipairs(texts(frame)) do
        if type(t.text) == "string" and t.text:find(needle, 1, true) then return t.fs, t.text end
    end
end

local function shown(fs)
    return type(fs) == "table" and rawget(fs, "__shown") ~= false
end

--- The gold boot frame's own event handler, the way the client calls it.
local function fire(ns, event)
    local boot = ns.GoldGraph and ns.GoldGraph.boot
    return boot.__scripts.OnEvent(boot, event)
end

--- A deep copy of the saved db, for "the call wrote nothing".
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

-- ================================================================= [1] the fit
local function run(files)
do
    local ns = world(files)

    -- ---- A: the card's 1g/day fixture: 10g / 11g / 12g at 0h / 24h / 48h
    ns.db.goldHistory = rows({ { -2 * DAY, G10 }, { -1 * DAY, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = G20
    local proj = ns.Gold.Projection("all", T0)
    check("[1] 10g / 11g / 12g over two days against a 20g target is READY",
        proj and proj.state == "ready", proj and proj.state)
    check("[1] ...three samples, and the span is the real 48 hours",
        proj.samples == 3 and near(proj.spanHours, 48, 1e-9),
        tostring(proj.samples) .. "/" .. tostring(proj.spanHours))
    check("[1] ...the fit is 1g per DAY on the real timestamps",
        near(proj.ratePerDay, 10000, 1e-6), tostring(proj.ratePerDay))
    check("[1] ...so 8g short at 1g/day is 8 days (within a hundredth of a day)",
        near(days(proj.etaSeconds), 8, 0.05), tostring(days(proj.etaSeconds)))
    check("[1] ...and the current total it measured against is the LAST sample",
        proj.current == G12 and proj.target == G20,
        tostring(proj.current) .. "/" .. tostring(proj.target))

    -- ---- B: irregular timestamps: 0h / 1h / 25h, 10g / 10g 40s / 12g
    -- Hand-computed least squares on the REAL gaps:
    --   x (hours) = 0, 1, 25   v = 100000, 100040, 120000
    --   Sxy = 326360 h*copper, Sxx = 1202/3 h^2  ->  814.5424 copper per hour
    -- An index fit would answer 10000 copper per STEP, i.e. 240000 per day.
    ns.db.goldHistory = rows({ { -25 * HOUR, G10 }, { -24 * HOUR, 100040 }, { 0, 120000 } }, 1)
    ns.db.goldTarget = G20
    local irregular = ns.Gold.Projection("all", T0)
    local expectHour = 979080 / 1202                 -- copper per hour, hand-computed
    check("[6] irregular samples (0h / 1h / 25h) fit the HAND-COMPUTED slope",
        near(irregular.ratePerDay, expectHour * 24, 1e-6 * expectHour * 24),
        tostring(irregular.ratePerDay) .. " vs " .. tostring(expectHour * 24))
    check("[6] ...which is NOT the bucket-index answer (10,000 a step = 240,000/day)",
        math.abs(irregular.ratePerDay - 240000) > 100000, tostring(irregular.ratePerDay))
    check("[6] ...and the ETA follows the same fit, not the sample count",
        near(days(irregular.etaSeconds), (G20 - 120000) / (expectHour) / 24, 1e-3),
        tostring(days(irregular.etaSeconds)))
    check("[6] ...the span it reports is the real 25 hours",
        near(irregular.spanHours, 25, 1e-9), tostring(irregular.spanHours))
end

-- ================================================================ [2] guards
do
    local ns = world(files)

    -- ---- flat: 10g three times
    ns.db.goldHistory = rows({ { -2 * DAY, G10 }, { -1 * DAY, G10 }, { 0, G10 } }, 1)
    ns.db.goldTarget = G20
    local flat = ns.Gold.Projection("all", T0)
    check("[2] a flat series is FLAT and carries no ETA",
        flat.state == "flat" and flat.etaSeconds == nil and near(flat.ratePerDay, 0, 1e-9),
        tostring(flat.state) .. "/" .. tostring(flat.etaSeconds))

    -- ---- falling: 12g / 11g / 10g
    ns.db.goldHistory = rows({ { -2 * DAY, G12 }, { -1 * DAY, G11 }, { 0, G10 } }, 1)
    local falling = ns.Gold.Projection("all", T0)
    check("[2] 12g / 11g / 10g is FALLING, never a rising ETA",
        falling.state == "falling" and falling.etaSeconds == nil,
        tostring(falling.state) .. "/" .. tostring(falling.etaSeconds))
    check("[2] ...and it says the slope is negative (-1g a day)",
        falling.ratePerDay < 0 and near(falling.ratePerDay, -10000, 1e-6), tostring(falling.ratePerDay))

    -- ---- two samples: a line, not a trend
    ns.db.goldHistory = rows({ { -2 * DAY, G10 }, { 0, G12 } }, 1)
    local two = ns.Gold.Projection("all", T0)
    check("[4] two samples are INSUFFICIENT (a line is not a trend)",
        two.state == "insufficient" and two.samples == 2 and two.etaSeconds == nil,
        tostring(two.state) .. "/" .. tostring(two.samples))

    -- ---- three samples inside 6 hours: still insufficient
    ns.db.goldHistory = rows({ { -3 * HOUR, G10 }, { -2 * HOUR, G11 }, { 0, G12 } }, 1)
    local short = ns.Gold.Projection("all", T0)
    check("[2] three samples over three hours are INSUFFICIENT (span < 6h)",
        short.state == "insufficient" and near(short.spanHours, 3, 1e-9),
        tostring(short.state) .. "/" .. tostring(short.spanHours))
    -- ...and the very same slope over six hours IS trusted: the guard is the span
    ns.db.goldHistory = rows({ { -6 * HOUR, G10 }, { -3 * HOUR, G11 }, { 0, G12 } }, 1)
    local six = ns.Gold.Projection("all", T0)
    check("[2] ...the same three points over six hours are READY",
        six.state == "ready", tostring(six.state))

    -- ---- already past the target
    ns.db.goldHistory = rows({ { -2 * DAY, 240000 }, { -1 * DAY, 245000 }, { 0, 250000 } }, 1)
    ns.db.goldTarget = G20
    local reached = ns.Gold.Projection("all", T0)
    check("[5] a total above the target is REACHED with no ETA",
        reached.state == "reached" and reached.etaSeconds == 0,
        tostring(reached.state) .. "/" .. tostring(reached.etaSeconds))

    -- ---- tiny slope: 10g, 10g 1c, 10g 2c over three days
    ns.db.goldHistory = rows({ { -3 * DAY, G10 }, { -1.5 * DAY, G10 + 1 }, { 0, G10 + 2 } }, 1)
    ns.db.goldTarget = G20
    local tiny = ns.Gold.Projection("all", T0)
    check("[7] a 2-copper drift over three days is FLAT, not a years-long ETA",
        tiny.state == "flat" and tiny.etaSeconds == nil, tostring(tiny.state))
    check("[7] ...and its raw slope is still reported honestly (under 1 copper a day)",
        tiny.ratePerDay < 1 and tiny.ratePerDay > 0, tostring(tiny.ratePerDay))

    -- ---- the noise floor is per CHARACTER
    local per2 = rows({ { -2 * DAY, G10 }, { -1 * DAY, G10 + 150 }, { 0, G10 + 300 } }, 2)
    ns.db.goldHistory = per2
    local two2 = ns.Gold.Projection("all", T0)
    check("[7] ...the floor is per character: 1.5 silver a day over TWO purses is FLAT",
        two2.state == "flat" and near(two2.chars, 2, 0), tostring(two2.state) .. "/" .. tostring(two2.chars))
    ns.db.goldHistory = rows({ { -2 * DAY, G10 }, { -1 * DAY, G10 + 150 }, { 0, G10 + 300 } }, 1)
    local one1 = ns.Gold.Projection("all", T0)
    check("[7] ...and the same 1.5 silver a day over ONE purse is READY",
        one1.state == "ready" and near(one1.chars, 1, 0),
        tostring(one1.state) .. "/" .. tostring(one1.chars))
    -- 1 silver a day is exactly ON the floor and must be usable (the card's ETA cap case)
    ns.db.goldHistory = rows({ { -2 * DAY, 100000 }, { -1 * DAY, 100100 }, { 0, 100200 } }, 1)
    ns.db.goldTarget = 100200 + 500000
    local silver = ns.Gold.Projection("all", T0)
    check("[8] one silver a DAY is above the floor: READY, not flat",
        silver.state == "ready", tostring(silver.state))
    check("[8] ...a 50g gap at 1s/day is 5,000 days, and the number is still computed",
        near(days(silver.etaSeconds), 5000, 0.5), tostring(days(silver.etaSeconds)))

    -- ---- a bucket with no sample is not zero gold
    local withGap = rows({ { -26 * HOUR, G10 }, { -25 * HOUR, G10 + 100 }, { 0, G10 + 2600 } }, 1)
    local noGap = rows({ { -2 * HOUR, G10 }, { -1 * HOUR, G10 + 100 }, { 0, G10 + 200 } }, 1)
    ns.db.goldHistory = withGap
    ns.db.goldTarget = 200000
    local g1 = ns.Gold.Projection("all", T0)
    ns.db.goldHistory = noGap
    local g2 = ns.Gold.Projection("all", T0)
    check("[9] a 24-hour HOLE between samples does not change the slope",
        near(g1.ratePerDay, g2.ratePerDay, 1e-9),
        tostring(g1.ratePerDay) .. " vs " .. tostring(g2.ratePerDay))
    check("[9] ...both answer 100 copper an hour (2,400 a day), and the hole is not zero gold",
        near(g1.ratePerDay, 2400, 1e-6) and near(g2.ratePerDay, 2400, 1e-6),
        tostring(g1.ratePerDay))
    check("[9] ...a zero-filled hole would have answered about 100 a day instead",
        math.abs(g1.ratePerDay - 100) > 1000, tostring(g1.ratePerDay))

    -- ---- nothing at all
    ns.db.goldHistory = {}
    local none = ns.Gold.Projection("all", T0)
    check("[2] an empty history is INSUFFICIENT with zero samples",
        none.state == "insufficient" and none.samples == 0, tostring(none.state))

    -- ---- no target: the slope is still honest, there is just nothing to reach
    ns.db.goldHistory = rows({ { -2 * DAY, G10 }, { -1 * DAY, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = nil
    local noTarget = ns.Gold.Projection("all", T0)
    check("[11] with no target the state is still the slope's, and the ETA is nil",
        noTarget.state == "ready" and noTarget.etaSeconds == nil and noTarget.target == 0,
        tostring(noTarget.state) .. "/" .. tostring(noTarget.etaSeconds))
end

-- ================================================================== [3] words
do
    local ns = world(files)
    local T = ns.GoldGraph.ProjectionText

    ns.db.goldHistory = rows({ { -2 * DAY, G10 }, { -1 * DAY, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = G20
    local proj = ns.Gold.Projection("all", T0)
    local line = T(proj, G20)
    check("[3] the line reads like the card: to 20g: ~8 days · +1g/day (rough, linear, 3 samples (+46 carried) over 2d)",
        line == "to 20g: ~8 days  ·  +1g/day  (rough, linear, 3 samples (+46 carried) over 2d)", line)
    check("[3] ...it says 'rough' because three samples is an estimate",
        has(line, "rough"), line)
    check("[3] ...it carries the '~' on the number and the linear claim",
        has(line, "~8 days") and has(line, "linear"), line)

    -- five samples: no "rough"
    ns.db.goldHistory = rows({ { -4 * DAY, G10 }, { -3 * DAY, G10 + 10000 },
        { -2 * DAY, G10 + 20000 }, { -1 * DAY, G10 + 30000 }, { 0, G10 + 40000 } }, 1)
    local five = T(ns.Gold.Projection("all", T0), G20)
    check("[3] five samples drop the word 'rough'",
        type(five) == "string" and not has(five, "rough"), five)
    check("[3] ...and the line counts them: '5 samples (+92 carried) over 4d'",
        has(five, "(linear, 5 samples (+92 carried) over 4d)"), five)

    -- under two days: hours
    ns.db.goldHistory = rows({ { -2 * DAY, 100000 }, { -1 * DAY, 110000 }, { 0, 120000 } }, 1)
    ns.db.goldTarget = 130000                          -- 1 day short at 1g/day
    local hours = T(ns.Gold.Projection("all", T0), 130000)
    check("[3] an ETA under two days is said in HOURS",
        type(hours) == "string" and has(hours, "~24 hours"), hours)

    -- under an hour
    ns.db.goldTarget = 120300                          -- 5 minutes at 1g/day
    local soon = T(ns.Gold.Projection("all", T0), 120300)
    check("[3] ...and one under an hour says so instead of '0 hours'",
        type(soon) == "string" and has(soon, "under an hour"), soon)

    -- over a year
    ns.db.goldHistory = rows({ { -2 * DAY, 100000 }, { -1 * DAY, 100100 }, { 0, 100200 } }, 1)
    ns.db.goldTarget = 100200 + 500000
    local year = T(ns.Gold.Projection("all", T0), ns.db.goldTarget)
    check("[8] an ETA past a year answers 'over a year'",
        type(year) == "string" and has(year, "over a year"), year)
    check("[8] ...and never a raw day count (no '5000' anywhere in the line)",
        type(year) == "string" and not has(year, "5000") and not has(year, "5,000"), year)

    -- the other states
    ns.db.goldHistory = rows({ { -2 * DAY, 250000 }, { -1 * DAY, 250000 }, { 0, 250000 } }, 1)
    ns.db.goldTarget = G20
    check("[5] 'reached' says target reached",
        T(ns.Gold.Projection("all", T0), G20) == "to 20g: target reached",
        T(ns.Gold.Projection("all", T0), G20))
    ns.db.goldTarget = 300000                          -- flat, and still short of it
    check("[2] 'flat' says no growth in this range",
        T(ns.Gold.Projection("all", T0), 300000) == "to 30g: no growth in this range",
        T(ns.Gold.Projection("all", T0), 300000))
    ns.db.goldHistory = rows({ { -2 * DAY, G12 }, { -1 * DAY, G11 }, { 0, G10 } }, 1)
    ns.db.goldTarget = G20
    local fallLine = T(ns.Gold.Projection("all", T0), G20)
    check("[3] 'falling' says falling and the size of the drop (no ETA)",
        has(fallLine, "falling - 1g/day"), fallLine)
    ns.db.goldHistory = rows({ { -2 * DAY, G10 }, { 0, G12 } }, 1)
    local shortLine = T(ns.Gold.Projection("all", T0), G20)
    check("[4] 'insufficient' says how many samples it has (and how many hours it inferred)",
        has(shortLine, "need more history (2 samples (+47 carried))"), shortLine)

    -- no target, no line
    check("[11] no target means NO line at all (the formatter answers nil)",
        T(proj, nil) == nil and T(proj, 0) == nil, tostring(T(proj, nil)))
    check("[11] ...and a missing projection is a nil line, not an error",
        T(nil, G20) == nil, tostring(T(nil, G20)))
end

-- =================================================================== [4] page
do
    -- a 30-day series whose last week is slower than its first three: the two
    -- windows must answer different ETAs, which is how a cached line is caught.
    local ns = world(files)
    ns.db.goldHistory = rows({
        { -40 * DAY, 400000 },
        { -30 * DAY, 500000 }, { -20 * DAY, 500000 }, { -14 * DAY, 1000000 },
        { -6 * DAY, 1000000 }, { -3 * DAY, 1020000 }, { -1 * DAY, 1030000 },
        { 0, 1040000 },
    }, 2)
    ns.db.goldTarget = 1200000
    ns.Tabs.Show("gold")
    local win = _G.FacteurGoldGraph
    local GG = ns.GoldGraph
    check("[4] the GOLD page builds with a target set", type(win) == "table")

    local info = GG.Info()
    local line = info.projectionText
    check("[4] the page writes the projection line (ready, from the 7d series)",
        info.projectionState == "ready" and type(line) == "string" and has(line, "to 120g"),
        tostring(info.projectionState) .. " :: " .. tostring(line))
    check("[4] ...it reads 'to 120g' for a 1,200,000-copper target", has(line, "to 120g"), line)
    local fs, text = findText(win, "to 120g")
    check("[4] ...and it is a real string on the page, not just the model",
        fs ~= nil and shown(fs) and text == line, tostring(text))
    check("[4] ...in the meta role (7 physical px)",
        fs and rawget(fs, "__qmPx") == ns.Skin.PX.meta,
        fs and tostring(rawget(fs, "__qmPx"))
    )
    local pt = fs and rawget(fs, "__pt") or {}
    check("[4] ...right-aligned in the footer band, on the sample-stats line",
        type(pt) == "table" and pt[1] == "BOTTOMRIGHT" and pt[2] == win
        and pt[3] == "BOTTOMRIGHT" and pt[4] == -10 and pt[5] == 7,
        type(pt) == "table" and table.concat({ tostring(pt[1]), tostring(pt[3]), tostring(pt[4]), tostring(pt[5]) }, "/"))
    check("[4] ...tinted by the skin's text path, so a theme refresh repaints it",
        fs and rawget(fs, "__tc") and near(rawget(fs, "__tc")[4],
            (type(ns.Skin.TextAlpha) == "function" and ns.Skin.TextAlpha("dim")) or 0.53, 0.02),
        fs and rawget(fs, "__tc") and tostring(rawget(fs, "__tc")[4]))

    -- ---- the other range: the line is recomputed, not carried
    local eta7 = GG.Info().projectionEta
    GG.SetRange("all")
    local etaAll = GG.Info().projectionEta
    local textAll = GG.Info().projectionText
    check("[10] switching 7d -> all changes the ETA (new sample set, new fit)",
        eta7 and etaAll and math.abs(eta7 - etaAll) > 3600 * 6,
        tostring(eta7 and eta7 / DAY) .. "d vs " .. tostring(etaAll and etaAll / DAY) .. "d")
    check("[10] ...and the line on the page moved with it",
        type(textAll) == "string" and textAll ~= line, tostring(textAll))
    GG.SetRange("30d")
    local eta30 = GG.Info().projectionEta
    check("[10] 30d drops the 40-day-old sample, so its fit is not the 'all' fit either",
        eta30 and etaAll and math.abs(eta30 - etaAll) > 3600,
        tostring(eta30 and eta30 / DAY) .. "d vs " .. tostring(etaAll and etaAll / DAY) .. "d")
    GG.SetRange("7d")
    check("[10] ...and back on 7d it is the 7d answer again (nothing was cached)",
        near(GG.Info().projectionEta, eta7, 1e-6), tostring(GG.Info().projectionEta))

    -- ---- a new sample lands: the next draw says something else
    local before = GG.Info().projectionText
    clock = T0 + HOUR
    ns.db.goldHistory[#ns.db.goldHistory + 1] =
        { t = clock, total = 1180000, chars = 2 }    -- a big hour: the ETA drops
    GG.Draw()
    local after = GG.Info().projectionText
    check("[10] a new sample changes the line on the next draw",
        type(after) == "string" and after ~= before, tostring(before) .. " -> " .. tostring(after))

    -- ---- a theme / UI-scale refresh re-runs the draw and rewrites the string
    ns.db.goldHistory[#ns.db.goldHistory + 1] =
        { t = clock + HOUR, total = 1199000, chars = 2 }
    clock = T0 + 2 * HOUR
    local drawsBefore = GG.Info().draws
    ns.Skin.RefreshTheme()
    local refreshed = GG.Info()
    check("[10] a theme/UI-scale refresh redraws the page and rewrites the line",
        refreshed.draws > drawsBefore and type(refreshed.projectionText) == "string",
        tostring(drawsBefore) .. " -> " .. tostring(refreshed.draws))

    -- ---- the live path: PLAYER_MONEY takes a sample and redraws the line
    local beforeEvt = GG.Info().projectionText
    clock = clock + 20 * MIN
    purse = 2000000                        -- the toon you are on just sold a lot
    fire(ns, "PLAYER_MONEY")
    local eventLine = GG.Info().projectionText
    check("[10] PLAYER_MONEY takes a sample and redraws the projection in the same pass",
        type(eventLine) == "string" and eventLine ~= beforeEvt,
        tostring(beforeEvt) .. " -> " .. tostring(eventLine))
    check("[10] ...and the page now says the target is reached (the purse is past it)",
        eventLine == "to 120g: target reached", tostring(eventLine))

    -- ---- no target: no line
    ns.db.goldTarget = 0
    GG.Draw()
    check("[11] with no target the page draws no projection line at all",
        GG.Info().projectionText == nil, tostring(GG.Info().projectionText))
    local strayFS = findText(win, "to 120g")
    check("[11] ...and no hidden string is left saying it",
        strayFS == nil or not shown(strayFS))

    -- ---- the plot keeps ONE rule: the target's own dotted line
    ns.db.goldTarget = 1200000
    GG.SetRange("all")
    local plotted = GG.Info()
    check("[4] the projection adds NO line to the plot: the dash pool is the target's own",
        plotted.dashes == GG.DASH_COUNT and plotted.dashShown == GG.DASH_COUNT,
        tostring(plotted.dashes) .. "/" .. tostring(plotted.dashShown) .. " shown=" .. tostring(plotted.dashShown))
    -- ...and switching the LINE off changes nothing else on the page: two fresh
    -- pages with the SAME target, one with ProjectionText forced to nil. A
    -- projection that drew would show up as extra textures (a texture is
    -- created once and never destroyed, so this is A/B on two pages, not two
    -- draws on one).
    local both = {
        { -40 * DAY, 400000 }, { -30 * DAY, 500000 }, { -14 * DAY, 1000000 },
        { -6 * DAY, 1000000 }, { -3 * DAY, 1020000 }, { -1 * DAY, 1030000 }, { 0, 1040000 },
    }
    local nsA = world(files)
    nsA.db.goldHistory = rows(both, 2)
    nsA.db.goldTarget = 1200000
    nsA.Tabs.Show("gold")
    local withLine = countTextures(_G.FacteurGoldGraph)
    local nsB = world(files)
    nsB.db.goldHistory = rows(both, 2)
    nsB.db.goldTarget = 1200000
    nsB.GoldGraph.ProjectionText = function() return nil end   -- the line, switched off
    nsB.Tabs.Show("gold")
    local noLine = countTextures(_G.FacteurGoldGraph)
    out(("[4] textures on a fresh page: %d with the projection line, %d with it switched off")
        :format(withLine, noLine))
    check("[4] ...and switching the projection line off adds no texture to the plot",
        withLine == noLine and withLine > 0, tostring(withLine) .. " vs " .. tostring(noLine))
    -- back to the fixture the rest of the block uses
    ns = world(files)
    GG = ns.GoldGraph
    ns.db.goldHistory = rows(both, 2)
    ns.db.goldTarget = 1200000
    ns.Tabs.Show("gold")
    win = _G.FacteurGoldGraph

    -- ---- the line fits beside the sample stats on a fat account
    local fat = {}
    for i = 0, 5 do
        fat[#fat + 1] = { t = T0 - (5 - i) * 5 * DAY, total = 1234567800 + i * 1234567, chars = 6 }
    end
    ns.db.goldHistory = fat
    ns.db.goldTarget = 2000000000
    GG.SetRange("all")
    local footFS = findText(win, "min ")
    local projFS = findText(win, "to 200,000g") or findText(win, "/day")
    out(("[4] footer band widths at uiScale 1: stats %s px + projection %s px in %d px of row")
        :format(tostring(footFS and footFS:GetStringWidth()), tostring(projFS and projFS:GetStringWidth()),
            GG.W - 20))
    check("[4] a six-toon six-figure account still fits: stats + projection inside the footer band",
        footFS and projFS and (footFS:GetStringWidth() + projFS:GetStringWidth() + 12) <= (GG.W - 20),
        tostring(footFS and footFS:GetStringWidth()) .. "+" .. tostring(projFS and projFS:GetStringWidth()))

    -- ---- no readings at all: no chart, so no projection either
    local ns2 = world(files, nil, { nosource = true })
    ns2.db.goldHistory = rows({ { -2 * DAY, G10 }, { -1 * DAY, G11 }, { 0, G12 } }, 1)
    ns2.db.goldTarget = G20
    ns2.Tabs.Show("gold")
    check("[4] with no source the page draws no projection line",
        ns2.GoldGraph.Info().projectionText == nil,
        tostring(ns2.GoldGraph.Info().projectionText))
end

-- ========================================================== [5] purity + tree
do
    local ns = world(files)
    ns.db.goldHistory = rows({ { -2 * DAY, G10 }, { -1 * DAY, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = G20
    local before = deepCopy(ns.db)
    local p1 = ns.Gold.Projection("all", T0)
    local p2 = ns.Gold.Projection("all", T0)
    check("[5] Projection writes NOTHING to the saved db",
        deepSame(before, ns.db), "db changed")
    check("[5] ...and answers the same thing twice (no state kept between calls)",
        p1.state == p2.state and near(p1.etaSeconds, p2.etaSeconds, 1e-9),
        tostring(p1.etaSeconds) .. "/" .. tostring(p2.etaSeconds))
    check("[5] the fitted number is copper, not a rounded gold figure",
        type(p1.ratePerDay) == "number" and math.abs(p1.ratePerDay - 10000) < 1e-6,
        tostring(p1.ratePerDay))
    check("[5] the module exports the floor it decided on (tests and /fac debug read the same one)",
        ns.Gold.PROJ_NOISE == 100 and ns.Gold.PROJ_MIN_SAMPLES == 3
        and ns.Gold.PROJ_MIN_SPAN == 6 * HOUR and ns.Gold.PROJ_YEAR == 365 * DAY,
        tostring(ns.Gold.PROJ_NOISE))
    check("[5] it is the shipped Gold module's own function (no second implementation)",
        type(ns.Gold.Projection) == "function" and type(ns.GoldGraph.ProjectionText) == "function")
end

reset()
out(("\n%d PASS / %d FAIL"):format(passes, failures))
if failures > 0 then error(("%d FAILED"):format(failures), 0) end
end

RUN = run
