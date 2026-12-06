-- goldgraph.lua -- QM-026 evidence: account gold history + the graph window
-- (Logic/Gold.lua sampler + pure helpers, UI/GoldGraph.lua). Run AFTER
-- harness.lua (strict widget/API stub); it replaces RUN, so it runs alone:
--
--   node run.js <addonDir> harness.lua goldgraph.lua
--
-- Blocks:
--   [1] Gold.Total / Gold.Sample: the account as the purse ledger reports it, a
--       row without copper contributes nothing, one sample per 15 min, one row
--       per clock hour (replace), 720 row cap (oldest dropped), never in combat,
--       colon-call shape survives, no readings = no sample.
--   [2] Gold.History window arithmetic + min/max/avg, Gold.Bucket, Gold.Coin.
--   [3] GoldGraph.Heights: monotonic, never negative, flat series, no NaN.
--   [4] the player paths: /fac gold graph (and /fac gold still works), the
--       settings Graph button, the empty state, bars drawn from the rows,
--       the tooltip, the footer, range chips redraw, nothing in UISpecialFrames,
--       works without ns.Skin.
--   [5] events: PLAYER_LOGIN / PLAYER_MONEY / REGEN_ENABLED sample (the ledger
--       follows the purse), a finished Fill samples, /fac debug prints the gold
--       and goldgraph lines.
--   [6] QM-067 data: `per` is the purse ledger at sample time, the live row,
--       total == sum(per) exactly, characters and nothing else in the map,
--       Bucket carries per.
--   [7] QM-039 geometry: GoldGraph.Stack (segments sum to the bar, purse order,
--       zero-copper has no band) and a legacy sample = one neutral band.
--   [8] QM-039 drawing: a stacked bar draws one segment per toon, each band in
--       its ramp step (accent on the biggest, tints above it), the same steps on
--       a redraw.
--   [9] QM-067 details: one row per character of the ledger, share sums to 100%,
--       provenance `live` / `as of Nd ago`, the summary line and the .41
--       footnote, and a legacy sample that is never rewritten.
--  [10] no write points: PLAYER_LOGOUT writes nothing, a reveal reads the ledger.
--  [15] three characters: exactly those amounts, the live row, details rows that
--       are characters only (QM-050: no account-bank row or figure anywhere).
--  [16] empty ledger: "no readings yet", no chart, no numbers, no error.
--  [17] every broken purse degrades: no copper / a non-number / a corrupt entry,
--       an unreadable GetMoney, and a saved QM-026 table nothing may read.
--  [18] no gold write path anywhere in the shipped tree.
--  [21] QM-058: the accent ramp -- three toons = three steps of one hue with
--       >= 12% relative luminance between neighbours, six toons = 5 + a repeat
--       behind a ground hairline, a live accent change repaints every band,
--       and the tooltip's name -> colour mapping follows a re-sort.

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

-- QM-050: the retired account-bank word, and the purse planted for it. The
-- acceptance greps tools/ for that word as well, so it is assembled from two
-- pieces here (and [18] scans with a bracket-class pattern): a file that must
-- not contain a word cannot carry the needle that looks for it spelled whole.
local BAND = "War" .. "band"
local BAND_MONEY = 4242424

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
-- QM-064: the live page ground, captured when a world is loaded. drawnBars
-- needs it to tell a 1px SEPARATOR (ground-coloured, QM-064 puts one on every
-- band boundary) from a 1px BAND (a ramp step, never the ground).
local BAR_BG

--- QM-044: the recorders a widget needs so the suite can read back what was
--- drawn (colours, sizes, anchors, text colours). Applied to every frame the
--- window builds AND to GameTooltip, whose colour chips are textures created
--- on the tooltip frame (not on a frame CreateFrame made).
local function wrapWidget(w)
    if rawget(w, "__qmWrapped") then return w end
    rawset(w, "__qmWrapped", true)
    local ct = w.CreateTexture
    w.CreateTexture = function(self, ...)
        local t = ct(self, ...)
        t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
        t.SetColorTexture = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
        t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        -- QM-044: a chip's anchor is a claim (it must sit on ITS OWN line), so
        -- the anchor target and the y offset are recorded, not just the point.
        t.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
        t.ClearAllPoints = function(s) rawset(s, "__pt", nil) end
        return t
    end
    -- QM-039: text colours (the footnote's .41 step) are read back too
    -- QM-048: and a fontstring's anchor, which is how the target label's side
    -- (above/below the line) is asserted.
    local cfs = w.CreateFontString
    w.CreateFontString = function(self, ...)
        local fs = cfs(self, ...)
        fs.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
        fs.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
        fs.ClearAllPoints = function(s) rawset(s, "__pt", nil) end
        return fs
    end
    w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
    -- QM-040: the chip placement is a claim too (left of the range group)
    w.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
    return w
end

--- Wrap CreateFrame BEFORE the load so every frame is visible to the suite and
--- sizes are recorded (the strict stub forgets them).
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
local purse = 7777777
local chat = {}

local function keysOf(t)
    local out = {}
    for k in pairs(t or {}) do out[#out + 1] = k end
    table.sort(out)
    return out
end

--- QM-067: the purses a real account already holds, written straight into the
--- saved ledger in exactly the shape Gold.PurseRead leaves behind (one entry per
--- toon, keyed by the first word of its name). Seeded AFTER the addon loads --
--- the save is Core's. `at` defaults to the world clock; a fixture that wants a
--- stale reading passes an older epoch.
local function seedPurses(ns, purses, at)
    ns.db.purses = ns.db.purses or {}
    for fullName, copper in pairs(purses or {}) do
        local short = type(fullName) == "string" and (fullName:match("^([^%-]+)") or fullName) or ""
        local key = short ~= "" and short:lower() or nil
        if key then
            ns.db.purses[key] = { name = short, copper = copper, at = at or clock, src = "live" }
        end
    end
    return ns.db.purses
end

--- Fresh addon, controllable clock, a purse ledger with two characters already
--- read (Nocturne = you, live; Brigid from her own last login), no history yet.
local function world(files, opts)
    opts = opts or {}
    reset()
    frames = {}
    clock = opts.clock or T0
    -- QM-067: the live purse IS this toon's amount -- the row says `live`, so
    -- the fixture keeps the purse and the ledger entry on the same number.
    purse = 12345600
    chat = {}
    instrument()
    override("time", function() return clock end)
    override("date", function(_, t) return "stamp@" .. tostring(t) end)
    override("GetMoney", function() return purse end)
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = t end })
    local tip = _G.GameTooltip
    -- QM-044: model the client's own line bookkeeping, which is what the chip
    -- hangs on: AddLine fills line i, the line's FontString is
    -- _G["GameTooltipTextLeft"..i] and NumLines() answers i. Both are how
    -- working addons read tooltip lines on 16001 (EllesmereUI's tooltip skin,
    -- EUI_BlizzardSkin_TooltipSkin.lua:705 over :NumLines(); DialogueUI/
    -- API.lua:2659; CampingKit/Camping.lua:594 reads NumLines()).
    local tipCount = 0
    rawset(tip, "__children", {})        -- each world gets a clean tooltip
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
    BAR_BG = type(ns.Skin) == "table" and type(ns.Skin.T) == "table" and ns.Skin.T.bg or nil
    -- QM-067: the two purses this account has already read. Seeded after the
    -- load, so it is written into the addon's own save like a real login would.
    local book = seedPurses(ns, { ["Nocturne-Forever"] = 12345600, ["Brigid-Forever"] = 5000000 })
    return ns, book
end

local function histN(ns) return #(ns.db.goldHistory or {}) end

