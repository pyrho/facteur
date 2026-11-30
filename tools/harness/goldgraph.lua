-- goldgraph.lua -- QM-026 evidence: account gold history + the graph window
-- (Logic/Gold.lua sampler + pure helpers, UI/GoldGraph.lua). Run AFTER
-- harness.lua (strict widget/API stub); it replaces RUN, so it runs alone:
--
--   node run.js <addonDir> harness.lua goldgraph.lua
--
-- Blocks:
--   [1] Gold.Total / Gold.Sample: sum of known purses, a toon with no record
--       adds 0, one sample per 15 min, one row per clock hour (replace), 720
--       row cap (oldest dropped), never in combat, colon-call shape survives.
--   [2] Gold.History window arithmetic + min/max/avg, Gold.Bucket, Gold.Coin.
--   [3] GoldGraph.Heights: monotonic, never negative, flat series, no NaN.
--   [4] the player paths: /qm gold graph (and /qm gold still works), the
--       settings Graph button, the empty state, bars drawn from the rows,
--       the tooltip, the footer, range chips redraw, nothing in UISpecialFrames,
--       works without ns.Skin.
--   [5] events: PLAYER_LOGIN / PLAYER_MONEY / REGEN_ENABLED sample (ledger
--       written first), a finished Fill samples, /qm debug prints goldgraph.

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
    _G.QuartermasterDB = nil
    local tip = _G.GameTooltip
    if tip then
        rawset(tip, "AddLine", nil); rawset(tip, "SetOwner", nil)
        rawset(tip, "Show", nil); rawset(tip, "Hide", nil)
    end
    tipLines = {}
    tipCalls = { owner = 0, show = 0, hide = 0 }
end

local frames = {}

--- Wrap CreateFrame BEFORE the load so every frame is visible to the suite and
--- sizes are recorded (the strict stub forgets them).
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        local ct = w.CreateTexture
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
            return t
        end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        return w
    end)
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do
        local chunk, err = load(f.code, "@" .. f.name)
        if not chunk then error("SYNTAX " .. f.name .. ": " .. tostring(err)) end
        local ok, e = pcall(chunk, "Quartermaster", ns)
        if not ok then error("LOAD FAILED " .. f.name .. ": " .. tostring(e)) end
    end
    return ns
end

local DAY, HOUR = 86400, 3600
local T0 = math.floor(1796000000 / HOUR) * HOUR      -- an hour boundary
local clock = T0
local purse = 7777777
local chat = {}

