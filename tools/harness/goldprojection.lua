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
--   [6] QM-089's PROJ switch: with it OFF the axis is the history window and the
--       line runs to its edge; with it ON the x-domain grows to the fit's
--       crossing -- capped at 4x the selected range -- the line ends on the
--       target's own y with no arrowhead, a 1 device px "now" divider marks the
--       boundary, only the real buckets are bars, and the y-axis carries the
--       target from the ready fit's domain (QM-112 -- there is no TARGET chip).
--   [7] QM-099's two rules: the segment always ends where the fit crosses the
--       target (one geometry; only the DRAW clips at the axis' end), and the
--       axis always reserves 7 days past its newest bar, PROJ on or off. Blocks
--       [28] (a 2-day ETA on the 7-day axis) and [29] (the domain's `extra` per
--       range, read off the pure function) are the card's acceptance 1 and 2.
--   [8] QM-108's AXIS switch: OFF is the fixed span (block [20], the 40-day ETA
--       on a 7-day range), ON lets the 7-day floor and PROJ's ETA room in
--       ([21], [23]-[25], [27], [28]); the line is drawn in all four switch
--       combinations and clipped where the axis stops it, the switch is per
--       character (two toons, one book), the settings page carries it, and the
--       chip row still does not overlap at 1.0 and 0.7 (block [30]).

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