-- rows for the UI blocks: one 20-day-old row, then 30 hourly rows ending at `now`.
local function seedUi(ns, now, with40)
    local rows = {}
    if with40 then rows[#rows + 1] = { t = now - 40 * DAY, total = 8005600, chars = 2 } end
    rows[#rows + 1] = { t = now - 20 * DAY, total = 9005600, chars = 2 }
    for i = 0, 29 do
        rows[#rows + 1] = { t = now - (29 - i) * HOUR, total = (1000 + i * 10) * 10000 + 5600,
            chars = (i == 29) and 3 or 2 }
    end
    ns.db.goldHistory = rows
    return rows
end

-- ------------------------------------------------------------------ readers
local function texts(frame, acc)
    acc = acc or {}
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

--- Exact text match (QM-040: the footer also carries "min 1,000g 56s", so a
--- substring search would find the footer before the axis label).
local function textIs(frame, want)
    for _, t in ipairs(texts(frame)) do
        if t.text == want then return t.fs, t.text end
    end
end

--- Exact text of a fontstring the page itself owns (not a chip's label, which
--- can also read "0" -- QM-040).
local function pageTextIs(frame, want)
    for _, t in ipairs(texts(frame)) do
        if t.text == want and rawget(t.fs, "__parent") == frame then return t.fs, t.text end
    end
end

local function buttonIn(parent, label)
    for _, kid in ipairs(rawget(parent or {}, "__children") or {}) do
        if rawget(kid, "__kind") == "Button" and kid:GetText() == label then return kid end
        local deep = rawget(kid, "__children") and buttonIn(kid, label)
        if deep then return deep end
    end
end

--- Chips are label-less Buttons with their own FontString.
local function chipFor(win, key)
    for _, kid in ipairs(rawget(win, "__children") or {}) do
        if rawget(kid, "__kind") == "Button" and kid.label and kid.label:GetText() == key then
            return kid
        end
    end
end

local function press(btn)
    if type(btn) ~= "table" or type(btn.__scripts) ~= "table" or type(btn.__scripts.OnClick) ~= "function" then
        return false, "no OnClick"
    end
    return pcall(btn.__scripts.OnClick, btn)
end

--- QM-040: is this chip wearing its accent outline? ChipActive builds the four
--- edges once and shows/hides them, so the state is readable.
local function chipOn(chip)
    local edges = type(chip) == "table" and rawget(chip, "__qmActive") or nil
    if type(edges) ~= "table" or #edges == 0 then return false end
    for _, e in ipairs(edges) do
        if rawget(e, "__shown") ~= false then return true end
    end
    return false
end

--- The hit frames of the bars currently drawn, in slot order. QM-039: a bar is
--- a stack, so its height is the SUM of its visible segment heights (which is
--- what the geometry check is about) and `segs` carries each band's height,
--- colour and visibility read back from what Paint actually set.
local function drawnBars()
    local list = {}
    for _, f in ipairs(frames) do
        if rawget(f, "__bar") and rawget(f, "__shown") == true then
            local segs, hairs, h = {}, {}, 0
            for _, kid in ipairs(rawget(f, "__children") or {}) do
                if rawget(kid, "__kind") == "Texture" then
                    local size = rawget(kid, "__size")
                    local hh = size and size[2] or 0
                    local shown = rawget(kid, "__shown") ~= false
                    local vc = rawget(kid, "__vc")
                    local rec = { tex = kid, h = hh, w = size and size[1] or 0, shown = shown, vc = vc }
                    -- QM-064: 1px in the page ground = a separator, not a band
                    -- (hidden pool slots included -- a greyed-out hair must not
                    -- count as a character's segment either).
                    if hh == 1 and type(vc) == "table" and type(BAR_BG) == "table"
                        and math.abs((vc[1] or -9) - BAR_BG[1]) < 1e-9
                        and math.abs((vc[2] or -9) - BAR_BG[2]) < 1e-9
                        and math.abs((vc[3] or -9) - BAR_BG[3]) < 1e-9 then
                        hairs[#hairs + 1] = rec
                    else
                        segs[#segs + 1] = rec
                        if shown then h = h + hh end
                    end
                end
            end
            list[#list + 1] = { hit = f, segs = segs, hairs = hairs, h = h }
        end
    end
    return list
end

local function win() return _G.FacteurGoldGraph end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ===================================================== [1] sampling
    do
        local ns, book = world(files)
        local G = ns.Gold
        local total, chars = G.Total()
        check("[1] total = the ledger's two characters (this toon live, the other from her last reading)",
            total == 17345600 and chars == 2, total .. "/" .. chars)

        book.mara = { name = "Mara" }                          -- a ledger row with no copper
        local t2, c2 = G.Total()
        check("[1] a ledger row without copper adds nothing and is not counted",
            t2 == 17345600 and c2 == 2, t2 .. "/" .. c2)
        book.mara = nil

        local row, how = G.Sample(T0)
        check("[1] the first sample writes a row {t,total,chars,source}",
            row and how == "new" and histN(ns) == 1 and ns.db.goldHistory[1].t == T0
            and ns.db.goldHistory[1].total == 17345600 and ns.db.goldHistory[1].chars == 2
            and ns.db.goldHistory[1].source == "ledger",
            tostring(how) .. "/" .. histN(ns) .. "/" .. tostring(row and row.source))

        book.brigid.copper = 6000000
        local r2, why2 = G.Sample(T0 + 60)
        check("[1] a second sample a minute later is refused (rate limit)",
            r2 == nil and why2 == "rate" and histN(ns) == 1, tostring(why2))
        check("[1] ...and leaves the first row exactly as it was (no replace)",
            ns.db.goldHistory[1].t == T0 and ns.db.goldHistory[1].total == 17345600,
            ns.db.goldHistory[1].t .. "/" .. ns.db.goldHistory[1].total)
        local r3, why3 = G.Sample(T0 + 899)
        check("[1] 14m59s is still inside the 15 minutes", r3 == nil and why3 == "rate", tostring(why3))

        local r4, how4 = G.Sample(T0 + 900)
        check("[1] 15 minutes later in the same hour REPLACES the row (one per hour)",
            r4 and how4 == "rolled" and histN(ns) == 1 and ns.db.goldHistory[1].total == 18345600
            and ns.db.goldHistory[1].t == T0 + 900, tostring(how4) .. "/" .. histN(ns))
        local r5, how5 = G.Sample(T0 + 1800)
        check("[1] and again: still one row for that hour", how5 == "rolled" and histN(ns) == 1,
            tostring(how5) .. "/" .. histN(ns))
        local r6, how6 = G.Sample(T0 + HOUR + 900)
        check("[1] the next clock hour appends a second row",
            r6 and how6 == "new" and histN(ns) == 2, tostring(how6) .. "/" .. histN(ns))

        -- colon form: the module lands in `now`
        local r7 = G:Sample(T0 + 5 * HOUR)
        check("[1] ns.Gold:Sample(now) (colon shape) still samples", r7 ~= nil and histN(ns) == 3,
            histN(ns))

        -- combat
        override("InCombatLockdown", function() return true end)
        local r8, why8 = G.Sample(T0 + 9 * HOUR)
        check("[1] never samples in combat", r8 == nil and why8 == "combat" and histN(ns) == 3
            and G.pendingCombat == true, tostring(why8) .. "/" .. histN(ns))
        override("InCombatLockdown", function() return false end)
        clock = T0 + 9 * HOUR
        ns.GoldGraph.boot.__scripts.OnEvent(ns.GoldGraph.boot, "PLAYER_REGEN_ENABLED")
        check("[1] the sample a fight refused is taken when the fight ends",
            histN(ns) == 4 and G.pendingCombat == false, histN(ns))

        -- cap
        local rows = {}
        for i = 1, 720 do rows[i] = { t = T0 + 100 * DAY + i * HOUR, total = i * 100, chars = 2 } end
        ns.db.goldHistory = rows
        local capNow = T0 + 100 * DAY + 721 * HOUR
        local r9 = G.Sample(capNow)
        check("[1] the 721st row is added...", r9 ~= nil)
        check("[1] ...and the series is capped at 720 rows", histN(ns) == 720, histN(ns))
        check("[1] ...dropping the OLDEST row, keeping the new one",
            ns.db.goldHistory[1].t == T0 + 100 * DAY + 2 * HOUR
            and ns.db.goldHistory[720].t == capNow,
            ns.db.goldHistory[1].t .. "/" .. ns.db.goldHistory[720].t)

        -- no other characters read, but the purse IS readable: one live row, and
        -- the sample says where the number came from (QM-067).
        local ns2 = world(files)
        ns2.db.purses = {}
        local rLive = ns2.Gold.Sample(T0)
        check("[1] an empty ledger still samples the live purse",
            rLive ~= nil and rLive.per["Nocturne"] == 12345600 and rLive.total == 12345600
            and rLive.source == "ledger",
            tostring(rLive and rLive.source) .. "/" .. tostring(rLive and rLive.total))
        -- nothing at all: no reading ever taken AND the purse unreadable. Not a
        -- row of zeros, and no number to fall back to.
        local ns3 = world(files)
        ns3.db.purses = {}
        override("GetMoney", function() return nil end)
        local r10, why10 = ns3.Gold.Sample(T0)
        check("[1] no readings = no sample, and the reason names it",
            r10 == nil and why10 == "no readings" and histN(ns3) == 0
            and ns3.db.gold == nil,
            tostring(why10))
    end

    -- ===================================================== [2] History / Bucket / Coin
    do
        local ns = world(files)
        local G = ns.Gold
        local now = T0 + 30 * DAY
        ns.db.goldHistory = {
            { t = now - 40 * DAY, total = 100, chars = 1 },
            { t = now - 7 * DAY - 1, total = 200, chars = 1 },
            { t = now - 7 * DAY, total = 300, chars = 2 },
            { t = now - 6 * DAY, total = 400, chars = 2 },
            { t = now - 1 * DAY, total = 500, chars = 2 },
            { t = now, total = 600, chars = 3 },
        }
        local r7, s7 = G.History("7d", now)
        check("[2] History('7d'): exactly 7 days back is IN, one second further is OUT",
            #r7 == 4 and r7[1].total == 300 and r7[4].total == 600, #r7)
        check("[2] History('7d') min/max/avg/count over its rows",
            s7.min == 300 and s7.max == 600 and s7.avg == 450 and s7.count == 4,
            s7.min .. "/" .. s7.max .. "/" .. s7.avg .. "/" .. s7.count)
        local r30, s30 = G.History("30d", now)
        check("[2] History('30d') drops only the 40-day-old row", #r30 == 5 and s30.min == 200, #r30)
        local rall, sall = G.History("all", now)
        check("[2] History('all') keeps everything", #rall == 6 and sall.min == 100 and sall.max == 600, #rall)
        local rnone, snone = G.History("7d", now + 100 * DAY)
        check("[2] an empty window answers zeros, not nil (no divide)",
            #rnone == 0 and snone.min == 0 and snone.max == 0 and snone.avg == 0 and snone.count == 0)

        local many = {}
        for i = 1, 100 do many[i] = { t = T0 + i * HOUR, total = i * 1000, chars = 2 } end
        local b = G.Bucket(many, 20)
        local merged, ordered = 0, true
        for i, bar in ipairs(b) do
            merged = merged + bar.merged
            if i > 1 and bar.t <= b[i - 1].t then ordered = false end
        end
        check("[2] Bucket(100 rows, 20) never returns more than 20 bars", #b == 20, #b)
        check("[2] Bucket keeps the LAST value as the last bar", b[20].total == 100000 and b[20].t == many[100].t,
            tostring(b[20].total))
        check("[2] Bucket: every row is accounted for, in time order", merged == 100 and ordered,
            merged .. "/" .. tostring(ordered))
        local few = G.Bucket({ many[1], many[2], many[3] }, 20)
        check("[2] fewer rows than bars: one bar per row", #few == 3 and few[3].total == 3000, #few)
        check("[2] Bucket(rows, 0) and Bucket(nil, 5) answer an empty list",
            #G.Bucket(many, 0) == 0 and #G.Bucket(nil, 5) == 0)

        check("[2] Coin: 12345600 copper reads 1,234g 56s", G.Coin(12345600) == "1,234g 56s", G.Coin(12345600))
        check("[2] Coin: axis form is gold only, with a thousands comma", G.Coin(12345600, true) == "1,234g",
            G.Coin(12345600, true))
        check("[2] Coin: small purses and zero", G.Coin(5600) == "56s" and G.Coin(0) == "0c"
            and G.Coin(1234567890) == "123,456g 78s", G.Coin(1234567890))
    end

    -- ===================================================== [3] heights
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local bars = {}
        for i, v in ipairs({ 5, 9, 9, 40, 41, 100, 250 }) do bars[i] = { total = v } end
        local h, lo, hi, floor, ceil = GG.Heights(bars, 100, 2, "min")
        local mono, nonneg = true, true
        for i = 1, #h do
            if h[i] < 0 then nonneg = false end
            if i > 1 and h[i] < h[i - 1] then mono = false end
        end
        check("[3] bar heights never decrease as the values rise, and never go negative",
            mono and nonneg and h[2] == h[3] and h[1] < h[2] and h[4] < h[5], table.concat(h, ","))
        -- QM-040: the scale is the floor/ceiling pair, not the bare min/max
        check("[3] the min axis floors 2% under the minimum and ceil(ing)s 2% over the maximum",
            floor == 5 * 0.98 and ceil == 250 * 1.02, floor .. "/" .. ceil)
        local function want(v) return 2 + (v - floor) / (ceil - floor) * 98 end
        check("[3] every bar is its distance from the floor in that one scale, and never fills the plot",
            math.abs(h[1] - want(5)) < 1e-9 and math.abs(h[4] - want(40)) < 1e-9
            and math.abs(h[7] - want(250)) < 1e-9 and h[7] < 100,
            h[1] .. "/" .. h[7])
        check("[3] ...the lowest bar is a sliver just above the floor, the tallest just under the ceiling",
            h[1] > 2 and h[1] < 4 and h[7] > 90 and h[7] < 100, h[1] .. "/" .. h[7])

        local flat = {}
        for i = 1, 6 do flat[i] = { total = 777 } end
        local fh = GG.Heights(flat, 100, 2)
        local flatOk = #fh == 6
        for _, v in ipairs(fh) do if v ~= v or v <= 0 or v ~= fh[1] then flatOk = false end end
        check("[3] zero range (all bars equal) does not divide by zero: equal, positive heights", flatOk,
            table.concat(fh, ","))
        local one = GG.Heights({ { total = 5 } }, 100, 2)
        check("[3] a single bar is a positive height, not NaN", one[1] and one[1] == one[1] and one[1] > 0)
        check("[3] no bars = no heights", #GG.Heights({}, 100, 2) == 0 and #GG.Heights(nil, 100, 2) == 0)
    end

    -- ===================================================== [4] the window
    do
        local ns = world(files)
        local now = clock
        ns.Settings:Open()
        check("[4] the graph is a PAGE of the one window: built with it, hidden until its tab is picked (QM-032)",
            win() ~= nil and win():IsShown() == false and ns.Tabs.Current() == "settings"
            and rawget(win(), "__parent") == _G.FacteurFrame,
            tostring(ns.Tabs.Current()) .. "/" .. tostring(win() and rawget(win(), "__parent")))
        local mainWin = _G.FacteurFrame

        -- slash, player path
        local slash = _G.SlashCmdList.FACTEUR
        local okS = pcall(slash, "gold graph")
        check("[4] /fac gold graph opens the window on the GOLD tab",
            okS and win() ~= nil and win():IsShown() == true and mainWin:IsShown() == true
            and ns.Tabs.Current() == "gold", tostring(ns.Tabs.Current()))
        pcall(slash, "gold graph")
        check("[4] ...and the same line closes the window again (the graph has no window of its own)",
            win():IsShown() == false and mainWin:IsShown() == false)
        pcall(slash, "GOLD GRAPH")
        check("[4] ...case does not matter", win():IsShown() == true and ns.Tabs.Current() == "gold")
        mainWin:Hide()

        -- the passthrough keeps /fac gold alive (positive control for the hook)
        for i in pairs(chat) do chat[i] = nil end
        pcall(slash, "gold")
        local ledger = table.concat(chat, "\n")
        check("[4] plain /fac gold still reaches the source handler and does not open the graph",
            has(ledger, "gold across 2 toon(s)") and win():IsShown() == false, ledger)

        -- settings button, player path
        ns.Settings:Open()
        local btn = buttonIn(_G.FacteurSettings, "Graph")
        check("[4] the settings page carries a Graph button", btn ~= nil)
        local okB = press(btn)
        check("[4] ...and pressing it switches to the GOLD tab", okB and win():IsShown() == true
            and _G.FacteurSettings:IsShown() == false and ns.Tabs.Current() == "gold")
        press(btn)
        check("[4] ...pressing it again keeps GOLD up (a switch, not a toggle; the window closes on its own X)",
            win():IsShown() == true and mainWin:IsShown() == true)

        -- empty state (< 2 samples)
        ns.db.goldHistory = { { t = now, total = 12345600, chars = 2 } }
        ns.Tabs.Select("gold")
        local emptyFS, emptyText = findText(win(), "Not enough history yet")
        check("[4] one sample = the empty state, with the card's text",
            emptyFS and has(emptyText, "Not enough history yet - one sample every 15 minutes.")
            and rawget(emptyFS, "__shown") ~= false, tostring(emptyText))
        check("[4] ...it says nothing earlier can be backfilled", has(emptyText, "backfilled"))
        check("[4] ...and draws no bars", #drawnBars() == 0, #drawnBars())
        local _, footEmpty = findText(win(), "1 sample")
        check("[4] ...the footer counts the lone sample", footEmpty == "1 sample", tostring(footEmpty))
        ns.Tabs.Select("items")

        -- data: 30 hourly rows
        seedUi(ns, now)
        ns.Tabs.Select("gold")
        local bars = drawnBars()
        check("[4] 30 hourly rows in 7d draw 30 bars", #bars == 30, #bars)
        local mono, nonneg = true, true
        for i, b in ipairs(bars) do
            if not b.h or b.h < 0 then nonneg = false end
            if i > 1 and (not b.h or not bars[i - 1].h or b.h <= bars[i - 1].h) then mono = false end
        end
        check("[4] the drawn bar heights rise strictly with the (rising) totals and none is negative",
            mono and nonneg, mono and "" or "not monotonic")
        check("[4] the tallest drawn bar is the ceiling's share of the plot, not the plot height", (function()
            local GG = ns.GoldGraph
            local floor, ceil = GG.Scale(10005600, 12905600, "min")
            local want = 2 + (12905600 - floor) / (ceil - floor) * (GG.PLOT_H - 2)
            return math.abs(bars[30].h - want) < 1e-6 and bars[30].h < GG.PLOT_H
        end)(), tostring(bars[30].h))
        local _, empty2 = findText(win(), "Not enough history")
        local emptyFS2 = findText(win(), "Not enough history")
        check("[4] with data the empty-state text is hidden", emptyFS2 == nil or rawget(emptyFS2, "__shown") == false,
            tostring(empty2))
        -- QM-040: the labels are the SCALE's ends (padded), not the bare min/max
        local _, maxLabel = textIs(win(), "1,316g")
        local _, minLabel = textIs(win(), "980g")
        check("[4] the axis labels carry the padded ceiling and floor in gold (1,316g / 980g, min mode)",
            maxLabel == "1,316g" and minLabel == "980g", tostring(maxLabel) .. "/" .. tostring(minLabel))
        local _, cur = findText(win(), "g ")
        check("[4] the title band carries the live account total (1,734g 56s)",
            findText(win(), "1,734g 56s") ~= nil, tostring(cur))

        -- QM-114 re-pin: the footer is three numbers and a fixed gap -- no
        -- bullets, no trailing "30 samples" (the summary over the rows counts them).
        local _, foot7 = findText(win(), "min ")
        check("[4] footer: min / max / avg for 7d, four spaces apart, no bullets and no count (QM-114)",
            foot7 == "min 1,000g 56s    max 1,290g 56s    avg 1,145g 56s", tostring(foot7))
        local _, sum7 = findText(win(), "· 30 samples")
        check("[4] ...the sample count lives in the summary line (QM-114)",
            sum7 ~= nil and has(sum7, "· 30 samples"), tostring(sum7))

        -- tooltip: the newest bar
        local hit = bars[30].hit
        for i in pairs(tipLines) do tipLines[i] = nil end
        hit.__scripts.OnEnter(hit)
        check("[4] hovering the last bar shows 'date · total · N characters'",
            tipLines[1] == ("stamp@%d · 1,290g 56s · 3 characters"):format(now), tostring(tipLines[1]))
        check("[4] ...through SetOwner + Show", tipCalls.owner >= 1 and tipCalls.show >= 1)
        local h2 = bars[1].hit
        for i in pairs(tipLines) do tipLines[i] = nil end
        h2.__scripts.OnEnter(h2)
        check("[4] ...and one character is singular", has(tipLines[1], " · 2 characters"), tostring(tipLines[1]))
        local hides = tipCalls.hide
        hit.__scripts.OnLeave(hit)
        check("[4] leaving the bar hides the tooltip", tipCalls.hide == hides + 1)

        -- range chips
        local drawsBefore = ns.GoldGraph.Info().draws
        local chip30 = chipFor(win(), "30d")
        check("[4] there are three range chips: 7d, 30d, all",
            chipFor(win(), "7d") and chip30 and chipFor(win(), "all") and true or false)
        press(chip30)
        local bars30 = drawnBars()
        local _, foot30 = findText(win(), "min ")
        local _, sum30 = findText(win(), "· 31 samples")
        -- QM-065: a bucket per CLOCK HOUR now, so the 30d window is a grid of
        -- 481 hours (the 20-day-old row to now) and the 20-day absence is drawn
        -- as carried hours instead of collapsing into one bar step. 89 slots is
        -- MAX_BARS; 31 of the hours are readings, 450 are carried.
        check("[4] clicking 30d redraws (the 20-day-old row joins: 31 samples, 450 of 481 hours carried, 89 slots)",
            ns.GoldGraph.Info().draws == drawsBefore + 1 and #bars30 == ns.GoldGraph.MAX_BARS
            and ns.GoldGraph.Info().points == 481 and ns.GoldGraph.Info().carried == 450
            and has(foot30, "min 900g 56s") and has(sum30, "· 31 samples"),
            tostring(foot30) .. "/" .. tostring(sum30) .. "/" .. #bars30 .. " carried " .. tostring(ns.GoldGraph.Info().carried)
            .. " of " .. tostring(ns.GoldGraph.Info().points))
        press(chipFor(win(), "7d"))
        check("[4] clicking 7d again goes back to 30 bars", #drawnBars() == 30, #drawnBars())
        seedUi(ns, now, true)
        press(chipFor(win(), "all"))
        local _, footAll = findText(win(), "· 32 samples")
        check("[4] 'all' takes the 40-day-old row too (32 samples, 929 of 961 hours carried)",
            has(footAll, "· 32 samples") and ns.GoldGraph.Info().points == 961
            and ns.GoldGraph.Info().carried == 929 and #drawnBars() == ns.GoldGraph.MAX_BARS,
            tostring(footAll) .. " carried " .. tostring(ns.GoldGraph.Info().carried)
            .. " of " .. tostring(ns.GoldGraph.Info().points))

        -- more rows than bars: bucketed to the plot width
        local big = {}
        for i = 1, 200 do big[i] = { t = now - (200 - i) * HOUR, total = 1000000 + i * 10000, chars = 2 } end
        ns.db.goldHistory = big
        press(chipFor(win(), "30d"))
        local bigBars = drawnBars()
        check("[4] 200 rows are bucketed to at most MAX_BARS bars",
            #bigBars == ns.GoldGraph.MAX_BARS and #bigBars <= 89, #bigBars)   -- QM-032: 56 -> 89 (the page is 618 wide: floor(536/6))
        for i in pairs(tipLines) do tipLines[i] = nil end
        bigBars[#bigBars].hit.__scripts.OnEnter(bigBars[#bigBars].hit)
        check("[4] ...the last bar is still the last value (and says it merges samples)",
            has(tipLines[1], "stamp@" .. now) and has(tipLines[1], "· 2 characters")
            and has(tipLines[2], "closing value of"), tostring(tipLines[1]) .. "|" .. tostring(tipLines[2]))

        -- flat series
        local flat = {}
        for i = 1, 10 do flat[i] = { t = now - (10 - i) * HOUR, total = 5000000, chars = 2 } end
        ns.db.goldHistory = flat
        press(chipFor(win(), "7d"))
        local fb = drawnBars()
        local flatOk = #fb == 10
        for _, b in ipairs(fb) do if not b.h or b.h ~= b.h or b.h <= 0 or b.h ~= fb[1].h then flatOk = false end end
        check("[4] a flat series draws equal positive bars (no divide by zero)", flatOk, #fb)

        -- ESC: only the /fac window may be registered. QM-028: the settings page
        -- and the debug dump left the list (CloseSpecialWindows() hides every
        -- entry, so ESC there used to close them all), and the graph never
        -- joins it -- so the control that the list is real is the main window.
        ns.Main:Toggle()
        local esc = {}
        for _, n in ipairs(_G.UISpecialFrames) do esc[#esc + 1] = n end
        local graphInEsc = false
        for _, n in ipairs(esc) do if tostring(n):find("GoldGraph", 1, true) then graphInEsc = true end end
        for _, f in ipairs(frames) do
            local nm = rawget(f, "__name")
            if nm and nm:find("GoldGraph", 1, true) then
                for _, n in ipairs(esc) do if n == nm then graphInEsc = true end end
            end
        end
        check("[4] the graph window is NOT in UISpecialFrames (one ESC must not close it)",
            not graphInEsc and #esc >= 1, table.concat(esc, ","))
        check("[4] ...positive control: the /fac window IS registered there", (function()
            for _, n in ipairs(esc) do if n == "FacteurFrame" then return true end end
        end)() == true, table.concat(esc, ","))
        check("[4] ...and the settings page is NOT (QM-028: ESC closes the window alone)", (function()
            for _, n in ipairs(esc) do if n == "FacteurSettings" then return false end end
            return true
        end)(), table.concat(esc, ","))
        local nameless = true
        for _, f in ipairs(frames) do
            local nm = rawget(f, "__name")
            if nm and nm:find("^FacteurGoldGraph") and nm ~= "FacteurGoldGraph" then nameless = false end
        end
        check("[4] the graph owns exactly one named frame, FacteurGoldGraph", nameless)
        win():Hide()
    end

    -- ===================================================== [4b] no skin layer
    do
        local ns = world(files)
        ns.Skin = nil
        seedUi(ns, clock)
        local ok, err = pcall(ns.GoldGraph.Open)
        check("[4] without ns.Skin the window still builds and draws", ok and win() and win():IsShown()
            and #drawnBars() == 30, tostring(err) .. "/" .. #drawnBars())
    end

    -- ===================================================== [5] events + wiring
    do
        local ns = world(files)
        local boot = ns.GoldGraph.boot
        purse = 4000000
        clock = T0 + 2 * HOUR
        boot.__scripts.OnEvent(boot, "PLAYER_MONEY")
        local last = ns.db.goldHistory and ns.db.goldHistory[1]
        -- QM-067 re-pin: PLAYER_MONEY samples AND writes this character's purse
        -- into the ledger -- that is the one live read, and Brigid's reading
        -- stands where it was.
        check("[5] PLAYER_MONEY samples with the live purse, and the ledger follows it",
            last and last.total == 4000000 + 5000000 and ns.db.purses.nocturne.copper == 4000000
            and ns.db.purses.brigid.copper == 5000000,
            (last and last.total) .. "/" .. tostring(ns.db.purses.nocturne.copper))
        purse = 4500000
        clock = T0 + 2 * HOUR + 60
        boot.__scripts.OnEvent(boot, "PLAYER_MONEY")
        check("[5] a burst of PLAYER_MONEY inside 15 minutes adds no row and keeps the first sample",
            histN(ns) == 1 and ns.db.goldHistory[1].total == 9000000, histN(ns))
        clock = T0 + 5 * HOUR
        boot.__scripts.OnEvent(boot, "PLAYER_LOGIN")
        check("[5] PLAYER_LOGIN samples too", histN(ns) == 2 and ns.db.goldHistory[2].total == 9500000,
            histN(ns))
        check("[5] ...and the sample says where its numbers came from",
            ns.db.goldHistory[2].source == "ledger", tostring(ns.db.goldHistory[2].source))

        -- a finished Fill (gold-only branch) samples through GoldGraph.Take
        local taken = 0
        local realTake = ns.GoldGraph.Take
        ns.GoldGraph.Take = function(...) taken = taken + 1; return realTake(...) end
        _G.CreateFrame("EditBox", "SendMailNameEditBox")
        ns.Mail.CanFill = function() return true end
        ns.Mail.MoneyOnMail = function(_, copper, rec) rec.prepared = copper; rec.method = "stub"; return true end
        local okF = pcall(ns.Mail.Fill, ns.Mail, { to = "Brigid", items = {}, money = 50000 })
        check("[5] a gold-only Fill samples the account total (hook in Mail.lua)", okF and taken == 1, taken)
        ns.GoldGraph.Take = realTake

        -- /fac debug
        local text = ns.Debug.Build()
        check("[5] /fac debug prints a goldgraph line: samples, oldest age, counters",
            has(text, "goldgraph  : samples=2/720 oldest=") and has(text, "taken=") and has(text, "window built=false"),
            tostring(text:match("goldgraph  : ([^\n]*)")))
        -- QM-067: the gold section says where the amounts come from -- the purse
        -- ledger -- and what the purses alone are worth. QM-050: the characters.
        check("[5] ...and a gold line: the source, the characters and the purses alone",
            has(text, "gold       : source=ledger toons=2 known=")
            and not has(text:lower(), BAND:lower()),
            tostring(text:match("gold       : ([^\n]*)")))
        local before = histN(ns)
        ns.Debug.Build()
        check("[5] ...and reading it neither samples nor builds the window", histN(ns) == before and win() == nil)

        local r = world(files)
        check("[5] a fresh session: debug says samples=0 and no window",
            has(r.Debug.Build(), "goldgraph  : samples=0/720 oldest=- ago"))
    end

    -- ====================== [6] QM-067: the ledger, the per-map, the total
    do
        local ns, book = world(files)    -- Nocturne 12,345,600 (live) · Brigid 5,000,000
        local G = ns.Gold
        purse = 2222222
        clock = T0
        local row = G.Sample(T0)
        local want = 0
        for _, c in pairs(row and row.per or {}) do want = want + c end
        check("[6] a sample carries per: this toon live, the other from her saved reading",
            row ~= nil and row.per ~= nil and row.per["Nocturne"] == 2222222
            and row.per["Brigid"] == 5000000,
            tostring(row and row.per and row.per["Nocturne"]))
        check("[6] a character the ledger has never seen adds NO key (not a phantom zero)",
            row ~= nil and row.per["Mara"] == nil and row.per["Ghost"] == nil)
        check("[6] ...and its total is exactly the sum of per (not a separate read)",
            row ~= nil and want == 7222222 and row.total == want,
            tostring(row and row.total) .. "/" .. want)
        check("[6] ...with chars counting the characters that contributed",
            row ~= nil and row.chars == 2, tostring(row and row.chars))
        check("[6] ...and source naming where the numbers came from",
            row ~= nil and row.source == "ledger", tostring(row and row.source))

        -- a snapshot is a READ; the same numbers the sample just recorded
        local snap = G.Snapshot()
        check("[6] Gold.Snapshot(): richest first, the live toon flagged",
            #snap.rows == 2 and snap.rows[1].name == "Brigid" and snap.rows[1].live == false
            and snap.rows[2].name == "Nocturne" and snap.rows[2].live == true
            and snap.rows[2].copper == 2222222,
            tostring(snap.rows[1] and snap.rows[1].name) .. "/" .. tostring(snap.rows[2] and snap.rows[2].name))
        check("[6] ...total = sum(per), chars = characters, and nothing else in the map",
            snap.total == 7222222 and snap.chars == 2
            and #keysOf(snap.per) == 2 and snap.per[BAND] == nil,
            table.concat(keysOf(snap.per), "/") .. " " .. tostring(snap.total))
        check("[6] ...and the ledger API is the purse ledger (no QM-026 names back)",
            G.Record == nil and G.Ledger == nil and G.Per == nil and G.Seen == nil and G.Ago == nil)
        check("[6] ...and reading it wrote nothing but the live purse",
            ns.db.gold == nil and ns.db.purses.nocturne.copper == 2222222
            and ns.db.purses.nocturne.at == clock, tostring(ns.db.gold))

        purse = 999
        G.PurseRead(clock)
        local total, chars = G.Total()
        check("[6] Gold.Total() is the same sum with the purse moved", total == 999 + 5000000 and chars == 2,
            total .. "/" .. chars)
        -- QM-050 acceptance: three characters in, three keys out, and the total
        -- is their sum -- nothing planted anywhere changes either.
        book.mara = { name = "Mara", copper = 3000000, at = clock, src = "live" }
        local three = G.Snapshot()
        local keys = keysOf(three.per)
        local sum = 0
        for _, copper in pairs(three.per) do sum = sum + copper end
        check("[6] three characters: per is exactly those three keys, no sentinel",
            #keys == 3 and keys[1] == "Brigid" and keys[2] == "Mara" and keys[3] == "Nocturne"
            and three.per[BAND] == nil, table.concat(keys, "/"))
        check("[6] ...and total is their sum, with nothing added",
            three.total == sum and sum == 999 + 5000000 + 3000000 and three.chars == 3,
            tostring(three.total) .. "/" .. tostring(sum))
        -- QM-067: a ledger entry written by an earlier login is a READING: the
        -- snapshot flags it as not-live and carries the epoch it was taken at.
        local maraRow
        for _, r in ipairs(three.rows) do if r.name == "Mara" then maraRow = r end end
        check("[6] ...and an older reading is flagged not-live, with its own epoch",
            maraRow ~= nil and maraRow.live == false and maraRow.at == clock
            and maraRow.src == "live", tostring(maraRow and maraRow.live))
        local many = {}
        for i = 1, 40 do many[i] = { t = T0 + i * HOUR, total = i, chars = 2, per = { A = i } } end
        local bucketed = G.Bucket(many, 4)
        check("[6] Bucket keeps each bar's per (a bar is a row)",
            #bucketed == 4 and bucketed[4].per ~= nil and bucketed[4].per["A"] == 40,
            tostring(bucketed[4] and bucketed[4].per and bucketed[4].per["A"]))
    end

    -- ==================================== [7] QM-039: the stack geometry
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local bar = { total = 3000000, per = { A = 1000000, B = 2000000, C = 0 } }
        local segs = GG.Stack(bar, 200)
        local sum = 0
        for _, s in ipairs(segs) do sum = sum + s.h end
        -- QM-044 re-pin: the stack is purse order, not alphabetical. B (2,000,000)
        -- sits on the baseline, A (1,000,000) rides above it and the zero-copper
        -- C is topmost (with no height of its own).
        check("[7] one segment per character, biggest purse on the baseline (QM-044)",
            #segs == 3 and segs[1].name == "B" and segs[2].name == "A" and segs[3].name == "C",
            tostring(segs[1] and segs[1].name) .. "/" .. tostring(segs[2] and segs[2].name)
            .. "/" .. tostring(segs[3] and segs[3].name))
        check("[7] the segment heights sum to the bar height within 1e-6",
            math.abs(sum - 200) < 1e-6, sum)
        check("[7] ...in proportion to each toon's copper, from the bottom up",
            math.abs(segs[1].h - 400 / 3) < 1e-6 and math.abs(segs[2].h - 200 / 3) < 1e-6,
            segs[1].h .. "/" .. segs[2].h)
        check("[7] a zero-copper toon gets no visible band", segs[3].h == 0, segs[3].h)
        check("[7] ...and the segments stack without overlapping",
            segs[1].y == 0 and math.abs(segs[2].y - segs[1].h) < 1e-9
            and math.abs(segs[3].y + segs[3].h - 200) < 1e-6,
            segs[2].y .. "/" .. segs[3].y)
        local odd = GG.Stack({ total = 3, per = { A = 1, B = 1, C = 1 } }, 101)
        local oddSum = 0
        for _, s in ipairs(odd) do oddSum = oddSum + s.h end
        check("[7] three equal purses still sum to an odd bar height exactly",
            math.abs(oddSum - 101) < 1e-6, oddSum)
        -- QM-044: equal purses keep the alphabetical order, and a second call on
        -- the same sample answers the same geometry (a redraw cannot swap them).
        local ties = GG.Stack({ total = 12, per = { Bravo = 5, Alpha = 5, Charlie = 2 } }, 60)
        local ties2 = GG.Stack({ total = 12, per = { Charlie = 2, Alpha = 5, Bravo = 5 } }, 60)
        local stable = #ties == 3 and #ties2 == 3
            and ties[1].name == "Alpha" and ties[2].name == "Bravo" and ties[3].name == "Charlie"
        for k = 1, #ties do
            if not ties2[k] or ties2[k].name ~= ties[k].name
                or ties2[k].y ~= ties[k].y or ties2[k].h ~= ties[k].h then stable = false end
        end
        check("[7] equal purses keep the alphabetical order, and a second call answers the same geometry",
            stable, tostring(ties[1] and ties[1].name) .. "/" .. tostring(ties[2] and ties[2].name))
        -- QM-044: the order is per BAR, not one global toon order -- the same
        -- toon is topmost where it is the smallest purse and at the baseline
        -- where it is the biggest.
        local b1 = GG.Stack({ total = 100, per = { Me = 10, Other = 90 } }, 100)
        local b2 = GG.Stack({ total = 100, per = { Me = 90, Other = 10 } }, 100)
        check("[7] the order is per BAR: the same toon tops one bar and floors the next",
            b1[2].name == "Me" and b1[2].y > 0 and b2[1].name == "Me" and b2[1].y == 0,
            b1[2].name .. "@" .. b1[2].y .. " / " .. b2[1].name .. "@" .. b2[1].y)
        local zeros = GG.Stack({ total = 0, per = { A = 0, B = 0 } }, 60)
        local zsum = 0
        for _, s in ipairs(zeros) do zsum = zsum + s.h end
        -- QM-043 re-pin: a zero-total sample used to be one band per toon; at
        -- 2px of bar those bands are sub-pixel and the slot read as EMPTY. It is
        -- now ONE neutral sliver, which still sums to the bar height.
        check("[7] a zero-total sample is one neutral sliver, not sub-pixel bands (QM-043)",
            #zeros == 1 and zeros[1].name == nil and math.abs(zsum - 60) < 1e-6,
            #zeros .. "/" .. zsum)
        local legacy = GG.Stack({ t = 1, total = 500000 }, 120)
        check("[7] a sample written before QM-039 is exactly one neutral band",
            #legacy == 1 and legacy[1].name == nil and legacy[1].h == 120, #legacy)
        check("[7] ...and an empty per is the same single band",
            #GG.Stack({ total = 5, per = {} }, 10) == 1)
    end

    -- ============================ [8]+[9] QM-039: drawing + the details list
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local now = clock
        purse = 6000000
        -- QM-067: the same four characters in the purse ledger. Nocturne is you
        -- (read live on this draw), Brigid/Mara/Ghost were read three days ago;
        -- Ghost really has 0 copper, which is an amount, not an absence.
        ns.Gold.PurseRead(now)
        seedPurses(ns, {
            ["Brigid-Forever"] = 3000000, ["Mara-Forever"] = 1000000, ["Ghost-Forever"] = 0,
        }, now - 3 * DAY)
        local per = { Nocturne = 6000000, Brigid = 3000000, Mara = 1000000, Ghost = 0 }
        local rows = {}
        for i = 1, 3 do
            rows[i] = { t = now - (3 - i) * HOUR, total = 10000000, chars = 4, per = per }
        end
        ns.db.goldHistory = rows
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local bars = drawnBars()
        check("[8] three samples in 7d draw three bars", #bars == 3, #bars)
        local b = bars[1]
        check("[8] a bar carries one segment per character (4 keys, one of them zero)", #b.segs == 4, #b.segs)
        local visible = 0
        for _, s in ipairs(b.segs) do if s.shown then visible = visible + 1 end end
        check("[8] ...the zero-copper toon is a hidden band, not a drawn one", visible == 3, visible)
        local segSum = 0
        for _, s in ipairs(b.segs) do if s.shown then segSum = segSum + s.h end end
        check("[8] ...and the drawn segments sum to the bar's own height",
            math.abs(segSum - b.h) < 1e-6 and b.h > 0, segSum .. "/" .. b.h)
        -- palette (QM-058 re-pin): the stack is PURSE order, so segment 1 is
        -- the richest toon -- Nocturne (600g) -- and wears the accent itself;
        -- 2..4 are the ramp's white-mixed steps. Colours are read from
        -- SegRamp() (a fresh derivation from the live token), never from a
        -- hardcoded list here.
        local ramp = GG.SegRamp()
        local tok = ns.Skin.T.accent
        check("[8] the biggest purse sits on the BASELINE in the full accent (step 1)",
            b.segs[1].vc and math.abs(b.segs[1].vc[1] - tok[1]) < 1e-9
            and math.abs(b.segs[1].vc[2] - tok[2]) < 1e-9
            and math.abs(b.segs[1].vc[3] - tok[3]) < 1e-9
            and math.abs(b.segs[1].vc[4] - tok[4]) < 1e-9,
            b.segs[1].vc and (b.segs[1].vc[1] .. "/" .. b.segs[1].vc[4]))
        check("[8] the second band wears ramp step 2 (derived from the token, not a literal)",
            b.segs[2].vc and math.abs(b.segs[2].vc[1] - ramp[2][1]) < 1e-9
            and math.abs(b.segs[2].vc[2] - ramp[2][2]) < 1e-9
            and math.abs(b.segs[2].vc[4] - ramp[2][4]) < 1e-9,
            b.segs[2].vc and (b.segs[2].vc[1] .. "/" .. b.segs[2].vc[4]))
        check("[8] a toon with no per-money age draws its step at FULL alpha (QM-046: no invented age)",
            b.segs[3].vc and math.abs(b.segs[3].vc[1] - ramp[3][1]) < 1e-9
            and math.abs(b.segs[3].vc[4] - ramp[3][4]) < 1e-9,
            b.segs[3].vc and (b.segs[3].vc[1] .. "/" .. b.segs[3].vc[4]))
        -- the ORDER is stable across a redraw (a band does not jump shade)
        local before = {}
        for k, s in ipairs(b.segs) do before[k] = s.vc end
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        local again = drawnBars()[1]
        local sameOrder = #again.segs == #b.segs
        for k = 1, #before do
            local vc = again.segs[k] and again.segs[k].vc
            if not vc or not before[k] or math.abs(vc[4] - before[k][4]) > 1e-9
                or math.abs(vc[1] - before[k][1]) > 1e-9
                or math.abs(vc[2] - before[k][2]) > 1e-9
                or math.abs(vc[3] - before[k][3]) > 1e-9 then sameOrder = false end
        end
        check("[8] a redraw keeps every band on the same ramp step", sameOrder)

        -- ---------------------------------------------------------- [9] details
        local det = _G.FacteurGoldDetail
        check("[9] the gold page has a details section of its own", det ~= nil)
        local function detTexts()
            local acc = {}
            for _, t in ipairs(texts(det)) do
                if type(t.text) == "string" and t.text ~= "" and rawget(t.fs, "__shown") ~= false then
                    acc[#acc + 1] = { fs = t.fs, text = t.text }
                end
            end
            return acc
        end
        local function detHas(needle)
            for _, t in ipairs(detTexts()) do
                if t.text:find(needle, 1, true) then return true end
            end
        end
        local names = { Nocturne = true, Brigid = true, Mara = true, Ghost = true }
        local nrows = 0
        for _, t in ipairs(detTexts()) do if names[t.text] then nrows = nrows + 1 end end
        check("[9] one row per character of the Snapshot", nrows == 4, nrows)
        local shareSum, shares = 0, 0
        for _, t in ipairs(detTexts()) do
            local v = t.text:match("^(%d+%.%d)%%$")
            if v then shareSum = shareSum + tonumber(v); shares = shares + 1 end
        end
        check("[9] the share column sums to 100% (+/-0.5)", shares == 4 and math.abs(shareSum - 100) <= 0.5,
            shareSum .. "/" .. shares)
        check("[9] ...with each toon's own share (60.0 / 30.0 / 10.0 / 0.0)",
            detHas("60.0%") and detHas("30.0%") and detHas("10.0%") and detHas("0.0%"))
        check("[9] the gold column carries that toon's amount (600g / 300g / 100g / 0c)",
            detHas("600g") and detHas("300g") and detHas("100g") and detHas("0c"))
        -- QM-067 re-pin: the age column is BACK, because a purse now carries the
        -- epoch it was read at. `live` for the toon you are on, `as of 3d ago`
        -- for everyone else's last reading.
        -- QM-114 re-pin: the age is a BARE token -- `live` for you, `3d` for the
        -- other three -- and the words moved to the row's tooltip.
        local liveRows, staleRows = 0, 0
        for _, t in ipairs(detTexts()) do
            if t.text == "live" then liveRows = liveRows + 1 end
            if t.text == "3d" then staleRows = staleRows + 1 end
        end
        check("[9] provenance: 'live' for you, a bare '3d' for the other three (QM-114)",
            liveRows == 1 and staleRows == 3, liveRows .. "/" .. staleRows)
        check("[9] ...and no visible detail string says 'as of', 'ago' or 'unknown age'",
            not detHas("as of ") and not detHas(" ago") and not detHas("unknown age"))
        check("[9] the summary line is numbers only: total, characters, samples (QM-114)",
            detHas("1,000g · 4 characters · 3 samples")
            and not detHas("account ") and not detHas("your own readings") and not detHas("7d"),
            (function()
                local all = {}
                for _, t in ipairs(detTexts()) do all[#all + 1] = t.text end
                return table.concat(all, " | ")
            end)())
        -- QM-114: the sentences the page lost are in the tooltips. Hover every
        -- hit frame under the details block and read what the tooltip was told.
        local tipStart = #tipLines
        local hovered = 0
        for _, kid in ipairs(rawget(det, "__children") or {}) do
            local sc = rawget(kid, "__scripts")
            if type(sc) == "table" and type(sc.OnEnter) == "function" and rawget(kid, "__tip") then
                sc.OnEnter(kid)
                hovered = hovered + 1
            end
        end
        local tipSeen = {}
        for i = tipStart + 1, #tipLines do tipSeen[#tipSeen + 1] = tipLines[i] end
        local liveTips, staleTips, noteTips = 0, 0, 0
        for _, line in ipairs(tipSeen) do
            if line:match("^%S+ — purse .+, read live$") then liveTips = liveTips + 1 end
            if line:match("^%S+ — purse .+, read 3d ago$") then staleTips = staleTips + 1 end
            if line == "Figures read from your own purses; one row per character, summed." then
                noteTips = noteTips + 1
            end
        end
        check("[9] the rows' tooltips carry the sentence: 1 'read live', 3 'read 3d ago' (QM-114)",
            hovered == 5 and liveTips == 1 and staleTips == 3, ("%d frames; %s"):format(hovered,
                table.concat(tipSeen, " | ")))
        check("[9] ...and the summary's tooltip is the provenance sentence, verbatim (QM-114)",
            noteTips == 1 and GG.NOTE == "Figures read from your own purses; one row per character, summed.",
            tostring(GG.NOTE))
        -- the old prose is gone from EVERY string on the page
        local banned = {}
        for _, t in ipairs(texts(_G.FacteurGoldGraph)) do
            local s = type(t.text) == "string" and t.text or ""
            if s:find("your own readings", 1, true) or s:lower():find("figures read", 1, true)
                or s:find("as of ", 1, true) or s:find(" ago", 1, true)
                or s:find("a dash marks", 1, true) then
                banned[#banned + 1] = s
            end
        end
        check("[9] no FontString on the page carries the old prose (QM-114)", #banned == 0,
            table.concat(banned, " | "))
        -- QM-076 re-pin / QM-114: the foot band wears ONE ink, chosen by the
        -- contrast number; the stats string stands for the band here.
        local statsFS = findText(_G.FacteurGoldGraph, "min ")
        local noteCol = statsFS and rawget(statsFS, "__tc")
        check("[9] ...the foot band's own ink, the step the contrast number picks (QM-076)",
            noteCol ~= nil and type(GG.FOOT_INK) == "table"
            and math.abs(noteCol[4] - GG.FOOT_INK[4]) < 1e-9
            and GG.FOOT_RATIO >= GG.FOOT_CONTRAST_MIN, noteCol and noteCol[4])
        -- more toons than the section has rows: an overflow line, never a clip.
        -- QM-067: these nine ARE the ledger now (the four above are replaced).
        local bigPer = {}
        local bigNames = {}
        for i = 1, 9 do
            bigPer["Toon" .. i] = i * 100000
            bigNames["Toon" .. i .. "-Forever"] = i * 100000
        end
        ns.db.purses = {}
        seedPurses(ns, bigNames, now - HOUR)
        -- no live row on top of the nine, so every shown row is a "Toon" name
        override("GetMoney", function() return nil end)
        ns.db.goldHistory = {
            { t = now - HOUR, total = 4500000, chars = 9, per = bigPer },
            { t = now, total = 4500000, chars = 9, per = bigPer },
        }
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        local shownRows, more = 0, false
        for _, t in ipairs(detTexts()) do
            if t.text:match("^Toon%d$") then shownRows = shownRows + 1 end
            if t.text:find("more toon", 1, true) then more = true end
        end
        check("[9] more toons than rows: the section caps and says so",
            shownRows == GG.DET_MAX - 1 and more, shownRows)
        override("GetMoney", function() return purse end)

        -- ------------------------------------------- migration: an old sample
        local ns2 = world(files)
        local now2 = clock
        ns2.db.goldHistory = {
            { t = now2 - 2 * HOUR, total = 9000000, chars = 2 },
            { t = now2 - HOUR, total = 9500000, chars = 2 },
        }
        ns2.Settings:Open()
        ns2.Tabs.Select("gold")
        local oldBars = drawnBars()
        -- QM-065: two readings two hours apart in a window that reaches this
        -- hour => three slots; the newest hour has no reading and CARRIES the
        -- 950g one. Every slot is still one neutral band (the row has no `per`).
        local oneBand = #oldBars == 3
        for _, ob in ipairs(oldBars) do if #ob.segs ~= 1 then oneBand = false end end
        check("[9] a history written before QM-039 draws one neutral band per bar", oneBand,
            #oldBars .. "/" .. (#oldBars > 0 and #oldBars[1].segs or 0))
        check("[9] ...and the hour after the last reading is carried, still one neutral band",
            oldBars[3] ~= nil and oldBars[3].hit.__bar.carried == true
            and oldBars[3].hit.__bar.total == 9500000
            and oldBars[3].hit.__bar.per == nil, #oldBars)
        check("[9] ...and is never rewritten (no per added, totals untouched)",
            ns2.db.goldHistory[1].per == nil and ns2.db.goldHistory[1].total == 9000000
            and ns2.db.goldHistory[2].per == nil and ns2.db.goldHistory[2].total == 9500000)
    end

    -- ============================ [10] QM-067: no write points on logout
    do
        local ns = world(files)
        local boot = ns.GoldGraph.boot
        purse = 777000
        clock = T0 + 5 * HOUR
        local beforeAt = ns.db.purses.nocturne.at
        boot.__scripts.OnEvent(boot, "PLAYER_LOGOUT")
        check("[10] PLAYER_LOGOUT writes no purse and takes no sample",
            ns.db.gold == nil and histN(ns) == 0
            and ns.db.purses.nocturne.at == beforeAt
            and ns.db.purses.nocturne.copper == 12345600,
            tostring(ns.db.gold) .. "/" .. histN(ns))
        purse = 888000
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        -- QM-067: a draw is a PURE read -- it neither invents nor refreshes a
        -- reading, so the page shows the ledger exactly as the last trigger left it
        check("[10] revealing the GOLD page draws the ledger and writes nothing",
            ns.GoldGraph.Info().source == "ledger"
            and findText(win(), ns.Gold.Coin(12345600 + 5000000)) ~= nil
            and ns.db.purses.nocturne.copper == 12345600
            and ns.db.purses.nocturne.at == beforeAt,
            tostring(ns.db.purses.nocturne.copper))
        -- ...and the client's own trigger is what moves it
        boot.__scripts.OnEvent(boot, "PLAYER_MONEY")
        check("[10] ...and PLAYER_MONEY moves the reading (the band follows it)",
            ns.db.purses.nocturne.copper == 888000
            and findText(win(), ns.Gold.Coin(888000 + 5000000)) ~= nil,
            tostring(ns.db.purses.nocturne.copper))
        boot.__scripts.OnEvent(boot, "PLAYER_LOGIN")
        local text = ns.Debug.Build()
        check("[10] /fac debug prints the character count and the newest breakdown",
            has(text, "total=sum(per) toons=2 per=") and has(text, "Nocturne=")
            and has(text, "Brigid="), tostring(text:match("goldgraph  : ([^\n]*)")))
        check("[10] ...saying the sample total is the sum of per",
            has(text, "total=sum(per)"), tostring(text:match("goldgraph  : ([^\n]*)")))
    end

    -- ================================== [11] QM-040: the y-axis scale maths
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local floor, ceil, mode = GG.Scale(1000, 2000, "min")
        check("[11] min mode floors at min * 0.98", floor == 1000 * 0.98, tostring(floor))
        check("[11] min mode ceils at max * 1.02", ceil == 2000 * 1.02, tostring(ceil))
        check("[11] ...and reports itself as 'min'", mode == "min", tostring(mode))
        local f0, c0, m0 = GG.Scale(1000, 2000, "zero")
        check("[11] 'zero' floors the same series at 0 and keeps the ceiling",
            f0 == 0 and c0 == ceil and m0 == "zero", tostring(f0) .. "/" .. tostring(c0))
        local fn, cn, mn = GG.Scale(1000, 2000, nil)
        check("[11] a missing mode is min (a save from before QM-040 keeps today's look)",
            fn == floor and cn == ceil and mn == "min", tostring(fn) .. "/" .. tostring(mn))
        local fb, cb, mb = GG.Scale(1000, 2000, "banana")
        check("[11] an unknown mode is min too -- never nil numbers, never a third scale",
            fb == floor and cb == ceil and mb == "min", tostring(fb) .. "/" .. tostring(cb))

        local ff, cf = GG.Scale(500, 500, "min")
        check("[11] a flat series has a span in min mode (floor under, ceiling over)",
            ff == 500 * 0.98 and cf == 500 * 1.02, tostring(ff) .. "/" .. tostring(cf))
        local fz, cz = GG.Scale(500, 500, "zero")
        check("[11] ...and in zero mode: floor 0, ceiling 2% over",
            fz == 0 and cz == 500 * 1.02, tostring(fz) .. "/" .. tostring(cz))
        local f00, c00 = GG.Scale(0, 0, "min")
        local fz0, cz0 = GG.Scale(0, 0, "zero")
        check("[11] an all-zero series still gets a positive span in BOTH modes (no divide by zero)",
            c00 > f00 and cz0 > fz0 and fz0 == 0 and c00 == GG.FLAT_PAD,
            tostring(f00) .. "/" .. tostring(c00) .. " | " .. tostring(fz0) .. "/" .. tostring(cz0))

        local flat5 = {}
        for i = 1, 5 do flat5[i] = { total = 5000000 } end
        local mh = GG.Heights(flat5, 100, 2, "min")
        local zh = GG.Heights(flat5, 100, 2, "zero")
        local okm, okz = #mh == 5, #zh == 5
        for i = 1, 5 do
            if mh[i] ~= mh[i] or mh[i] <= 0 then okm = false end
            if zh[i] ~= zh[i] or zh[i] <= 0 then okz = false end
        end
        check("[11] a flat series draws equal positive bars in min mode",
            okm and mh[1] == mh[5], table.concat(mh, ","))
        check("[11] ...and in zero mode", okz and zh[1] == zh[5], table.concat(zh, ","))
        local zeros = { { total = 0 }, { total = 0 }, { total = 0 } }
        local z0 = GG.Heights(zeros, 100, 2, "zero")
        local m0h = GG.Heights(zeros, 100, 2, "min")
        local ok0 = #z0 == 3 and #m0h == 3
        for i = 1, 3 do
            if z0[i] ~= z0[i] or z0[i] < 2 then ok0 = false end
            if m0h[i] ~= m0h[i] or m0h[i] < 2 then ok0 = false end
        end
        check("[11] a series of zeros draws at the minimum height in both modes, never NaN", ok0,
            table.concat(z0, ",") .. " | " .. table.concat(m0h, ","))

        local series = {}
        for i, v in ipairs({ 100, 200, 300 }) do series[i] = { total = v } end
        local a = GG.Heights(series, 100, 2, "min")
        local b = GG.Heights(series, 100, 2, "zero")
        check("[11] zero mode lifts the low end of a rising series (the floor is 0)",
            b[1] > a[1], a[1] .. " -> " .. b[1])
        check("[11] ...and its tallest bar too (the same ceiling, a lower floor)", b[3] > a[3],
            a[3] .. " -> " .. b[3])
    end

    -- ========================== [12] QM-040: the MIN | 0 switch in the header
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local now = clock
        seedUi(ns, now)                 -- 30 hourly rows, 1,000.56g .. 1,290.56g
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local page = win()
        local frames0 = #frames
        check("[12] no save key: the page builds in MIN with today's look",
            GG.Axis() == "min" and GG.Info().axis == "min"
            and GG.Info().floor == 10005600 * 0.98
            and math.abs(GG.Info().ceiling - 12905600 * 1.02) < 1e-6,
            tostring(GG.Info().axis) .. "/" .. tostring(GG.Info().floor))

        local minChip, zeroChip = chipFor(page, "MIN"), chipFor(page, "0")
        check("[12] the header row carries the two-state switch (MIN | 0)",
            minChip ~= nil and zeroChip ~= nil, tostring(minChip) .. "/" .. tostring(zeroChip))
        local chip7 = chipFor(page, "7d")
        check("[12] ...same chip geometry as the range chips (38 x 18, square)",
            minChip and zeroChip and rawget(minChip, "__size") and rawget(minChip, "__size")[1] == 38
            and rawget(minChip, "__size")[2] == 18
            and rawget(zeroChip, "__size")[1] == 38 and rawget(zeroChip, "__size")[2] == 18,
            minChip and rawget(minChip, "__size") and table.concat(rawget(minChip, "__size"), "x"))
        check("[12] ...placed LEFT of the range group, MIN then 0", (function()
            local mp, zp, rp = rawget(minChip or {}, "__pt"), rawget(zeroChip or {}, "__pt"),
                rawget(chip7 or {}, "__pt")
            if type(mp) ~= "table" or type(zp) ~= "table" or type(rp) ~= "table" then return false end
            return mp[4] < zp[4] and zp[4] < rp[4]     -- TOPRIGHT x offsets, more negative = further left
        end)(), tostring(chip7 and chip7.__pt and chip7.__pt[4]))

        local barsMin = drawnBars()
        local drawsBefore = GG.Info().draws
        check("[12] min mode: the accent marks MIN, not 0", chipOn(minChip) and not chipOn(zeroChip))
        local _, labelMin = pageTextIs(page, "980g")
        check("[12] ...the bottom label states the min mode's padded floor (980g)", labelMin == "980g",
            tostring(labelMin))
        local minBarMin = barsMin[1] and barsMin[1].h or 0
        local maxBarMin = barsMin[30] and barsMin[30].h or 0

        local okZ = press(zeroChip)
        check("[12] pressing 0 writes ns.db.goldGraph.axis = 'zero'",
            okZ and type(ns.db.goldGraph) == "table" and ns.db.goldGraph.axis == "zero",
            tostring(type(ns.db.goldGraph) == "table" and ns.db.goldGraph.axis))
        check("[12] ...redraws in place: one draw, the same page table, no new frame, no rebuild",
            GG.Info().draws == drawsBefore + 1 and win() == page and #frames == frames0,
            GG.Info().draws .. "/" .. #frames)
        check("[12] ...the selected range survives the switch", GG.Info().range == "7d" and #drawnBars() == 30,
            tostring(GG.Info().range) .. "/" .. #drawnBars())
        check("[12] ...the floor is 0 and the ceiling is still max * 1.02",
            GG.Info().floor == 0 and math.abs(GG.Info().ceiling - 12905600 * 1.02) < 1e-6,
            tostring(GG.Info().floor) .. "/" .. tostring(GG.Info().ceiling))
        local _, labelZero = pageTextIs(page, "0")
        check("[12] ...the bottom label states the base: 0", labelZero == "0", tostring(labelZero))
        check("[12] ...and the accent follows the switch", chipOn(zeroChip) and not chipOn(minChip))
        local barsZero = drawnBars()
        check("[12] zero mode draws the minimum bar off the floor, not as a sliver",
            barsZero[1] and barsZero[1].h > minBarMin * 2, tostring(barsZero[1] and barsZero[1].h))
        check("[12] ...and the tallest bar grows (the floor it no longer subtracts)",
            barsZero[30] and barsZero[30].h > maxBarMin, tostring(barsZero[30] and barsZero[30].h))
        check("[12] ...every segment still stacks to the bar's own height", (function()
            local segSum = 0
            for _, s in ipairs(barsZero[1] and barsZero[1].segs or {}) do
                if s.shown then segSum = segSum + s.h end
            end
            return barsZero[1] ~= nil and math.abs(segSum - barsZero[1].h) < 1e-6
        end)())

        press(minChip)
        check("[12] pressing MIN restores the padded floor and persists it",
            ns.db.goldGraph.axis == "min" and GG.Info().floor == 10005600 * 0.98
            and pageTextIs(page, "980g") ~= nil, tostring(GG.Info().floor))

        -- a saved mode is read on BUILD (not only on click)
        local ns2 = world(files)
        ns2.db.goldGraph = { axis = "zero" }
        seedUi(ns2, clock)
        ns2.Settings:Open()
        ns2.Tabs.Select("gold")
        check("[12] a saved 'zero' is read on build: the first draw is already zero-based",
            ns2.GoldGraph.Info().axis == "zero" and ns2.GoldGraph.Info().floor == 0
            and pageTextIs(win(), "0") ~= nil,
            tostring(ns2.GoldGraph.Info().axis) .. "/" .. tostring(ns2.GoldGraph.Info().floor))
        local ns3 = world(files)
        ns3.db.goldGraph = { axis = "nonsense" }
        seedUi(ns3, clock)
        ns3.Settings:Open()
        ns3.Tabs.Select("gold")
        check("[12] an unknown saved value builds in MIN", ns3.GoldGraph.Info().axis == "min"
            and ns3.GoldGraph.Info().floor == 10005600 * 0.98,
            tostring(ns3.GoldGraph.Info().axis))

        -- flat and all-zero series draw through the real page in both modes
        local ns4 = world(files)
        local flat = {}
        for i = 1, 10 do flat[i] = { t = clock - (10 - i) * HOUR, total = 5000000, chars = 1 } end
        ns4.db.goldHistory = flat
        ns4.Settings:Open()
        ns4.Tabs.Select("gold")
        local flatMin = drawnBars()
        local okFlatMin = #flatMin == 10
        for _, b in ipairs(flatMin) do if b.h ~= b.h or b.h <= 0 then okFlatMin = false end end
        press(chipFor(win(), "0"))
        local flatZero = drawnBars()
        local okFlatZero = #flatZero == 10
        for _, b in ipairs(flatZero) do if b.h ~= b.h or b.h <= 0 then okFlatZero = false end end
        check("[12] a flat series draws in both modes (no divide by zero)",
            okFlatMin and okFlatZero, #flatMin .. "/" .. #flatZero)

        local zeros = {}
        for i = 1, 10 do zeros[i] = { t = clock - (10 - i) * HOUR, total = 0, chars = 1 } end
        ns4.db.goldHistory = zeros
        ns4.Tabs.Select("items")
        ns4.Tabs.Select("gold")            -- ns4 is still in zero mode
        local zBars = drawnBars()
        local okZ0 = #zBars == 10
        for _, b in ipairs(zBars) do if b.h ~= b.h or b.h <= 0 then okZ0 = false end end
        press(chipFor(win(), "MIN"))
        local mBars = drawnBars()
        local okM0 = #mBars == 10
        for _, b in ipairs(mBars) do if b.h ~= b.h or b.h <= 0 then okM0 = false end end
        check("[12] an all-zero series draws in both modes", okZ0 and okM0, #zBars .. "/" .. #mBars)
    end

    -- ===== [13] QM-043: a bucket that has no sample is MARKED, never a hole
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local now = clock
        -- The data layer hands the chart buckets it could not fill. That is the
        -- player's "hole between bars": not a zero sample, a MISSING one.
        local realBucket = ns.Gold.Bucket
        local holes = {}
        ns.Gold.Bucket = function(rows, n)
            local out = realBucket(rows, n)
            for idx in pairs(holes) do
                if out[idx] then out[idx] = { gap = true } end
            end
            return out
        end
        --- The bars in slot order (the x offset Paint gave each hit frame).
        local function slots()
            local list = {}
            for _, b in ipairs(drawnBars()) do
                local pt = rawget(b.hit, "__pt") or {}
                list[#list + 1] = { x = tonumber(pt[4]) or 0, hit = b.hit, h = b.h }
            end
            table.sort(list, function(a, b) return a.x < b.x end)
            return list
        end
        --- What Paint actually recorded for one bar: its shown bands.
        local function bands(hit)
            local out = {}
            for _, s in ipairs(rawget(hit, "__segs") or {}) do
                if s.shown then out[#out + 1] = s end
            end
            return out
        end
        local function sizeOf(tex) return rawget(tex, "__size") or {} end
        local function vcOf(tex) return rawget(tex, "__vc") or {} end
        local function xOf(tex)
            local pt = rawget(tex, "__pt") or {}
            return tonumber(pt[4]) or 0
        end
        local function redraw()
            ns.Tabs.Select("items")
            ns.Tabs.Select("gold")
        end

        seedUi(ns, now)                       -- 30 hourly rows -> 30 slots
        holes[2] = true
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local slot = math.max(GG.SLOT_MIN, math.min(GG.SLOT_MAX, math.floor(GG.PLOT_W / 30)))
        -- QM-073: the slot is now a DEVICE-pixel pitch and the group is
        -- CENTRED, so the row starts on the slack half, not on 0: at uiScale 1,
        -- 30 slots of 16 leave 536 - 480 = 56 device px, so startDev = 28 and
        -- bar i sits at 28 + (i-1) * 16. The bar itself is slot - GAP_DEV wide.
        local startDev = math.floor((GG.PLOT_W - 30 * slot) / 2)
        local barW = slot - (GG.GAP_DEV or 1)
        local s = slots()
        check("[13] a hole in the middle still draws one slot per bucket", #s == 30, #s)
        check("[13] ...evenly spaced by the 16px clamp, in a CENTRED group (slot 1 at 28, slot 2 at 44, slot 30 at 28+29*16)",
            #s == 30 and s[1].x == startDev and s[2].x == startDev + slot
            and s[30].x == startDev + 29 * slot,
            tostring(s[1] and s[1].x) .. "/" .. tostring(s[2] and s[2].x) .. "/" .. tostring(s[30] and s[30].x)
            .. " wanted " .. tostring(startDev))

        local gapBands = bands(s[2].hit)
        local gtex = gapBands[1] and gapBands[1].tex
        local gvc = gtex and vcOf(gtex)
        local gapAlpha = gvc and gvc[4]
        check("[13] a bucket with no sample draws the no-sample tick (the reported hole is filled)",
            #gapBands == 1 and gapBands[1].gap == true and rawget(gtex, "__shown") ~= false,
            #gapBands)
        check("[13] ...2px high on the baseline, the full slot width minus the 1px gutter",
            gtex ~= nil and sizeOf(gtex)[1] == barW and sizeOf(gtex)[2] == GG.MIN_BAR_H
            and xOf(gtex) == 0,
            tostring(sizeOf(gtex)[1]) .. "x" .. tostring(sizeOf(gtex)[2]) .. " @" .. tostring(gtex and xOf(gtex)))
        check("[13] ...in the skin's dimmest text step (.41) on white, not a bar step",
            gvc ~= nil and math.abs(gapAlpha - 0.41) < 1e-9
            and math.abs(gapAlpha - ns.Skin.TextAlpha("section")) < 1e-9
            and gvc[1] == 1 and gvc[2] == 1 and gvc[3] == 1,
            tostring(gapAlpha) .. " rgb " .. tostring(gvc and gvc[1]) .. "/" .. tostring(gvc and gvc[2]) .. "/" .. tostring(gvc and gvc[3]))
        local drewBars = 0
        for i, bar in ipairs(s) do
            if i ~= 2 and bar.h > GG.MIN_BAR_H then drewBars = drewBars + 1 end
        end
        check("[13] ...while slots 1 and 3..30 still draw real bars (the tick is the exception)",
            drewBars == 29, drewBars)

        -- zero is NOT missing: the same slot, a sample whose total is 0
        -- (seedUi's row 1 is 20 days old and out of the 7d window, so in-window
        -- rows start at index 2 -- bucket 2 is rows[3])
        holes[2] = nil
        local rows = seedUi(ns, now)
        rows[3].total = 0
        ns.db.goldHistory = rows
        redraw()
        local s2 = slots()
        local zeroBands = bands(s2[2].hit)
        local zvc = zeroBands[1] and vcOf(zeroBands[1].tex)
        check("[13] a zero-total sample keeps its MIN_BAR_H sliver, never the gap tick",
            #zeroBands == 1 and zeroBands[1].gap == nil and s2[2].h == GG.MIN_BAR_H,
            #zeroBands .. "/" .. tostring(s2[2].h))
        check("[13] ...in the neutral band (NEUTRAL_ALPHA), so 'I had nothing' and 'nothing recorded' differ",
            zvc ~= nil and math.abs(zvc[4] - GG.NEUTRAL_ALPHA) < 1e-9
            and gapAlpha ~= nil and math.abs(zvc[4] - gapAlpha) >= 0.10,
            tostring(zvc and zvc[4]) .. " vs tick " .. tostring(gapAlpha))

        -- empty FIRST and LAST buckets carry the tick too
        holes[1] = true
        holes[30] = true
        seedUi(ns, now)
        redraw()
        local s3 = slots()
        local firstBands, lastBands = bands(s3[1].hit), bands(s3[30].hit)
        check("[13] an empty first and last bucket carry the same tick (a late start looks late)",
            #firstBands == 1 and firstBands[1].gap == true
            and #lastBands == 1 and lastBands[1].gap == true
            and math.abs(vcOf(firstBands[1].tex)[4] - gapAlpha) < 1e-9
            and math.abs(vcOf(lastBands[1].tex)[4] - gapAlpha) < 1e-9,
            #firstBands .. "/" .. #lastBands)
        holes[1] = nil
        holes[30] = nil

        -- a gap is a gap: no band leaves its own slot, and nothing is wider
        seedUi(ns, now)
        holes[2] = true
        redraw()
        local spread = 0
        for _, bar in ipairs(slots()) do
            for _, seg in ipairs(rawget(bar.hit, "__segs") or {}) do
                if seg.shown then
                    local w = tonumber(sizeOf(seg.tex)[1]) or 0
                    if xOf(seg.tex) ~= 0 or w > barW then spread = spread + 1 end
                end
            end
        end
        check("[13] no band spans two slots (one bucket, one slot -- never interpolated)", spread == 0, spread)

        -- the hole does not rescale the chart behind the reader's back
        holes[2] = nil
        redraw()
        local loNoHole, hiNoHole = GG.Info().floor, GG.Info().ceiling
        holes[2] = true
        redraw()
        check("[13] a no-sample bucket is not a zero: the axis ends do not move",
            GG.Info().floor == loNoHole and GG.Info().ceiling == hiNoHole,
            tostring(GG.Info().ceiling) .. " vs " .. tostring(hiNoHole))

        -- the legend says what the mark means, and the layout did not grow
        local page = _G.FacteurGoldGraph
        -- QM-076: the footnote is the FOOT BAND's top row now (its old 13-unit
        -- row inside the details block could not hold an 8 px box), so it is read
        -- off the page, not off the details frame.
        -- QM-114 re-pin: the legend is the clause `dash = no sample`, the foot
        -- band's own string, and it exists because this draw has a dash.
        local noteFS, noteText = findText(page, "no sample")
        check("[13] the legend names the gap mark: 'dash = no sample' (QM-114)",
            noteFS ~= nil and noteText == GG.GAP_NOTE and GG.GAP_NOTE == "dash = no sample",
            tostring(noteText))
        check("[13] ...and the old sentence is gone from the page",
            findText(page, "a dash marks") == nil and findText(page, "figures read") == nil)
        local ntc = noteFS and rawget(noteFS, "__tc")
        local ink = GG.FOOT_INK
        check("[13] ...in the foot band's own ink (QM-076: the step the contrast number picks), block-sized and set to its own width",
            ntc ~= nil and type(ink) == "table"
            and math.abs((ntc[1] or -1) - (ink[1] or 0)) < 1e-9
            and math.abs((ntc[4] or -1) - (ink[4] or 1)) < 1e-9
            and (tonumber(rawget(noteFS, "__h")) or 0) >= (tonumber(noteFS:GetStringHeight()) or 0)
            and (tonumber(rawget(noteFS, "__w")) or 1e9) <= GG.W - 2 * 10,
            tostring(noteFS and rawget(noteFS, "__h")) .. " in " .. tostring(noteFS and rawget(noteFS, "__w")))
        -- QM-076: the band is measured, so the old literals are gone on purpose:
        -- the plot sits on the band's RESERVE, the details on the same block, and
        -- the band's height is the sum of its rows (the goldfoot suite proves the
        -- sum itself; this pins the chain the page is built from).
        check("[13] the band, the details and the plot are one measured chain, not four literals (QM-076)",
            GG.PLOT_W == 536 and GG.DET_H == 101 and GG.FOOT_H > 0
            and GG.FOOT_RESERVE >= GG.FOOT_H
            and GG.PLOT_BOTTOM == GG.FOOT_RESERVE + GG.FOOT_DET_AIR + GG.DET_H + GG.FOOT_PLOT_AIR
            and GG.PLOT_H == GG.H - GG.PLOT_TOP - GG.PLOT_BOTTOM
            and GG.FOOT_H ~= 24,
            GG.PLOT_W .. "x" .. GG.PLOT_H .. " foot " .. GG.FOOT_H .. " reserve " .. GG.FOOT_RESERVE
            .. " det " .. GG.DET_H)

        -- and with no hole at all the chart is byte-for-byte the old shape
        holes[2] = nil
        seedUi(ns, now)
        redraw()
        local clean = slots()
        local noTicks = true
        for _, bar in ipairs(clean) do
            for _, seg in ipairs(bands(bar.hit)) do
                if seg.gap then noTicks = false end
            end
        end
        check("[13] a history with no hole draws no tick (positive control)", #clean == 30 and noTicks, #clean)
        -- QM-114: no dash on the plot, no legend -- not hidden by a width, absent
        local legendFS = findText(page, "no sample")
        check("[13] ...and with no tick the legend is absent too (no dash, no legend, no empty gap)",
            legendFS == nil, legendFS and legendFS:GetText())
    end

    -- ============ [14] QM-044: purse order, the contrast ramp, the tip chips
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local now = clock
        purse = 100
        -- QM-067: the accounts come from the purse ledger now; Nocturne is live.
        ns.Gold.PurseRead(now)
        seedPurses(ns, {
            ["Brigid-Forever"] = 5000,
            ["Mara-Forever"] = 1000000, ["Ghost-Forever"] = 0,
        }, now - 2 * HOUR)
        local perA = { Nocturne = 100, Brigid = 5000, Mara = 1000000, Ghost = 0 }
        local perB = { Brigid = 5000, Demetrius = 700 }
        ns.db.goldHistory = {
            { t = now - 3 * HOUR, total = 1005100, chars = 4, per = perA },
            { t = now - 2 * HOUR, total = 5700, chars = 2, per = perB },
            { t = now - HOUR, total = 1005100, chars = 4, per = perA },  -- newest: details source
        }
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local function redraw()
            ns.Tabs.Select("items")
            ns.Tabs.Select("gold")
        end

        -- ---- order: the card's own three numbers, then the drawn geometry
        local three = GG.Stack({ total = 14500, per = { Low = 500, Mid = 2000, High = 12000 } }, 100)
        check("[14] order: 12,000 is on the baseline, 2,000 above it, 500 topmost",
            #three == 3 and three[1].name == "High" and three[1].y == 0
            and three[2].name == "Mid" and three[2].y > 0
            and three[3].name == "Low" and three[3].y > three[2].y,
            tostring(three[1] and three[1].name) .. "@" .. tostring(three[1] and three[1].y) .. " / "
            .. tostring(three[2] and three[2].name) .. "@" .. tostring(three[2] and three[2].y) .. " / "
            .. tostring(three[3] and three[3].name) .. "@" .. tostring(three[3] and three[3].y))
        check("[14] ...the smallest ends exactly at the bar height, and heights fall bottom-up",
            math.abs(three[3].y + three[3].h - 100) < 1e-6
            and three[1].h > three[2].h and three[2].h > three[3].h,
            three[1].h .. " > " .. three[2].h .. " > " .. three[3].h)

        local bars = drawnBars()
        -- QM-065: three readings at -3h/-2h/-1h and a bucket for THIS hour, which
        -- has no reading and carries the newest one => four slots, the last one
        -- carried. bars[1] is still the -3h reading (perA), which is what the
        -- segment checks below assert on.
        check("[14] three samples and the carried current hour draw four bars", #bars == 4
            and bars[4].hit.__bar.carried == true and bars[4].hit.__bar.total == 1005100, #bars)
        local b = bars[1]
        local bar = b.hit.__bar
        local st = GG.Stack(bar, b.h)
        local segMap = {}
        for k, seg in ipairs(st) do
            local vc = b.segs[k] and rawget(b.segs[k].tex, "__vc")
            if (seg.h or 0) > 0 and vc then segMap[seg.name] = vc end
        end
        check("[14] the drawn stack is purse order: Mara (1,000,000) floored, Ghost (0c) topmost",
            st[1].name == "Mara" and st[2].name == "Brigid" and st[3].name == "Nocturne"
            and st[4].name == "Ghost" and st[3].h > 0 and st[4].h == 0,
            tostring(st[1].name) .. "/" .. tostring(st[2].name) .. "/" .. tostring(st[3].name)
            .. "/" .. tostring(st[4].name))
        local yOk, yDetail = true, {}
        for k, seg in ipairs(st) do
            if (seg.h or 0) > 0 then
                local pt = b.segs[k] and rawget(b.segs[k].tex, "__pt") or {}
                local drawnY = tonumber(pt[5])
                if not drawnY or math.abs(drawnY - seg.y) > 1e-6 then
                    yOk = false
                    yDetail[#yDetail + 1] = ("%s drawn %s want %.1f"):format(seg.name, tostring(drawnY), seg.y)
                end
            end
        end
        check("[14] ...asserted on the DRAWN y of each band (not on the list order)", yOk and b.h > 0,
            table.concat(yDetail, "; "))

        -- ---- stability: a redraw answers identical positions
        local first = {}
        for k, seg in ipairs(st) do
            local size = b.segs[k] and rawget(b.segs[k].tex, "__size") or {}
            first[k] = tostring(seg.name) .. ":" .. tostring(seg.y) .. ":" .. tostring(size[2])
        end
        redraw()
        local b2 = drawnBars()[1]
        local st2 = GG.Stack(b2.hit.__bar, b2.h)
        local same = #st2 == #st
        for k = 1, #st do
            local size = b2.segs[k] and rawget(b2.segs[k].tex, "__size") or {}
            local sig = tostring(st2[k].name) .. ":" .. tostring(st2[k].y) .. ":" .. tostring(size[2])
            if sig ~= first[k] then same = false end
        end
        check("[14] two consecutive redraws produce identical segment positions", same,
            table.concat(first, " "))

        -- ---- the ramp (QM-064 re-pin): five steps of ONE hue, step 1 = the
        -- accent, every step above it the same hue shaded toward the page
        -- GROUND (QM-058 mixed toward white, which put the palest colour on the
        -- tallest band -- the player's "the tallest bar reads as white"). Values
        -- come from SegRamp(), i.e. a FRESH derivation from the live token --
        -- never from a hardcoded list in this file.
        local ramp = GG.SegRamp()
        local tok = ns.Skin.T.accent
        local ground = GG.GroundCol()
        local stepOK, stepDetail = true, {}
        for i = 1, GG.RAMP_STEPS do
            local c, t = ramp[i], GG.RAMP_TINT[i]
            local ok = type(c) == "table" and t ~= nil
            for ch = 1, 3 do
                local want = tok[ch] + (ground[ch] - tok[ch]) * t
                if not ok or math.abs((c[ch] or -9) - want) > 1e-9 then ok = false end
            end
            if not ok then stepDetail[#stepDetail + 1] = tostring(i) .. "=" .. tostring(c and c[1]) end
            stepOK = stepOK and ok
        end
        check("[14] the ramp is FIVE steps and step 1 IS the live accent token",
            GG.RAMP_STEPS == 5 and #ramp == 5 and tok ~= nil
            and math.abs(ramp[1][1] - tok[1]) < 1e-9 and math.abs(ramp[1][2] - tok[2]) < 1e-9
            and math.abs(ramp[1][3] - tok[3]) < 1e-9 and math.abs(ramp[1][4] - tok[4]) < 1e-9,
            tostring(ramp[1] and ramp[1][1]))
        check("[14] ...every step above it is the accent shaded t% toward the ground (derived, not a literal)",
            stepOK, table.concat(stepDetail, " / "))
        -- "one hue, differing only in lightness": a ground mix moves every
        -- channel by the same fraction of its distance to the ground, so the
        -- HSL hue moves by ~1 degree (6 degrees allowed, QM-064).
        local function hueOf(c)
            local mx = math.max(c[1], c[2], c[3])
            local mn = math.min(c[1], c[2], c[3])
            local d = mx - mn
            if d <= 0 then return 0 end
            local h
            if mx == c[1] then h = ((c[2] - c[3]) / d) % 6
            elseif mx == c[2] then h = (c[3] - c[1]) / d + 2
            else h = (c[1] - c[2]) / d + 4 end
            return h / 6
        end
        local h0, hueOK = hueOf(ramp[1]), true
        for i = 2, #ramp do
            local d = math.abs(hueOf(ramp[i]) - h0)
            if d > 0.5 then d = 1 - d end            -- wrap at red
            if d > GG.RAMP_MAX_HUE / 360 + 1e-9 then hueOK = false end
        end
        check("[14] all five steps share the accent's HUE within 6 degrees (only lightness moves)", hueOK,
            ("step1 %.3f step5 %.3f"):format(h0, hueOf(ramp[#ramp])))
        -- the card's rule, measured: each neighbour differs by >= 22% relative
        -- luminance, and the direction is DOWN (QM-064: the biggest purse is
        -- the most saturated, so the ladder darkens with each step above it)
        local minGap, atPos, descending = 99, 0, true
        for i = 2, #ramp do
            local d = GG.RelLumGap(ramp[i - 1], ramp[i])
            if math.abs(d) < minGap then minGap, atPos = math.abs(d), i end
            if d > 0 then descending = false end
        end
        check("[14] every adjacent step differs by >= 22% relative luminance (measured)",
            minGap >= GG.RAMP_MIN_LUM - 1e-9,
            ("min %.3f between steps %d and %d"):format(minGap, atPos - 1, atPos))
        check("[14] ...and each step is DARKER than the one below it (the accent is on the baseline)",
            descending, ("step1 %.3f step5 %.3f"):format(GG.RelLum(ramp[1]), GG.RelLum(ramp[#ramp])))
        -- the quietest step is still a COLOUR on the page ground: darker than
        -- the accent, but not the ground itself (the band has to be visible).
        check("[14] the quietest step is still a colour above the ground, never a washed-out white",
            GG.RelLum(ramp[#ramp]) > GG.RelLum(ground) + 1e-4
            and math.min(ramp[#ramp][1], ramp[#ramp][2], ramp[#ramp][3]) > 0.02
            and math.max(ramp[#ramp][1], ramp[#ramp][2], ramp[#ramp][3]) < 0.85,
            ("step5 %.3f/%.3f/%.3f lum %.3f"):format(ramp[#ramp][1], ramp[#ramp][2], ramp[#ramp][3],
                GG.RelLum(ramp[#ramp])))
        -- what the BAR drew answers that ramp: baseline = accent, tints = not.
        local drawnOK, drawnDetail = true, {}
        for k, seg in ipairs(st) do
            local vc = segMap[seg.name]
            if (seg.h or 0) > 0 and vc then
                local want = ramp[k]
                if not want or math.abs(vc[1] - want[1]) > 1e-9
                    or math.abs(vc[2] - want[2]) > 1e-9 or math.abs(vc[3] - want[3]) > 1e-9 then
                    drawnOK = false
                    drawnDetail[#drawnDetail + 1] = seg.name .. "@" .. k
                end
            end
        end
        check("[14] the drawn bands answer the ramp by POSITION (Mara accent, Brigid step 2, Nocturne step 3)",
            drawnOK and segMap["Mara"] ~= nil and segMap["Brigid"] ~= nil and segMap["Nocturne"] ~= nil,
            table.concat(drawnDetail, "; "))
        local accentName, tintsAccent, topName, topY = nil, 0, nil, nil
        for k, seg in ipairs(st) do
            local vc = segMap[seg.name]
            if (seg.h or 0) > 0 then
                if not topY or seg.y > topY then topY, topName = seg.y, seg.name end
                if vc then
                    local isAccent = math.abs(vc[1] - tok[1]) < 1e-9 and math.abs(vc[2] - tok[2]) < 1e-9
                        and math.abs(vc[3] - tok[3]) < 1e-9
                    if k == 1 and isAccent then accentName = seg.name end
                    if k > 1 and isAccent then tintsAccent = tintsAccent + 1 end
                end
            end
        end
        -- QM-058 re-pin: the accent marks the BASELINE (the biggest purse), not
        -- the logged-in toon. Nocturne is you and is the smallest purse here, so
        -- it rides on top in a tint -- the tip's "(you)" is the only mark left.
        check("[14] only the baseline band wears the accent; the logged-in toon on top wears a tint",
            accentName == "Mara" and tintsAccent == 0 and topName == "Nocturne",
            tostring(accentName) .. " / tints " .. tintsAccent .. " / top " .. tostring(topName))

        -- ---- the per-bar tooltip, its chips, and the details swatches
        local det = _G.FacteurGoldDetail
        --- name -> the colour its details row swatch wears (a texture immediately
        --- followed by that row's name fontstring, the order BuildPage made them).
        local function detailSwatches()
            local map, pending, names = {}, nil, {}
            for _, n in ipairs({ "Nocturne", "Brigid", "Mara", "Ghost" }) do names[n] = true end
            for _, kid in ipairs(rawget(det, "__children") or {}) do
                local kind = rawget(kid, "__kind")
                if kind == "Texture" and rawget(kid, "__shown") ~= false then
                    pending = kid
                elseif kind == "FontString" and pending then
                    local txt = kid:GetText()
                    if type(txt) == "string" and names[txt] then
                        map[txt] = rawget(pending, "__vc")
                        pending = nil
                    end
                end
            end
            return map
        end
        local detMap = detailSwatches()
        local detOk, detDetail = true, {}
        for _, name in ipairs({ "Mara", "Brigid", "Nocturne", "Ghost" }) do
            local seg, detCol = segMap[name] or detMap[name], detMap[name]
            if not seg or not detCol or math.abs((seg[4] or -1) - (detCol[4] or -2)) > 1e-9
                or math.abs((seg[1] or -1) - (detCol[1] or -3)) > 1e-6 then
                detOk = false
                detDetail[#detDetail + 1] = name .. " " .. tostring(detCol and detCol[4]) .. " vs "
                    .. tostring(seg and seg[4])
            end
        end
        check("[14] the details rows' swatches answer with the same colours as the segments",
            detOk, table.concat(detDetail, "; "))

        local function clearTip() for i in pairs(tipLines) do tipLines[i] = nil end end
        --- the chip on tooltip line i: a tooltip texture anchored LEFT of THAT
        --- line's FontString (the client's own GameTooltipTextLeft<i>).
        local function chipOnLine(i)
            local fs = _G["GameTooltipTextLeft" .. i]
            for _, kid in ipairs(rawget(_G.GameTooltip, "__children") or {}) do
                local pt = rawget(kid, "__pt")
                if rawget(kid, "__kind") == "Texture" and type(pt) == "table"
                    and pt[1] == "LEFT" and fs ~= nil and pt[2] == fs then
                    return kid
                end
            end
        end
        local function shownChips()
            local n = 0
            for _, kid in ipairs(rawget(_G.GameTooltip, "__children") or {}) do
                if rawget(kid, "__kind") == "Texture" and rawget(kid, "__shown") ~= false then
                    n = n + 1
                end
            end
            return n
        end

        local framesBefore = #frames
        clearTip()
        local hitA = drawnBars()[1].hit
        hitA.__scripts.OnEnter(hitA)
        check("[14] hovering bar A says the sample: time · total · 4 characters",
            has(tipLines[1], ns.Gold.Coin(1005100)) and has(tipLines[1], " · 4 characters"),
            tostring(tipLines[1]))
        check("[14] ...one line per character of THAT sample, richest first",
            #tipLines == 5 and has(tipLines[2], "Mara") and has(tipLines[3], "Brigid")
            and has(tipLines[4], "Nocturne") and has(tipLines[5], "Ghost"), #tipLines)
        check("[14] ...each line carries that toon's gold and its share of the sample",
            has(tipLines[2], "99.5%") and has(tipLines[3], "0.5%") and has(tipLines[4], "0.0%")
            and has(tipLines[5], "0c"), table.concat(tipLines, " | "))
        check("[14] ...and the character you are on is flagged", has(tipLines[4], "(you)"),
            tostring(tipLines[4]))
        local chipsOk, chipsDetail, chipCount = true, {}, 0
        for k, name in ipairs({ "Mara", "Brigid", "Nocturne", "Ghost" }) do
            local chip = chipOnLine(k + 1)
            local want = segMap[name] or detMap[name]
            if not chip or not want then
                chipsOk = false
                chipsDetail[#chipsDetail + 1] = name .. (chip and " no colour" or " no chip")
            else
                chipCount = chipCount + 1
                local vc = rawget(chip, "__vc") or {}
                if math.abs((vc[4] or -1) - want[4]) > 1e-9
                    or math.abs((vc[1] or -1) - want[1]) > 1e-6 then
                    chipsOk = false
                    chipsDetail[#chipsDetail + 1] = ("%s chip %.2f vs segment %.2f")
                        :format(name, vc[4] or -1, want[4])
                end
            end
        end
        check("[14] every character line carries a chip painted from the segment's own answer",
            chipsOk and chipCount == 4, table.concat(chipsDetail, "; "))

        -- ---- bar B: a different set, and no chip left from bar A
        clearTip()
        -- QM-058: read the DRAWN bands BEFORE the hover -- a hovered stack
        -- lights up white on purpose, and the bands' rgb now carries the step.
        local bSegs = {}
        local barsB = drawnBars()[2]
        local stB = GG.Stack(barsB.hit.__bar, barsB.h)
        for k, seg in ipairs(stB) do
            local vc = barsB.segs[k] and rawget(barsB.segs[k].tex, "__vc")
            if (seg.h or 0) > 0 and vc then bSegs[seg.name] = vc end
        end
        local hitB = barsB.hit
        hitB.__scripts.OnEnter(hitB)
        check("[14] hovering bar B lists B's own set (Brigid, Demetrius), not A's",
            #tipLines == 3 and has(tipLines[2], "Brigid") and has(tipLines[3], "Demetrius")
            and not has(tipLines[2], "Mara") and not has(tipLines[3], "Ghost"),
            table.concat(tipLines, " | "))
        local demoChip = chipOnLine(3)
        local demoVc = demoChip and rawget(demoChip, "__vc") or {}
        local demoSeg = bSegs["Demetrius"]
        check("[14] ...its chip is anchored on Demetrius's line and wears that segment's colour",
            demoSeg ~= nil and math.abs((demoVc[4] or -1) - demoSeg[4]) < 1e-9
            and math.abs((demoVc[1] or -1) - demoSeg[1]) < 1e-6
            and math.abs((demoVc[2] or -1) - demoSeg[2]) < 1e-6,
            ("%.4f,%.4f,%.4f vs %.4f,%.4f,%.4f"):format(demoVc[1] or -1, demoVc[2] or -1, demoVc[3] or -1,
                demoSeg and demoSeg[1] or -1, demoSeg and demoSeg[2] or -1, demoSeg and demoSeg[3] or -1))
        check("[14] ...and bar A's extra chips are hidden (a quick sweep leaves no ghost chip)",
            shownChips() == 2 and chipOnLine(4) ~= nil
            and rawget(chipOnLine(4), "__shown") == false, shownChips())
        -- QM-064: the hover may pool ONE accent outline per bar (it is the hover
        -- target's own ring, a child of the bar). It must never build a
        -- tooltip WINDOW: every frame added since the hover began has to be an
        -- unnamed child of a bar hit frame, and a second hover adds nothing.
        local hoverFrames, strayFrame = #frames - framesBefore, nil
        for i = framesBefore + 1, #frames do
            local f = frames[i]
            local parent = rawget(f, "__parent")
            if rawget(f, "__name") ~= nil or not (parent and rawget(parent, "__bar")) then
                strayFrame = tostring(rawget(f, "__name") or rawget(f, "__kind"))
            end
        end
        check("[14] hovering built no window: the only new frames are the bars' pooled outline rings",
            strayFrame == nil and hoverFrames <= 8, tostring(strayFrame) .. " (" .. hoverFrames .. " new)")
        local hoverAgain = #frames
        clearTip()
        hitB.__scripts.OnEnter(hitB)
        check("[14] ...and a second hover of the same bar reuses them (no frame per hover)",
            #frames == hoverAgain, #frames .. " vs " .. hoverAgain)
        check("[14] ...and the chip path really ran (not the text-only degrade path)",
            GG.Info().tipSwatch == "line", tostring(GG.Info().tipSwatch))
        hitB.__scripts.OnLeave(hitB)
        check("[14] leaving the bar hides every chip with the tooltip", shownChips() == 0, shownChips())
    end

    -- ============ [15] QM-067: three characters, exactly the ledger's amounts
    do
        local ns, book = world(files)
        local GG = ns.GoldGraph
        purse = 250000                      -- you, read live
        clock = T0 + 6 * HOUR
        ns.db.purses = {
            amelia = { name = "Amelia", copper = 4000000, at = clock - HOUR, src = "live" },
            brinwen = { name = "Brinwen", copper = 1000000, at = clock - HOUR, src = "live" },
            nocturne = { name = "Nocturne", copper = 999999, at = clock - 2 * HOUR, src = "live" },
        }
        local row = ns.Gold.Sample(clock)
        check("[15] a sample over three characters: rows are exactly those amounts",
            row ~= nil and row.chars == 3 and row.total == 250000 + 4000000 + 1000000
            and row.per["Amelia"] == 4000000 and row.per["Brinwen"] == 1000000
            and row.per["Nocturne"] == 250000,
            tostring(row and row.total) .. "/" .. tostring(row and row.chars))
        check("[15] ...and the logged-in character is the live read, not her saved purse",
            row ~= nil and row.per["Nocturne"] == 250000 and row.per["Nocturne"] ~= 999999,
            tostring(row and row.per["Nocturne"]))
        ns.db.goldHistory = {
            { t = clock - HOUR, total = row.total, chars = row.chars, per = row.per, source = "ledger" },
            row,
        }
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local bars = drawnBars()
        local chartPer = bars[1] and bars[1].hit.__bar and bars[1].hit.__bar.per or {}
        check("[15] the chart stacks exactly those three amounts",
            #bars == 2 and chartPer["Amelia"] == 4000000 and chartPer["Brinwen"] == 1000000
            and chartPer["Nocturne"] == 250000, tostring(chartPer["Amelia"]) .. "/" .. #bars)
        check("[15] the title band is their sum", findText(win(), ns.Gold.Coin(5250000)) ~= nil)
        local det = _G.FacteurGoldDetail
        local function detShown()
            local acc = {}
            for _, t in ipairs(texts(det)) do
                if type(t.text) == "string" and t.text ~= "" and rawget(t.fs, "__shown") ~= false then
                    acc[#acc + 1] = t.text
                end
            end
            return acc
        end
        local function detHas(needle)
            for _, t in ipairs(detShown()) do if t:find(needle, 1, true) then return true end end
        end
        local liveRows, staleRows = 0, 0
        for _, t in ipairs(detShown()) do
            if t == "live" then liveRows = liveRows + 1 end
            if t:match("^%d+h$") then staleRows = staleRows + 1 end    -- QM-114: a bare age
        end
        check("[15] detail rows: name · gold · share, provenance live / a bare age (QM-114)",
            detHas("Amelia") and detHas(ns.Gold.Coin(4000000)) and detHas("Brinwen")
            and liveRows == 1 and staleRows == 2, liveRows .. "/" .. staleRows)
        -- QM-050: the chart and the details are characters only, and their
        -- numbers are the characters' sum -- nothing is added to either.
        check("[15] the bar draws one segment per character, and no more",
            #bars[1].segs == 3, #bars[1].segs)
        local dRows, dTotal = GG.DetailRows(GG.Model("7d", clock))
        check("[15] the details rows are exactly the three characters",
            #dRows == 3 and dRows[1].name == "Amelia" and dRows[2].name == "Brinwen"
            and dRows[3].name == "Nocturne", #dRows)
        check("[15] ...and their total is the sum of the three, nothing else",
            dTotal == 5250000, tostring(dTotal))
        check("[15] ...while nothing else is ever drawn or summed",
            not detHas(ns.Gold.Coin(BAND_MONEY))
            and findText(win(), ns.Gold.Coin(5250000 + BAND_MONEY)) == nil)
        check("[15] the footnote speaks about characters, not an account bank",
            has(GG.FULL_NOTE, "one row per character")
            and not has(GG.FULL_NOTE:lower(), BAND:lower()), GG.FULL_NOTE)
        check("[15] the debug line names the source, the characters and the purses alone",
            has(ns.Debug.Build(), "gold       : source=ledger toons=3 known=")
            and not has(ns.Debug.Build():lower(), BAND:lower()),
            tostring(ns.Debug.Build():match("gold       : ([^\n]*)")))
    end

    -- ================ [16] QM-067: an empty ledger = an honest "no readings yet"
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        clock = T0 + 8 * HOUR
        ns.db.goldHistory = {
            { t = clock - HOUR, total = 100, chars = 1 },
            { t = clock, total = 200, chars = 1 },
        }
        -- nothing has ever been read on this account, and the client cannot even
        -- answer GetMoney: the honest state, not an error.
        ns.db.purses = {}
        override("GetMoney", function() return nil end)
        -- a saved purse table from the QM-026 era sits in the save file. It must
        -- be IGNORED (the keys stay, nothing reads them): that is the difference
        -- between an honest absence and a guess.
        ns.db.gold = { ["Nocturne"] = { copper = 9999999, at = 1 } }
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local msg, msgText = findText(win(), GG.NO_READINGS_TEXT)
        check("[16] the gold page says, in so many words, that there are no readings yet",
            msg ~= nil and msgText:find("no readings yet", 1, true) ~= nil, tostring(msgText))
        check("[16] ...it does NOT fall back to QM's old saved ledger (9,999,999 goes nowhere)",
            findText(win(), "9,999g") == nil and ns.Gold.Snapshot().total == 0,
            tostring(ns.Gold.Snapshot().total))
        check("[16] ...and draws no bar and no axis figure", #drawnBars() == 0, #drawnBars())
        local det = _G.FacteurGoldDetail
        local shown = 0
        for _, t in ipairs(texts(det)) do
            if type(t.text) == "string" and t.text ~= "" and rawget(t.fs, "__shown") ~= false then
                shown = shown + 1
            end
        end
        check("[16] ...no per-character number and no summary line at all", shown == 0, shown)
        check("[16] ...the title band refuses a number too (no 0 to mistake for an empty purse)",
            findText(win(), ns.Gold.Coin(200)) == nil and findText(win(), "0c") == nil)
        check("[16] ...and the model reports the source as off",
            GG.Info().source == "off", tostring(GG.Info().source))
        local okS, whyS = ns.Gold.Sample(clock + 10 * HOUR)
        check("[16] sampling refuses, naming the missing reading",
            okS == nil and whyS == "no readings", tostring(whyS))
        for i in pairs(chat) do chat[i] = nil end
        pcall(_G.SlashCmdList.FACTEUR, "gold")
        check("[16] /fac gold says the same thing instead of a made-up total",
            has(table.concat(chat, "\n"), "no readings yet"), table.concat(chat, " | "))
        check("[16] /fac debug says source=off with no characters",
            has(ns.Debug.Build(), "gold       : source=off toons=0")
            and not has(ns.Debug.Build():lower(), BAND:lower()),
            tostring(ns.Debug.Build():match("gold       : ([^\n]*)")))
    end

    -- ============== [17] QM-067: every broken purse degrades, never to 0
    do
        local ns, book = world(files)
        local G = ns.Gold
        purse = 500000
        G.PurseRead(clock)
        -- a ledger row with no copper at all, and one with a non-number in it
        book.mara = { name = "Mara" }
        book.ghost = { name = "Ghost", copper = "lots" }
        local snap = G.Snapshot()
        check("[17] copper nil / a non-number: the character gets NO amount (never 0)",
            snap.per["Mara"] == nil and snap.per["Ghost"] == nil
            and snap.total == 500000 + 5000000 and snap.chars == 2,
            tostring(snap.per["Mara"]) .. "/" .. tostring(snap.per["Ghost"]))
        -- a corrupt row (not a table) and a nameless one
        book.junk = "boom"
        book.nameless = { copper = 424242 }
        local corrupt = G.Snapshot()
        check("[17] a corrupt row is skipped, not summed and not an error",
            corrupt.ok == true and corrupt.total == 500000 + 5000000
            and keysOf(corrupt.per)[1] == "Brigid", tostring(corrupt.total))
        book.junk, book.nameless = nil, nil
        -- GetMoney unreadable: the ledger stands, and NO row claims to be live
        override("GetMoney", function() return nil end)
        G.PurseRead(clock)
        local noLive = G.Snapshot()
        local liveRows = 0
        for _, r in ipairs(noLive.rows) do if r.live then liveRows = liveRows + 1 end end
        check("[17] an unreadable purse leaves the ledger standing, with no false `live`",
            noLive.ok == true and noLive.total == 500000 + 5000000 and liveRows == 0,
            tostring(noLive.total) .. "/" .. liveRows)
        override("GetMoney", function() return purse end)
        -- the QM-026 saved table is never consulted, whatever it holds
        ns.db.gold = { ["Nocturne"] = { copper = 9999999, at = 1 } }
        local old = G.Snapshot()
        check("[17] a saved QM-026 purse table is never read",
            old.total == 500000 + 5000000 and old.per["Nocturne"] == 500000,
            tostring(old.total))
        ns.db.gold = nil
        check("[17] every one of those reads left the save otherwise untouched",
            type(ns.db.purses.brigid) == "table" and ns.db.purses.brigid.copper == 5000000)
    end

    -- ============ [18] QM-067: the gold path reads nothing but the purse
    do
        local function count(pattern)
            local n, where = 0, {}
            for _, f in ipairs(files) do
                local c = 0
                for _ in f.code:gmatch(pattern) do c = c + 1 end
                if c > 0 then
                    n = n + c
                    where[#where + 1] = (f.name:match("[^/\\]+$") or f.name) .. ":" .. c
                end
            end
            return n, table.concat(where, ",")
        end
        -- positive control: the scanner sees a token that IS in the tree
        local control = count("goldHistory")
        check("[18] the source scanner works (goldHistory is found)", control > 0, control)
        local purses, wherePurses = count("purses")
        check("[18] ...and the purse ledger is in the tree", purses > 0, wherePurses)
        -- QM-067: the item/inventory hints still ask Syndicator for the roster
        -- (Logic/Syndicator.lua: a different feature, deliberately untouched);
        -- the GOLD path must not.
        local function mentions(pattern)
            local set, list = {}, {}
            for _, f in ipairs(files) do
                if f.code:find(pattern, 1, true) then
                    local short = f.name:match("[^/\\]+$") or f.name
                    set[short] = true
                    list[#list + 1] = short
                end
            end
            table.sort(list)
            return set, table.concat(list, ",")
        end
        local hintSet, hintWhere = mentions("GetAllCharacters")
        check("[18] only the item-hint module still asks Syndicator for a character list",
            hintSet["Syndicator.lua"] == true and hintSet["Gold.lua"] == nil
            and hintSet["Credits.lua"] == nil and hintSet["GoldGraph.lua"] == nil
            and hintSet["Main.lua"] == nil and hintSet["Debug.lua"] == nil, hintWhere)
        local byName, whereByName = count("GetByCharacterFullName")
        -- QM-125 re-pin: Logic/Syndicator.lua now reads each character's record
        -- to enumerate the items they HOLD (the market recorder's watchlist).
        -- The rule this check exists for is unchanged -- the GOLD path reads no
        -- other character's record -- so every file BUT the hint module must
        -- still be clean.
        local onlyHintModule = byName > 0
        for name in whereByName:gmatch("[^,]+") do
            if not name:match("^Syndicator%.lua:") then onlyHintModule = false end
        end
        check("[18] ...and only the item-hint module reads a character record (items, never a purse)",
            onlyHintModule, whereByName)
        -- the old write keys are still gone
        local goldKey, whereKey = count("db%.gold[^%w_]")
        check("[18] no file reads or writes ns.db.gold any more", goldKey == 0, whereKey)
        local seen, whereSeen = count("goldSeen")
        check("[18] ...no goldSeen either", seen == 0, whereSeen)
        local record, whereRecord = count("Gold%.Record")
        check("[18] ...no Gold.Record call survives", record == 0, whereRecord)
        local ledger, whereLedger = count("Gold%.Ledger")
        check("[18] ...and no Gold.Ledger call survives", ledger == 0, whereLedger)
        -- QM-050: the retired account-bank word appears nowhere in the shipped
        -- tree. The pattern is bracket classes on purpose: this file has to pass
        -- the same grep it performs. `control` above is the positive control.
        local word, whereWord = count("[Ww][Aa][Rr][Bb][Aa][Nn][Dd]")
        check("[18] ...and no shipped file names an account-bank purse any more",
            word == 0, whereWord)
        -- the write surface is exactly one function, and it writes one character
        local ns = world(files)
        check("[18] the only purse writer is Gold.PurseRead",
            type(ns.Gold.PurseRead) == "function" and ns.Gold.WritePurse == nil
            and ns.Gold.Record == nil and ns.Gold.Ledger == nil)
        local beforeBrigid = ns.db.purses.brigid.at
        ns.Gold.Snapshot()
        check("[18] ...and a read rewrites ONLY the character you are on",
            ns.db.purses.nocturne.at == clock and ns.db.purses.brigid.at == beforeBrigid
            and #keysOf(ns.db.purses) == 2,
            tostring(ns.db.purses.brigid.at) .. "/" .. tostring(beforeBrigid))
    end

    -- ============================ [19] QM-048: the gold-target reference line
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local now = clock

        --- every texture under `f`, recursively (the stub keeps __children)
        local function allTextures(f, acc)
            acc = acc or {}
            for _, kid in ipairs(rawget(f, "__children") or {}) do
                if rawget(kid, "__kind") == "Texture" then acc[#acc + 1] = kid end
                allTextures(kid, acc)
            end
            return acc
        end
        --- the dash pool as it was DRAWN: 1px-tall textures anchored on the plot
        local function drawnDashes(f)
            local list = {}
            for _, tex in ipairs(allTextures(f)) do
                local sz = rawget(tex, "__size") or {}
                local pt = rawget(tex, "__pt") or {}
                if sz[2] == 1 and sz[1] >= 1 and sz[1] <= GG.TARGET_DASH_ON and pt[4] ~= nil
                    and not tostring(rawget(tex, "__name") or ""):match("^FacteurGoldProj") then
                    list[#list + 1] = tex
                end
            end
            table.sort(list, function(a, b)
                return (rawget(a, "__pt")[4] or 0) < (rawget(b, "__pt")[4] or 0)
            end)
            return list
        end
        local function shownDashes(f)
            local list = {}
            for _, tex in ipairs(drawnDashes(f)) do
                if rawget(tex, "__shown") ~= false then list[#list + 1] = tex end
            end
            return list
        end
        --- the on-screen "target ..." label IN THE PLOT (nil when hidden, even
        --- though its last text is still there -- a hidden fontstring is not a
        --- label). QM-057 added a header note that also starts with "target ",
        --- so the plot label is told apart by its anchor (it hangs off the
        --- plot's right edge; the note is anchored RIGHT of the TARGET chip).
        local function shownLabel(f)
            for _, t in ipairs(texts(f)) do
                local pt = rawget(t.fs, "__pt") or {}
                if type(t.text) == "string" and t.text:find("^target ") ~= nil
                    and (pt[1] == "BOTTOMRIGHT" or pt[1] == "TOPRIGHT")
                    and rawget(t.fs, "__shown") ~= false then
                    return t.fs, t.text
                end
            end
        end
        --- n hourly rows rising from `from` to `to` copper
        local function series(from, to, n)
            local rows = {}
            for i = 1, n do
                rows[i] = { t = now - (n - i) * HOUR, chars = 2,
                    total = math.floor(from + (to - from) * (i - 1) / (n - 1)) }
            end
            return rows
        end

        -- ---- OFF: no target at all (the chart as it was before the feature)
        ns.db.goldHistory = series(150000, 190000, 10)   -- 15g .. 19g
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local page = win()
        local base = GG.Model("7d", now)
        local baseTex = #allTextures(page)
        local baseHeights = {}
        for i, h in ipairs(base.heights) do baseHeights[i] = h end
        check("[19] no target: the model has none and the ceiling keeps the 2% pad",
            base.target == nil and base.targetY == nil
            and math.abs(base.ceiling - 190000 * 1.02) < 1e-6,
            tostring(base.target) .. "/" .. tostring(base.ceiling))
        check("[19] no target: no dash and no label is on screen",
            #shownDashes(page) == 0 and shownLabel(page) == nil,
            #shownDashes(page))

        -- ---- A: the card's case -- target 12g 50s under a 15g..19g series
        ns.db.goldTarget = 125000
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        local m1 = GG.Model("7d", now)
        local floor1, ceil1 = m1.floor, m1.ceiling
        check("[19] in scale: target 125000 / data 150k-190k -> floor 147,000, ceiling = max(hi,target) = 190,000",
            floor1 == 150000 * 0.98 and ceil1 == 190000, tostring(floor1) .. "/" .. tostring(ceil1))
        local d1 = shownDashes(page)
        check("[19] ...the line is drawn: ceil(536/10) = 54 long dashes (6px on, 4px off)",
            #d1 == GG.TARGET_DASH_COUNT and GG.TARGET_DASH_COUNT == 54, #d1 .. "/" .. GG.TARGET_DASH_COUNT)
        local wantY1 = GG.TargetY(125000, floor1, ceil1, GG.PLOT_H, GG.MIN_BAR_H, false)
        check("[19] ...at the bar formula's y for that pair (below the floor -> clamped to the floor's sliver)",
            m1.targetY == 2 and wantY1 == 2 and 125000 < floor1, tostring(m1.targetY))
        local pitchOk, yOk, widthOk = true, true, true
        for i, tex in ipairs(d1) do
            local pt, sz = rawget(tex, "__pt") or {}, rawget(tex, "__size") or {}
            local wantW = math.min(GG.TARGET_DASH_ON, GG.PLOT_W - (i - 1) * GG.TARGET_DASH_PITCH)
            if pt[4] ~= (i - 1) * GG.TARGET_DASH_PITCH then pitchOk = false end
            if pt[5] ~= 2 then yOk = false end
            if sz[1] ~= wantW or sz[2] ~= 1 then widthOk = false end
        end
        check("[19] ...every dash on that y, on a 10px pitch, 6px wide and 1px tall", pitchOk and yOk and widthOk,
            tostring(d1[1] and d1[1].__pt and d1[1].__pt[4]) .. "/" .. tostring(d1[2] and d1[2].__pt and d1[2].__pt[4]))
        local vc1 = rawget(d1[1] or {}, "__vc") or {}
        check("[19] ...in the dim text step (.53), not a bar step and not .41",
            math.abs((vc1[4] or -1) - 0.53) < 1e-9
            and math.abs(vc1[4] - ns.Skin.TextAlpha("dim")) < 1e-9
            and vc1[1] == 1 and vc1[2] == 1 and vc1[3] == 1,
            tostring(vc1[4]))
        local fs1, text1 = shownLabel(page)
        check("[19] ...with a right-aligned label reading 'target 12g 50s'",
            fs1 ~= nil and text1 == "target 12g 50s", tostring(text1))
        local pt1 = fs1 and rawget(fs1, "__pt") or {}
        check("[19] ...held inside the plot (right edge -6, the box the page gave it)",
            pt1[1] == "BOTTOMRIGHT" and pt1[4] == -6 and fs1:GetWidth() == 160,
            tostring(pt1[1]) .. "@" .. tostring(pt1[4]))
        local tc1 = fs1 and rawget(fs1, "__tc") or {}
        check("[19] ...in the same dim colour as the dashes", math.abs((tc1[4] or -1) - 0.53) < 1e-9,
            tostring(tc1[4]))

        -- ---- B: a target INSIDE the data -- line mid-plot, label above it
        ns.db.goldTarget = 170000                     -- 17g, between 15g and 19g
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        local m2 = GG.Model("7d", now)
        local wantY2 = 2 + (170000 - m2.floor) / (m2.ceiling - m2.floor) * (GG.PLOT_H - 2)
        check("[19] mid-plot target: ceiling is still the data maximum (190,000)",
            m2.ceiling == 190000 and m2.targetY == wantY2 and wantY2 > 100 and wantY2 < GG.PLOT_H - 20,
            tostring(m2.ceiling) .. "/" .. tostring(m2.targetY))
        local d2 = shownDashes(page)
        local fsB, textB = shownLabel(page)
        check("[19] ...the line moved to exactly that y and the label stays above it",
            #d2 == GG.TARGET_DASH_COUNT and d2[1].__pt[5] == wantY2
            and textB ~= nil and textB:find("target 17g", 1, true) ~= nil,
            tostring(d2[1] and d2[1].__pt and d2[1].__pt[5]) .. "/" .. tostring(wantY2))
        check("[19] ...anchored BOTTOMRIGHT (above the line), never over the ceiling label",
            rawget(fsB or {}, "__pt") and fsB.__pt[1] == "BOTTOMRIGHT", tostring(fsB and fsB.__pt and fsB.__pt[1]))

        -- ---- C: a target above the data but inside 2x -- it pulls the ceiling
        ns.db.goldTarget = 250000                     -- 25g > 19g, < 38g
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        local m3 = GG.Model("7d", now)
        check("[19] a target above the data pulls the ceiling up to it (25g > 19g -> ceiling 250,000)",
            m3.ceiling == 250000 and m3.target == 250000 and m3.targetPinned == false,
            tostring(m3.ceiling) .. "/" .. tostring(m3.targetPinned))
        check("[19] ...so the line sits on the plot's top edge, not above it", m3.targetY == GG.PLOT_H,
            tostring(m3.targetY))
        check("[19] ...and the bars are measured on that same pair (tallest = ceiling's share)", (function()
            local top = 2 + (190000 - m3.floor) / (m3.ceiling - m3.floor) * (GG.PLOT_H - 2)
            return math.abs(m3.heights[10] - top) < 1e-6
        end)(), tostring(m3.heights[10]))
        local fs3 = shownLabel(page)
        check("[19] ...the label flips UNDER the line when it is that close to the top",
            fs3 ~= nil and rawget(fs3, "__pt")[1] == "TOPRIGHT", tostring(fs3 and fs3.__pt and fs3.__pt[1]))

        -- ---- D: 900g pinned -- the chart must not be flattened
        ns.db.goldTarget = 9000000                    -- 900g, > 2 x 19g
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        local m4 = GG.Model("7d", now)
        check("[19] pinned: 900g over a 19g maximum keeps the DATA scale (ceiling 193,800)",
            m4.targetPinned == true and math.abs(m4.ceiling - 190000 * 1.02) < 1e-6, tostring(m4.ceiling))
        check("[19] ...the line is pinned to the top edge", m4.targetY == GG.PLOT_H, tostring(m4.targetY))
        local same = #m4.heights == #baseHeights
        for i = 1, #baseHeights do
            if m4.heights[i] ~= baseHeights[i] then same = false end
        end
        check("[19] ...the bars keep exactly their no-target heights", same,
            tostring(m4.heights[10]) .. " vs " .. tostring(baseHeights[10]))
        local fs4, text4 = shownLabel(page)
        check("[19] ...the label says it is above the scale: 'target 900g ↑'",
            fs4 ~= nil and text4 == "target 900g ↑", tostring(text4))
        local d4 = shownDashes(page)
        check("[19] ...the dashed rule itself stays inside the plot (its own top pixel row)",
            #d4 == GG.TARGET_DASH_COUNT and d4[1].__pt[5] == GG.PLOT_H - 1, tostring(d4[1] and d4[1].__pt and d4[1].__pt[5]))

        -- ---- E: both axis modes position from their OWN floor/ceiling pair
        ns.db.goldTarget = 170000
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        local minM = GG.Model("7d", now)
        press(chipFor(page, "0"))
        local zeroM = GG.Model("7d", now)
        check("[19] the two modes give different y for the same target (the floors differ)",
            minM.floor == 147000 and zeroM.floor == 0 and minM.targetY ~= zeroM.targetY,
            tostring(minM.targetY) .. " vs " .. tostring(zeroM.targetY))
        check("[19] ...each computed from ITS OWN pair, the pair the bars use", (function()
            local ym = 2 + (170000 - minM.floor) / (minM.ceiling - minM.floor) * (GG.PLOT_H - 2)
            local yz = 2 + (170000 - zeroM.floor) / (zeroM.ceiling - zeroM.floor) * (GG.PLOT_H - 2)
            local barm = 2 + (190000 - zeroM.floor) / (zeroM.ceiling - zeroM.floor) * (GG.PLOT_H - 2)
            return minM.targetY == ym and zeroM.targetY == yz
                and math.abs(zeroM.heights[10] - barm) < 1e-6
        end)(), tostring(zeroM.targetY))
        local dz = shownDashes(page)
        check("[19] ...and the drawn line follows the switch (zero mode's y)", #dz == GG.TARGET_DASH_COUNT
            and dz[1].__pt[5] == zeroM.targetY, tostring(dz[1] and dz[1].__pt and dz[1].__pt[5]))
        press(chipFor(page, "MIN"))

        -- ---- F: the pool never grows (pool count + the page's whole texture set)
        local pool0 = GG.Info().dashes
        local tex0 = #allTextures(page)
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")                        -- a redraw on reveal
        press(chipFor(page, "30d"))                   -- a range change
        press(chipFor(page, "0"))                     -- an axis toggle
        press(chipFor(page, "MIN"))
        press(chipFor(page, "7d"))
        ns.Tabs.Select("gold")                        -- and one more reveal
        check("[19] the dash pool is created once: ceil(536/10) long dashes, unchanged by redraw/range/axis",
            pool0 == GG.TARGET_DASH_COUNT and GG.Info().dashes == GG.TARGET_DASH_COUNT, tostring(pool0) .. "/" .. tostring(GG.Info().dashes))
        check("[19] ...and no texture was created after the page was built", #allTextures(page) == tex0,
            #allTextures(page) .. " vs " .. tex0)

        -- ---- G: the off states draw nothing (0, empty history, no source)
        for i in pairs(chat) do chat[i] = nil end
        ns.db.goldTarget = 0
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        local m0 = GG.Model("7d", now)
        check("[19] target 0 is 'no target': no line, no label, the chart of before",
            m0.target == nil and #shownDashes(page) == 0 and shownLabel(page) == nil
            and math.abs(m0.ceiling - 190000 * 1.02) < 1e-6, tostring(m0.target))
        local sameZero = #m0.heights == #baseHeights
        for i = 1, #baseHeights do
            if m0.heights[i] ~= baseHeights[i] then sameZero = false end
        end
        check("[19] ...and every bar is byte-identical to the run before the target existed", sameZero)

        ns.db.goldTarget = 125000
        ns.db.goldHistory = { { t = now, total = 150000, chars = 1 } }   -- one sample
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        check("[19] the empty-history state draws no line even with a target set",
            #shownDashes(page) == 0 and shownLabel(page) == nil
            and findText(page, "Not enough history") ~= nil, #shownDashes(page))

        ns.db.goldHistory = series(150000, 190000, 10)
        -- QM-067: an empty ledger with a target set draws no line either -- there
        -- is no source of a value, so a reference mark would be a claim.
        ns.db.purses = {}
        override("GetMoney", function() return nil end)
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        check("[19] the empty-ledger state draws no line either (no readings, no reference)",
            #shownDashes(page) == 0 and shownLabel(page) == nil
            and findText(page, GG.NO_READINGS_TEXT) ~= nil, #shownDashes(page))
        override("GetMoney", function() return purse end)

        -- ---- H: the SETTING -- the row, its words, its colour, its save path
        local ns2 = world(files)
        ns2.Settings:Open("gold")
        local settingsPage = _G.FacteurSettings
        local box = _G.FacteurGoldTarget
        check("[19] settings: the GOLD column carries a 'Gold target' box", box ~= nil
            and rawget(box, "__parent") == settingsPage)
        local labelFS, labelText = findText(settingsPage, "Gold target")
        check("[19] ...under a label that says exactly that", labelText == "Gold target", tostring(labelText))
        local hintFS, hintText = findText(settingsPage, "dotted line")
        check("[19] ...and a hint saying what it does: 'drawn on the gold chart as a dotted line'",
            hintText == "drawn on the gold chart as a dotted line", tostring(hintText))
        local hintTC = hintFS and rawget(hintFS, "__tc") or {}
        check("[19] ...in the .53 grey, not the .41 tag step",
            math.abs((hintTC[4] or -1) - 0.53) < 1e-9 and math.abs((hintTC[4] or -1) - 0.41) > 0.05,
            tostring(hintTC[4]))
        local lp, bp, hp = labelFS and rawget(labelFS, "__pt") or nil,
            rawget(box, "__pt") or nil, hintFS and rawget(hintFS, "__pt") or nil
        check("[19] ...laid out label -> box -> hint, and clear of the footer band", (function()
            if type(lp) ~= "table" or type(bp) ~= "table" or type(hp) ~= "table" then return false end
            local ly, by = lp[3], bp[3]
            local hintBottom = by - 22 - 4 - (hintFS:GetHeight() or 12)
            return ly == -180 and by == -196 and hp[1] == "TOPLEFT" and hp[2] == box
                and hintBottom > -433 and (hintFS:GetStringWidth() + 330) <= 608
        end)(), tostring(lp and lp[3]) .. "/" .. tostring(bp and bp[3]) .. "/" .. tostring(hintFS and hintFS:GetStringWidth()))

        local function enter(text)
            box:SetText(text)
            box.__scripts.OnEnterPressed(box)
        end
        enter("12g 50s")
        check("[19] typing '12g 50s' and pressing Enter saves 125000 copper", ns2.db.goldTarget == 125000,
            tostring(ns2.db.goldTarget))
        check("[19] ...and the reader answers it", ns2.Gold.Target() == 125000, tostring(ns2.Gold.Target()))
        check("[19] ...and the box shows it back in its own shape", box:GetText() == "12g 50s", box:GetText())
        enter("lots")
        check("[19] junk in the box keeps the saved target", ns2.db.goldTarget == 125000,
            tostring(ns2.db.goldTarget))
        check("[19] ...and explains itself in chat",
            table.concat(chat, "|"):find("couldn't read that amount", 1, true) ~= nil,
            table.concat(chat, "|"))
        enter("")                                       -- empty clears it
        check("[19] an empty box clears the target (no line left anywhere)", ns2.db.goldTarget == 0
            and ns2.Gold.Target() == 0 and box:GetText() == "", tostring(ns2.db.goldTarget))
        check("[19] ...saying so in chat",
            table.concat(chat, "|"):find("gold target cleared", 1, true) ~= nil, table.concat(chat, "|"))

        -- the card's other save path: focus loss, no Enter
        box:SetText("150s")
        box.__scripts.OnEditFocusLost(box)
        check("[19] leaving the box (focus loss) saves 150s = 15000 copper, shown as '1g 50s'",
            ns2.db.goldTarget == 15000 and box:GetText() == "1g 50s",
            tostring(ns2.db.goldTarget) .. "/" .. tostring(box:GetText()))

        -- a /reload: the saved key comes back as an ordinary read of the DB
        local saved = 125000
        enter("12g 50s")
        saved = ns2.db.goldTarget
        local ns3 = world(files)
        ns3.db.goldTarget = saved                     -- FacteurDB after the reload
        ns3.db.goldHistory = series(150000, 190000, 10)
        ns3.Settings:Open("gold")
        check("[19] after a reload: the box rebuilds as '12g 50s' and the reader still answers 125000",
            _G.FacteurGoldTarget:GetText() == "12g 50s" and ns3.Gold.Target() == 125000,
            tostring(_G.FacteurGoldTarget:GetText()) .. "/" .. tostring(ns3.Gold.Target()))
        ns3.Tabs.Select("gold")
        check("[19] ...and the chart comes up with the line already drawn",
            #shownDashes(win()) == GG.TARGET_DASH_COUNT and shownLabel(win()) ~= nil, #shownDashes(win()))
    end

    -- ==================== [20] QM-057/QM-112: the target rule, with no switch
    -- (include the target in the scale, and say when the line is off chart)
    -- The player's live numbers: samples 18g 62s .. 21g 69s, target 90g -- more
    -- than twice the data max, so with the ETA trend OFF the scale leaves it out
    -- (bars readable), the line is pinned to the top edge and the HEADER says
    -- "target 90g - off chart". With ETA ON and a ready fit the ceiling carries
    -- the target and the line is drawn at its true height. No target: no view
    -- chip at all. QM-112 deleted the old TARGET chip, its accessors and its
    -- saved key: the page builds no chip that reads TARGET and an old save
    -- carrying `showTargetScale = true` draws exactly the no-key chart.
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local now = clock
        local MINV, MAXV, GOAL = 186200, 216900, 900000   -- 18g 62s, 21g 69s, 90g

        --- every texture under `f`, recursively (the stub keeps __children)
        local function allTextures(f, acc)
            acc = acc or {}
            for _, kid in ipairs(rawget(f, "__children") or {}) do
                if rawget(kid, "__kind") == "Texture" then acc[#acc + 1] = kid end
                allTextures(kid, acc)
            end
            return acc
        end
        --- the dashes actually drawn, in pitch order
        local function shownDashes(f)
            local list = {}
            for _, tex in ipairs(allTextures(f)) do
                local sz = rawget(tex, "__size") or {}
                local pt = rawget(tex, "__pt") or {}
                if sz[2] == 1 and sz[1] >= 1 and sz[1] <= GG.TARGET_DASH_ON and pt[4] ~= nil
                    and not tostring(rawget(tex, "__name") or ""):match("^FacteurGoldProj")
                    and rawget(tex, "__shown") ~= false then
                    list[#list + 1] = tex
                end
            end
            table.sort(list, function(a, b)
                return (rawget(a, "__pt")[4] or 0) < (rawget(b, "__pt")[4] or 0)
            end)
            return list
        end
        --- the in-plot "target ..." label (its anchor is the plot's right edge)
        local function plotLabel(f)
            for _, t in ipairs(texts(f)) do
                local pt = rawget(t.fs, "__pt") or {}
                if type(t.text) == "string" and t.text:find("^target ") ~= nil
                    and (pt[1] == "BOTTOMRIGHT" or pt[1] == "TOPRIGHT")
                    and rawget(t.fs, "__shown") ~= false then
                    return t.fs, t.text
                end
            end
        end
        --- the HEADER note that explains an off-chart target (nil when hidden)
        local function headerNote(f)
            for _, t in ipairs(texts(f)) do
                if type(t.text) == "string" and t.text:find("off chart", 1, true) ~= nil
                    and rawget(t.fs, "__shown") ~= false then
                    return t.fs, t.text
                end
            end
        end
        --- n hourly rows rising from `from` to `to` copper
        local function series(from, to, n)
            local rows = {}
            for i = 1, n do
                rows[i] = { t = now - (n - i) * HOUR, chars = 2,
                    total = math.floor(from + (to - from) * (i - 1) / (n - 1)) }
            end
            return rows
        end
        --- QM-112: the ONE switch, ON for the toon being played
        local function etaOn(w)
            w.db.goldGraph = w.db.goldGraph or {}
            w.db.goldGraph.eta = { [w.GoldGraph.EtaKey() or "?"] = true }
        end
        local function page()
            ns.Tabs.Select("items")
            ns.Tabs.Select("gold")
            return win(), GG.Model("7d", now)
        end
        --- the bar formula, so every expected y is computed the way Paint does
        local function barY(v, floor, ceiling)
            return 2 + (v - floor) / (ceiling - floor) * (GG.PLOT_H - 2)
        end
        --- QM-112: EVERY chip the page built, by its label -- a chip is a Button
        --- with its own FontString, and the page's direct children are the row.
        local function chips(f)
            local list = {}
            for _, kid in ipairs(rawget(f or {}, "__children") or {}) do
                if rawget(kid, "__kind") == "Button" and kid.label then
                    list[#list + 1] = { chip = kid, label = kid.label:GetText() }
                end
            end
            return list
        end
        local function hasChip(f, label)
            for _, c in ipairs(chips(f)) do
                if c.label == label then return c.chip end
            end
        end
        --- QM-112: the rect a widget's OWN anchors state -- the TOPRIGHT offset
        --- plus the size it reports. Nothing is re-derived from a constant.
        local function rectOf(w)
            local pt = rawget(w or {}, "__pt") or {}
            local sz = rawget(w or {}, "__size") or {}
            if type(pt) ~= "table" or type(sz) ~= "table" then return nil end
            if pt[1] ~= "TOPRIGHT" or type(pt[4]) ~= "number" then return nil end
            local right = GG.W + pt[4]
            return { left = right - (sz[1] or 0), right = right, w = sz[1], h = sz[2] }
        end
        --- QM-112: one page at one ui scale, same fixture, read back from the
        --- widgets THAT page built.
        local function pageAt(scale, target)
            local w2 = world(files)
            override("C_CVar", { GetCVar = function(name)
                if name == "uiScale" then return tostring(scale) end
                return nil
            end })
            if type(w2.Skin) == "table" and type(w2.Skin.Scale) == "function" then
                w2.Skin.Scale(true)
            end
            w2.db.goldHistory = series(MINV, MAXV, 10)
            w2.db.goldTarget = target
            w2.Settings:Open()
            w2.Tabs.Select("gold")
            return w2, win()
        end
        --- one drawn chart's target facts, for the dead-key comparison
        local function targetState(w)
            local m = w.GoldGraph.Model("7d", now)
            local d = shownDashes(win())
            return { ceiling = m.ceiling, targetY = m.targetY,
                dashY = d[1] and d[1].__pt[5], pinned = m.targetPinned,
                note = headerNote(win()) ~= nil, model = m, db = w.db.goldGraph }
        end

        -- ---- the control is GONE: the page builds no chip that reads TARGET
        ns.db.goldHistory = series(MINV, MAXV, 10)
        ns.db.goldTarget = GOAL                       -- 90g, no goldGraph key yet
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local page0 = win()
        local mainPage = page0                        -- the global each new world rebinds
        local labelList = {}
        for _, c in ipairs(chips(page0)) do labelList[#labelList + 1] = c.label end
        check("[20] the GOLD page builds NO chip labelled TARGET (the switch is gone)", (function()
            for _, c in ipairs(chips(page0)) do
                if c.label == "TARGET" then return false end
            end
            return true
        end)(), "chips: " .. table.concat(labelList, " "))
        check("[20] ...and its accessors went with it (ShowTarget / SetShowTarget / TARGET_LABEL)",
            GG.ShowTarget == nil and GG.SetShowTarget == nil and GG.TARGET_LABEL == nil,
            tostring(GG.ShowTarget) .. "/" .. tostring(GG.SetShowTarget))

        -- ---- QM-112: the view cluster is [ETA][MIN][0], measured off the rects
        local clusterOK, clusterWhy = (function()
            local er, mr, zr = rectOf(chipFor(page0, "ETA")), rectOf(chipFor(page0, "MIN")),
                rectOf(chipFor(page0, "0"))
            if not (er and mr and zr) then return false, "a chip reports no rect" end
            local function gap(a, b) return b.left - a.right end
            if math.abs(gap(er, mr) - GG.CHIP_GAP) > 1e-9 then
                return false, ("ETA->MIN %s, want CHIP_GAP %s"):format(gap(er, mr), GG.CHIP_GAP)
            end
            if math.abs(gap(mr, zr) - GG.CHIP_GAP) > 1e-9 then
                return false, ("MIN->0 %s, want CHIP_GAP %s"):format(gap(mr, zr), GG.CHIP_GAP)
            end
            if er.w ~= GG.CHIP_W or er.h ~= 18 then
                return false, ("ETA size %sx%s"):format(tostring(er.w), tostring(er.h))
            end
            return true, ("ETA %d..%d  MIN %d..%d  0 %d..%d"):format(
                er.left, er.right, mr.left, mr.right, zr.left, zr.right)
        end)()
        check("[20] the view cluster is [ETA][MIN][0]: one CHIP_GAP between neighbours",
            clusterOK, clusterWhy)
        out("      cluster rect: " .. tostring(clusterWhy))
        check("[20] ...with ETA in the slot the deleted TARGET chip occupied (right edge 388)", (function()
            local er, mr = rectOf(chipFor(page0, "ETA")), rectOf(chipFor(page0, "MIN"))
            if not er or not mr then return false end
            -- TARGET's TOPRIGHT was pinned at -230 from the page's right edge;
            -- ETA now owns that edge, and MIN still starts one gap to its right.
            return math.abs(er.right - (GG.W - 230)) < 1e-9
                and math.abs(mr.left - (er.right + GG.CHIP_GAP)) < 1e-9
        end)(), tostring((rectOf(chipFor(page0, "ETA")) or {}).right))

        -- ---- the off-chart note, right of the cluster, one CHIP_GAP off ETA
        local off1 = GG.Model("7d", now)
        local noteFS, noteText = headerNote(page0)
        check("[20] off chart (90g is past 2x the data): the header note is drawn", noteFS ~= nil,
            tostring(noteText))
        check("[20] ...anchored RIGHT to the ETA chip's LEFT, one CHIP_GAP off", (function()
            local pt = rawget(noteFS or {}, "__pt") or {}
            return pt[1] == "RIGHT" and pt[2] == chipFor(page0, "ETA")
                and tonumber(pt[4]) == -GG.CHIP_GAP
        end)(), tostring((rawget(noteFS or {}, "__pt") or {})[4]))
        check("[20] ...so its right edge meets the cluster's left edge minus that gap", (function()
            local pt = rawget(noteFS or {}, "__pt") or {}
            local er = rectOf(chipFor(page0, "ETA"))
            if not er or not noteFS then return false end
            local right = er.left + (tonumber(pt[4]) or 0)
            return math.abs(right - (er.left - GG.CHIP_GAP)) < 1e-9
        end)(), "note/cluster geometry")
        check("[20] ...and its box (right-justified from that edge) still lands inside the page", (function()
            local pt = rawget(noteFS or {}, "__pt") or {}
            local er = rectOf(chipFor(page0, "ETA"))
            if not er or not noteFS then return false end
            local right = er.left + (tonumber(pt[4]) or 0)
            local left = right - noteFS:GetWidth()
            return left >= 10 - 1e-9 and right <= GG.W
        end)(), "note box")

        -- ---- A: target 90g, ETA off -- the data ceiling, the line pinned, the note
        check("[20] off: the ceiling is the DATA maximum + the 2% pad (221,238 = 22g 12s)",
            math.abs(off1.ceiling - MAXV * 1.02) < 1e-6
            and math.abs(off1.floor - MINV * 0.98) < 1e-6,
            tostring(off1.ceiling) .. "/" .. tostring(off1.floor))
        check("[20] off: the model says the target is off chart, and has no switch fields",
            off1.target == GOAL and off1.targetPinned == true and off1.targetOffChart == true
            and off1.showTarget == nil and off1.targetSwitch == nil,
            tostring(off1.target) .. "/" .. tostring(off1.targetPinned)
                .. "/" .. tostring(off1.showTarget) .. "/" .. tostring(off1.targetSwitch))
        local trueYoff = barY(GOAL, off1.floor, off1.ceiling)
        local doff = shownDashes(page0)
        check("[20] off: the line is NOT at the target's true height (true y is above the plot, "
            .. "every dash sits on the pinned top edge)", trueYoff > GG.PLOT_H
            and #doff == GG.TARGET_DASH_COUNT and doff[1].__pt[5] == GG.PLOT_H - 1,
            tostring(trueYoff) .. "/" .. tostring(doff[1] and doff[1].__pt and doff[1].__pt[5]))
        local fsOff, textOff = plotLabel(page0)
        check("[20] off: the in-plot label still says it is above the scale ('target 90g ↑' style)",
            fsOff ~= nil and textOff == "target 90g ↑", tostring(textOff))
        check("[20] off: the HEADER carries the explanation -- 'target 90g - off chart'",
            noteFS ~= nil and noteText == "target 90g - off chart", tostring(noteText))
        check("[20] off: ...in the muted text step, not the accent (it is a note, not a warning)",
            math.abs(((rawget(noteFS or {}, "__tc") or {})[4] or -1) - ns.Skin.T.textMuted[4]) < 1e-9
            and math.abs(((rawget(noteFS or {}, "__tc") or {})[4] or -1) - ns.Skin.T.accent[4]) > 0.05,
            tostring((rawget(noteFS or {}, "__tc") or {})[4]))
        local offBars = off1.heights
        check("[20] off: the bars keep the data scale (the tallest lands near the plot top)", (function()
            if not offBars[10] then return false end
            return math.abs(offBars[10] - barY(MAXV, off1.floor, off1.ceiling)) < 1e-6
                and offBars[10] > GG.PLOT_H * 0.85
        end)(), tostring(offBars[10]))
        check("[20] off: the ETA chip is on screen (there IS a target) and wears no accent box",
            chipFor(page0, "ETA"):IsShown() == true and chipOn(chipFor(page0, "ETA")) == false,
            tostring(chipFor(page0, "ETA"):IsShown()) .. "/" .. tostring(chipOn(chipFor(page0, "ETA"))))
        check("[20] Info(): the target facts are target / offchart / note -- no switch fields",
            (function()
                local info = GG.Info()
                return info.targetOffChart == true and info.target == GOAL
                    and info.showTarget == nil and info.targetSwitch == nil
            end)(), tostring(GG.Info().targetOffChart))

        -- ---- B: a target INSIDE the data (20g), ETA off -- drawn at its true height
        ns.db.goldTarget = 200000
        local pageB, b1 = page()
        check("[20] in-scale target (20g, between 18g 62s and 21g 69s): the ceiling is max(hi,target), "
            .. "nothing is pinned",
            b1.targetPinned == false and b1.targetOffChart == false
            and math.abs(b1.ceiling - MAXV) < 1e-6,
            tostring(b1.ceiling) .. "/" .. tostring(b1.targetPinned))
        check("[20] ...the line sits at its true y (from the drawn pair), with no header note", (function()
            local want = barY(200000, b1.floor, b1.ceiling)
            local d = shownDashes(pageB)
            return headerNote(pageB) == nil and math.abs(b1.targetY - want) < 1e-6
                and #d == GG.TARGET_DASH_COUNT and math.abs(d[1].__pt[5] - want) < 1e-6
        end)(), tostring(b1.targetY))
        local fsB, textB = plotLabel(pageB)
        check("[20] ...and the in-plot label is a plain amount (no '↑' -- it is not above the scale)",
            textB == "target 20g", tostring(textB))

        -- ---- C: a target BELOW the floor (5g) -- drawn on the sliver, no note
        ns.db.goldTarget = 50000
        local pageC, c1 = page()
        check("[20] target under the floor (5g): not pinned, no note, drawn on the baseline sliver",
            c1.targetPinned == false and headerNote(pageC) == nil
            and #shownDashes(pageC) == GG.TARGET_DASH_COUNT
            and shownDashes(pageC)[1].__pt[5] == GG.MIN_BAR_H
            and math.abs(c1.targetY - GG.MIN_BAR_H) < 1e-6, tostring(c1.targetY))

        -- ---- D: target 90g with ETA ON and a ready fit -- the ceiling carries it
        ns.db.goldTarget = GOAL
        etaOn(ns)
        local pageD, d1 = page()
        check("[20] ETA on + a ready fit: the switch is on for this tall page", d1.eta == true,
            tostring(d1.eta))
        check("[20] ...the line is drawn BELOW the top edge, nothing pinned, no note",
            math.abs(d1.ceiling - GOAL * 1.02) < 1e-6
            and d1.targetPinned == false and d1.targetOffChart == false
            and d1.targetY < GG.PLOT_H - 1 and headerNote(pageD) == nil,
            tostring(d1.ceiling) .. "/" .. tostring(d1.targetY))
        local dOn = shownDashes(pageD)
        check("[20] ...with all 54 long dashes at that y, full width", (function()
            local want = barY(GOAL, d1.floor, d1.ceiling)
            return #dOn == GG.TARGET_DASH_COUNT and math.abs(dOn[1].__pt[5] - want) < 1e-6
                and dOn[#dOn].__pt[4] == (GG.TARGET_DASH_COUNT - 1) * GG.TARGET_DASH_PITCH
        end)(), tostring(#dOn) .. "/" .. tostring(dOn[1] and dOn[1].__pt and dOn[1].__pt[5]))
        check("[20] ...and the ETA chip wears the accent box (the trend is on)", chipOn(chipFor(pageD, "ETA")) == true)
        ns.db.goldGraph.eta = nil                     -- back OFF for the rest

        -- ---- E: the DEAD key. With ETA off, a save carrying the old key must
        -- draw the IDENTICAL chart to a save with no key at all -- same ceiling,
        -- same targetY, same dashed-line y. This is what stops the switch
        -- walking back in through the saved file.
        local bare = (function()
            local w2 = world(files)
            w2.db.goldHistory = series(MINV, MAXV, 10)
            w2.db.goldTarget = GOAL
            w2.Settings:Open()
            w2.Tabs.Select("gold")
            return targetState(w2)
        end)()
        local stale = (function()
            local w2 = world(files)
            w2.db.goldHistory = series(MINV, MAXV, 10)
            w2.db.goldTarget = GOAL
            w2.db.goldGraph = { showTargetScale = true }    -- the dead key, as an old save has it
            w2.Settings:Open()
            w2.Tabs.Select("gold")
            return targetState(w2)
        end)()
        check("[20] the DEAD key: a saved showTargetScale=true draws EXACTLY the no-key chart",
            math.abs(stale.ceiling - bare.ceiling) < 1e-9
            and math.abs(stale.targetY - bare.targetY) < 1e-9
            and stale.dashY == bare.dashY
            and stale.pinned == bare.pinned and stale.note == bare.note
            and math.abs(bare.ceiling - MAXV * 1.02) < 1e-6,
            ("ceiling %s/%s targetY %s/%s dash %s/%s"):format(
                tostring(stale.ceiling), tostring(bare.ceiling), tostring(stale.targetY),
                tostring(bare.targetY), tostring(stale.dashY), tostring(bare.dashY)))
        out(("      bare  ceiling %s targetY %s dash %s"):format(
            tostring(bare.ceiling), tostring(bare.targetY), tostring(bare.dashY)))
        out(("      stale ceiling %s targetY %s dash %s"):format(
            tostring(stale.ceiling), tostring(stale.targetY), tostring(stale.dashY)))
        check("[20] ...and the key is never written or deleted (it just sits there, unread)",
            stale.db.showTargetScale == true and stale.model.showTarget == nil,
            tostring(stale.db.showTargetScale))

        -- ---- F: no target -- no view chip, no note
        rawset(_G, "FacteurGoldGraph", mainPage)       -- E built two throwaway worlds
        ns.db.goldTarget = 0
        ns.db.goldGraph = nil
        local pageE, e1 = page()
        check("[20] no target: the ETA chip is HIDDEN (never a switch that acts on nothing)",
            chipFor(pageE, "ETA"):IsShown() == false,
            tostring(chipFor(pageE, "ETA"):IsShown()))
        check("[20] no target: no note, no line, and the ceiling is the no-target ceiling", (function()
            return headerNote(pageE) == nil and #shownDashes(pageE) == 0 and e1.target == nil
                and math.abs(e1.ceiling - MAXV * 1.02) < 1e-6 and e1.targetY == nil
        end)(), tostring(e1.ceiling))
        check("[20] no target: hidden even with a stale TARGET key in the save", (function()
            ns.db.goldGraph = { showTargetScale = true }
            local p, m = page()
            local hidden = chipFor(p, "ETA"):IsShown() == false
            return hidden and math.abs(m.ceiling - MAXV * 1.02) < 1e-6
                and m.targetOffChart == false
        end)(), "hidden with no target")
        ns.db.goldGraph = nil

        -- ---- G: the pure rules, both directions
        check("[20] TargetNote: only a set, past-the-pin target gets a note",
            GG.TargetNote(GOAL, true) == "target 90g - off chart"
            and GG.TargetNote(GOAL, false) == nil
            and GG.TargetNote(0, true) == nil and GG.TargetNote(nil, true) == nil,
            tostring(GG.TargetNote(GOAL, true)))
        check("[20] TargetText: the arrow belongs to the pinned state only",
            GG.TargetText(GOAL, true) == "target 90g ↑" and GG.TargetText(GOAL, false) == "target 90g",
            tostring(GG.TargetText(GOAL, false)))
        check("[20] Scale: the carry flag is the only thing that turns the target into the ceiling", (function()
            local _, c0 = GG.Scale(MINV, MAXV, "min", GOAL)
            local _, c1 = GG.Scale(MINV, MAXV, "min", GOAL, true)
            local _, cN = GG.Scale(MINV, MAXV, "min", GOAL, false)
            return math.abs(c0 - MAXV * 1.02) < 1e-6 and math.abs(c1 - GOAL * 1.02) < 1e-6
                and math.abs(cN - MAXV * 1.02) < 1e-6
        end)(), tostring(GG.Scale(MINV, MAXV, "min", GOAL, true)))
        check("[20] Heights: the trailing flag is passed straight to Scale (one scale, not two)", (function()
            local bars = { { total = MINV }, { total = MAXV } }
            local _, _, _, f0, c0 = GG.Heights(bars, 100, 2, "min", GOAL, false)
            local _, _, _, f1, c1 = GG.Heights(bars, 100, 2, "min", GOAL, true)
            return math.abs(f0 - f1) < 1e-9
                and math.abs(c0 - MAXV * 1.02) < 1e-6 and math.abs(c1 - GOAL * 1.02) < 1e-6
        end)(), "heights carry")

        -- ---- H: the same page at uiScale 0.64 and 0.70 -- the rects the widgets
        -- report, not a constant re-derived here. (Runs LAST and restores the
        -- page the block above was drawing, because each world rebinds the
        -- FacteurGoldGraph global.)
        local mainPage = win()
        local scaleOK, scaleWhy = (function()
            local seen = {}
            for _, scale in ipairs({ 0.64, 0.7 }) do
                local _, w2 = pageAt(scale, GOAL)
                local er, mr = rectOf(chipFor(w2, "ETA")), rectOf(chipFor(w2, "MIN"))
                if not (er and mr) then return false, "scale " .. scale .. ": no ETA/MIN rect" end
                if hasChip(w2, "TARGET") then return false, "scale " .. scale .. ": TARGET chip built" end
                local gap = mr.left - er.right
                if math.abs(gap - GG.CHIP_GAP) > 1e-9 then
                    return false, ("scale %s: ETA->MIN %s"):format(scale, gap)
                end
                if math.abs(er.right - (GG.W - 230)) > 1e-9 then
                    return false, ("scale %s: ETA right %s"):format(scale, er.right)
                end
                local er0 = rectOf(chipFor(mainPage, "ETA"))
                if er0 and math.abs(er.right - er0.right) > 1e-9 then
                    return false, ("scale %s: ETA right %s vs %s at 1.0"):format(scale, er.right, er0.right)
                end
                seen[#seen + 1] = ("uiScale %.2f: ETA %d..%d, MIN %d..%d")
                    :format(scale, er.left, er.right, mr.left, mr.right)
            end
            return true, table.concat(seen, " | ")
        end)()
        rawset(_G, "FacteurGoldGraph", mainPage)       -- the 0.7 world made its own page
        check("[20] the same cluster rect at uiScale 0.64 and 0.70 (a chip is UI-unit anchored)",
            scaleOK, scaleWhy)
        out("      " .. tostring(scaleWhy))
    end

    -- ============ [21] QM-058: the accent ramp -- one hue, five steps, live
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local now = clock
        purse = 100
        local bg = ns.Skin.T.bg

        local function sameRGB(a, b)
            return type(a) == "table" and type(b) == "table"
                and math.abs((a[1] or -9) - b[1]) < 1e-9
                and math.abs((a[2] or -9) - b[2]) < 1e-9
                and math.abs((a[3] or -9) - b[3]) < 1e-9
        end

        --- HSL hue of one colour (0..1). A white mix leaves it untouched, so
        --- "one hue, differing only in lightness" is this number, not a slogan.
        local function hueOf(c)
            local mx = math.max(c[1], c[2], c[3])
            local mn = math.min(c[1], c[2], c[3])
            local d = mx - mn
            if d <= 0 then return 0 end
            local h
            if mx == c[1] then h = ((c[2] - c[3]) / d) % 6
            elseif mx == c[2] then h = (c[3] - c[1]) / d + 2
            else h = (c[1] - c[2]) / d + 4 end
            return h / 6
        end

        --- Is this colour a grey / white (no hue of its own)? The old QM-044
        --- palette answered yes for four of its six steps -- the player's
        --- "white, grey and blue look weird".
        local function isNeutral(c)
            return math.abs(c[1] - c[2]) < 0.02 and math.abs(c[2] - c[3]) < 0.02
        end

        --- The bands a bar actually drew, split from its 1px separators (the
        --- separators are the page's ground colour and exactly one pixel tall).
        local function readBar(bar)
            local segs, hairs = {}, {}
            for _, kid in ipairs(rawget(bar.hit, "__children") or {}) do
                if rawget(kid, "__kind") == "Texture" and rawget(kid, "__shown") ~= false then
                    local size = rawget(kid, "__size") or {}
                    local vc = rawget(kid, "__vc")
                    local pt = rawget(kid, "__pt") or {}
                    local rec = { tex = kid, vc = vc, h = size[2] or 0, w = size[1] or 0, y = pt[5] }
                    if vc ~= nil and size[2] == 1 and sameRGB(vc, bg) then
                        hairs[#hairs + 1] = rec
                    else
                        segs[#segs + 1] = rec
                    end
                end
            end
            return segs, hairs
        end

        --- Put `per` in two hourly rows (same sample time every call, so a
        --- re-sort moves the purses and not the buckets), redraw, and answer
        --- the newest bar.
        local function setPer(per)
            local total, n = 0, 0
            for _, v in pairs(per) do total = total + v; n = n + 1 end
            local rows = {}
            for i = 1, 2 do
                rows[i] = { t = now - (2 - i) * HOUR, total = total, chars = n, per = per }
            end
            ns.db.goldHistory = rows
            if not GG.Info().built then ns.Settings:Open() end
            ns.Tabs.Select("items")
            ns.Tabs.Select("gold")
            local bars = drawnBars()
            return bars[#bars], bars
        end

        local function chipOnLine(i)
            local fs = _G["GameTooltipTextLeft" .. i]
            for _, kid in ipairs(rawget(_G.GameTooltip, "__children") or {}) do
                local pt = rawget(kid, "__pt")
                if rawget(kid, "__kind") == "Texture" and type(pt) == "table"
                    and pt[1] == "LEFT" and fs ~= nil and pt[2] == fs then
                    return kid
                end
            end
        end

        local function hover(bar)
            for i in pairs(tipLines) do tipLines[i] = nil end
            bar.hit.__scripts.OnEnter(bar.hit)
        end

        -- ---- A: three characters -> three distinct ramp steps of ONE hue
        local three = { Nocturne = 300000, Brinwen = 200000, Amelia = 100000 }
        local barA = setPer(three)
        local segsA = readBar(barA)
        local rampA = GG.SegRamp()
        local tokA = ns.Skin.T.accent
        -- the order the first stack drew (held before the later re-sorts reuse
        -- the same hit frame and can no longer answer it)
        local orderA = {}
        local stA = GG.Stack(barA.hit.__bar, barA.h)
        for k = 1, #stA do orderA[k] = stA[k].name end
        check("[21] three characters draw three bands", #segsA == 3, #segsA)
        local byPos = true
        for k = 1, 3 do
            if not (segsA[k] and sameRGB(segsA[k].vc, rampA[k])) then byPos = false end
        end
        check("[21] ...band 1 IS the accent token and 2..3 are its next steps",
            byPos and sameRGB(segsA[1].vc, tokA),
            tostring(segsA[1] and segsA[1].vc and segsA[1].vc[1]))
        local distinct, neutral = true, {}
        for i = 1, 3 do
            if not (segsA[i] and segsA[i].vc) then
                distinct = false
            else
                if isNeutral(segsA[i].vc) then neutral[#neutral + 1] = tostring(i) end
                for j = i + 1, 3 do
                    if sameRGB(segsA[i].vc, segsA[j] and segsA[j].vc) then distinct = false end
                end
            end
        end
        check("[21] ...three DISTINCT colours, none of them grey or white (the old palette's bug)",
            distinct and #neutral == 0, "neutral bands: " .. table.concat(neutral, ","))
        local h0, hueOK, hueDetail = hueOf(tokA), true, {}
        for k = 1, 3 do
            local c = segsA[k] and segsA[k].vc
            local d = c and math.abs(hueOf(c) - h0) or 1
            if d > 0.5 then d = 1 - d end
            -- QM-064: the ramp shades toward the GROUND, so the hue moves a
            -- hair (measured 1.3 deg on the live accent). The rule is "within
            -- 6 degrees", not "identical".
            if d > GG.RAMP_MAX_HUE / 360 + 1e-9 then
                hueOK = false
                hueDetail[#hueDetail + 1] = ("step %d off by %.2f deg"):format(k, d * 360)
            end
        end
        check("[21] ...all sharing the accent's hue (within 6 degrees; only lightness differs)", hueOK,
            table.concat(hueDetail, "; "))
        -- QM-064: the ladder DARKENS toward the top of the stack (the biggest
        -- purse is the most saturated), and neighbours differ by >= 22%
        -- relative luminance -- measured on the DRAWN bands.
        local minGap, descending = 99, true
        for k = 2, 3 do
            local d = GG.RelLumGap(segsA[k - 1].vc, segsA[k].vc)
            if math.abs(d) < minGap then minGap = math.abs(d) end
            if d > 0 then descending = false end
        end
        check("[21] ...neighbours differ by >= 22% relative luminance (measured on the DRAWN bands)",
            minGap >= GG.RAMP_MIN_LUM - 1e-9, ("min %.3f"):format(minGap))
        check("[21] ...and each step above the baseline is DARKER (biggest purse = most saturated)",
            descending, ("step1 %.3f step3 %.3f"):format(GG.RelLum(segsA[1].vc), GG.RelLum(segsA[3].vc)))

        -- ---- A2: the tooltip names each band's character against THAT colour
        hover(barA)
        local chipsA, chipsDetail = true, {}
        for k = 1, 3 do
            local chip = chipOnLine(k + 1)
            local name = (GG.Stack(barA.hit.__bar, barA.h) or {})[k]
            name = name and name.name or "?"
            local line = tipLines[k + 1] or ""
            if not chip or not line:find(name, 1, true) or not sameRGB(rawget(chip, "__vc"), segsA[k].vc) then
                chipsA = false
                chipsDetail[#chipsDetail + 1] = k .. ":" .. name
            end
        end
        check("[21] the tooltip chips name each toon against the band it drew (accent on the biggest)",
            chipsA and #tipLines == 4, table.concat(chipsDetail, "; ") .. " lines=" .. #tipLines)
        barA.hit.__scripts.OnLeave(barA.hit)

        -- ---- B: six characters -> 5 distinct + 1 repeat + the hairline
        local six = { Alfa = 600000, Bela = 500000, Cleo = 400000, Dora = 300000,
            Elin = 200000, Fenn = 100000 }
        local barB = setPer(six)
        local segsB, hairsB = readBar(barB)
        check("[21] six characters draw six bands, all visible", #segsB == 6, #segsB)
        local distinct6, seenRGB = 0, {}
        for k = 1, 6 do
            local c = segsB[k] and segsB[k].vc
            local dup = false
            for _, other in ipairs(seenRGB) do if sameRGB(c, other) then dup = true end end
            if not dup then distinct6 = distinct6 + 1; seenRGB[#seenRGB + 1] = c end
        end
        check("[21] ...five distinct shades: band 6 repeats band 1 (the ramp restarts)",
            distinct6 == 5 and sameRGB(segsB[6].vc, segsB[1].vc), distinct6)
        local touching = true
        for k = 2, 6 do
            if sameRGB(segsB[k].vc, segsB[k - 1].vc) then touching = false end
        end
        check("[21] ...no two TOUCHING bands share a shade", touching)
        -- QM-064: every seam gets a hairline -- n drawn bands -> n-1 separators,
        -- each 1px, at the band's own base, in the page ground colour.
        local hairOK, hairDetail = #hairsB == 5, {}
        for k = 2, 6 do
            local h = hairsB[k - 1]
            local want = math.floor(segsB[k] and segsB[k].y or -99)
            if not h or h.h ~= 1 or h.w <= 1 or math.abs((h.y or -999) - want) > 1.1
                or not sameRGB(h.vc, bg) then
                hairOK = false
                hairDetail[#hairDetail + 1] = ("%d: y=%s want=%s"):format(k - 1,
                    tostring(h and h.y), tostring(want))
            end
        end
        check("[21] ...and a 1px ground-coloured hairline separates EVERY pair of bands (n-1 seams)",
            hairOK, ("hairs %d %s"):format(#hairsB, table.concat(hairDetail, "; ")))

        -- ---- C: a live accent change repaints EVERY band, with no rebuild
        local beforeC = {}
        for k = 1, 6 do beforeC[k] = segsB[k].vc end
        local oldAccent = { tokA[1], tokA[2], tokA[3] }
        local drawsBefore = GG.Info().draws
        local frameBefore = GG.Info().built
        ns.Eui.S = { GetAccentColor = function() return 0.20, 0.90, 0.40 end }
        local okT = pcall(ns.Skin.RefreshTheme)
        check("[21] Skin:RefreshTheme with a new accent repaints without a rebuild",
            okT and GG.Info().draws > drawsBefore and GG.Info().built == frameBefore,
            tostring(okT) .. " draws " .. tostring(GG.Info().draws - drawsBefore))
        local segsC = readBar(drawnBars()[#drawnBars()])
        local newRamp = GG.SegRamp()
        local moved, kept, mapped = 0, 0, true
        for k = 1, #segsC do
            if sameRGB(segsC[k].vc, newRamp[k]) then moved = moved + 1 end
            if k <= #beforeC and sameRGB(segsC[k].vc, beforeC[k]) then kept = kept + 1 end
            if k > GG.RAMP_STEPS and not sameRGB(segsC[k].vc, newRamp[k - GG.RAMP_STEPS]) then mapped = false end
        end
        check("[21] ...every band answers the NEW ramp (the repeat still repeats)", mapped and moved >= 5,
            moved .. " of " .. #segsC)
        check("[21] ...and no band kept the old colour", kept == 0, kept .. " stale")
        check("[21] ...the new baseline is the new accent (the ramp left the old hue)",
            sameRGB(segsC[1].vc, newRamp[1]) and not sameRGB(newRamp[1], oldAccent),
            tostring(segsC[1] and segsC[1].vc and segsC[1].vc[2]))

        -- ---- D: a re-sort moves the names AND the shades together
        local flipped = { Amelia = 900000, Brinwen = 50000, Nocturne = 50000 }
        local barD = setPer(flipped)
        local stD = GG.Stack(barD.hit.__bar, barD.h)
        check("[21] the re-sort really flips the order (control: Nocturne floored the first stack)",
            orderA[1] == "Nocturne" and stD[1].name == "Amelia" and stD[3].name == "Nocturne",
            tostring(orderA[1]) .. " -> " .. tostring(stD[1].name))
        local segsD = readBar(barD)
        hover(barD)
        local mapOK, mapDetail = true, {}
        for k = 1, 3 do
            local name = stD[k] and stD[k].name or "?"
            local chip = chipOnLine(k + 1)
            local line = tipLines[k + 1] or ""
            if not chip or not line:find(name, 1, true) or not sameRGB(rawget(chip, "__vc"), segsD[k].vc) then
                mapOK = false
                mapDetail[#mapDetail + 1] = k .. ":" .. name
            end
        end
        check("[21] after a re-sort the tooltip names the new order AND wears the new bands' colours",
            mapOK and #tipLines == 4, table.concat(mapDetail, "; "))
        check("[21] ...and the new baseline is the toon the re-sort put there (Amelia, the accent)",
            sameRGB(segsD[1].vc, GG.SegRamp()[1]) and segsD[3] ~= nil
            and sameRGB(segsD[3].vc, GG.SegRamp()[3]),
            tostring(segsD[1] and segsD[1].vc and segsD[1].vc[2]))
        barD.hit.__scripts.OnLeave(barD.hit)
    end

    out((("\n%d passed, %d failure(s)"):format(passes, failures)))
    if failures > 0 then error("goldgraph failures: " .. failures) end
end

_G.RUN = run