--- Fresh addon, controllable clock, two known purses, no history yet.
local function world(files, opts)
    opts = opts or {}
    reset()
    frames = {}
    clock = opts.clock or T0
    purse = 7777777
    chat = {}
    instrument()
    override("time", function() return clock end)
    override("date", function(_, t) return "stamp@" .. tostring(t) end)
    override("GetMoney", function() return purse end)
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = t end })
    local tip = _G.GameTooltip
    rawset(tip, "SetOwner", function() tipCalls.owner = tipCalls.owner + 1 end)
    rawset(tip, "AddLine", function(_, text) tipLines[#tipLines + 1] = text end)
    rawset(tip, "Show", function() tipCalls.show = tipCalls.show + 1 end)
    rawset(tip, "Hide", function() tipCalls.hide = tipCalls.hide + 1 end)
    local ns = loadFresh(files)
    ns.db.gold = {
        ["Nocturne"] = { copper = 12345600, at = 1 },
        ["Brigid"] = { copper = 5000000, at = 1 },
    }
    return ns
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

--- The hit frames of the bars currently drawn, in slot order, with each bar's
--- texture height read back from what Paint actually set.
local function drawnBars()
    local list = {}
    for _, f in ipairs(frames) do
        if rawget(f, "__bar") and rawget(f, "__shown") == true then
            local tex = (rawget(f, "__children") or {})[1]
            list[#list + 1] = { hit = f, tex = tex, h = tex and rawget(tex, "__size") and rawget(tex, "__size")[2] }
        end
    end
    return list
end

local function win() return _G.QuartermasterGoldGraph end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ===================================================== [1] sampling
    do
        local ns = world(files)
        local G = ns.Gold
        local total, chars = G.Total()
        check("[1] total = sum of the two known purses", total == 17345600 and chars == 2,
            total .. "/" .. chars)

        ns.db.gold["Mara"] = { at = 1 }                       -- a record with no copper
        local t2, c2 = G.Total()
        check("[1] a character with no money record contributes 0 (and is not counted)",
            t2 == 17345600 and c2 == 2, t2 .. "/" .. c2)
        ns.db.gold["Mara"] = nil

        local row, how = G.Sample(T0)
        check("[1] the first sample writes a row {t,total,chars}",
            row and how == "new" and histN(ns) == 1 and ns.db.goldHistory[1].t == T0
            and ns.db.goldHistory[1].total == 17345600 and ns.db.goldHistory[1].chars == 2,
            tostring(how) .. "/" .. histN(ns))

        ns.db.gold["Brigid"].copper = 6000000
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

        -- empty ledger
        local ns2 = world(files)
        ns2.db.gold = {}
        local r10, why10 = ns2.Gold.Sample(T0)
        check("[1] no known purse = no sample (not a row of zeros)",
            r10 == nil and why10 == "empty" and (ns2.db.goldHistory == nil or #ns2.db.goldHistory == 0),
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
        local h, lo, hi = GG.Heights(bars, 100, 2)
        local mono, nonneg = true, true
        for i = 1, #h do
            if h[i] < 0 then nonneg = false end
            if i > 1 and h[i] < h[i - 1] then mono = false end
        end
        check("[3] bar heights never decrease as the values rise, and never go negative",
            mono and nonneg and h[2] == h[3] and h[1] < h[2] and h[4] < h[5], table.concat(h, ","))
        check("[3] the lowest bar is the minimum height and the tallest fills the plot",
            h[1] == 2 and h[7] == 100 and lo == 5 and hi == 250, h[1] .. "/" .. h[7])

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
            and rawget(win(), "__parent") == _G.QuartermasterFrame,
            tostring(ns.Tabs.Current()) .. "/" .. tostring(win() and rawget(win(), "__parent")))
        local mainWin = _G.QuartermasterFrame

        -- slash, player path
        local slash = _G.SlashCmdList.QUARTERMASTER
        local okS = pcall(slash, "gold graph")
        check("[4] /qm gold graph opens the window on the GOLD tab",
            okS and win() ~= nil and win():IsShown() == true and mainWin:IsShown() == true
            and ns.Tabs.Current() == "gold", tostring(ns.Tabs.Current()))
        pcall(slash, "gold graph")
        check("[4] ...and the same line closes the window again (the graph has no window of its own)",
            win():IsShown() == false and mainWin:IsShown() == false)
        pcall(slash, "GOLD GRAPH")
        check("[4] ...case does not matter", win():IsShown() == true and ns.Tabs.Current() == "gold")
        mainWin:Hide()

        -- the passthrough keeps /qm gold alive (positive control for the hook)
        for i in pairs(chat) do chat[i] = nil end
        pcall(slash, "gold")
        local ledger = table.concat(chat, "\n")
        check("[4] plain /qm gold still reaches the ledger handler and does not open the graph",
            has(ledger, "gold across 2 toon(s)") and win():IsShown() == false, ledger)

        -- settings button, player path
        ns.Settings:Open()
        local btn = buttonIn(_G.QuartermasterSettings, "Graph")
        check("[4] the settings page carries a Graph button", btn ~= nil)
        local okB = press(btn)
        check("[4] ...and pressing it switches to the GOLD tab", okB and win():IsShown() == true
            and _G.QuartermasterSettings:IsShown() == false and ns.Tabs.Current() == "gold")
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
        check("[4] the tallest drawn bar is the plot height",
            bars[30].h == ns.GoldGraph.PLOT_H, tostring(bars[30].h))
        local _, empty2 = findText(win(), "Not enough history")
        local emptyFS2 = findText(win(), "Not enough history")
        check("[4] with data the empty-state text is hidden", emptyFS2 == nil or rawget(emptyFS2, "__shown") == false,
            tostring(empty2))
        local _, maxLabel = findText(win(), "1,290g")
        local _, minLabel = findText(win(), "1,000g")
        check("[4] the axis labels carry max and min in gold",
            maxLabel == "1,290g" and minLabel == "1,000g", tostring(maxLabel) .. "/" .. tostring(minLabel))
        local _, cur = findText(win(), "g ")
        check("[4] the title band carries the live account total (1,734g 56s)",
            findText(win(), "1,734g 56s") ~= nil, tostring(cur))

        local _, foot7 = findText(win(), " samples")
        check("[4] footer: min / max / avg / count for 7d",
            foot7 == "min 1,000g 56s · max 1,290g 56s · avg 1,145g 56s · 30 samples", tostring(foot7))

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
        local _, foot30 = findText(win(), " samples")
        check("[4] clicking 30d redraws (the 20-day-old row joins: 31 bars, 31 samples)",
            ns.GoldGraph.Info().draws == drawsBefore + 1 and #bars30 == 31
            and has(foot30, "min 900g 56s") and has(foot30, "· 31 samples"),
            tostring(foot30) .. "/" .. #bars30)
        press(chipFor(win(), "7d"))
        check("[4] clicking 7d again goes back to 30 bars", #drawnBars() == 30, #drawnBars())
        seedUi(ns, now, true)
        press(chipFor(win(), "all"))
        local _, footAll = findText(win(), " samples")
        check("[4] 'all' takes the 40-day-old row too (32 samples)", has(footAll, "· 32 samples")
            and #drawnBars() == 32, tostring(footAll))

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

        -- ESC: only the /qm window may be registered. QM-028: the settings page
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
        check("[4] ...positive control: the /qm window IS registered there", (function()
            for _, n in ipairs(esc) do if n == "QuartermasterFrame" then return true end end
        end)() == true, table.concat(esc, ","))
        check("[4] ...and the settings page is NOT (QM-028: ESC closes the window alone)", (function()
            for _, n in ipairs(esc) do if n == "QuartermasterSettings" then return false end end
            return true
        end)(), table.concat(esc, ","))
        local nameless = true
        for _, f in ipairs(frames) do
            local nm = rawget(f, "__name")
            if nm and nm:find("^QuartermasterGoldGraph") and nm ~= "QuartermasterGoldGraph" then nameless = false end
        end
        check("[4] the graph owns exactly one named frame, QuartermasterGoldGraph", nameless)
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
        check("[5] PLAYER_MONEY writes this toon's purse into the ledger FIRST, then samples",
            last and last.total == 4000000 + 5000000 and ns.db.gold["Nocturne"].copper == 4000000,
            last and last.total)
        purse = 4500000
        clock = T0 + 2 * HOUR + 60
        boot.__scripts.OnEvent(boot, "PLAYER_MONEY")
        check("[5] a burst of PLAYER_MONEY inside 15 minutes adds no row and keeps the first sample",
            histN(ns) == 1 and ns.db.goldHistory[1].total == 9000000, histN(ns))
        clock = T0 + 5 * HOUR
        boot.__scripts.OnEvent(boot, "PLAYER_LOGIN")
        check("[5] PLAYER_LOGIN samples too", histN(ns) == 2 and ns.db.goldHistory[2].total == 9500000,
            histN(ns))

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

        -- /qm debug
        local text = ns.Debug.Build()
        check("[5] /qm debug prints a goldgraph line: samples, oldest age, counters",
            has(text, "goldgraph  : samples=2/720 oldest=") and has(text, "taken=") and has(text, "window built=false"),
            tostring(text:match("goldgraph  : ([^\n]*)")))
        local before = histN(ns)
        ns.Debug.Build()
        check("[5] ...and reading it neither samples nor builds the window", histN(ns) == before and win() == nil)

        local r = world(files)
        check("[5] a fresh session: debug says samples=0 and no window",
            has(r.Debug.Build(), "goldgraph  : samples=0/720 oldest=- ago"))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("goldgraph failures: " .. failures) end
end

_G.RUN = run