--- QM-072: every 1x1 texture the page is SHOWING with `alpha` on it -- the
--- projection's dots, then its arrowhead. The alpha filter is what keeps the
--- target rule's LAST dash out of the list: it is a 2px dash clipped to the one
--- column left on the plot, so it is a shown 1x1 too, in the dim text step. Read
--- off the draw calls the page made, never off the model.
local function shownPixels(frame, alpha)
    local list = {}
    local function walk(f)
        for _, kid in ipairs(rawget(f, "__children") or {}) do
            local sz, vc = rawget(kid, "__size"), rawget(kid, "__vc")
            if rawget(kid, "__kind") == "Texture" and rawget(kid, "__shown") ~= false
                and type(sz) == "table" and sz[1] == 1 and sz[2] == 1
                and type(vc) == "table" and near(vc[4], alpha, 1e-9) then
                list[#list + 1] = kid
            end
            walk(kid)
        end
    end
    walk(frame)
    return list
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
    -- QM-110: Frame:SetClipsChildren is real on the client but not in the strict
    -- stub's method list, so this suite records it (the page guards the call).
    w.SetClipsChildren = function(s, on)
        rawset(s, "__clips", on and true or false)
        rawset(s, "__clipCalls", (tonumber(rawget(s, "__clipCalls")) or 0) + 1)
    end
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
    -- QM-072: the live uiScale the skin reads text against. Set AFTER reset (the
    -- override table is wiped there), so a case can build the page at 0.5/0.64/
    -- 0.75/1.0 and measure the physical-pixel rows it claims.
    if opts.scale then
        override("C_CVar", {
            GetCVar = function(name)
                if name == "uiScale" then return tostring(opts.scale) end
                return nil
            end,
        })
    end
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

--- QM-111: turn the ONE ETA switch ON for the toon this world plays, the way
--- the chip/setting writes it (a per-character book keyed by Gold.PurseKey's
--- rule). Every block that wants the TREND (and the axis it buys) asks for it
--- here, so the suite keeps testing the trend behind the switch, not by default.
local function etaOn(ns)
    if type(ns.db.goldGraph) ~= "table" then ns.db.goldGraph = {} end
    local key = ns.GoldGraph.EtaKey()
    ns.db.goldGraph.eta = { [key or "?"] = true }
    return ns.db.goldGraph
end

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
    etaOn(ns)                                 -- QM-111: the sentence needs ETA on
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
    check("[4] ...in the BODY role (8 physical px), not the meta 7 it shipped at",
        fs and rawget(fs, "__qmPx") == ns.Skin.PX.body,
        fs and tostring(rawget(fs, "__qmPx"))
    )
    local pt = fs and rawget(fs, "__pt") or {}
    check("[4] ...right-aligned inside the FOOT BAND, on its own row above the stats (QM-076)",
        type(pt) == "table" and pt[1] == "BOTTOMRIGHT" and pt[2] == win
        and pt[3] == "BOTTOMRIGHT" and pt[4] == -10 and pt[5] == GG.PROJ_Y
        and GG.PROJ_Y > 0 and GG.PROJ_Y < GG.FOOT_H
        and GG.PROJ_Y + (tonumber(rawget(fs, "__h")) or 0) <= GG.FOOT_H,
        type(pt) == "table" and table.concat({ tostring(pt[1]), tostring(pt[3]), tostring(pt[4]),
            tostring(pt[5]), "of " .. tostring(GG.FOOT_H) }, "/"))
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

    -- ---- QM-072: the plot carries TWO marks now, and neither owns the other's
    -- pool: the target rule keeps its 108 dashes, the forecast its own dots.
    -- (The fixture's account is past 12g at this point -- the PLAYER_MONEY case
    -- above banked 20g -- so the target is set past it, or the state is
    -- "reached" and no line is drawn by design.)
    ns.db.goldTarget = 3000000
    GG.SetRange("all")
    local plotted = GG.Info()
    check("[4] the plot carries the target's dashes AND the projection's own dots",
        plotted.dashes == GG.TARGET_DASH_COUNT and plotted.dashShown == GG.TARGET_DASH_COUNT
        and plotted.projDots == GG.PROJ_DOTS and plotted.projectionState == "ready"
        and plotted.projDotsShown > 0 and plotted.projDotsShown <= plotted.projDots,
        ("dashes=%s/%s dots=%s/%s state=%s"):format(tostring(plotted.dashes), tostring(plotted.dashShown),
            tostring(plotted.projDots), tostring(plotted.projDotsShown), tostring(plotted.projectionState)))
    -- ...and the pool is BUILT in BuildPage, not grown on demand: a page whose
    -- model can never draw a line still holds the whole pool.
    local both = {
        { -40 * DAY, 400000 }, { -30 * DAY, 500000 }, { -14 * DAY, 1000000 },
        { -6 * DAY, 1000000 }, { -3 * DAY, 1020000 }, { -1 * DAY, 1030000 }, { 0, 1040000 },
    }
    local nsB = world(files)
    nsB.db.goldHistory = rows(both, 2)
    nsB.db.goldTarget = nil
    nsB.Tabs.Show("gold")
    local infoB = nsB.GoldGraph.Info()
    check("[4] ...and the pool is there with NO target too (built, never created by a draw)",
        infoB.projDots == nsB.GoldGraph.PROJ_DOTS and infoB.projDotsShown == 0
        and infoB.projArrowShown == 0,
        tostring(infoB.projDots) .. "/" .. tostring(infoB.projDotsShown))
    -- back to the fixture the rest of the block uses
    ns = world(files)
    GG = ns.GoldGraph
    ns.db.goldHistory = rows(both, 2)
    ns.db.goldTarget = 1200000
    etaOn(ns)                                  -- QM-111: the sentence needs ETA on
    ns.Tabs.Show("gold")
    win = _G.FacteurGoldGraph

    -- ---- the sentence owns its row, so it is measured against the ROW now
    local fat = {}
    for i = 0, 5 do
        fat[#fat + 1] = { t = T0 - (5 - i) * 5 * DAY, total = 1234567800 + i * 1234567, chars = 6 }
    end
    ns.db.goldHistory = fat
    ns.db.goldTarget = 2000000000
    GG.SetRange("all")
    local footFS = findText(win, "min ")
    local projFS = findText(win, "to 200,000g") or findText(win, "/day")
    out(("[4] row widths at uiScale 1: stats %s px, projection %s px, row %d px")
        :format(tostring(footFS and footFS:GetStringWidth()), tostring(projFS and projFS:GetStringWidth()),
            GG.W - 20))
    check("[4] a six-toon six-figure account's sentence still fits the full row on its own",
        footFS and projFS and projFS:GetStringWidth() <= (GG.W - 20)
        and footFS:GetStringWidth() <= (GG.W - 20),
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

-- ========================================== [12] the drawn line (QM-072)
-- The card's fixture, hand-computed. 10g / 11g / 12g at -48h / -24h / now: the
-- drawn series is 49 hourly buckets -- one hour a bar -- and QM-099's 7-day
-- floor lays the row out over 49 + 168 = 217 buckets, so `slot` is
-- floor(536/217) = 2 (a 1 px bar + the 1 px gap) and the line's ends are
-- arithmetic, not a screenshot. QM-112: the ETA trend is ON, so the ready fit's
-- domain carries the target and its y is an INTERIOR number; the 7-day floor
-- and that carry give the same 98,000 / 123,420 pair.
--
--   217 slots of 2 span 433 device px (the trailing gap is not drawn), so
--   startDev = floor((536 - 433) / 2) = 51 and bar i's centre is
--   51 + (i-1)*2 + 1/2.
--   x0 = 51 + 48*2 + 0.5 = 147.5; dx = (2.4 h / 1 h) * 2 = 4.8; x1 = 152.3.
do
    local ns = world(files)
    ns.db.goldHistory = rows({ { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = 121000                  -- 1,000 copper short at 1g/day = 2.4h
    etaOn(ns)                                  -- QM-111: the crossed domain needs ETA
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local win = _G.FacteurGoldGraph
    local info = GG.Info()
    local line = info.projLine
    local floor, ceiling = info.floor, info.ceiling
    local function handY(v)
        return GG.MIN_BAR_H + (v - floor) / (ceiling - floor) * (GG.PLOT_H - GG.MIN_BAR_H)
    end

    check("[12] ready + an ETA inside the window draws one segment, unclipped",
        info.projectionState == "ready" and line ~= nil and line.clipped == false,
        tostring(info.projectionState) .. " line=" .. tostring(line ~= nil))
    check("[12] ...on the hand-computed axis: floor 98,000 / ceiling 123,420 copper",
        floor == 98000 and near(ceiling, 123420, 1e-6),
        tostring(floor) .. "/" .. tostring(ceiling))
    check("[12] ...49 hourly bars across the 7-day domain, at the row's own 2 px pitch",
        info.bars == 49 and info.projSlot == 2 and info.domainBuckets == 217,
        tostring(info.bars) .. " bars / slot " .. tostring(info.projSlot))
    check("[12] ...starting on the NEWEST measured bar's top edge (x 147.5, y = its height)",
        line ~= nil and near(line.x0, 147.5, 1e-9) and near(line.y0, handY(G12), 1e-6),
        line and (tostring(line.x0) .. "/" .. tostring(line.y0) .. " wanted 147.5/" .. tostring(handY(G12))))
    -- 1,000 copper at 10,000 a day is 2.4 hours = 2.4 bars = 4.8 units along.
    -- QM-099: the segment stops there, not on the axis' right edge (485).
    check("[12] ...ending where the fit crosses the target (x 152.3, y = the target's height)",
        line ~= nil and near(line.x1, 152.3, 1e-9) and near(line.y1, handY(121000), 1e-6),
        line and (tostring(line.x1) .. "/" .. tostring(line.y1) .. " wanted 152.3/" .. tostring(handY(121000))))

    -- the marks themselves: one polyline, the target rule's pitch, 1 px, accent.
    local px = shownPixels(win, GG.PROJ_ALPHA)
    local xs = {}
    for _, tex in ipairs(px) do
        xs[#xs + 1] = math.floor((rawget(tex, "__pt") or {})[4] + 0.5)
    end
    -- 4.8 x 10.5 px: 11 steps at the 2-on/3-off pitch keep k = 0,1,5,6,10,11; the
    -- two ends are nearly vertical, so each kept step is its own pixel (the
    -- dedupe is on x AND y).
    local wantX = { 148, 148, 150, 150, 152, 152 }
    local sameX = #xs == #wantX
    for i = 1, math.min(#xs, #wantX) do
        if xs[i] ~= wantX[i] then sameX = false end
    end
    check("[12] ...drawn as ONE dashed polyline: 6 kept steps at the target's 2-on/3-off pitch",
        #px == 6 and sameX and info.projDotsShown == 6 and info.projArrowShown == 0,
        table.concat(xs, ",") .. " shown=" .. tostring(info.projDotsShown)
        .. "/" .. tostring(info.projArrowShown))
    local oneDevicePx, accentOK = true, true
    for _, tex in ipairs(px) do
        local sz = rawget(tex, "__size")
        local vc = rawget(tex, "__vc") or {}
        if not sz or sz[1] ~= 1 or sz[2] ~= 1 then oneDevicePx = false end
        if not near(vc[4], GG.PROJ_ALPHA, 1e-9) then accentOK = false end
    end
    check("[12] ...1 device px thick, in the accent at 0.55 (never the target's dim dashes)",
        oneDevicePx and accentOK, "size/alpha")
    check("[12] ...and the target's own long dashes are untouched",
        info.dashes == GG.TARGET_DASH_COUNT and info.dashShown == GG.TARGET_DASH_COUNT,
        tostring(info.dashes) .. "/" .. tostring(info.dashShown))
end

-- ================ [13] QM-111: ON gives the ETA room, so the trail is whole
-- QM-099's 7-day floor alone left an 8-day fit running past the axis' own end;
-- the ONE switch now buys the fit's own crossing too (241 buckets), so the
-- plainest "ETA past the window" page ends AT the crossing, inside the row,
-- with no arrowhead. (The clip path still exists and is pinned where it can
-- still happen -- the 4x cap, block [25].)
do
    local history = { { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }
    local ns = world(files)
    ns.db.goldHistory = rows(history, 1)
    ns.db.goldTarget = G20                     -- 8 days at 1g/day
    etaOn(ns)                                  -- QM-111: the trend AND its room
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local win = _G.FacteurGoldGraph
    local info = GG.Info()
    local line = info.projLine
    local floor, ceiling = info.floor, info.ceiling
    local function handY(v)
        return GG.MIN_BAR_H + (v - floor) / (ceiling - floor) * (GG.PLOT_H - GG.MIN_BAR_H)
    end
    -- 241 slots of 2: startDev 27, bar 49's centre 123.5; the fit needs
    -- (8d / 1h) * 2 = 384 px, so the crossing is at 507.5 and the axis ends at
    -- 27 + 241*2 = 509.
    local x0, xFull = 123.5, 123.5 + (8 * DAY / HOUR) * 2
    local edge = 27 + 241 * 2

    check("[13] ON: the 8-day ETA is given its room (241 buckets) and ends at the crossing",
        info.projExtra == 192 and info.domainBuckets == 241
        and line ~= nil and line.clipped == false
        and near(line.x0, x0, 1e-9) and near(line.x1, xFull, 1e-9)
        and line.x1 <= edge + 1e-9,
        line and (tostring(info.domainBuckets) .. " x " .. tostring(line.x0)
            .. "->" .. tostring(line.x1) .. " edge=" .. tostring(edge)))
    check("[13] ...ending on the target's own y, inside the plot",
        line ~= nil and math.abs(line.y1 - handY(G20)) <= 0.5
        and line.y1 >= 0 and line.y1 <= GG.PLOT_H - 1,
        line and (tostring(line.y1) .. " wanted " .. tostring(handY(G20))))
    check("[13] ...with no arrowhead (nothing is clipped)",
        info.projArrowShown == 0 and info.projDotsShown > 0,
        tostring(info.projArrowShown) .. " of " .. tostring(info.projArrow))
    check("[13] ...and the sentence is whole (no ellipsis)",
        type(info.projectionText) == "string" and not has(info.projectionText, "…"),
        tostring(info.projectionText))

    -- and a page with NO target keeps the samples' own axis: the domain needs a
    -- crossing to make room for, so 49 bars at the 10 px pitch of a 536-unit
    -- plot, exactly as QM-072 drew it.
    local nsB = world(files)
    nsB.db.goldHistory = rows(history, 1)
    nsB.db.goldTarget = nil
    nsB.Tabs.Show("gold")
    local infoB = nsB.GoldGraph.Info()
    local first = _G.FacteurGoldBar1
    check("[13] ...and a targetless page keeps the samples' axis (49 bars, 10 px pitch, no domain)",
        infoB.bars == 49 and infoB.projSlot == 10 and infoB.projExtra == 0
        and infoB.domainBuckets == infoB.bars and infoB.projLine == nil
        and first ~= nil and near((rawget(first, "__pt") or {})[4], 23, 1e-9),
        ("bars %s slot %s extra %s target %s state %s"):format(tostring(infoB.bars),
            tostring(infoB.projSlot), tostring(infoB.projExtra), tostring(infoB.target),
            tostring(infoB.projectionState)))
end

-- ======================= [14] every state but ready draws nothing (QM-072)
do
    local ns = world(files)
    ns.Tabs.Show("gold")
    etaOn(ns)                                 -- QM-111: the sentence needs ETA on
    local GG = ns.GoldGraph
    local win = _G.FacteurGoldGraph
    local cases = {
        { name = "insufficient", target = G20, want = "need more history (2 samples",
          history = { { -2 * DAY, G10 }, { 0, G12 } } },
        { name = "flat", target = G20, want = "no growth in this range",
          history = { { -2 * DAY, G10 }, { -1 * DAY, G10 }, { 0, G10 } } },
        { name = "falling", target = G20, want = "falling - 1g/day",
          history = { { -2 * DAY, G12 }, { -1 * DAY, G11 }, { 0, G10 } } },
        { name = "reached", target = G20, want = "target reached",
          history = { { -2 * DAY, 240000 }, { -1 * DAY, 245000 }, { 0, 250000 } } },
    }
    for _, case in ipairs(cases) do
        ns.db.goldHistory = rows(case.history, 1)
        ns.db.goldTarget = case.target
        GG.SetRange("all")
        GG.Draw()
        local info = GG.Info()
        check(("[14] %s: no line, no arrowhead, and the sentence carries the reason"):format(case.name),
            info.projectionState == case.name and info.projLine == nil
            and info.projDotsShown == 0 and info.projArrowShown == 0
            and #shownPixels(win, GG.PROJ_ALPHA) == 0 and has(info.projectionText, case.want),
            ("%s dots=%s/%s text=%s"):format(tostring(info.projectionState),
                tostring(info.projDotsShown), tostring(info.projArrowShown),
                tostring(info.projectionText)))
    end
end

-- ================================== [15] no target, no line, no words (QM-072)
do
    local ns = world(files)
    ns.db.goldHistory = rows({ { -2 * DAY, G10 }, { -1 * DAY, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = nil
    ns.Tabs.Show("gold")
    local info = ns.GoldGraph.Info()
    check("[15] no target: no line, no arrowhead and no sentence",
        info.projLine == nil and info.projectionText == nil
        and info.projDotsShown == 0 and info.projArrowShown == 0
        and #shownPixels(_G.FacteurGoldGraph, ns.GoldGraph.PROJ_ALPHA) == 0,
        tostring(info.projectionText))
end

-- ===================== [16] a redraw never makes a texture (QM-072/QM-048)
do
    local ns = world(files)
    ns.db.goldHistory = rows({
        { -40 * DAY, 400000 }, { -30 * DAY, 500000 }, { -14 * DAY, 1000000 },
        { -6 * DAY, 1000000 }, { -3 * DAY, 1020000 }, { -1 * DAY, 1030000 }, { 0, 1040000 },
    }, 2)
    ns.db.goldTarget = 1200000
    etaOn(ns)                                 -- QM-111: dots need the switch on
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local win = _G.FacteurGoldGraph
    -- warm the hover outline first: its frame and edges are built on the FIRST
    -- enter, and that one enter is a build, not a redraw.
    local function hover()
        local bar = _G.FacteurGoldBar1
        if bar and bar.__scripts and bar.__scripts.OnEnter then
            bar.__scripts.OnEnter(bar)
            bar.__scripts.OnLeave(bar)
        end
    end
    hover()
    local before = countTextures(win)
    local pool = GG.Info().projDots
    local drawn = GG.Info().projDotsShown
    GG.SetRange("30d")                       -- a range change
    GG.SetRange("7d")
    clock = T0 + HOUR
    ns.db.goldHistory[#ns.db.goldHistory + 1] = { t = clock, total = 1100000, chars = 2 }
    GG.Draw()                                 -- a new sample
    hover()                                   -- a hover
    local after = countTextures(win)
    check("[16] three redraws (range, new sample, hover) create no texture at all",
        before == after and before > 0, tostring(before) .. " -> " .. tostring(after))
    check("[16] ...and the projection pool is still the one BuildPage made",
        pool == GG.PROJ_DOTS and GG.Info().projDots == pool and drawn > 0,
        tostring(pool) .. "/" .. tostring(GG.Info().projDots))
end

-- ================================= [17] the sentence's row, four scales (QM-072)
do
    for _, scale in ipairs({ 0.5, 0.64, 0.75, 1.0 }) do
        local ns = world(files, nil, { scale = scale })
        ns.db.goldHistory = rows({ { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }, 1)
        ns.db.goldTarget = G20
        etaOn(ns)                             -- QM-111: the sentence needs ETA on
        ns.Tabs.Show("gold")
        local GG = ns.GoldGraph
        local win = _G.FacteurGoldGraph
        local fs = findText(win, "to 20g")
        local foot = findText(win, "min ")
        local tag = ("[17 @%s]"):format(scale)
        local px = fs and rawget(fs, "__qmPx")
        local size = fs and select(2, fs:GetFont())
        check(tag .. " the sentence states 8 PHYSICAL px",
            px == ns.Skin.PX.body and px == 8
            and near((tonumber(size) or 0) * ns.Skin.Scale(), 8, 1e-6),
            tostring(px) .. " px, font " .. tostring(size) .. " UI x " .. tostring(ns.Skin.Scale()))
        local pt = fs and rawget(fs, "__pt") or {}
        local hProj = tonumber(fs and rawget(fs, "__h")) or 0
        local fpt = foot and rawget(foot, "__pt") or {}
        local hFoot = tonumber(foot and rawget(foot, "__h")) or 0
        local footTop = (tonumber(fpt[5]) or 0) + hFoot
        local projBottom = tonumber(pt[5]) or 0
        local projTop = projBottom + hProj
        local det = _G.FacteurGoldDetail
        local detBottom = tonumber(det and (rawget(det, "__pt") or {})[5]) or 0
        local statsW = foot and tonumber(foot:GetStringWidth()) or 0
        local projW = fs and tonumber(fs:GetStringWidth()) or 0
        local projLeft = GG.W - 10 - projW
        local sameRow = near(projBottom, fpt[5] or 0)
        -- QM-076: the sentence shares the stats' row ONLY when the two fit
        -- (statsW + projW + FOOT_SEP inside the band's row budget); otherwise it
        -- owns the row above. Either way it never collides and never leaves the
        -- band, and the details block still sits on the band's RESERVE.
        check(tag .. " it never collides with the sample stats: their row when the widths fit, its own row when they do not",
            hProj > 0 and hFoot > 0
            and (sameRow and projLeft >= 10 + statsW + GG.FOOT_SEP - 1e-6
                or (not sameRow and projBottom >= footTop))
            and projTop <= GG.FOOT_H
            and detBottom == GG.FOOT_RESERVE + GG.FOOT_DET_AIR,
            ("proj %s..%s stats ..%s (w %s+%s) det %s of %s"):format(tostring(projBottom), tostring(projTop),
                tostring(footTop), tostring(statsW), tostring(projW), tostring(detBottom),
                tostring(GG.FOOT_RESERVE)))
    end
end

-- ==================== [18] the line starts at a MEASURED bar, never a carried one
do
    local ns = world(files)
    clock = T0 + 4 * HOUR                    -- four carried hours past the last reading
    ns.db.goldHistory = rows({ { -52 * HOUR, G10 }, { -28 * HOUR, G11 }, { -4 * HOUR, G12 } }, 1)
    ns.db.goldTarget = G20
    etaOn(ns)                                  -- QM-111: 57 + 168 buckets needs ETA
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local info = GG.Info()
    local line = info.projLine
    local n, slot = info.bars, info.projSlot
    -- QM-073 + QM-111: 57 drawn buckets + the 192 the 8-day ETA reserves (wider
    -- than the 168 floor) = 249 slots of 2 device px: 249*2 - 1 = 497 px of row,
    -- so startDev = floor((536 - 497) / 2) = 19 and bar i's centre is
    -- 19 + (i-1)*2 + 1/2.
    local function centre(i) return 19 + (i - 1) * slot + 0.5 end
    local last = _G["FacteurGoldBar" .. tostring(n)]
    check("[18] the fixture's newest bar really is CARRIED (positive control)",
        last and last.__bar and last.__bar.carried == true and n == 57,
        last and last.__bar and tostring(last.__bar.carried) .. " n=" .. tostring(n))
    check("[18] the line starts at the newest MEASURED bar, not the newest bar",
        line ~= nil and info.projectionState == "ready"
        and line.index == n - 8 and near(line.x0, centre(n - 8), 1e-9),
        line and ("index " .. tostring(line.index) .. " of " .. tostring(n)
            .. " x0 " .. tostring(line.x0) .. " wanted " .. tostring(centre(n - 8))))
    check("[18] ...and not at the carried bar's own centre",
        line ~= nil and not near(line.x0, centre(n), 1),
        line and tostring(line.x0))
end

-- ============================== [19] /fac debug answers "where is it" (QM-072)
do
    local function lineOf(dump)
        for l in tostring(dump):gmatch("[^\n]+") do
            if l:find("goldgraph", 1, true) then return l end
        end
    end
    local ns = world(files)
    ns.db.goldHistory = rows({ { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = G20
    -- ...before the page was ever opened: Info() answers from the pure fit, like
    -- `carried`/`points` already did.
    local line = lineOf(ns.Debug.Build())
    out("[19] /fac debug goldgraph line: " .. tostring(line):sub(-160))
    check("[19] /fac debug's goldgraph line carries proj=<state>/<samples>/(+<carried>)",
        type(line) == "string" and line:find("proj=ready/3/(+", 1, true) ~= nil, tostring(line))
    -- QM-111: and the ONE ETA switch, on|off, next to the projection fields --
    -- the answer to "is the chart drawing a trend" without a screenshot.
    check("[19] ...and eta=off while the ETA switch is off (the default)",
        type(line) == "string" and line:find("eta=off", 1, true) ~= nil, tostring(line))
    ns.GoldGraph.SetEta(true)
    local onLine = lineOf(ns.Debug.Build())
    check("[19] ...and eta=on once the ETA switch is on",
        type(onLine) == "string" and onLine:find("eta=on", 1, true) ~= nil
        and onLine:find("proj=ready/3/(+", 1, true) ~= nil, tostring(onLine))
    ns.GoldGraph.SetEta(false)
    ns.Tabs.Show("gold")
    local drawn = lineOf(ns.Debug.Build())
    check("[19] ...and the same line after a draw (state, readings used, carried hours)",
        type(drawn) == "string" and drawn:find("proj=ready/3/(+", 1, true) ~= nil, tostring(drawn))
    ns.db.goldTarget = nil
    ns.db.goldHistory = rows({ { -2 * DAY, G10 }, { 0, G12 } }, 1)
    ns.GoldGraph.Draw()
    local short = lineOf(ns.Debug.Build())
    check("[19] ...and a refusal names its own state (insufficient), never a stale ready",
        type(short) == "string" and short:find("proj=insufficient/2/(+", 1, true) ~= nil, tostring(short))
end

-- ==================================== [20] QM-089: the PROJ switch, OFF by default
-- The player asked for a TOGGLE, so with it off QM-072's page must be untouched:
-- the axis is the history window and the line runs to the edge with its arrow.
-- (This block owns the "off" side of acceptance 1; the fixture is block [13]'s
-- 8-days-of-ETA-on-a-2-day-plot, which is clipped by construction.)

--- A chip by its label (the same shape goldgraph.lua's suite uses).
local function chipFor(win, key)
    for _, kid in ipairs(rawget(win, "__children") or {}) do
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

--- Is the chip wearing its accent outline? (ChipActive keeps its four edges in
--- `__qmActive` and shows/hides them.)
local function chipOn(chip)
    local edges = type(chip) == "table" and rawget(chip, "__qmActive") or nil
    if type(edges) ~= "table" or #edges == 0 then return false end
    for _, e in ipairs(edges) do
        if rawget(e, "__shown") ~= false then return true end
    end
    return false
end

--- QM-108: a widget's rect, read from the anchor AS WRITTEN: for a RIGHT-family
--- anchor x is the RIGHT edge, for LEFT-family it is the left, otherwise the
--- middle (same rule on Y). Page coordinates are top=0, down=negative.
local function rectOf(w)
    local pt, sz = rawget(w, "__pt"), rawget(w, "__size")
    if type(pt) ~= "table" or type(sz) ~= "table" then return nil end
    local rel = pt[2]
    local rsz = type(rel) == "table" and rawget(rel, "__size") or nil
    if type(rsz) ~= "table" then return nil end
    local point = tostring(pt[1] or "")
    local x, y = tonumber(pt[4]) or 0, tonumber(pt[5]) or 0
    local ww, hh = tonumber(sz[1]) or 0, tonumber(sz[2]) or 0
    local l, r
    if point:find("RIGHT") then
        r = rsz[1] + x
        l = r - ww
    elseif point:find("LEFT") then
        l = x
        r = l + ww
    else
        l = rsz[1] / 2 + x - ww / 2
        r = l + ww
    end
    local t, b
    if point:find("BOTTOM") then
        b = y
        t = b + hh
    elseif point:find("TOP") then
        t = y
        b = t - hh
    else
        t = rsz[2] / 2 + y + hh / 2
        b = t - hh
    end
    return { l = l, r = r, t = t, b = b, w = ww, h = hh }
end

--- Every SHOWN 1-device-px-wide, full-height texture whose x is `x` -- the
--- "now" divider, read off the page instead of off the model.
local function dividersAt(frame, x, plotH)
    local list = {}
    local function walk(f)
        for _, kid in ipairs(rawget(f, "__children") or {}) do
            local sz, pt = rawget(kid, "__size"), rawget(kid, "__pt")
            if rawget(kid, "__kind") == "Texture" and rawget(kid, "__shown") ~= false
                and type(sz) == "table" and near(sz[1], 1, 1e-9) and near(sz[2], plotH, 1e-6)
                and type(pt) == "table" and near(pt[4], x, 1e-6) then
                list[#list + 1] = kid
            end
            walk(kid)
        end
    end
    walk(frame)
    return list
end

do
    local ns = world(files)
    local history = { { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }
    ns.db.goldHistory = rows(history, 1)
    ns.db.goldTarget = 520000                  -- 12g + 40 days at 1g/day: ETA 40 days
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local win = _G.FacteurGoldGraph
    local info = GG.Info()
    local line = info.projLine
    -- QM-111: OFF by default, and "off = neither": no domain, no trail, no
    -- sentence, no divider. The target rule is a DIFFERENT switch and still draws.
    check("[20] the ETA switch is off by default and NOTHING is predicted",
        GG.Eta() == false and info.eta == false
        and info.projectionState == "ready" and line == nil
        and info.projDotsShown == 0 and info.projArrowShown == 0
        and info.nowShown == 0 and info.projectionText == nil,
        tostring(info.eta) .. " line=" .. tostring(line ~= nil)
            .. " text=" .. tostring(info.projectionText))
    -- an EXISTING save (other goldGraph keys, no eta) is OFF too, AND the one
    -- migration writes the answer back for this toon -- no re-squash on upgrade.
    local nsOld = world(files)
    nsOld.db.goldHistory = rows(history, 1)
    nsOld.db.goldTarget = 520000
    nsOld.db.goldGraph = { axis = "zero" }
    nsOld.Tabs.Show("gold")
    local oldInfo = nsOld.GoldGraph.Info()
    check("[20] an older save without the key is still OFF (no re-squash on upgrade)",
        nsOld.GoldGraph.Eta() == false and oldInfo.eta == false
        and oldInfo.projExtra == 0 and oldInfo.domainBuckets == oldInfo.bars
        and type(nsOld.db.goldGraph.eta) == "table"
        and nsOld.db.goldGraph.eta[nsOld.GoldGraph.EtaKey()] == false,
        tostring(oldInfo.domainBuckets) .. "/" .. tostring(oldInfo.bars))
    -- OFF is the fixed span: the domain IS the drawn history -- no 7-day floor,
    -- no room for a 40-day ETA. 49 one-hour buckets, `extra` 0. (The selected
    -- range is 7d; this fixture's series only spans 49 hours, so the axis is
    -- the 49 hours it has -- the "range you picked" is not widened at all.)
    local spanSeconds = info.domainBuckets * HOUR      -- this fixture is 1 h a bucket
    out(("[20] off: axis span %d s (%d h), selected range %d s, ETA %d s")
        :format(spanSeconds, spanSeconds / HOUR, 7 * DAY, 40 * DAY))
    check("[20] off: the axis is the selected window, not a widened one (49 of 49 buckets)",
        info.bars == 49 and info.projExtra == 0 and info.domainBuckets == 49
        and info.projCapped == false and near(spanSeconds, 49 * HOUR, 1e-9),
        tostring(info.domainBuckets) .. "/" .. tostring(info.bars))
    -- no trail, no arrow, no "now" divider, and no sentence -- the answer to
    -- "why is nothing drawn" is the switch, not a half-drawn forecast.
    check("[20] off: no trail, no arrowhead, no divider and no sentence",
        line == nil and info.projDotsShown == 0 and info.projArrowShown == 0
        and info.nowShown == 0 and not shown(findText(win, "now"))
        and info.projectionText == nil
        and #shownPixels(win, GG.PROJ_ALPHA) == 0,
        tostring(info.projDotsShown) .. "/" .. tostring(info.projArrowShown))
    -- ...while the TARGET rule, which has its own switch, still draws.
    check("[20] off: the target rule still draws (it is a different switch)",
        info.dashes == GG.TARGET_DASH_COUNT and info.dashShown == GG.TARGET_DASH_COUNT
        and type(info.target) == "number",
        tostring(info.dashes) .. "/" .. tostring(info.dashShown))
    -- the drawn bar geometry: the PRE-QM-099 row -- 49 buckets at a 10 device px
    -- pitch (RowLayout(49) at 1.0), 9 px bars and a 1 px gap, startDev 23.
    local first = _G.FacteurGoldBar1
    check("[20] off: 49 buckets at the pre-QM-099 10 px pitch, 9 px bars, 1 px gap",
        info.bars == 49 and info.projSlot == 10 and first ~= nil
        and near(rawget(first, "__barW"), 9, 1e-9) and near(rawget(first, "__slot"), 10, 1e-9)
        and near((rawget(first, "__pt") or {})[4], 23, 1e-9),
        tostring(info.projSlot) .. " x=" .. tostring((rawget(first or {}, "__pt") or {})[4]))
    -- the chip row: exactly ONE trend/axis control, labelled ETA, shown, no
    -- accent box until it is turned on. The two chips it replaces are GONE.
    local etachip = chipFor(win, "ETA")
    check("[20] off: ONE trend/axis chip labelled ETA, shown, no accent box",
        etachip ~= nil and etachip:IsShown() == true and chipOn(etachip) == false
        and info.etaSwitch == true and GG.ETA_LABEL == "ETA"
        and GG.AXIS_TOGGLE_LABEL == nil and GG.PROJ_LABEL == nil,
        tostring(etachip ~= nil) .. " axis=" .. tostring(info.etaSwitch))
    check("[20] ...and the chips it folded are gone (no PROJ, no AXIS rect)",
        chipFor(win, "PROJ") == nil and chipFor(win, "AXIS") == nil,
        tostring(chipFor(win, "PROJ") ~= nil) .. "/" .. tostring(chipFor(win, "AXIS") ~= nil))
    -- ...and with no target there is nothing to draw or widen, so it hides,
    -- exactly like TARGET: a switch that cannot act must not look like it can.
    local nsNT = world(files)
    nsNT.db.goldHistory = rows(history, 1)
    nsNT.db.goldTarget = nil
    etaOn(nsNT)
    nsNT.Tabs.Show("gold")
    local nt = nsNT.GoldGraph.Info()
    check("[20] with no target the ETA switch hides and the axis is the samples'",
        nt.etaSwitch == false and nt.eta == true
        and nt.domainBuckets == nt.bars and nt.nowShown == 0,
        tostring(nt.etaSwitch) .. " eta=" .. tostring(nt.eta)
            .. " domain=" .. tostring(nt.domainBuckets))
end

-- ============================= [21] QM-089/099: ON -- room for the crossing
-- The fixture is 10g / 11g / 12g over two days, target 20g: 8 days at 1g/day.
-- QM-099's floor buys 168 one-hour buckets and the ETA needs 192, so with PROJ
-- ON the domain is 49 + 192 = 241 slots of 2 px -- and because the domain is
-- EXACTLY the ETA, this block is also acceptance 3: the crossing lands on the
-- target's own y, one half-slot inside the axis' end, with no arrowhead.
--
--   241 slots of 2 span 481 px: startDev = floor((536 - 481)/2) = 27,
--   bar 49's centre = 27 + 48*2 + 0.5 = 123.5,
--   dx = (8d / 1h) * 2 = 384, x1 = 507.5, the axis ends at 27 + 241*2 = 509.
--   ceiling = max(120000, 200000) * 1.02 = 204,000 (the target is carried by the
--   ready fit's domain -- QM-112, no chip involved).
do
    local ns = world(files)
    ns.db.goldHistory = rows({ { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = G20
    ns.db.goldGraph = {}                               -- nothing saved yet; TARGET stays off
    etaOn(ns)                                          -- QM-111: the ONE switch, ON
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local win = _G.FacteurGoldGraph
    local info = GG.Info()
    local line = info.projLine
    local floor, ceiling = info.floor, info.ceiling
    local function handY(v)
        return GG.MIN_BAR_H + (v - floor) / (ceiling - floor) * (GG.PLOT_H - GG.MIN_BAR_H)
    end
    local targetY = handY(G20)
    local rate = ns.Gold.Projection("7d", clock)
    local perHour = (tonumber(rate and rate.ratePerDay) or 0) / 24
    local pxPerCopper = (GG.PLOT_H - GG.MIN_BAR_H) / (ceiling - floor)

    check("[21] on: the domain is the ETA's 192 bars (it is wider than the floor's 168) = 241",
        info.bars == 49 and info.projExtra == 192 and info.domainBuckets == 241
        and info.projectionState == "ready" and info.projCapped == false,
        ("bars=%s extra=%s domain=%s"):format(tostring(info.bars),
            tostring(info.projExtra), tostring(info.domainBuckets)))
    check("[21] on: the segment ENDS at the crossing (x1 = x0 + 384), not on the axis' end",
        line ~= nil and line.clipped == false
        and near(line.x0, 123.5, 1e-9) and near(line.x1, 507.5, 1e-9)
        and not near(line.x1, line.edge, 1e-9),
        line and (tostring(line.x0) .. " -> " .. tostring(line.x1) .. " edge " .. tostring(line.edge)))
    check("[21] on: ...and its slope is the FIT's rate, 1 device px over the whole segment",
        line ~= nil and perHour > 0 and pxPerCopper > 0 and (function()
            local want = perHour * pxPerCopper / info.projSlot     -- px of y per px of x
            local got = (line.y1 - line.y0) / (line.x1 - line.x0)
            return math.abs(got - want) * (line.x1 - line.x0) <= 1
        end)(),
        line and tostring((line.y1 - line.y0) / (line.x1 - line.x0)) .. " vs "
            .. tostring(perHour * pxPerCopper / info.projSlot))
    -- acceptance 3: the old "crossing on the edge" survives as this special case
    -- (domain == ETA): the target's y exactly, unclipped, one slot inside the end.
    check("[21] on: domain == ETA, so it lands on the target's y and a half-slot from the end",
        line ~= nil and math.abs(line.y1 - targetY) <= 0.5
        and near(line.x1, line.edge - 1.5, 1e-9) and line.clipped == false,
        line and (tostring(line.y1) .. " wanted " .. tostring(targetY)
            .. ", " .. tostring(line.edge - line.x1) .. " from the end"))
    check("[21] on: no arrowhead -- nothing is clipped, so nothing points past the edge",
        info.projArrowShown == 0 and info.projDotsShown > 0,
        tostring(info.projArrowShown) .. " dots=" .. tostring(info.projDotsShown))
    check("[21] on: the sentence says the crossing (no '…' -- the line is whole)",
        type(info.projectionText) == "string" and not has(info.projectionText, "…")
        and has(info.projectionText, "to 20g: "),
        tostring(info.projectionText))
    check("[21] on: the chip wears the accent box, from the switch the model carries",
        (function()
            local chip = chipFor(win, "ETA")
            return info.eta == true and chip ~= nil and chip:IsShown() == true
                and chipOn(chip) == true
        end)(), tostring(info.eta))
    -- 241 slots still fit 2 px pitches, so the real bars keep their width and the
    -- row is simply re-centred across the wider domain.
    check("[21] on: the row is re-laid out (49 bars at slot 2, startDev 27), 1 px wide",
        info.projSlot == 2 and (function()
            local first = _G.FacteurGoldBar1
            local pt = first and rawget(first, "__pt")
            return first ~= nil and near(rawget(first, "__barW"), 1, 1e-9)
                and type(pt) == "table" and near(pt[4], 27, 1e-9)
        end)(), tostring(info.projSlot))
end

-- ================================ [22] QM-089: only REAL buckets are bars
-- The acceptance-3 answer: the future buckets have no bar, no dash, no hit
-- frame, and the bars themselves keep the width and the 1 device px gap they had
-- with the switch off.
do
    local history = { { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }
    local function draw(cfg)
        local ns = world(files)
        ns.db.goldHistory = rows(history, 1)
        ns.db.goldTarget = 121000
        if cfg then ns.db.goldGraph = {} end
        if cfg and cfg.eta then etaOn(ns) end          -- QM-111: the expanded domain
        ns.Tabs.Show("gold")
        local hit, slots = 0, {}
        for i = 1, 80 do
            local f = _G["FacteurGoldBar" .. i]
            local on = type(f) == "table" and rawget(f, "__shown") ~= false
            if on then
                hit = hit + 1
                slots[i] = { w = rawget(f, "__barW"), slot = rawget(f, "__slot") }
            end
        end
        return ns.GoldGraph.Info(), hit, slots, _G.FacteurGoldGraph
    end
    local infoOff, hitOff, slotsOff = draw(nil)
    local infoOn, hitOn, slotsOn, winOn = draw({ eta = true })
    -- QM-111: the ONE switch is what moves the row. OFF is the pre-QM-099 row
    -- (10 px pitch, 9 px bars); ON is the wide domain (2 px pitch, 1 px bars).
    -- The invariant that survives both is the 1 DEVICE px gap.
    local gapOK = true
    for i = 1, 49 do
        local a, b = slotsOff[i], slotsOn[i]
        if not a or not b or not near(a.slot - a.w, 1, 1e-9) or not near(b.slot - b.w, 1, 1e-9) then
            gapOK = false
        end
    end
    check("[22] only the 49 real buckets have a hit frame, with the switch on or off",
        hitOff == 49 and hitOn == 49 and infoOn.bars == 49,
        tostring(hitOff) .. "/" .. tostring(hitOn))
    check("[22] no hit frame exists past the history boundary (bucket 50 is not a bar)",
        _G["FacteurGoldBar50"] == nil and _G["FacteurGoldBar52"] == nil,
        tostring(_G["FacteurGoldBar50"]))
    check("[22] the axis switch re-lays the row (10 px pitch off, 2 px on), 1 px gap both",
        gapOK and infoOff.projSlot == 10 and infoOn.projSlot == 2
        and near(slotsOff[1] and slotsOff[1].w or -1, 9, 1e-9)
        and near(slotsOn[1] and slotsOn[1].w or -1, 1, 1e-9),
        tostring(infoOff.projSlot) .. "/" .. tostring(infoOn.projSlot))
    -- ...and the bar row stops at the history boundary: the last real bar's right
    -- edge is left of the divider, and the wide domain is filled with nothing.
    check("[22] ...and the bar row ends at the boundary (bar 49's right edge < the divider)",
        (function()
            local last = _G["FacteurGoldBar49"]
            local pt = last and rawget(last, "__pt")
            local w = last and rawget(last, "__barW")
            return last ~= nil and type(pt) == "table" and type(w) == "number"
                and type(infoOn.nowX) == "number" and (pt[4] + w) <= infoOn.nowX + 1e-9
        end)(), (function()
            local last = _G["FacteurGoldBar49"]
            return tostring(last and rawget(last, "__pt") and rawget(last, "__pt")[4])
                .. "+" .. tostring(last and rawget(last, "__barW")) .. " vs " .. tostring(infoOn.nowX)
        end)())
end

-- ================================== [23] QM-089: the "now" divider, 1 device px
do
    local ns = world(files)
    ns.db.goldHistory = rows({ { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = 121000
    etaOn(ns)                                  -- QM-111: the divider rides the ETA row
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local win = _G.FacteurGoldGraph
    local info = GG.Info()
    -- QM-099: 217 slots of 2 centred on 536: extent 433, startDev = floor(103/2)
    -- = 51, so the boundary between measured and predicted hours is 51 + 49*2 = 149.
    local want = 149
    local divs = dividersAt(win, want, GG.PLOT_H)
    check("[23] the switch on draws ONE divider at the history's end (x 149), full height",
        info.nowShown == 1 and #divs == 1 and near(info.nowX, want, 1e-9),
        tostring(info.nowShown) .. " x=" .. tostring(info.nowX) .. " found=" .. tostring(#divs))
    check("[23] ...in the skin's divider step, one DEVICE pixel wide",
        (function()
            local d = divs[1]
            local sz, vc = d and rawget(d, "__size"), d and rawget(d, "__vc")
            return d ~= nil and type(sz) == "table" and near(sz[1], 1, 1e-9)
                and type(vc) == "table" and tonumber(vc[4]) ~= nil
                and vc[4] > 0 and vc[4] <= 0.2        -- the divider step, not full ink
        end)(), "divider ink")
    local nowFS = findText(win, "now")
    check("[23] ...and ONE 'now' label at its foot, only while the switch is on",
        shown(nowFS) and (function()
            local pt = nowFS and rawget(nowFS, "__pt")
            return type(pt) == "table" and near(pt[4], want + 2, 1e-9) and near(pt[5], 0, 1e-9)
        end)(), shown(nowFS) and tostring((rawget(nowFS, "__pt") or {})[4]) or "hidden")
end

-- ======================= [24] QM-089/099/QM-112: the y-axis contains the target
-- 10g / 11g / 12g over six hours rising 1g/3h, target 45g: nearly 4x the data
-- maximum, so QM-048's 2x pin applies with the ETA trend OFF: the ceiling stops
-- at the data and the line sits on the plot's top edge with the header note.
-- With ETA ON the ready fit's domain must carry the target for THIS draw, and
-- QM-112 stores NO key for it (the old TARGET chip and its save are gone).
-- QM-099 leaves this rule alone: the 7-day floor widens X only ("one geometry"
-- is about the crossing, not the scale).
--
--   7 drawn buckets + 168 = 175 slots of 3 px: startDev = floor((536 - 524)/2)
--   = 6; ceiling = 45g * 1.02 = 459,000, floor = 11g 40s * 0.98 = 111,720.
do
    local history = { { -6 * HOUR, 114000 }, { -3 * HOUR, 117000 }, { 0, 120000 } }
    local target = 450000                       -- 45g: nearly 4x the 12g data maximum
    local function draw(cfg)
        local ns = world(files)
        ns.db.goldHistory = rows(history, 1)
        ns.db.goldTarget = target
        if cfg then ns.db.goldGraph = {} end
        if cfg and cfg.eta then etaOn(ns) end
        ns.Tabs.Show("gold")
        return ns, ns.GoldGraph.Info()
    end
    local nsOff, off = draw(nil)
    local nsOn, on = draw({ eta = true })
    check("[24] off (ETA off): the target is pinned to the plot's top and the ceiling is the data's",
        off.targetPinned == true and off.targetOffChart == true
        and near(off.ceiling, 120000 * 1.02, 1e-6) and near(off.floor, 114000 * 0.98, 1e-6)
        and near(off.targetY, nsOff.GoldGraph.PLOT_H, 1e-9),
        tostring(off.ceiling) .. " targetY=" .. tostring(off.targetY)
            .. " of " .. tostring(nsOff.GoldGraph.PLOT_H))
    check("[24] on: the ceiling carries the target -- max(hi, target) * (1 + AXIS_PAD) = 459,000",
        near(on.ceiling, target * 1.02, 1e-6) and near(on.floor, 114000 * 0.98, 1e-6)
        and on.targetPinned == false and on.targetOffChart == false,
        tostring(on.ceiling) .. "/" .. tostring(on.floor))
    check("[24] on: the carry stores NO key (there is no switch left to save)",
        (nsOn.db.goldGraph or {}).showTargetScale == nil
        and on.showTarget == nil and on.targetSwitch == nil
        and nsOn.GoldGraph.ShowTarget == nil,
        tostring((nsOn.db.goldGraph or {}).showTargetScale))
    check("[24] on: the 10g marks and their step recompute from the new ceiling (200g / 300g / 400g)",
        on.axisStep == nsOn.GoldGraph.GOLD_STEP and on.axisShown == 3
        and on.axisStep ~= off.axisStep,
        tostring(on.axisStep) .. " marks=" .. tostring(on.axisShown) .. "/" .. tostring(off.axisShown))
    check("[24] on: the line ends on that target's y, inside the plot (not on the top edge)",
        on.projLine ~= nil and on.projLine.clipped == false
        and on.projLine.y1 < nsOn.GoldGraph.PLOT_H
        and math.abs(on.projLine.y1 - on.targetY) <= 0.5,
        on.projLine and tostring(on.projLine.y1) .. " of " .. tostring(nsOn.GoldGraph.PLOT_H))
end

-- ============================================ [25] QM-089: the 4x cap holds
-- 400 days of ETA on a selected 7d range: 4x the range is 28 days, so the axis
-- stops there, the line falls back to the clip + arrowhead, and the sentence
-- says WHY the dash is there.
do
    local ns = world(files)
    ns.db.goldHistory = rows({ { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = 4120000                  -- 400 days at 1g/day from 12g
    etaOn(ns)                                   -- QM-111: the cap is an ETA-on case
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local info = GG.Info()
    local line = info.projLine
    check("[25] a 400-day ETA is CAPPED at 4x the 7d range: 49 + 504 = 553 buckets",
        info.projectionState == "ready" and info.projCapped == true
        and info.projExtra == 504 and info.domainBuckets == 553,
        tostring(info.projExtra) .. "/" .. tostring(info.domainBuckets))
    check("[25] ...the cap is named in the sentence as 28d", info.projCapText == "28d",
        tostring(info.projCapText))
    check("[25] ...the line is clipped at the edge again, with the arrowhead",
        line ~= nil and line.clipped == true and near(line.x1, GG.PLOT_W - 1, 1e-9)
        and info.projArrowShown == 5,
        line and (tostring(line.x1) .. " arrow=" .. tostring(info.projArrowShown)))
    check("[25] ...and the sentence ends the ETA with '… (runs past 28d)'",
        has(info.projectionText, "… (runs past 28d)"), tostring(info.projectionText))
    check("[25] ...while the divider still marks where the measurements stop",
        info.nowShown == 1, tostring(info.nowShown))
end

-- ================== [26] QM-089: a refusal is still a refusal, switch or not
do
    local ns = world(files)
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local win = _G.FacteurGoldGraph
    local cases = {
        { name = "insufficient", target = G20, history = { { -2 * DAY, G10 }, { 0, G12 } } },
        { name = "flat", target = G20, history = { { -2 * DAY, G10 }, { -1 * DAY, G10 }, { 0, G10 } } },
        { name = "falling", target = G20, history = { { -2 * DAY, G12 }, { -1 * DAY, G11 }, { 0, G10 } } },
        { name = "reached", target = G20, history = { { -2 * DAY, 240000 }, { -1 * DAY, 245000 }, { 0, 250000 } } },
    }
    for _, case in ipairs(cases) do
        ns.db.goldHistory = rows(case.history, 1)
        ns.db.goldTarget = case.target
        ns.db.goldGraph = nil
        etaOn(ns)                                          -- ON, and it must not help
        GG.SetRange("all")
        GG.Draw()
        local info = GG.Info()
        -- the axis' own bucket count for the same history, switch off
        ns.db.goldGraph = nil
        GG.Draw()
        local plain = GG.Info()
        ns.db.goldGraph = nil
        etaOn(ns)
        check(("[26] %s: neither switch expands the axis and nothing draws a line"):format(case.name),
            info.projectionState == case.name and info.domainBuckets == plain.domainBuckets
            and info.projExtra == 0 and info.projLine == nil and info.projDotsShown == 0
            and info.projArrowShown == 0 and info.nowShown == 0
            and #shownPixels(win, GG.PROJ_ALPHA) == 0,
            ("%s domain=%s/%s dots=%s"):format(tostring(info.projectionState),
                tostring(info.domainBuckets), tostring(plain.domainBuckets),
                tostring(info.projDotsShown)))
    end
    ns.db.goldGraph = nil
end

-- ============ [27] QM-111: the ETA switch is saved per character, and a redraw
-- is free. The ladder this block pins, on a 49-bar window with an 8-day ETA:
--   off   49 buckets (the fixed span -- the default)
--   on    241 (QM-099's 7-day floor AND room for the 8-day crossing)
--   off   49 again (a toggle, not a one-way door).
do
    local history = { { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }
    local ns = world(files)
    ns.db.goldHistory = rows(history, 1)
    ns.db.goldTarget = G20
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local win = _G.FacteurGoldGraph
    local before = countTextures(win)
    local offBuckets = GG.Info().domainBuckets
    check("[27] off by default: the fixed span (49 buckets for a 49-bar window)",
        offBuckets == 49 and GG.Eta() == false and ns.db.goldGraph == nil,
        tostring(offBuckets))
    local etachip = chipFor(win, "ETA")
    local clicked, err = press(etachip)
    local on = GG.Info()
    check("[27] clicking ETA stores the choice for THIS toon and draws the trend (241)",
        clicked == true and type(ns.db.goldGraph) == "table"
        and type(ns.db.goldGraph.eta) == "table"
        and ns.db.goldGraph.eta[GG.EtaKey()] == true
        and GG.Eta() == true and on.eta == true
        and on.domainBuckets == offBuckets + 192 and on.nowShown == 1,
        tostring(err) .. " domain=" .. tostring(on.domainBuckets) .. "/" .. tostring(offBuckets))
    check("[27] ...without creating a single texture (the divider came from the pool)",
        countTextures(win) == before,
        tostring(countTextures(win)) .. "/" .. tostring(before))
    -- pressing it again is a toggle, not a one-way door
    press(etachip)
    check("[27] pressing ETA again puts the axis back where it started (49)",
        GG.Eta() == false and GG.Info().domainBuckets == offBuckets
        and ns.db.goldGraph.eta[GG.EtaKey()] == false,
        tostring(GG.Info().domainBuckets))
    -- the /reload: a fresh load reads the saved db and the first draw follows it
    local ns3 = world(files)
    ns3.db.goldGraph = {}                          -- FacteurDB after the reload
    etaOn(ns3)
    ns3.db.goldHistory = rows(history, 1)
    ns3.db.goldTarget = G20
    ns3.Tabs.Show("gold")
    local i3 = ns3.GoldGraph.Info()
    check("[27] ...and survives a /reload: the saved book drives the first draw",
        ns3.GoldGraph.Eta() == true
        and i3.domainBuckets == 241 and i3.nowShown == 1
        and i3.etaSwitch == true and i3.eta == true
        and chipOn(chipFor(_G.FacteurGoldGraph, "ETA")) == true,
        tostring(i3.domainBuckets) .. " now=" .. tostring(i3.nowShown))
end

-- =========== [28] QM-099/QM-108/QM-112: a 2-day ETA on a 7-day axis ends at the crossing
-- The plainest page there is with the trend switched ON: target 14g (2 days at
-- 1g/day from 12g). The floor alone widens the axis to 217 buckets, the ready
-- fit carries the ceiling (QM-112 -- no chip involved), and the segment must
-- stop at the 2-day crossing -- 48 bars * 2 px = 96 px right of x0 -- with the
-- FIT's slope, not at the axis' end (485) and not at QM-089's old PLOT_W - PAD.
--
--   ceiling = 14g * 1.02 = 142,800 (the ready fit's carry); floor 98,000;
--   266 px over 44,800 copper.
--   y0 (12g) = 2 + 22,000 * 266/44,800 = 132.625
--   y1 (14g) = 2 + 42,000 * 266/44,800 = 251.375   -> rise 118.75 over 96 px
--   the fit's rate: 10,000 c/day = 416.67 c/h * 266/44,800 per c = 2.474 c/bar
--   / 2 px a bar = 1.23698 px of y per px of x (the same 118.75/96).
do
    local ns = world(files)
    ns.db.goldHistory = rows({ { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }, 1)
    ns.db.goldTarget = 140000                   -- 2 days at 1g/day
    etaOn(ns)                                   -- QM-111: ETA on; the 2-day fit is inside the floor
    ns.Tabs.Show("gold")                        -- the 7-day floor widens X
    local GG = ns.GoldGraph
    local info = GG.Info()
    local line = info.projLine
    local floor, ceiling = info.floor, info.ceiling
    local rate = ns.Gold.Projection("7d", clock)
    local perHour = (tonumber(rate and rate.ratePerDay) or 0) / 24
    local pxPerCopper = (GG.PLOT_H - GG.MIN_BAR_H) / (ceiling - floor)
    local wantSlope = perHour * pxPerCopper / info.projSlot

    check("[28] ON, 2-day ETA: the 7-day floor still makes 217 buckets (49 + 168)",
        info.eta == true and info.bars == 49 and info.projExtra == 168
        and info.domainBuckets == 217,
        ("%s/%s/%s"):format(tostring(info.bars), tostring(info.projExtra),
            tostring(info.domainBuckets)))
    check("[28] the segment ends at the 2-day crossing (x 243.5), not the axis' end or the frame",
        line ~= nil and line.clipped == false and near(line.x0, 147.5, 1e-9)
        and near(line.x1, 243.5, 1e-9) and not near(line.x1, 485, 1e-9)
        and not near(line.x1, GG.PLOT_W - 10, 1e-9),
        line and (tostring(line.x0) .. " -> " .. tostring(line.x1))
            .. " edge=" .. tostring(line and line.edge))
    -- QM-114 re-pin: 251.375 was this fixture's target y at the OLD plot height
    -- (target at 0.9375 of the span: 2 + 0.9375 * (PLOT_H - 2)). The plot now
    -- gives the foot band's footnote row back, so the number moves with PLOT_H --
    -- the RULE did not: the segment ends on the very y the target rule is drawn at
    -- (GoldGraph.TargetY, the one resolver DrawTarget uses) and on the hand
    -- formula, both read at the live PLOT_H.
    local targetY = GG.TargetY(140000, floor, ceiling, GG.PLOT_H, GG.MIN_BAR_H, false)
    local handTargetY = GG.MIN_BAR_H + (140000 - floor) / (ceiling - floor) * (GG.PLOT_H - GG.MIN_BAR_H)
    check("[28] ...ending on the target's own y (the target rule's y at the live PLOT_H), unclipped",
        line ~= nil and tonumber(targetY) ~= nil and near(line.y1, targetY, 1e-6)
        and near(line.y1, handTargetY, 1e-6)
        and near(line.y1, 2 + 0.9375 * (GG.PLOT_H - 2), 1e-6) and line.clipped == false,
        line and ("y1 " .. tostring(line.y1) .. " target " .. tostring(targetY)
            .. " hand " .. tostring(handTargetY) .. " PLOT_H " .. tostring(GG.PLOT_H)))
    check("[28] ...with the FIT's slope, 1 device px of tolerance over the whole segment",
        line ~= nil and wantSlope > 0 and (function()
            local got = (line.y1 - line.y0) / (line.x1 - line.x0)
            return math.abs(got - wantSlope) * (line.x1 - line.x0) <= 1
        end)(),
        line and tostring((line.y1 - line.y0) / (line.x1 - line.x0))
            .. " vs " .. tostring(wantSlope))
end

-- =========== [29] QM-099: `ProjectionDomain`'s extra on every range (pure)
-- The card's acceptance 1, read off the pure function: the floor is in BARS
-- (ceil(7d / perBar)), the switch only adds room past it, the cap never cuts
-- into it, and the cap still bites (clipped = true + a capText sentence) when
-- the fit is absurd.
--
--   the build has THREE ranges (Gold.RANGE_ORDER = 7d / 30d / all); the card's
--   "24h" is not one of them. The 1-day case below is the closest range a chart
--   can ask for and it is pinned too: 4 x 1d is only 4 days, so the cap has to
--   stretch to base + 7d = 8 days for the floor to fit -- that IS the "always"
--   decision, written as a number instead of prose.
do
    local ns = world(files)
    local GG = ns.GoldGraph
    local cases = {
        -- label, history, perBar, eta, span, useEta, extra, capped, capText
        { "7d, 2d ETA, switch off", 49, HOUR, 2 * DAY, 7 * DAY, false, 168, false, nil },
        { "7d, 2d ETA, switch on", 49, HOUR, 2 * DAY, 7 * DAY, true, 168, false, nil },
        { "7d, 8d ETA, switch off", 49, HOUR, 8 * DAY, 7 * DAY, false, 168, false, nil },
        { "7d, 8d ETA, switch on", 49, HOUR, 8 * DAY, 7 * DAY, true, 192, false, nil },
        { "7d, 400d ETA, switch on", 49, HOUR, 400 * DAY, 7 * DAY, true, 504, true, "28d" },
        { "30d, 2h bars, switch off", 84, 2 * HOUR, 2 * DAY, 30 * DAY, false, 84, false, nil },
        { "all, 2h bars, switch off", 84, 2 * HOUR, 2 * DAY, nil, false, 84, false, nil },
        { "1d range, switch off", 24, HOUR, 2 * DAY, DAY, false, 168, false, nil },
    }
    for _, c in ipairs(cases) do
        local label, history, perBar, eta, span, useEta, want, capped, capText =
            c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9]
        local d = GG.ProjectionDomain(history, perBar, eta, span, useEta)
        local ahead = math.ceil(GG.PROJ_MIN_AHEAD / perBar)
        check(("[29] %s: extra %d (floor %d), capped=%s%s"):format(label, want, ahead,
                tostring(capped), capText and (" capText " .. capText) or ""),
            d ~= nil and d.extra == want and d.extra >= ahead and d.ahead == ahead
            and d.buckets == history + want and d.capped == capped
            and (not capped or d.capText == capText),
            d and ("extra=%s ahead=%s buckets=%s capped=%s capText=%s"):format(
                tostring(d.extra), tostring(d.ahead), tostring(d.buckets),
                tostring(d.capped), tostring(d.capText)))
    end
    -- the floor is the constant the sentence-behaviour reads; it is 7 days
    check("[29] the floor itself is 7 days, exported for the suite and /fac debug",
        GG.PROJ_MIN_AHEAD == 7 * DAY, tostring(GG.PROJ_MIN_AHEAD))
end

-- ================== [30] QM-111: the ONE ETA switch -- ON, two toons, layout
do
    local history = { { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }

    -- acceptance 2: ON draws the trail AND makes room for the fit's own crossing.
    local ns = world(files)
    ns.db.goldHistory = rows(history, 1)
    ns.db.goldTarget = G20                     -- 8 days at 1g/day
    etaOn(ns)
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local info = GG.Info()
    local proj = ns.Gold.Projection("7d", clock)
    local etaBars = math.ceil((tonumber(proj and proj.etaSeconds) or 0) / HOUR)
    local spanSeconds = info.domainBuckets * HOUR
    out(("[30] on: %d buckets = %d h span, eta %d h (%d bars), crossing x1=%s edge=%s")
        :format(info.domainBuckets, spanSeconds / HOUR, etaBars, etaBars,
            tostring(info.projLine and info.projLine.x1),
            tostring(info.projLine and info.projLine.edge)))
    check("[30] on: span >= eta + the history's own bars, and the crossing is INSIDE the plot",
        info.bars == 49 and info.projExtra == etaBars
        and spanSeconds >= (etaBars + 49) * HOUR - 1e-9
        and info.projLine ~= nil and info.projLine.clipped == false
        and info.projLine.x1 > 0 and info.projLine.x1 <= GG.PLOT_W - 1,
        tostring(info.domainBuckets) .. "/" .. tostring(etaBars))
    -- ...and ONE model fact drives both halves: the flag is on, so the domain was
    -- built AND the trail/divider/sentence were drawn. (Block [20] owns the OFF
    -- side: same flag, no domain, nothing drawn.)
    check("[30] one flag, both behaviours: eta on => domain built AND the trail drawn",
        info.eta == true and info.projExtra == etaBars
        and info.projDotsShown > 0 and info.nowShown == 1
        and type(info.projectionText) == "string",
        ("eta=%s extra=%s dots=%s now=%s"):format(tostring(info.eta),
            tostring(info.projExtra), tostring(info.projDotsShown), tostring(info.nowShown)))
    -- and every dot is inside the plot box.
    local outside = 0
    for _, tex in ipairs(shownPixels(_G.FacteurGoldGraph, GG.PROJ_ALPHA)) do
        local pt = rawget(tex, "__pt") or {}
        local px, py = tonumber(pt[4]), tonumber(pt[5])
        if not px or not py or px < 0 or px > GG.PLOT_W - 1
            or py < 0 or py > GG.PLOT_H - 1 then
            outside = outside + 1
        end
    end
    check("[30] on: no projection dot is drawn outside the plot", outside == 0,
        tostring(outside) .. " outside")

    -- acceptance 3/4: per character -- two toons, two values, ONE saved book.
    local p = world(files)
    p.db.goldHistory = rows(history, 1)
    p.db.goldTarget = G20
    p.Tabs.Show("gold")
    local PG = p.GoldGraph
    local keyA = PG.EtaKey()
    PG.SetEta(true)
    local savedA = PG.Eta()
    override("UnitName", function(unit)
        if unit == "player" then return "Amelia" end
        return nil
    end)
    local keyB = PG.EtaKey()
    local readB = PG.Eta()
    check("[30] per character: Brinwen on, Amelia off (the second toon inherits nothing)",
        keyA == "brinwen" and keyB == "amelia" and savedA == true and readB == false,
        tostring(keyA) .. "/" .. tostring(keyB) .. " readA=" .. tostring(savedA)
            .. " readB=" .. tostring(readB))
    local book = p.db.goldGraph and p.db.goldGraph.eta or {}
    PG.SetEta(true)                            -- Amelia's own choice, now written
    check("[30] ...and two toons live in ONE book (Brinwen true, Amelia true)",
        book.brinwen == true and book.amelia == true and PG.Eta() == true,
        tostring(book.brinwen) .. "/" .. tostring(book.amelia))
    override("UnitName", function(unit)
        if unit == "player" then return "Brinwen", "Stonecursed" end
        return nil
    end)
    -- a toggle re-lays in place -- same window, same draw path.
    local beforeDraws = PG.Info().draws
    local chip = chipFor(_G.FacteurGoldGraph, "ETA")
    press(chip)
    local after = PG.Info()
    check("[30] toggling re-lays immediately (one more draw, new domain, no reopen)",
        after.draws == beforeDraws + 1 and after.domainBuckets == 49
        and after.eta == false and PG.Eta() == false,
        tostring(beforeDraws) .. "->" .. tostring(after.draws)
            .. " domain=" .. tostring(after.domainBuckets))

    -- the settings page's switch: the same key, relabelled, and it repaints itself
    local sw = _G.FacteurExtendAxisToggle
    check("[30] settings GOLD has the switch, labelled, with its hint",
        type(sw) == "table" and sw.label ~= nil
        and sw.label:GetText() == "Draw the trend and extend the chart to the projected date"
        and (function()
            local hit = findText(_G.FacteurSettings or {}, "off: the chart keeps the range you picked")
            return hit ~= nil
        end)(),
        tostring(sw and sw.label and sw.label:GetText()))
    local clicked, err = press(sw)
    check("[30] ...and clicking it writes the SAME per-character key and repaints the box",
        clicked == true and PG.Eta() == true
        and p.db.goldGraph.eta[PG.EtaKey()] == true
        and (rawget(sw.fill, "__shown") ~= false),
        tostring(err))
    press(sw)
    check("[30] ...and clicking it again clears it", PG.Eta() == false
        and rawget(sw.fill, "__shown") == false, tostring(PG.Eta()))

    -- the relabelled row is LONGER than QM-108's (52 glyphs vs 37): its ink must
    -- not run off the 618-wide page at the player's scales, so it wraps inside
    -- the gold column and the row grows by the lines it really takes.
    for _, scale in ipairs({ 1.0, 0.7 }) do
        local w = world(files, nil, { scale = scale })
        w.Settings:Open()
        local lsw = _G.FacteurExtendAxisToggle
        local lbl = lsw and lsw.label or nil
        local bow = lbl and tonumber(lbl:GetWidth()) or 0
        local right = 330 + 16 + 8 + bow
        local wantLines = (scale < 0.9) and 2 or 1
        check((("[30] @%s: the settings label wraps inside the page (box %.1f, right %.1f <= 618)")
            :format(scale, bow, right)),
            lbl ~= nil and bow > 0 and right <= w.GoldGraph.W - 10
            and lsw.rowH == (wantLines == 2 and (2 * w.Skin.TextBox(lbl, w.Skin.PX.body) + 4) or 20),
            ("box=%.1f right=%.1f rowH=%s"):format(bow, right, tostring(lsw and lsw.rowH)))
    end

    -- the chip's own sentence (the card's tooltip line)
    local etachip = chipFor(_G.FacteurGoldGraph, "ETA")
    local said = false
    if etachip and etachip.__scripts and etachip.__scripts.OnEnter then
        tipLines = {}
        pcall(etachip.__scripts.OnEnter, etachip)
        for _, l in ipairs(tipLines) do
            if type(l) == "string" and l:find("draw the trend and extend the chart to the date the target is projected to be met", 1, true) then
                said = true
            end
        end
    end
    check("[30] the ETA chip's tooltip states both halves of the behaviour", said, "no tooltip line")

    -- acceptance 1/6: the chip row, measured at uiScale 1.0 and 0.7 -- exactly
    -- ONE trend/axis control (ETA), no PROJ, no AXIS and no TARGET, no overlap.
    for _, scale in ipairs({ 1.0, 0.7 }) do
        local w = world(files, nil, { scale = scale })
        w.db.goldHistory = rows(history, 1)
        w.db.goldTarget = G20
        w.Tabs.Show("gold")
        local win = _G.FacteurGoldGraph
        local labels = { "ETA", "MIN", "0", "7d", "30d", "all" }
        local rects, complete = {}, true
        for _, label in ipairs(labels) do
            local c = chipFor(win, label)
            rects[label] = c and rectOf(c)
            if not rects[label] then complete = false end
        end
        local overlaps = {}
        for i = 1, #labels do
            for j = i + 1, #labels do
                local a, b = rects[labels[i]], rects[labels[j]]
                if a and b and a.r > b.l + 1e-9 and b.r > a.l + 1e-9 then
                    overlaps[#overlaps + 1] = labels[i] .. "/" .. labels[j]
                end
            end
        end
        -- count the labelled chips on the page: the six above, nothing else.
        local chipCount = 0
        for _, kid in ipairs(rawget(win, "__children") or {}) do
            if rawget(kid, "__kind") == "Button" and kid.label
                and type(kid.label:GetText()) == "string" and kid.label:GetText() ~= "" then
                chipCount = chipCount + 1
            end
        end
        check((("[30] @%s: ONE trend/axis chip (ETA) left of MIN, no chip row overlaps")
            :format(scale)),
            complete and #overlaps == 0 and chipCount == #labels
            and chipFor(win, "PROJ") == nil and chipFor(win, "AXIS") == nil
            and chipFor(win, "TARGET") == nil
            and near(rects["MIN"].l - rects["ETA"].r, w.GoldGraph.CHIP_GAP, 1e-9)
            and rects["ETA"].l >= 0,
            table.concat(overlaps, ",") .. ((" chips=%d ETA %.1f..%.1f MIN %.1f..%.1f @%s")
                :format(chipCount,
                        rects["ETA"] and rects["ETA"].l or -1,
                        rects["ETA"] and rects["ETA"].r or -1,
                        rects["MIN"] and rects["MIN"].l or -1,
                        rects["MIN"] and rects["MIN"].r or -1, scale)))
        out(("[30] @%s chip row: ETA %.1f..%.1f MIN %.1f..%.1f 0 %.1f..%.1f")
            :format(scale, rects["ETA"].l, rects["ETA"].r,
                rects["MIN"].l, rects["MIN"].r, rects["0"].l, rects["0"].r))

        -- the "off chart" note is anchored to the cluster's LEFT edge (the ETA
        -- chip now), and its width comes from the room left of it; the longest
        -- note this rule writes must still land on the page at this scale.
        local pinned = world(files, nil, { scale = scale })
        pinned.db.goldHistory = rows(history, 1)
        pinned.db.goldTarget = 900000             -- 90g > 2 x the 12g max: pinned
        pinned.Tabs.Show("gold")
        local pwin = _G.FacteurGoldGraph
        local pchip = chipFor(pwin, "ETA")
        local prect = pchip and rectOf(pchip)
        local note = findText(pwin, "off chart")
        local nw = note and tonumber(note:GetStringWidth()) or 0
        local margin = prect and (prect.l - w.GoldGraph.CHIP_GAP - nw) or -1
        check((("[30] @%s: the 'off chart' note still fits left of the ETA chip (margin %.1f)")
            :format(scale, margin)),
            note ~= nil and shown(note) and nw > 0 and margin >= 0,
            ("note=%s width=%.1f margin=%.1f"):format(tostring(note ~= nil), nw, margin))
    end
end

-- ============= [31] QM-110: the y-axis gutter labels never leave the page, at any scale
-- The labels are page children living LEFT of the plot (right edge = plot left
-- minus AXIS_GUTTER); they used to wear a literal 60-wide box, which is 4 units
-- from the page's left edge and clamps nothing. Now ONE width -- the widest ink
-- of what the axis is showing, clamped to the room left of the plot -- is worn by
-- every mark label AND both end labels, recomputed on every draw.
do
    local history = { { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }
    -- a short bottom end ("9g") under a wide top end ("1,2xxg") and wide marks:
    -- the min label's own ink is far narrower than the box it has to wear.
    local wide = { { -48 * HOUR, G10 }, { -24 * HOUR, 5000000 }, { 0, 12000000 } }
    -- "1,020,000g" is ten characters: at uiScale 0.5 the face is 14 UI units, so
    -- the ink is ~77 wide, past the 64-unit room -- the CLAMP is what holds it.
    -- (10g .. 1,000,000g: the marks walk up to ~200,000g steps, 4-5 of them.)
    local huge = { { -48 * HOUR, G10 }, { -24 * HOUR, 5000000000 }, { 0, 10000000000 } }

    local function build(scale, ext, hist, target)
        local ns = world(files, nil, { scale = scale })
        ns.db.goldHistory = rows(hist, 1)
        ns.db.goldTarget = target
        ns.GoldGraph.SetEta(ext)
        ns.Tabs.Show("gold")
        return ns, _G.FacteurGoldGraph
    end

    --- Every SHOWN gutter label on the page, found by the names QM-110 gave them:
    --- the axis pool, the top end, the bottom end.
    local function gutterLabels(win)
        local list = {}
        for _, t in ipairs(texts(win)) do
            local name = rawget(t.fs, "__name")
            if type(name) == "string" and shown(t.fs) and type(t.text) == "string" and t.text ~= ""
                and (name:match("^FacteurGoldAxisLabel%d+$") or name == "FacteurGoldMaxLabel"
                    or name == "FacteurGoldMinLabel") then
                list[#list + 1] = { name = name, fs = t.fs, text = t.text,
                    ink = tonumber(t.fs:GetStringWidth()) or 0 }
            end
        end
        return list
    end

    --- A label's box from the anchor AS WRITTEN (point, relative point, offset)
    --- and its explicit width; no explicit width = the auto box = its own ink.
    local function boxOf(fs)
        local pt = rawget(fs, "__pt")
        if type(pt) ~= "table" then return nil end
        local plot = pt[2]
        local ppt = type(plot) == "table" and rawget(plot, "__pt") or nil
        local psz = type(plot) == "table" and rawget(plot, "__size") or nil
        if type(ppt) ~= "table" or type(psz) ~= "table" then return nil end
        local base = tostring(pt[3]):find("RIGHT", 1, true) and (ppt[4] + psz[1]) or ppt[4]
        local x = base + (tonumber(pt[4]) or 0)
        local w = rawget(fs, "__w")
        local ww = tonumber(w) or tonumber(fs:GetStringWidth()) or 0
        local l, r
        if tostring(pt[1]):find("RIGHT", 1, true) then r = x; l = x - ww else l = x; r = x + ww end
        return { l = l, r = r, w = w, ww = ww, point = tostring(pt[1]), rel = tostring(pt[3]),
            plotLeft = ppt[4] }
    end

    --- The three gutter rules on one built page; `tag` names the case.
    local function gutterChecks(tag, GG, win, expectClamp, minLabels)
        local labels = gutterLabels(win)
        local inks = {}
        for _, l in ipairs(labels) do inks[#inks + 1] = l.ink end
        local want = GG.AxisBoxWidth(inks)
        local room = GG.PLOT_L - GG.AXIS_GUTTER
        local marks = 0
        for _, l in ipairs(labels) do if l.name:find("AxisLabel", 1, true) then marks = marks + 1 end end
        local badEdge, badWidth, badInk = {}, {}, {}
        local seen = {}
        for _, l in ipairs(labels) do
            local b = boxOf(l.fs)
            if not b then
                badEdge[#badEdge + 1] = l.name .. " no box"
            else
                seen[#seen + 1] = ("%s '%s' %.2f..%.2f w=%s ink=%.2f"):format(l.name, l.text, b.l, b.r,
                    tostring(b.w), l.ink)
                if not near(b.r, b.plotLeft - GG.AXIS_GUTTER, 1e-6) or b.l < -1e-9 then
                    badEdge[#badEdge + 1] = ("%s '%s' %s/%s right %.2f (want %.2f) left %.2f (page 0)")
                        :format(l.name, l.text, b.point, b.rel, b.r, b.plotLeft - GG.AXIS_GUTTER, b.l)
                end
                if type(b.w) ~= "number" or not near(b.w, want, 1e-6) then
                    badWidth[#badWidth + 1] = ("%s '%s' width %s (want measured %.2f)")
                        :format(l.name, l.text, tostring(b.w), want)
                end
                local holds = type(b.w) == "number" and b.w >= l.ink - 1e-6
                if expectClamp then holds = type(b.w) == "number" and near(b.w, room, 1e-6) end
                if not holds then
                    badInk[#badInk + 1] = ("%s '%s' width %s vs ink %.2f"):format(l.name, l.text,
                        tostring(b.w), l.ink)
                end
            end
        end
        local widest = 1
        for _, l in ipairs(labels) do if l.ink > widest then widest = l.ink end end
        out(("%s gutter: %d labels (%d marks), widest ink %.2f -> box %.2f (room %d)")
            :format(tag, #labels, marks, widest, want, room))
        for _, s in ipairs(seen) do out("    " .. s) end
        local enough = #labels >= (minLabels or 3) and (marks >= 1 or (minLabels or 3) <= 2)
        check(tag .. ": every gutter label ends at plotLeft - AXIS_GUTTER and starts on the page",
            enough and #badEdge == 0, enough and table.concat(badEdge, " | ") or ("only " .. #labels .. " labels"))
        check(tag .. ": every gutter label wears the ONE measured width (AxisBoxWidth of the shown ink)",
            enough and #badWidth == 0, enough and table.concat(badWidth, " | ") or ("only " .. #labels .. " labels"))
        check(tag .. (expectClamp and ": the box is clamped to the room (64) and still on the page"
                or ": every gutter label's box holds its own string (width >= ink)"),
            enough and #badInk == 0, enough and table.concat(badInk, " | ") or ("only " .. #labels .. " labels"))
        return labels, want
    end

    -- the pure clamp, and the room being the page's own left inset (one derivation)
    local ns0 = world(files)
    local GG0 = ns0.GoldGraph
    check("[31] AxisBoxWidth: clamps to 64, floors an empty axis at 1, keeps a short ink as measured",
        GG0.AxisBoxWidth({ 200 }) == 64 and GG0.AxisBoxWidth({}) == 1
        and GG0.AxisBoxWidth({ 15.4 }) == 15.4 and GG0.AxisBoxWidth({ 3, 22, 9 }) == 22
        and GG0.AxisBoxWidth({ "x", 12 }) == 12,
        tostring(GG0.AxisBoxWidth({ 200 })) .. "/" .. tostring(GG0.AxisBoxWidth({}))
            .. "/" .. tostring(GG0.AxisBoxWidth({ 15.4 })))
    check("[31] the clamp's room is the page's left inset minus the gutter: 64 == PLOT_L - 6",
        GG0.PLOT_L == 70 and GG0.AXIS_GUTTER == 6 and GG0.PLOT_L - GG0.AXIS_GUTTER == 64
        and GG0.AxisBoxWidth({ 1000 }) == GG0.PLOT_L - GG0.AXIS_GUTTER,
        tostring(GG0.PLOT_L) .. "/" .. tostring(GG0.AXIS_GUTTER))

    -- the four cases: uiScale 1.0 / 0.7, AXIS off / on
    local pins = {}
    for _, scale in ipairs({ 1.0, 0.7 }) do
        for _, ext in ipairs({ false, true }) do
            local ns, win = build(scale, ext, history, G20)
            local GG = ns.GoldGraph
            local tag = ("[31] @%s ext=%s"):format(tostring(scale), ext and "on" or "off")
            local labels = gutterChecks(tag, GG, win, false)
            local info = GG.Info()
            local plotFS
            for _, l in ipairs(labels) do
                local pt = rawget(l.fs, "__pt")
                if pt and not plotFS then plotFS = pt[2] end
            end
            local ppt = plotFS and rawget(plotFS, "__pt")
            local psz = plotFS and rawget(plotFS, "__size")
            -- nothing else moves: the plot box and the bar row are exactly what
            -- QM-108's blocks pin ([20] 49 bars / 10 px off; [22] 2 px on at 1.0).
            pins[#pins + 1] = ("%s: bars=%d pitch=%s"):format(tag, info.bars, tostring(info.projSlot))
            check(tag .. ": nothing else moved -- plot left 70 / width 536, 49 bars",
                ppt ~= nil and psz ~= nil and ppt[4] == 70 and psz[1] == 536
                and GG.PLOT_L == 70 and GG.PLOT_W == 536 and info.bars == 49,
                ("plot x=%s w=%s bars=%s"):format(tostring(ppt and ppt[4]), tostring(psz and psz[1]),
                    tostring(info.bars)))
            if scale == 1.0 then
                -- 536 device px: 49 buckets -> a 10 px pitch; 49 + the 7-day floor
                -- (168) = 217 buckets -> 2 px (QM-108's [20] / [22] / [30]).
                check(tag .. ": ...and the bar pitch is the one [20]/[22] read (10 off, 2 on)",
                    info.projSlot == (ext and 2 or 10), tostring(info.projSlot))
            end

            -- the top-row note (width-derived by QM-108): its right-justified box
            -- still starts on the page at this scale. A fresh world with a target
            -- the scale leaves behind (90g > 2 x the 12g max) so the note shows.
            -- QM-111: the note only exists with the ETA switch OFF -- ON carries
            -- the target into the ceiling, so nothing is off chart any more.
            if not ext then
                build(scale, ext, history, 900000)
                local pwin = _G.FacteurGoldGraph
                local chip = chipFor(pwin, "ETA")
                local crect = chip and rectOf(chip)
                local note = findText(pwin, "off chart")
                -- QM-110: the note's BOX is deliberately as wide as the room left
                -- of the switch cluster (QM-108) and it is right-justified, so
                -- what must start on the page is its INK, not the invisible box.
                local nink = note and (tonumber(note:GetStringWidth()) or nil) or nil
                local nl = (crect and nink) and (crect.l - 8 - nink) or -1
                check(tag .. ": the off-chart note's right-justified ink still starts on the page (left >= 0)",
                    note ~= nil and shown(note) and nl >= 0,
                    ("ink left=%.1f ink=%s box=%s"):format(nl, tostring(nink),
                        tostring(note and rawget(note, "__w"))))
            end
        end
    end
    for _, p in ipairs(pins) do out("[31] pin " .. p) end

    -- a short bottom end under wide marks: the min label's own ink is narrower
    -- than the shared box, so only the measured, explicit width passes.
    for _, scale in ipairs({ 1.0, 0.7 }) do
        local ns, win = build(scale, false, wide, nil)
        local labels, want = gutterChecks(("[31] @%s wide"):format(tostring(scale)), ns.GoldGraph, win, false)
        local minInk, maxInk
        for _, l in ipairs(labels) do
            if l.name == "FacteurGoldMinLabel" then minInk = l.ink end
            if l.name == "FacteurGoldMaxLabel" then maxInk = l.ink end
        end
        check(("[31] @%s wide: the bottom end is narrower than the box it wears"):format(tostring(scale)),
            minInk ~= nil and maxInk ~= nil and minInk < want - 1e-6 and maxInk <= want + 1e-6,
            ("min ink %s, max ink %s, box %s"):format(tostring(minInk), tostring(maxInk), tostring(want)))
    end

    -- the clamp at work: ten characters at uiScale 0.5 are wider than the room
    do
        local ns, win = build(0.5, false, huge, nil)
        local labels, want = gutterChecks("[31] @0.5 huge", ns.GoldGraph, win, true, 2)
        local widest = 0
        for _, l in ipairs(labels) do widest = math.max(widest, l.ink) end
        check("[31] @0.5 huge: the widest ink really exceeds the room, so the clamp is what held it",
            widest > 64 and want == 64, ("widest ink %.2f, box %s"):format(widest, tostring(want)))
    end

    -- the repaint: UI_SCALE_CHANGED lands in DrawAxis again and re-measures. A
    -- width cached from the first draw keeps the 1.0 number and clips at 0.7.
    do
        local ns, win = build(1.0, false, history, G20)
        local GG = ns.GoldGraph
        local before = gutterLabels(win)
        local inkBefore = {}
        for _, l in ipairs(before) do inkBefore[#inkBefore + 1] = l.ink end
        local wBefore = GG.AxisBoxWidth(inkBefore)
        override("C_CVar", { GetCVar = function(name)
            if name == "uiScale" then return "0.7" end
            return nil
        end })
        local watch = _G.FacteurGoldFootWatch
        local ok, err = pcall(watch.__scripts.OnEvent, watch, "UI_SCALE_CHANGED")
        local labels, want = gutterChecks("[31] 1.0 -> 0.7 repaint", GG, win, false)
        check("[31] 1.0 -> 0.7 repaint: the box grew with the ink (1/0.7 wider), it is not the cached 1.0 one",
            ok and want > wBefore + 1e-6 and #labels >= 3,
            tostring(err) .. " box " .. tostring(wBefore) .. " -> " .. tostring(want))
    end
end

-- ================= [32] QM-111: migration, exactly once, and the target glyph
-- Acceptance 3: a save with showProjection = true (QM-089), extendAxis = true
-- (the card's spelling) or a QM-108 per-character extendAxis book reads back
-- eta = true; a save with neither reads false; the answer is written back as
-- `eta` and it is per character. Acceptance 4: the target rule's dashes are
-- LONGER than the trend's dots, the two inks differ, and both stay 1 px tall
-- and inside the plot.
do
    local history = { { -48 * HOUR, G10 }, { -24 * HOUR, G11 }, { 0, G12 } }
    local function saveOf(cfg)
        local ns = world(files)
        ns.db.goldHistory = rows(history, 1)
        ns.db.goldTarget = G20
        ns.db.goldGraph = cfg
        ns.Tabs.Show("gold")
        return ns
    end

    -- 1. QM-089's plain flag
    local a = saveOf({ showProjection = true })
    local akey = a.GoldGraph.EtaKey()
    check("[32] a save with showProjection = true migrates to eta = true (for this toon)",
        a.GoldGraph.Eta() == true and type(a.db.goldGraph.eta) == "table"
        and a.db.goldGraph.eta[akey] == true
        and a.db.goldGraph.showProjection == true,          -- left in place
        tostring(a.GoldGraph.Eta()) .. " eta=" .. tostring(a.db.goldGraph.eta))
    -- 2. the card's plain boolean spelling
    local b = saveOf({ extendAxis = true })
    check("[32] a save with extendAxis = true migrates the same way",
        b.GoldGraph.Eta() == true and b.db.goldGraph.eta[b.GoldGraph.EtaKey()] == true
        and b.db.goldGraph.extendAxis == true,
        tostring(b.GoldGraph.Eta()))
    -- 3. QM-108's per-character book
    local c = saveOf({ extendAxis = { brinwen = true } })
    check("[32] a QM-108 extendAxis book migrates THIS toon's own answer",
        c.GoldGraph.Eta() == true and c.db.goldGraph.eta.brinwen == true,
        tostring(c.GoldGraph.Eta()) .. " eta=" .. tostring(c.db.goldGraph.eta.brinwen))
    -- 4. neither: false, written back
    local d = saveOf({ axis = "zero" })
    check("[32] a save with neither key reads eta = false, and the false is written back",
        d.GoldGraph.Eta() == false and type(d.db.goldGraph.eta) == "table"
        and d.db.goldGraph.eta[d.GoldGraph.EtaKey()] == false,
        tostring(d.GoldGraph.Eta()))
    -- 5. exactly once: a second read never consults the old keys again
    d.db.goldGraph.showProjection = true
    check("[32] the migration runs ONCE: flipping the old key afterwards changes nothing",
        d.GoldGraph.Eta() == false
        and d.db.goldGraph.eta[d.GoldGraph.EtaKey()] == false,
        "re-read after showProjection=true said " .. tostring(d.GoldGraph.Eta()))
    -- 6. per character through the whole migration
    local e = saveOf({})
    e.GoldGraph.SetEta(true)
    override("UnitName", function(unit)
        if unit == "player" then return "Amelia" end
        return nil
    end)
    local amelia = e.GoldGraph.Eta()
    e.GoldGraph.SetEta(false)
    override("UnitName", function(unit)
        if unit == "player" then return "Brinwen", "Stonecursed" end
        return nil
    end)
    check("[32] ...and per character: Brinwen true, Amelia false in one eta book",
        e.db.goldGraph.eta.brinwen == true and e.db.goldGraph.eta.amelia == false
        and amelia == false and e.GoldGraph.Eta() == true,
        tostring(e.db.goldGraph.eta.brinwen) .. "/" .. tostring(e.db.goldGraph.eta.amelia))

    -- acceptance 4: the target rule's glyph is a DIFFERENT, longer line
    local ns = world(files)
    ns.db.goldHistory = rows(history, 1)
    ns.db.goldTarget = 121000
    etaOn(ns)
    ns.Tabs.Show("gold")
    local GG = ns.GoldGraph
    local win = _G.FacteurGoldGraph
    local info = GG.Info()

    --- every SHOWN long dash on the page: 1 px tall, TARGET_DASH_ON wide
    local function dashTextures(frame)
        local list = {}
        local function walk(f)
            for _, kid in ipairs(rawget(f, "__children") or {}) do
                local sz = rawget(kid, "__size")
                if rawget(kid, "__kind") == "Texture" and rawget(kid, "__shown") ~= false
                    and type(sz) == "table" and near(sz[2], 1, 1e-9)
                    and near(sz[1], GG.TARGET_DASH_ON, 1e-9) then
                    list[#list + 1] = kid
                end
                walk(kid)
            end
        end
        walk(frame)
        return list
    end
    local dashes = dashTextures(win)
    local xs, inside, colours, onePx = {}, true, {}, true
    for _, tex in ipairs(dashes) do
        local pt, sz, vc = rawget(tex, "__pt") or {}, rawget(tex, "__size"), rawget(tex, "__vc") or {}
        local x, y = tonumber(pt[4]), tonumber(pt[5])
        if not x or not y or x < 0 or x > GG.PLOT_W - 1 or y < 0 or y > GG.PLOT_H then
            inside = false
        end
        if not sz or sz[2] ~= 1 then onePx = false end
        xs[#xs + 1] = x or -1
        colours[#colours + 1] = { vc[1], vc[2], vc[3], vc[4] }
    end
    table.sort(xs)
    local pitch = (#xs > 1) and (xs[2] - xs[1]) or -1
    local pitchOK = #xs > 1
    for i = 2, #xs do
        if not near(xs[i] - xs[i - 1], pitch, 1e-9) then pitchOK = false end
    end
    check("[32] the target rule draws its whole pool of LONG dashes (54 of 6 on / 4 off)",
        info.dashes == GG.TARGET_DASH_COUNT and info.dashShown == GG.TARGET_DASH_COUNT
        and #dashes == GG.TARGET_DASH_COUNT and GG.TARGET_DASH_ON == 6
        and GG.TARGET_DASH_PITCH == 10,
        tostring(#dashes) .. "/" .. tostring(GG.TARGET_DASH_COUNT))
    check("[32] ...on a 10 px pitch, 6 px each -- longer than the trend's 2-on/3-off dots",
        pitchOK and near(pitch, GG.TARGET_DASH_PITCH, 1e-9)
        and GG.TARGET_DASH_ON > GG.DASH_ON and GG.TARGET_DASH_PITCH > GG.DASH_PITCH,
        ("pitch=%s dash=%s trend pitch=%s"):format(tostring(pitch),
            tostring(GG.TARGET_DASH_ON), tostring(GG.DASH_PITCH)))
    check("[32] ...1 device px tall, every dash inside the plot", onePx and inside,
        ("onePx=%s inside=%s n=%d"):format(tostring(onePx), tostring(inside), #dashes))
    -- the two inks differ: the rule is the dim TEXT step, the trend the live accent
    local dots = shownPixels(win, GG.PROJ_ALPHA)
    local dotVC = dots[1] and rawget(dots[1], "__vc") or {}
    local dashVC = colours[1] or {}
    local differ = dotVC[1] ~= nil and dashVC[1] ~= nil
        and (not near(dotVC[1], dashVC[1], 1e-9) or not near(dotVC[2], dashVC[2], 1e-9)
            or not near(dotVC[3], dashVC[3], 1e-9))
    check("[32] ...and the two marks wear different inks (dim rule vs live accent dots)",
        #dots > 0 and differ,
        ("dash=%s/%s/%s dot=%s/%s/%s"):format(tostring(dashVC[1]), tostring(dashVC[2]),
            tostring(dashVC[3]), tostring(dotVC[1]), tostring(dotVC[2]), tostring(dotVC[3])))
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
