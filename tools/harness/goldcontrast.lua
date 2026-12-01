-- goldcontrast.lua -- QM-064 evidence: bars you can tell apart, a hover that
-- keeps its hue, and a tooltip that keeps the character's colour. Run AFTER
-- harness.lua (strict widget/API stub); it replaces RUN, so it runs alone:
--
--   node run.js <addonDir> harness.lua goldcontrast.lua
--
-- Blocks:
--   [1] the ramp: step 1 IS the accent (the biggest purse, most saturated),
--       every step above it shades toward the GROUND; adjacent steps differ by
--       >= 22% relative luminance, the hue stays within 6 degrees, the ladder
--       is the card's {0, .22, .44, .64, .82} and is DERIVED from the live
--       accent + ground (not a literal); and the document order "largest purse
--       = most saturated" holds for a fixture whose biggest purse is the
--       SECOND character by name.
--   [2] hover: every band keeps its OWN hue (within tolerance), is not white,
--       and is >= 10% brighter; the bar wears a 1px accent outline; leaving
--       restores the base colour exactly and hides the outline.
--   [3] the tooltip: TipRows answers the BASE colour of each row -- equal to
--       the colour its band wears unhovered -- and the chip painted on the
--       tooltip equals that colour EXACTLY, hover or not. The in-transit cap
--       still has no swatch.
--   [4] separators: n drawn bands -> n-1 separators, each 1px in the page
--       ground colour, on the band's base; a hover leaves them untouched.
--
-- The header badge's ">= 16 physical px at uiScale 0.5 / 0.64 / 1.0, inside the
-- title band, title:GetLeft() >= mark:GetRight()" lives in media.lua blocks
-- [6]/[7] -- that suite owns the window build and already reads the shipped
-- .tga bytes; duplicating it here would mean two places to keep in step.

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

local T0 = 1793000000
local HOUR = 3600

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
local clock = T0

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
        rawset(tip, "Show", nil); rawset(tip, "Hide", nil); rawset(tip, "NumLines", nil)
    end
    tipLines = {}
end

local frames = {}
local BAR_BG

--- The recorders a widget needs so the suite can read back what it drew.
local function wrapWidget(w)
    if rawget(w, "__qmWrapped") then return w end
    rawset(w, "__qmWrapped", true)
    local ct = w.CreateTexture
    w.CreateTexture = function(self, ...)
        local t = ct(self, ...)
        t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
        t.SetColorTexture = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
        t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        t.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
        t.ClearAllPoints = function(s) rawset(s, "__pt", nil) end
        return t
    end
    local cfs = w.CreateFontString
    w.CreateFontString = function(self, ...)
        local fs = cfs(self, ...)
        fs.SetTextColor = function(s, r, g, b, a) rawset(s, "__tc", { r, g, b, a }) end
        fs.SetPoint = function(s, ...) rawset(s, "__pt", { ... }) end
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

