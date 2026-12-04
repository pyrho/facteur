-- goldfoot.lua -- QM-076 evidence: the GOLD page's foot band.
-- Run AFTER harness.lua (strict widget/API stub):
--
--   node run.js <addonDir> harness.lua goldfoot.lua
--
-- The player's report was "the foot is not readable": the sample stats and the
-- projection sentence were meta-7 on a near-black ground, and the lowest line's
-- descenders were cut by the window's bottom edge, because FOOT_H was a literal
-- 24 that no string had ever been measured against. This suite holds the card's
-- six acceptances, at uiScale 0.5 / 0.64 / 0.75 / 1.0:
--
--   [1] FOOT_H equals the SUM of its measured parts (note block + gap + the
--       stats / projection rows + pad) -- never 24 -- and every foot string's
--       rect, outline reserve included, lies inside the page with >= 1 device
--       pixel of clearance at the bottom.
--   [2] Skin.TextBox at 8 px answers >= 8 + 2 DEVICE pixels for every foot
--       string (the outline's charge), the box the page sets is that answer, the
--       size is stated as 8 physical px, and FOOT_H >= the same sum.
--   [3] the band's ink/ground pair answers >= 4.5:1, computed from the colours
--       with alpha composited (the page's ink tokens are white at an alpha), and
--       the chosen step is the BRIGHTEST muted step that passes -- the old .41
--       step is asserted to fail, which is why it is gone.
--   [4] the projection shares the stats' row only when the two fit: both
--       fixtures are driven through the real SetText + Relayout path.
--   [5] UI_SCALE_CHANGED (the real event, on the page's own watch) re-measures
--       the band and re-lays both rows: 0.64 -> 1.0, new height, new
--       clearances, and the details block on the new reserve.
--   [6] the plot's own bottom does not move when FOOT_H grows: it is anchored on
--       the band's RESERVE, so a projection that takes a row of its own leaves
--       PLOT_H, PLOT_BOTTOM and the plot's rect untouched.
--
-- A note on the stub: a hidden frame's children stay hidden in this harness
-- (Hide cascades, Show does not), so visibility is asserted only where the addon
-- itself shows a string (the projection). Everything else here is geometry.
--
-- Mutants that must fail (tools/harness/mutate-goldfoot.py): FOOT_H back to 24,
-- a 7 px band, a muted ink that answers < 4.5:1, the projection sharing the
-- stats' row when they collide, the note's bottom crossing the frame edge, and a
-- scale change that does not re-plan the band.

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

--- The strict stub records no anchor, box or event by itself, so every widget
--- this suite reads gets its SetPoint / SetSize / SetHeight / SetTextColor /
--- RegisterEvent wrapped. That is the only honest way to assert a RECT.
local frames = {}
local function wrapWidget(w)
    if rawget(w, "__footWrapped") then return w end
    rawset(w, "__footWrapped", true)
    w.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
    w.ClearAllPoints = function(s) rawset(s, "__pt", nil) end
    w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }); rawset(s, "__h", hh) end
    w.SetHeight = function(s, hh) rawset(s, "__h", hh) end
    w.SetWidth = function(s, ww) rawset(s, "__w", ww) end
    w.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
    w.RegisterEvent = function(s, evt)
        local evs = rawget(s, "__events") or {}
        rawset(s, "__events", evs)
        evs[evt] = true
    end
    local ct = w.CreateTexture
    w.CreateTexture = function(s, n, layer, tmpl, sub)
        local t = ct(s, n, layer, tmpl, sub)
        t.SetPoint = function(x, ...) rawset(x, "__pt", { ... }) end
        t.SetHeight = function(x, h) rawset(x, "__h", h) end
        t.SetSize = function(x, a, b) rawset(x, "__size", { a, b }); rawset(x, "__h", b) end
        return t
    end
    local cfs = w.CreateFontString
    w.CreateFontString = function(s, n, layer, tmpl)
        local fs = cfs(s, n, layer, tmpl)
        fs.SetPoint = function(x, ...) rawset(x, "__pt", { ... }) end
        fs.ClearAllPoints = function(x) rawset(x, "__pt", nil) end
        fs.SetHeight = function(x, h) rawset(x, "__h", h) end
        fs.SetWidth = function(x, ww) rawset(x, "__w", ww) end
        fs.SetTextColor = function(x, r, g, b, a) rawset(x, "__tc", { r, g, b, a }) end
        return fs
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

local HOUR, DAY = 3600, 86400
local T0 = math.floor(1796000000 / HOUR) * HOUR
local scaleCvar = "0.64"

local function world(files, scale)
    reset()
    frames = {}
    scaleCvar = tostring(scale or 1)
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
            if name == "uiScale" then return scaleCvar end
            return nil
        end,
    })
    local ns = loadFresh(files)
    if type(ns.Skin) == "table" and type(ns.Skin.Scale) == "function" then
        ns.Skin.Scale(true)
    end
    ns.db.purses = {
        ["Brinwen-Forever"] = { name = "Brinwen", copper = 100000, at = T0, src = "live" },
    }
    return ns
end

--- Fire an event the way the client does: every frame that registered for it
--- gets its OnEvent. Returns how many frames answered.
local function fireEvent(evt)
    local fired = 0
    for _, f in ipairs(frames) do
        local scripts = rawget(f, "__scripts") or {}
        local evs = rawget(f, "__events") or {}
        if type(scripts.OnEvent) == "function" and evs[evt] then
            pcall(scripts.OnEvent, f, evt)
            fired = fired + 1
        end
    end
    return fired
end

--- Three hourly readings whose totals are lo .. hi, and a target.
local function seed(ns, lo, hi, target)
    ns.db.goldHistory = {
        { t = T0 - 2 * HOUR, total = lo, chars = 1 },
        { t = T0 - HOUR, total = hi, chars = 1 },
        { t = T0, total = hi, chars = 1 },
    }
    ns.db.goldTarget = target
    -- QM-111: this suite is the BAND, and its third string IS the projection
    -- sentence -- which draws only while the ETA switch is on.
    ns.db.goldGraph = { eta = { [ns.GoldGraph.EtaKey() or "?"] = true } }
end

-- ------------------------------------------------------------ reading a page
local function page() return rawget(_G, "FacteurGoldGraph") end
local function detail() return rawget(_G, "FacteurGoldDetail") end

local function walkAll(f, fn)
    for _, kid in ipairs(rawget(f, "__children") or {}) do
        fn(kid)
        walkAll(kid, fn)
    end
end

local function findText(root, needle)
    local hit, hitText
    walkAll(root, function(k)
        if not hit and rawget(k, "__kind") == "FontString" then
            local t = rawget(k, "__text")
            if type(t) == "string" and t:find(needle, 1, true) then
                hit, hitText = k, t
            end
        end
    end)
    return hit, hitText
end

local function yOf(fs) return tonumber((rawget(fs, "__pt") or {})[5]) or 0 end
local function hOf(fs) return tonumber(rawget(fs, "__h")) or 0 end
local function wOf(fs) return tonumber(rawget(fs, "__w")) or 0 end

--- The three band strings, read off the page by what they SAY.
local function band()
    local p = page()
    local note = findText(p, "figures read from your own purses")
    local stats = findText(p, "min ")
    if not stats then stats = findText(p, "sample") end
    local proj = findText(p, "to ")
    return note, stats, proj
end

--- The sum the card states, re-derived from the strings' own rects:
---   pad + note block + gap + max(stats, projection) + pad
--- ...plus the projection's box and one gap when it owns a row of its own.
--- `rows` reports which case the page is in, from the y positions themselves.
local function sumOf(GG, note, stats, proj)
    local pad, gap = GG.FOOT_PAD, GG.FOOT_GAP
    local noteH, statsH, projH = hOf(note), hOf(stats), hOf(proj)
    local stacked = projH > 0 and math.abs(yOf(proj) - yOf(stats)) > 1e-6
    local rowA = statsH
    if projH > rowA then rowA = projH end
    local want = pad + noteH + gap + rowA + pad
    if stacked then want = want + projH + gap end
    return want, stacked, { noteH = noteH, statsH = statsH, projH = projH, pad = pad, gap = gap }
end