local function keysOf(t)
    local o = {}
    for k in pairs(t or {}) do o[#o + 1] = k end
    table.sort(o)
    return o
end

local function plantSyndicator(characters)
    local data = { Characters = {} }
    for fullName, money in pairs(characters or {}) do
        data.Characters[fullName] = { money = money }
    end
    override("SYNDICATOR_DATA", data)
    override("Syndicator", { API = {
        GetAllCharacters = function() return keysOf(data.Characters) end,
        GetByCharacterFullName = function(n) return data.Characters[n] end,
    } })
    return data
end

local function world(files)
    reset()
    frames = {}
    clock = T0
    instrument()
    override("time", function() return clock end)
    override("date", function(_, t) return "stamp@" .. tostring(t) end)
    override("GetMoney", function() return 300000 end)
    override("C_ChatInfo", { Print = function() end })
    plantSyndicator({
        ["Nocturne-Forever"] = 300000, ["Aaa-Forever"] = 100000, ["Zzz-Forever"] = 900000,
    })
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
    rawset(tip, "Show", function() end)
    rawset(tip, "Hide", function() end)
    local ns = loadFresh(files)
    BAR_BG = type(ns.Skin) == "table" and type(ns.Skin.T) == "table" and ns.Skin.T.bg or nil
    return ns
end

-- ------------------------------------------------------------------ readers
local function sameRGB(a, b, tol)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    tol = tol or 1e-9
    for i = 1, 3 do
        if math.abs((a[i] or -9) - (b[i] or -9)) > tol then return false end
    end
    return true
end

local function isWhite(c)
    return type(c) == "table" and (c[1] or 0) > 0.999 and (c[2] or 0) > 0.999 and (c[3] or 0) > 0.999
end

--- The bars currently drawn, split into BANDS and SEPARATORS (a separator is a
--- 1px texture in the page ground colour; QM-064 puts one on every boundary).
local function drawnBars()
    local list = {}
    for _, f in ipairs(frames) do
        if rawget(f, "__bar") and rawget(f, "__shown") == true then
            local segs, hairs = {}, {}
            for _, kid in ipairs(rawget(f, "__children") or {}) do
                if rawget(kid, "__kind") == "Texture" then
                    local size = rawget(kid, "__size") or {}
                    local rec = { tex = kid, h = size[2] or 0, w = size[1] or 0,
                        shown = rawget(kid, "__shown") ~= false,
                        vc = rawget(kid, "__vc"), y = (rawget(kid, "__pt") or {})[5] or 0 }
                    if rec.shown and rec.h == 1 and sameRGB(rec.vc, BAR_BG) then
                        hairs[#hairs + 1] = rec
                    elseif rec.shown then
                        segs[#segs + 1] = rec
                    end
                end
            end
            list[#list + 1] = { hit = f, bar = rawget(f, "__bar"), segs = segs, hairs = hairs }
        end
    end
    return list
end

--- Every texture anchored LEFT of tooltip line `i` (the chip), if any.
local function chipOnLine(i)
    local fs = _G["GameTooltipTextLeft" .. i]
    if not fs then return nil end
    for _, kid in ipairs(rawget(_G.GameTooltip, "__children") or {}) do
        local pt = rawget(kid, "__pt")
        if rawget(kid, "__kind") == "Texture" and type(pt) == "table"
            and pt[1] == "LEFT" and pt[2] == fs and rawget(kid, "__shown") ~= false then
            return kid
        end
    end
end

local function clearTip() for i in pairs(tipLines) do tipLines[i] = nil end end

local function paintCol(b)
    local p = rawget(b.hit, "__segs")
    return p and p[1] and p[1].col or { 0, 0, 0, 1 }
end

--- A texture's CURRENT vertex colour (a record's `vc` is a read-time snapshot).
local function vcOf(rec) return rec and rawget(rec.tex, "__vc") end

-- ===========================================================================
local function run(files)
    -- ==================================== [1] the ramp you can tell apart
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local accent = ns.Skin.T.accent
        local ground = GG.GroundCol()
        local ramp = GG.SegRamp()

        check("[1] the ladder is the card's five steps {0, .22, .44, .64, .82}",
            GG.RAMP_STEPS == 5 and GG.RAMP_TINT[1] == 0 and GG.RAMP_TINT[2] == 0.22
            and GG.RAMP_TINT[3] == 0.44 and GG.RAMP_TINT[4] == 0.64 and GG.RAMP_TINT[5] == 0.82,
            table.concat({ GG.RAMP_TINT[1], GG.RAMP_TINT[2], GG.RAMP_TINT[3],
                GG.RAMP_TINT[4], GG.RAMP_TINT[5] }, ","))
        check("[1] step 1 IS the live accent, untouched (the biggest purse wears the full colour)",
            sameRGB(ramp[1], accent) and math.abs((ramp[1][4] or 0) - (accent[4] or 0)) < 1e-9,
            ramp[1] and (ramp[1][1] .. "/" .. ramp[1][2] .. "/" .. ramp[1][3]))
        -- derived, not a literal: every step is the accent mixed t% toward the
        -- GROUND (QM-064's direction), and the ground is the live page ground.
        local derived, detail = true, {}
        for i = 1, GG.RAMP_STEPS do
            local want = GG.ShadeCol(accent, GG.RAMP_TINT[i], ground)
            if not sameRGB(ramp[i], want) then
                derived = false
                detail[#detail + 1] = tostring(i)
            end
        end
        check("[1] ...and every step above it is the accent shaded toward the GROUND (never white)",
            derived, table.concat(detail, ","))
        check("[1] ...which is a mix toward the page ground, not toward white",
            sameRGB(ground, ns.GoldGraph.GroundCol())
            and GG.RelLum(ramp[5]) < GG.RelLum(ramp[1]), GG.RelLum(ramp[5]))
        -- adjacent steps: >= 22% relative luminance apart, same hue within 6 deg
        local minGap, worstHue, descending = 99, 0, true
        for i = 2, GG.RAMP_STEPS do
            local d = GG.RelLumGap(ramp[i - 1], ramp[i])
            if math.abs(d) < minGap then minGap = math.abs(d) end
            if d > 0 then descending = false end
            local h = GG.HueGap(ramp[i], ramp[1])
            if h > worstHue then worstHue = h end
        end
        check("[1] adjacent steps differ by >= 22% relative luminance (WCAG helper, measured)",
            minGap >= 0.22 - 1e-9, ("min %.3f"):format(minGap))
        check("[1] ...and stay one hue within 6 degrees", worstHue <= 6 + 1e-9,
            ("worst %.2f deg"):format(worstHue))
        check("[1] ...and the ladder DARKENS with height (biggest = most saturated)", descending,
            ("step1 %.3f step5 %.3f"):format(GG.RelLum(ramp[1]), GG.RelLum(ramp[5])))

        -- the document order, on a fixture where the biggest purse is the
        -- SECOND character by name: Zzz (900k) must own the accent, Aaa (100k)
        -- the shade above it.
        local bar = { per = { Aaa = 100000, Zzz = 900000 }, total = 1000000 }
        local st = GG.Stack(bar, 100)
        check("[1] the biggest purse is Zzz, the SECOND character by name (control)",
            st[1] and st[1].name == "Zzz" and st[2] and st[2].name == "Aaa",
            tostring(st[1] and st[1].name) .. " / " .. tostring(st[2] and st[2].name))
        local c1 = GG.SegColor(1, nil, clock, nil)
        local c2 = GG.SegColor(2, nil, clock, nil)
        check("[1] ...and Zzz wears the FULL accent on the baseline (largest purse = most saturated)",
            sameRGB(c1, accent), c1 and (c1[1] .. "/" .. c1[2]))
        check("[1] ...while Aaa above it wears the quieter step (luminance strictly lower)",
            GG.RelLum(c2) < GG.RelLum(c1) - 0.05 and GG.HueGap(c2, c1) <= 6,
            ("%.3f vs %.3f"):format(GG.RelLum(c2), GG.RelLum(c1)))
    end

    -- ============================================ [2] hover keeps the hue
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local HOURS = 3600
        local per = { Aaa = 100000, Nocturne = 300000, Zzz = 900000 }
        local rows = {
            { t = T0 - 2 * HOURS, total = 1300000, chars = 3, per = per },
            { t = T0 - HOURS, total = 1300000, chars = 3, per = per },
        }
        ns.db.goldHistory = rows
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local bars = drawnBars()
        -- QM-065: two readings at -2h and -1h (this hour has none and carries the
        -- -1h one), so three slots; bars[2] is the newest READING and is the bar
        -- these hover checks drive.
        check("[2] two samples draw three slots (the current hour carried), three bands each (control)",
            #bars == 3 and #bars[2].segs == 3 and bars[3].hit.__bar.carried == true,
            #bars .. "/" .. #bars[2].segs)
        local b = bars[2]
        local base = {}
        for k = 1, #b.segs do base[k] = vcOf(b.segs[k]) end
        -- QM-064: the separators as they are BEFORE the hover -- the hover must
        -- leave them exactly like this.
        local hairsBefore = {}
        for k, h in ipairs(b.hairs) do hairsBefore[k] = vcOf(h) end

        b.hit.__scripts.OnEnter(b.hit)
        local after = {}
        for k = 1, #b.segs do after[k] = vcOf(b.segs[k]) end
        local keptHue, brighter, notWhite, whyNot = true, true, true, {}
        for k = 1, #b.segs do
            local hue = GG.HueGap(base[k], after[k])
            local lift = GG.RelLumGap(base[k], after[k])
            if hue > 6 then keptHue = false end
            if lift < 0.10 then brighter = false end
            if isWhite(after[k]) then notWhite = false end
            whyNot[#whyNot + 1] = ("%d: %.1fdeg %.2f lum %s"):format(k, hue, lift,
                isWhite(after[k]) and "WHITE" or "ok")
        end
        check("[2] a hovered band keeps its OWN hue (within 6 degrees)", keptHue,
            table.concat(whyNot, "; "))
        check("[2] ...is NOT white anywhere (a (1,1,1) band fails)", notWhite,
            table.concat(whyNot, "; "))
        check("[2] ...and is >= 10% brighter than unhovered", brighter, table.concat(whyNot, "; "))
        check("[2] ...the bands are still DIFFERENT from each other while hovered",
            not sameRGB(after[1], after[2]) and not sameRGB(after[2], after[3]),
            "bands collapsed")

        -- the 1px accent outline around the hovered bar
        local box, boxEdges, boxShown = nil, 0, false
        for _, kid in ipairs(rawget(b.hit, "__children") or {}) do
            if rawget(kid, "__kind") == "Frame" and rawget(kid, "__shown") ~= false then
                local edges = 0
                for _, tex in ipairs(rawget(kid, "__children") or {}) do
                    if rawget(tex, "__kind") == "Texture" and rawget(tex, "__shown") ~= false then
                        edges = edges + 1
                    end
                end
                if edges >= 4 then box, boxEdges, boxShown = kid, edges, true end
            end
        end
        check("[2] ...and the bar wears a 1px outline (4 edges, shown only while hovered)",
            boxShown and boxEdges == 4, tostring(boxEdges))
        local edgeOK = box ~= nil
        if box then
            for _, tex in ipairs(rawget(box, "__children") or {}) do
                if rawget(tex, "__kind") == "Texture" and not sameRGB(rawget(tex, "__vc"), ns.Skin.T.accent) then
                    edgeOK = false
                end
            end
        end
        check("[2] ...painted with the live accent (the hover target, not the data)", edgeOK)

        -- separators survive the hover untouched
        local hairsAfter = true
        for k, h in ipairs(b.hairs) do
            if not sameRGB(hairsBefore[k], vcOf(h)) then hairsAfter = false end
        end
        -- leaving restores the base colour exactly and hides the outline
        b.hit.__scripts.OnLeave(b.hit)
        local restored, restoreDetail = true, {}
        for k = 1, #b.segs do
            if not sameRGB(vcOf(b.segs[k]), base[k]) then
                restored = false
                restoreDetail[#restoreDetail + 1] = tostring(k)
            end
        end
        check("[2] leaving the bar restores every band's base colour exactly",
            restored, table.concat(restoreDetail, ","))
        local hidden = true
        for _, kid in ipairs(rawget(b.hit, "__children") or {}) do
            if rawget(kid, "__kind") == "Frame" and rawget(kid, "__shown") == true then hidden = false end
        end
        check("[2] ...and hides the outline again", hidden)
        check("[2] ...the separators were never touched by the hover",
            hairsAfter and #hairsBefore == #b.hairs, #b.hairs)
    end

    -- ======================================== [3] the tooltip keeps the colour
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local per = { Aaa = 100000, Nocturne = 300000, Zzz = 900000 }
        ns.db.goldHistory = {
            { t = T0 - 2 * 3600, total = 1300000, chars = 3, per = per },
            { t = T0 - 3600, total = 1300000, chars = 3, per = per },
        }
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local bars = drawnBars()
        -- QM-065: the last slot is now the CARRIED current hour, whose tooltip
        -- carries an extra "carried from" line (so its chips sit one line lower).
        -- These checks are about a measured bar, so drive bars[#bars - 1].
        local b = bars[#bars - 1]
        local base = {}
        for k = 1, #b.segs do base[k] = vcOf(b.segs[k]) end

        -- the pure resolver, BEFORE any hover
        local model = GG.Model("7d", clock)
        local rows = GG.TipRows(b.bar, model)
        local tipBase, tipDetail = true, {}
        for k, row in ipairs(rows) do
            if not sameRGB(row.col, base[k]) then
                tipBase = false
                tipDetail[#tipDetail + 1] = k .. ":" .. tostring(row.col and row.col[1])
            end
        end
        check("[3] TipRows answers each row's BASE colour (the band's own, position for position)",
            tipBase and #rows == 3, table.concat(tipDetail, "; "))

        -- and the chips painted on the tooltip equal that colour exactly, WITH a
        -- hover running (the player's "also in the tooltip")
        clearTip()
        b.hit.__scripts.OnEnter(b.hit)
        local chipsOK, chipsDetail, screens = true, {}, 0
        for k, row in ipairs(rows) do
            local chip = chipOnLine(k + 1)
            if chip then
                screens = screens + 1
                if not sameRGB(rawget(chip, "__vc"), base[k]) then
                    chipsOK = false
                    chipsDetail[#chipsDetail + 1] = k .. ":" .. tostring(rawget(chip, "__vc")[1])
                end
            else
                chipsOK = false
                chipsDetail[#chipsDetail + 1] = k .. ":no chip"
            end
        end
        check("[3] every tooltip chip wears exactly its character's BASE colour, hovered or not",
            chipsOK and screens == 3, table.concat(chipsDetail, "; "))
        b.hit.__scripts.OnLeave(b.hit)

        -- the in-transit cap still has NO swatch (QM-060): with money in transit,
        -- the cap's line is one MORE line than the character rows and it carries
        -- no chip.
        ns.Transfers = ns.Transfers or {}
        local realInTransit = ns.Transfers.InTransit
        ns.Transfers.InTransit = function() return 5000 end
        ns.db.goldHistory[2].inTransit = 5000
        ns.db.goldHistory[2].known = 1295000
        ns.Tabs.Select("items")
        ns.Tabs.Select("gold")
        local bars2 = drawnBars()
        local b2 = bars2[#bars2]
        clearTip()
        b2.hit.__scripts.OnEnter(b2.hit)
        local transitLine, transitAt
        for i, line in ipairs(tipLines) do
            if type(line) == "string" and line:find("in transit", 1, true) then
                transitLine, transitAt = line, i
            end
        end
        local rows2 = GG.TipRows(b2.bar, GG.Model("7d", clock))
        local chipCount = 0
        for i = 1, #tipLines do
            if chipOnLine(i) then chipCount = chipCount + 1 end
        end
        check("[3] an in-transit line is drawn and has NO swatch (QM-060 kept)", transitLine ~= nil
            and transitAt ~= nil and chipOnLine(transitAt) == nil,
            tostring(transitLine) .. " at " .. tostring(transitAt))
        check("[3] ...and the chips number exactly the character rows (no cap chip)",
            chipCount == #rows2, chipCount .. " chips vs " .. #rows2 .. " rows")
        b2.hit.__scripts.OnLeave(b2.hit)
        if ns.Transfers then ns.Transfers.InTransit = realInTransit end
    end

    -- ============================== [4] n bands -> n-1 ground separators
    do
        local ns = world(files)
        local GG = ns.GoldGraph
        local per = { Aaa = 100000, Nocturne = 300000, Zzz = 900000 }
        ns.db.goldHistory = {
            { t = T0 - 2 * 3600, total = 1300000, chars = 3, per = per },
            { t = T0 - 3600, total = 1300000, chars = 3, per = per },
        }
        ns.Settings:Open()
        ns.Tabs.Select("gold")
        local bars = drawnBars()
        local b = bars[#bars]
        local ground = GG.GroundCol()
        check("[4] three bands draw exactly two separators (n-1)", #b.hairs == 2, #b.hairs)
        local ok, detail = #b.hairs == 2, {}
        for k = 2, #b.segs do
            local h = b.hairs[k - 1]
            if not h or h.h ~= 1 or not sameRGB(vcOf(h), ground)
                or math.abs((h.y or -99) - math.floor(b.segs[k].y or -98)) > 1.1 then
                ok = false
                detail[#detail + 1] = ("%d: h=%s y=%s want=%s"):format(k - 1, tostring(h and h.h),
                    tostring(h and h.y), tostring(b.segs[k] and b.segs[k].y))
            end
        end
        check("[4] ...each 1px, in the page GROUND colour, on the band's own base",
            ok, table.concat(detail, "; "))
        -- a hover leaves them untouched
        local before = {}
        for k, h in ipairs(b.hairs) do before[k] = vcOf(h) end
        b.hit.__scripts.OnEnter(b.hit)
        local kept = true
        for k, h in ipairs(b.hairs) do
            if not sameRGB(before[k], vcOf(h)) then kept = false end
        end
        b.hit.__scripts.OnLeave(b.hit)
        check("[4] ...and a hover leaves every separator untouched (never whitened)", kept)
        check("[4] (the separator pool is not part of the hover's segment list)",
            type(b.hit.__segs) == "table" and #b.hit.__segs == #b.segs, #b.segs)
    end

    out((("\n%d passed, %d failure(s)"):format(passes, failures)))
    if failures > 0 then error("goldcontrast failures: " .. failures) end
end

_G.RUN = run