--- The stub's own text metric (harness.lua's InkWidth): #text * (size * 0.55).
--- Used to re-derive the note's line count independently of the addon.
local function inkWidth(fs)
    local text = tostring(rawget(fs, "__text") or "")
    local size
    if type(fs.GetFont) == "function" then
        local ok, _, sz = pcall(fs.GetFont, fs)
        size = ok and tonumber(sz) or nil
    end
    return #text * ((size or 10) * 0.55)
end

local function wrapCount(fs, avail)
    local text = tostring(rawget(fs, "__text") or "")
    local size = 10
    if type(fs.GetFont) == "function" then
        local ok, _, sz = pcall(fs.GetFont, fs)
        size = (ok and tonumber(sz)) or 10
    end
    local lines, line = 1, nil
    for word in text:gmatch("%S+") do
        local candidate = line and (line .. " " .. word) or word
        local w = #candidate * (size * 0.55)
        if line and w > avail then
            lines = lines + 1
            line = word
        else
            line = candidate
        end
    end
    return lines
end

local function join(list)
    local s = {}
    for i, v in ipairs(list) do s[i] = tostring(v) end
    return table.concat(s, ",")
end

local GF = {}
do
    GF.run = function()
        local files = _G.FILES
        check("[0] the suite got the shipped tree", type(files) == "table" and #files > 0, files and #files)

        local SCALES = { 0.5, 0.64, 0.75, 1.0 }

        -- =================== [1] FOOT_H is a SUM, and nothing leaves the frame
        -- The card's report is a CLIPPED foot: three faults, one band. The band
        -- is measured now, at every scale the page supports.
        for _, scale in ipairs(SCALES) do
            local ns = world(files, scale)
            seed(ns, 1000000, 1200000, 3000000)
            ns.Tabs.Show("gold")
            local GG = ns.GoldGraph
            local p = page()
            local note, stats, proj = band()
            check(("[1 @%s] the band's three strings are on the page"):format(tostring(scale)),
                note ~= nil and stats ~= nil and proj ~= nil,
                tostring(note) .. "/" .. tostring(stats) .. "/" .. tostring(proj))
            local want, stacked = sumOf(GG, note, stats, proj)
            local px = 1 / scale                       -- one DEVICE pixel, in UI units
            check(("[1 @%s] FOOT_H equals the measured sum, not a literal"):format(tostring(scale)),
                near(GG.FOOT_H, want) and GG.FOOT_H ~= 24,
                ("FOOT_H=%s sum=%s"):format(tostring(GG.FOOT_H), tostring(want)))
            local bad = {}
            local function clearance(tag, fs)
                if type(fs) ~= "table" then bad[#bad + 1] = tag .. "=nil" return end
                local y, h = yOf(fs), hOf(fs)
                if h <= 0 then bad[#bad + 1] = tag .. " no box" end
                if y < px - 1e-9 then bad[#bad + 1] = ("%s bottom %s<%s"):format(tag, y, px) end
                if y + h > GG.H + 1e-9 then bad[#bad + 1] = ("%s top %s>%s"):format(tag, y + h, GG.H) end
                if y + h > GG.FOOT_H + 1e-9 then bad[#bad + 1] = ("%s top %s>band %s"):format(tag, y + h, GG.FOOT_H) end
            end
            clearance("note", note)
            clearance("stats", stats)
            clearance("proj", proj)
            check(("[1 @%s] every foot string's rect, outline included, sits inside the page with >= 1 device px under it"):format(tostring(scale)),
                #bad == 0, table.concat(bad, " "))
            -- the rows are contiguous, bottom-up: pad, row A, gap, [row B, gap], note
            local rowA = hOf(stats)
            if hOf(proj) > rowA then rowA = hOf(proj) end
            local rowsOK
            if stacked then
                rowsOK = near(yOf(stats), GG.FOOT_PAD)
                    and near(yOf(proj), GG.FOOT_PAD + hOf(stats) + GG.FOOT_GAP)
                    and near(yOf(note), yOf(proj) + hOf(proj) + GG.FOOT_GAP)
            else
                rowsOK = near(yOf(stats), GG.FOOT_PAD) and near(yOf(proj), yOf(stats))
                    and near(yOf(note), GG.FOOT_PAD + rowA + GG.FOOT_GAP)
            end
            check(("[1 @%s] the rows stack bottom-up with one gap between them (%s)"):format(
                tostring(scale), stacked and "stacked" or "shared row"),
                rowsOK, ("stats@%s proj@%s note@%s"):format(
                    tostring(yOf(stats)), tostring(yOf(proj)), tostring(yOf(note))))
        end

        -- ======================== [2] the box, the size, and the outline's 2 px
        for _, scale in ipairs(SCALES) do
            local ns = world(files, scale)
            seed(ns, 1000000, 1200000, 3000000)
            ns.Tabs.Show("gold")
            local GG = ns.Skin and ns.Skin.TextBox and ns.GoldGraph
            local p = page()
            local note, stats, proj = band()
            local worse = {}
            for _, row in ipairs({ { "note", note }, { "stats", stats }, { "proj", proj } }) do
                local tag, fs = row[1], row[2]
                if type(fs) ~= "table" then
                    worse[#worse + 1] = tag .. "=nil"
                else
                    local box = ns.Skin.TextBox(fs, GG.FOOT_PX)
                    -- the outline is 2 DEVICE px: an 8 px line therefore needs 10
                    if box * scale < 10 - 1e-6 then
                        worse[#worse + 1] = ("%s box %.3f device px"):format(tag, box * scale)
                    end
                    if (tonumber(rawget(fs, "__qmPx")) or -1) ~= GG.FOOT_PX then
                        worse[#worse + 1] = ("%s states %s px"):format(tag, tostring(rawget(fs, "__qmPx")))
                    end
                    -- one line's box must clear BOTH rules the page lives by: the
                    -- card's Skin.TextBox (line + the outline's 2 physical px) and
                    -- QM-062's headroom audit (line + 2 UI units a side) -- and a
                    -- wrapped row is those plus whole line boxes, never a fraction.
                    local line = math.ceil(GG.FOOT_PX / scale - 1e-9)
                    local lines = wrapCount(fs, GG.W - 2 * 10)
                    if hOf(fs) < box - 1e-6 then worse[#worse + 1] = tag .. " below TextBox" end
                    if hOf(fs) < line + 4 - 1e-6 then worse[#worse + 1] = tag .. " below headroom" end
                    if hOf(fs) > box + 4 + (lines - 1) * line + 1e-6 then
                        worse[#worse + 1] = ("%s box %s too tall for %s line(s)"):format(tag, hOf(fs), lines)
                    end
                end
            end
            local want = sumOf(GG, note, stats, proj)
            check(("[2 @%s] every foot string states 8 physical px, boxes >= 8+2 device px, and FOOT_H covers the sum"):format(tostring(scale)),
                #worse == 0 and GG.FOOT_H >= want - 1e-6, table.concat(worse, " "))
            -- the note WRAPS: its block is more than one line wherever the page is
            -- narrower than its sentence (that is why a 13-unit row clipped it)
            local lines = wrapCount(note, GG.W - 2 * 10)
            local line = math.ceil(GG.FOOT_PX / scale - 1e-9)
            check(("[2 @%s] the gap note's block is as many lines as its sentence needs (%d)"):format(
                tostring(scale), lines),
                lines >= 1 and hOf(note) >= line * lines - 1e-6,
                ("box %s for %s line(s) of %s"):format(tostring(hOf(note)), tostring(lines), tostring(line)))
        end

        -- ================================ [3] contrast, as a NUMBER (A3)
        do
            local ns = world(files, 0.64)
            seed(ns, 1000000, 1200000, 3000000)
            ns.Tabs.Show("gold")
            local GG = ns.GoldGraph
            local ground = GG.FOOT_GROUND
            local ink, ratio, step = GG.FootInk(ground)
            local computed = GG.Contrast(ink, ground)
            check("[3] the band's ink/ground pair answers >= 4.5:1 (printed below)",
                ratio >= 4.5 and near(ratio, computed, 1e-9) and GG.FOOT_RATIO >= 4.5,
                ("live %.3f:1 / rule %.3f:1 (%s)"):format(tonumber(ratio) or -1,
                    tonumber(GG.FOOT_RATIO) or -1, tostring(step)))
            out(("[3] contrast: %s on the page ground = %.3f:1 (>= %.1f required)")
                :format(tostring(step), tonumber(ratio) or -1, GG.FOOT_CONTRAST_MIN))
            -- the rule walks the muted steps BRIGHTEST FIRST: the skin's textDim
            -- is tried before textMuted, and the first that passes is the one the
            -- band wears. If textDim passes, nothing else may have been picked.
            local dimCol = ns.Skin and ns.Skin.T and ns.Skin.T.textDim
            local brightPasses = type(dimCol) == "table" and GG.Contrast(dimCol, ground) >= 4.5
            check("[3] ...and it is the BRIGHTEST muted step that passes (textDim before textMuted)",
                (step == "textDim" and brightPasses) or (step == "textMuted" and not brightPasses)
                or step == "text",
                ("%s (textDim %s)"):format(tostring(step),
                    type(dimCol) == "table" and ("%.2f:1"):format(GG.Contrast(dimCol, ground)) or "absent"))
            -- the step the page actually shipped (the note's .41 white) FAILS
            local section = ns.Skin and ns.Skin.T and ns.Skin.T.textSection
            check("[3] the .41 step the note used to wear fails 4.5:1 -- which is why the band left it",
                type(section) == "table" and GG.Contrast(section, ground) < 4.5,
                type(section) == "table" and ("%.3f:1"):format(GG.Contrast(section, ground)) or "no token")
            -- one ink for the whole band
            local note, stats, proj = band()
            local same = true
            for _, fs in ipairs({ note, stats, proj }) do
                local tc = type(fs) == "table" and rawget(fs, "__tc") or nil
                if type(tc) ~= "table" or math.abs((tc[1] or -1) - (ink[1] or 0)) > 1e-9
                    or math.abs((tc[4] or -1) - (ink[4] or 1)) > 1e-9 then
                    same = false
                end
            end
            check("[3] ...and all three rows wear that one ink (QM-070: one rule per band)", same)
            -- the fallback path: on a WHITE ground no muted step passes, so the
            -- rule steps up to full-strength text rather than picking a dim one
            local _, _, whiteStep = GG.FootInk({ 1, 1, 1, 1 })
            check("[3] on a white ground the rule steps up to full-strength text", whiteStep == "text",
                tostring(whiteStep))
        end

        -- =================== [4] the projection: their row, or its own (A4)
        do
            local ns = world(files, 0.64)
            seed(ns, 1000000, 1200000, 3000000)
            ns.Tabs.Show("gold")
            local GG = ns.GoldGraph
            local note, stats, proj = band()
            check("[4] the projection sentence is on the page", type(proj) == "table")
            local statsW = inkWidth(stats)
            -- fixture 1: a sentence that CANNOT share the row (the real one)
            proj:SetText("to 1,200g: ~240 days  ·  +5s/day  (rough, linear, 2 samples (+0 carried) over 1d)")
            GG.Relayout(false)
            local longW = inkWidth(proj)
            local stackedOK = (yOf(proj) - yOf(stats)) > 1e-6
            local wantLong, stackedLong = sumOf(GG, note, stats, proj)
            check("[4] a sentence that does not fit takes a row of its own",
                (statsW + longW + GG.FOOT_SEP) > GG.FOOT_ROW_W and stackedOK and stackedLong
                and near(GG.PROJ_Y, yOf(proj))
                and yOf(proj) >= yOf(stats) + hOf(stats) - 1e-6,
                ("%s+%s+%s > %s :: proj@%s stats@%s"):format(tostring(statsW), tostring(longW),
                    tostring(GG.FOOT_SEP), tostring(GG.FOOT_ROW_W), tostring(yOf(proj)), tostring(yOf(stats))))
            check("[4] ...and FOOT_H grew by that row plus the gap",
                near(GG.FOOT_H, wantLong), tostring(GG.FOOT_H) .. " vs " .. tostring(wantLong))
            local tallH = GG.FOOT_H
            -- fixture 2: a sentence that fits shares the stats' row
            proj:SetText("to 50g: target reached")
            GG.Relayout(false)
            local shortW = inkWidth(proj)
            local sharedOK = math.abs(yOf(proj) - yOf(stats)) <= 1e-6
            local wantShort = sumOf(GG, note, stats, proj)
            check("[4] a sentence that fits shares the stats' row",
                (statsW + shortW + GG.FOOT_SEP) <= GG.FOOT_ROW_W and sharedOK
                and near(GG.PROJ_Y, yOf(proj)) and near(yOf(proj), GG.FOOT_PAD),
                ("%s+%s+%s <= %s :: proj@%s stats@%s"):format(tostring(statsW), tostring(shortW),
                    tostring(GG.FOOT_SEP), tostring(GG.FOOT_ROW_W), tostring(yOf(proj)), tostring(yOf(stats))))
            check("[4] ...and the band is shorter by exactly that row",
                near(GG.FOOT_H, wantShort) and GG.FOOT_H < tallH,
                tostring(GG.FOOT_H) .. " vs " .. tostring(tallH))
        end

        -- ============ [5] UI_SCALE_CHANGED re-measures the band and re-lays it
        do
            local ns = world(files, 0.64)
            seed(ns, 1000000, 1200000, 3000000)
            ns.Tabs.Show("gold")
            local GG = ns.GoldGraph
            local p = page()
            local note, stats, proj = band()
            local before = GG.FOOT_H
            local beforeNoteY, beforeNoteH = yOf(note), hOf(note)
            local beforeReserve = GG.FOOT_RESERVE
            local beforePlot = GG.PLOT_H
            local beforeDet = yOf(detail())
            check("[5] 0.64 lays the band out first", before > 0 and beforeNoteH > 0, tostring(before))
            scaleCvar = "1.0"                        -- the player moved the slider
            local fired = fireEvent("UI_SCALE_CHANGED")
            check("[5] UI_SCALE_CHANGED reaches the page's own watch", fired >= 1, fired)
            local want, stacked = sumOf(GG, note, stats, proj)
            check("[5] ...FOOT_H is re-measured for the new scale (a different sum)",
                near(GG.FOOT_H, want) and GG.FOOT_H ~= before and GG.FOOT_H ~= 24,
                ("FOOT_H %s -> %s (sum %s)"):format(tostring(before), tostring(GG.FOOT_H), tostring(want)))
            check("[5] ...both rows are re-laid: the note's box and y follow the new scale",
                not near(hOf(note), beforeNoteH) and not near(yOf(note), beforeNoteY),
                ("note h %s -> %s, y %s -> %s"):format(tostring(beforeNoteH), tostring(hOf(note)),
                    tostring(beforeNoteY), tostring(yOf(note))))
            local px = 1 / 1.0
            local worst = {}
            for _, row in ipairs({ { "note", note }, { "stats", stats }, { "proj", proj } }) do
                local fs = row[2]
                if yOf(fs) < px - 1e-9 then worst[#worst + 1] = row[1] .. " low" end
                if yOf(fs) + hOf(fs) > GG.FOOT_H + 1e-9 then worst[#worst + 1] = row[1] .. " tall" end
            end
            check("[5] ...and everything still clears the frame's bottom at the new scale",
                #worst == 0, table.concat(worst, " "))
            check("[5] ...the details block and the plot moved onto the new reserve",
                near(yOf(detail()), GG.FOOT_RESERVE + GG.FOOT_DET_AIR)
                and GG.PLOT_BOTTOM == GG.FOOT_RESERVE + GG.FOOT_DET_AIR + GG.DET_H + GG.FOOT_PLOT_AIR
                and GG.PLOT_H ~= beforePlot and GG.FOOT_RESERVE ~= beforeReserve,
                ("det %s (was %s), PLOT_H %s -> %s"):format(tostring(yOf(detail())), tostring(beforeDet),
                    tostring(beforePlot), tostring(GG.PLOT_H)))
        end

        -- ========== [6] the plot does not move when the band grows (A6)
        do
            local ns = world(files, 0.64)
            seed(ns, 1000000, 1200000, 3000000)
            ns.Tabs.Show("gold")
            local GG = ns.GoldGraph
            local note, stats, proj = band()
            local plot = GG.Info and rawget(_G, "FacteurGoldBar1")
            local plotFrame = plot and rawget(plot, "__parent") or nil
            local function plotRect()
                local pt = plotFrame and rawget(plotFrame, "__pt") or {}
                local sz = plotFrame and rawget(plotFrame, "__size") or {}
                return { tonumber(pt[5]) or -1, tonumber(sz[1]) or -1, tonumber(sz[2]) or -1 }
            end
            proj:SetText("to 50g: target reached")
            GG.Relayout(false)
            local shortH = GG.FOOT_H
            local shortPLOT_H, shortBOTTOM = GG.PLOT_H, GG.PLOT_BOTTOM
            local shortRect = plotRect()
            proj:SetText("to 1,200g: ~240 days  ·  +5s/day  (rough, linear, 2 samples (+0 carried) over 1d)")
            GG.Relayout(false)
            local tallH2 = GG.FOOT_H
            check("[6] the two fixtures really are different heights", tallH2 > shortH,
                ("%s vs %s"):format(tostring(shortH), tostring(tallH2)))
            check("[6] FOOT_H grows and the plot's own bottom does not move",
                near(GG.PLOT_H, shortPLOT_H) and near(GG.PLOT_BOTTOM, shortBOTTOM),
                ("PLOT_H %s -> %s, PLOT_BOTTOM %s -> %s"):format(tostring(shortPLOT_H), tostring(GG.PLOT_H),
                    tostring(shortBOTTOM), tostring(GG.PLOT_BOTTOM)))
            local rect = plotRect()
            check("[6] ...and the plot's frame is the same rect, size included",
                rect[1] == shortRect[1] and rect[2] == shortRect[2] and rect[3] == shortRect[3],
                join({ rect[1], rect[2], rect[3] }) .. " vs " .. join({ shortRect[1], shortRect[2], shortRect[3] }))
            check("[6] the plot is anchored on the band's RESERVE, not on its actual height",
                GG.PLOT_BOTTOM == GG.FOOT_RESERVE + GG.FOOT_DET_AIR + GG.DET_H + GG.FOOT_PLOT_AIR
                and GG.FOOT_RESERVE >= GG.FOOT_H
                and GG.PLOT_H == GG.H - GG.PLOT_TOP - GG.PLOT_BOTTOM,
                ("reserve %s band %s"):format(tostring(GG.FOOT_RESERVE), tostring(GG.FOOT_H)))
            -- the band did not grow INTO the details block either
            check("[6] ...and the tallest band still clears the details block",
                GG.FOOT_H + GG.FOOT_DET_AIR <= yOf(detail()) + 1e-6,
                ("band %s + air %s vs det %s"):format(tostring(GG.FOOT_H), tostring(GG.FOOT_DET_AIR),
                    tostring(yOf(detail()))))
        end

        -- ========= [7] QM-087: the gold page's world obeys the player's rule
        -- QM-023's "a material with no price is left alone and never parked on the bank alt" is superseded for reagents by the player's "always send reagents to AH" (2026-12-01) -- the bank alt is who posts them.
        -- The foot suite builds the gold page's own world (the shipped tree, the
        -- stub's eight bag rows), so the judgement that world sees is the one
        -- the player sees. QM-079 re-pointed this family in harness.lua and
        -- pricesgate.lua; the cases below keep the SAME intent here -- a reagent
        -- is never vendored, never routed to a profession toon, and says why --
        -- so a mutant that parks an unpriced reagent in `look` fails this suite
        -- as well as pricesgate.lua.
        do
            local ns = world(files, 0.64)
            seed(ns, 1000000, 1200000, 3000000)
            ns.Tabs.Show("gold")
            ns.Alts:Set("bank", "Coppergate")
            local REAGENTS = { "Light Leather", "Copper Ore", "Silverleaf", "Linen Cloth" }
            local rows = {}
            for _, row in ipairs(ns.Judge:Verdicts()) do
                if row.entry and row.entry.name then rows[row.entry.name] = row end
            end
            -- no quote -> auction, the reason says why, the bank alt posts it
            local bad = {}
            for _, name in ipairs(REAGENTS) do
                local row = rows[name]
                if not row then
                    bad[#bad + 1] = name .. " not judged"
                else
                    local reason = tostring(row.reason)
                    if row.verdict ~= "auction" then
                        bad[#bad + 1] = name .. " -> " .. tostring(row.verdict)
                    end
                    if not reason:find("reagent -> AH (no price yet)", 1, true) then
                        bad[#bad + 1] = name .. " reason: " .. reason
                    end
                    if row.to ~= "Coppergate" then
                        bad[#bad + 1] = name .. " to: " .. tostring(row.to)
                    end
                end
            end
            check("[7] no-quote reagent -> auction to the bank alt, reason says \"reagent -> AH (no price yet)\"",
                #bad == 0, table.concat(bad, " | "))
            -- profession routing stays DEAD: the role cannot even be set, and no
            -- reagent's destination is anything but the bank alt.
            local refusedRole = ns.Alts:Set("tailor", "Zephyrine")
            local bank = ns.Alts:Bank()
            local routed = {}
            for _, name in ipairs(REAGENTS) do
                local row = rows[name] or {}
                if row.verdict == "vendor" or row.verdict == "look" then
                    routed[#routed + 1] = name .. " " .. tostring(row.verdict)
                end
                if row.to ~= nil and row.to ~= bank then
                    routed[#routed + 1] = name .. " to " .. tostring(row.to)
                end
            end
            check("[7] no reagent is vendored, left in look, or sent anywhere but the bank alt",
                refusedRole == false and #routed == 0,
                tostring(refusedRole) .. " :: " .. table.concat(routed, " | "))
            -- the toon you are on is never mailed: point the bank at Brinwen
            ns.Alts:Set("bank", "Brinwen")
            local here = {}
            for _, row in ipairs(ns.Judge:Verdicts()) do
                if row.entry and row.entry.name then here[row.entry.name] = row end
            end
            check("[7] when the bank alt IS the toon you are on, the reagent stays local (auction, no mail to self)",
                here["Copper Ore"] and here["Copper Ore"].verdict == "auction"
                and here["Copper Ore"].to == nil,
                tostring(here["Copper Ore"] and here["Copper Ore"].verdict) .. "/"
                .. tostring(here["Copper Ore"] and here["Copper Ore"].to))
            ns.Alts:Set("bank", "Coppergate")
            -- QM-041: the "names both sources" case cannot ride the no-quote
            -- reason any more (it is the route now), so the source list is
            -- asserted where it lives: Prices.TriedText, on a QUOTED reagent.
            local function entryFor(id)
                for _, e in ipairs(ns.Scan:All()) do if e.itemID == id then return e end end
            end
            _G.CraftersJournalDB = { track = { ["gm14-Alliance"] = {
                v = 3, time = T0, packed = ";2589:5:250000:?=1;",
            } } }
            local quoted, quotedReason = ns.Judge:Verdict(entryFor(2589))
            local tried = type(ns.Prices.TriedText) == "function" and ns.Prices.TriedText(2589) or ""
            check("[7] QM-041: Prices.TriedText is reachable and names both sources for a quoted reagent",
                type(ns.Prices.TriedText) == "function"
                and type(tried) == "string"
                and tried:find("CJ 5g 0s", 1, true) ~= nil
                and tried:find("Auctionator -", 1, true) ~= nil,
                tostring(tried))
            check("[7] ...and a quoted reagent keeps its number on the AH row",
                quoted == "auction" and type(quotedReason) == "string"
                and quotedReason:find("AH ", 1, true) == 1
                and quotedReason:find("-> bank alt", 1, true) ~= nil,
                tostring(quoted) .. "/" .. tostring(quotedReason))
            _G.CraftersJournalDB = nil
        end

        out(("\n%d passed, %d failure(s)"):format(passes, failures))
        -- leave the globals as we found them: run.js loads harness.lua's own RUN
        -- block in the same Lua state, and a suite that walks away with UnitName
        -- and C_CVar still overridden makes THOSE checks fail (the self-mail
        -- family) -- a red gate that has nothing to do with this card.
        reset()
        if failures > 0 then error(("goldfoot failures: %d"):format(failures)) end
    end
end

GF.run()
