-- UI/GoldGraph.lua
-- QM-026: the account's total gold over time, as a bar graph. QM-032: it is the
-- GOLD tab of the one /fac window now -- GoldGraph.BuildPage(parent) is called by
-- UI/Tabs.lua and builds into the window; there is no frame of its own, no close
-- button and no Escape handling (the window owns all three).
--
--   /fac gold graph      open the window on the GOLD tab / close it from there
--   Graph button        on the settings page, in the Gold column: switches the tab
--
-- The numbers come from Logic/Gold.lua (Gold.History / Gold.Bucket / Gold.Per):
-- this file only draws them. One bar per bucket, every bar a flat WHITE8X8
-- rectangle -- Forever 16001 has no SetGradientAlpha, and a rotated line would
-- only be needed for a slanted stroke, which a bar chart does not have, so there
-- is no SetRotation anywhere in here.
--
-- QM-039: a bar is a STACK of one segment per character (GoldGraph.Stack), in
-- alphabetical order so a toon's shade never moves, and the details section
-- under the plot lists every character: swatch, name, gold, share of the
-- account, provenance. QM-046: every amount here comes from Syndicator
-- (ns.Gold.Snapshot reads it fresh on each draw, the logged-in character from
-- a live GetMoney()); QM keeps no purse of its own, so a row can only ever
-- show what the source says now. With Syndicator absent the page says
-- "gold needs Syndicator" and draws no chart and no numbers at all. QM-050:
-- the characters ARE the account -- no account-bank row, no account-bank figure,
-- because Forever has none.
--
-- Same shape as UI/Vendor.lua and UI/DebugMenu.lua: its own event frame and NO
-- hunk in UI/Main.lua (so no upvalue risk there). It redraws when the tab is
-- revealed (Tabs.Select calls GoldGraph.Draw) and on a range click; there is no
-- OnUpdate loop.
--
-- QM-040: the y-axis has a switch in the header row, next to the range chips:
-- MIN (the default and today's look -- the plot starts just under the series
-- minimum, because an account that moves 3% in a week is invisible otherwise)
-- and 0 (the plot starts at zero). It is stored in ns.db.goldGraph.axis and
-- redraws in place: no rebuild, no second chart, the range is untouched.
-- A flat series (min == max, or every purse zero) still gets a span: the
-- scale pads the ceiling by a gold above its floor instead of dividing by 0.
--
-- QM-057: the target gets a TARGET switch in the header, left of MIN | 0.
--   off (default) = today's rule: a target more than twice the data maximum is
--   not followed (the bars would be a sliver), the line is pinned to the plot's
--   top edge -- and now the header SAYS so: "target 90g - off chart". A line
--   that vanishes with no explanation is the bug this switch answers.
--   on = the ceiling carries the target (max(hi, target) * (1 + AXIS_PAD)) and
--   the dotted line sits at its true height. Bars get short; that is the
--   player's choice and it stays proportional.
--   No target set -> the switch is HIDDEN, because a switch that appears to act
--   and does nothing is worse than no switch. The choice lives in
--   ns.db.goldGraph.showTargetScale, per character, exactly like the axis.
--
-- QM-044: inside one bar the segments stack by PURSE -- the biggest on the
-- baseline, the smallest on top -- and that order is per bar (two bars may
-- stack the same toon in different places).
--
-- QM-058 + QM-064: the segment palette is ONE hue -- the live accent -- in five
-- lightness steps: step 1 (the biggest purse, on the baseline) IS the accent,
-- each step above it is the same hue mixed further toward the GROUND (never
-- toward white), so the biggest holding is the most saturated and a small one
-- reads as progressively quieter. QM-064 reversed the direction the player
-- complained about ("not enough contrast between each stacked bars", "the
-- tallest bar reads as white"): a white mix put the palest colour on the
-- tallest band and left the accent on the smallest. Five characters stay
-- distinct; a sixth starts the ramp again and a 1px ground-coloured hairline
-- marks every seam (QM-064: every segment boundary, not only the restart). The
-- mapping is position -> shade (never a per-character slot), and the tooltip
-- chip, the segment and the detail-row swatch all come from the one resolver
-- (SegColor), so the name a player reads is always the colour they see.
--
-- QM-064 hover: a hovered bar LIFTS each band's own colour 16% toward white and
-- puts a 1px accent outline around the bar. QM-058's white wash ("they all
-- become white") recoloured the data; the lift keeps the hue, so the stack is
-- still readable while hovered, and the tooltip chips keep the base colour
-- (TipRows never reads the hover state).
--
-- QM-060: a transfer between your own characters is not a loss. The bucket's
-- total already carries the money in transit (Gold.Sample adds it), so the
-- solid stack is the purses and a hollow CAP sits on top of it for the copper
-- that has left one purse and not landed in another yet -- accent at alpha .10
-- with a 1px accent outline, one accent wash plus a 1px top rule when the cap
-- would be under 4px tall. The footer's account line says the number in words
-- ("account 21g 77s (incl. 14g 50s in transit)") and the cap's tooltip names the
-- destination. It is not a character: no segment, no swatch, no legend entry.
--
-- CreateFrame is a global, not a frame method.

local _, ns = ...

local GoldGraph = {}
ns.GoldGraph = GoldGraph

local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"

-- Colour tokens: the live skin, with a literal set as the fallback so a missing
-- token never aborts Build (0.19.5 lost a whole window to one nil colour).
local C = {
    bg          = { 0.039, 0.043, 0.055, 0.94 },
    panel       = { 0.051, 0.059, 0.075, 1.00 },
    panelAlt    = { 0.071, 0.082, 0.102, 1.00 },
    footer      = { 0.027, 0.031, 0.039, 1.00 },
    text        = { 0.957, 0.961, 0.969, 1.00 },
    textDim     = { 0.761, 0.773, 0.800, 1.00 },
    textMuted   = { 0.569, 0.584, 0.620, 1.00 },
    border      = { 1.000, 1.000, 1.000, 0.18 },
    borderControl = { 1.000, 1.000, 1.000, 0.30 },   -- QM-040: an idle view chip
    divider     = { 1.000, 1.000, 1.000, 0.08 },
    accent      = { 0.345, 0.651, 1.000, 0.90 },
    accentPress = { 0.345, 0.651, 1.000, 0.18 },
}
if ns.Skin and type(ns.Skin.T) == "table" then
    for k, v in pairs(ns.Skin.T) do C[k] = v end
end

local W, H = 618, 497                 -- QM-032: the page under the title band + tab bar
local HEAD_H, FOOT_H = 30, 24
local PAD = 10
local CHIP_W, CHIP_H, CHIP_GAP = 38, 18, 4
-- QM-057: the TARGET switch is wider than a range chip -- the word does not fit
-- 38px at GameFontNormalSmall, and a clipped label on a control is the QM-042
-- bug class again.
local TARGET_W = 52
local AXIS_GAP = 10                  -- QM-040: between the axis pair and the range chips
local PLOT_L, PLOT_R = 70, 12        -- room for the min / max labels on the left
local PLOT_TOP = 62                  -- from the window top
-- QM-039: the details section sits between the plot and the footer band. Its
-- height is FIXED (DET_MAX rows + summary + footnote), so the plot height does
-- not move as characters are added -- a chart that jumps when a toon logs on
-- would be worse than a shorter one.
local DET_ROW_H, DET_MAX = 14, 6
local DET_SUM_H, DET_NOTE_H = 13, 13
local DET_H = DET_MAX * DET_ROW_H + DET_SUM_H + DET_NOTE_H + 4
local PLOT_BOTTOM = FOOT_H + 6 + DET_H + 8   -- from the window bottom
local PLOT_W = W - PLOT_L - PLOT_R   -- 536
local PLOT_H = H - PLOT_TOP - PLOT_BOTTOM
local MIN_BAR_H = 2                  -- the lowest bar is still a visible sliver
local SWATCH = 8                     -- QM-044: the tooltip's colour chip, px
local SLOT_MIN, SLOT_MAX = 6, 16     -- px per bar slot (bar + 1px gap)
local MAX_BARS = math.floor(PLOT_W / SLOT_MIN)
-- QM-048: the gold-target reference line. One dash is 2px on, 3px off (a 5px
-- pitch), so the pool is one texture per pitch across the plot -- created once
-- in BuildPage and only shown/hidden after that. A redraw never creates one.
local DASH_ON, DASH_OFF = 2, 3
local DASH_PITCH = DASH_ON + DASH_OFF
local DASH_COUNT = math.ceil(PLOT_W / DASH_PITCH)
local TARGET_FLIP = 12               -- px: closer than this to an edge, the label flips
-- QM-060: the in-transit cap. Under CAP_MIN_H px an outline is four textures of
-- noise, so the cap becomes one accent wash plus a 1px rule on its top edge.
local CAP_MIN_H = 4
local CAP_FILL_ALPHA = 0.10          -- the outline branch's barely-there fill
local CAP_SOLID_ALPHA = 0.22         -- the sub-4px branch's wash

GoldGraph.DASH_ON, GoldGraph.DASH_OFF = DASH_ON, DASH_OFF
GoldGraph.DASH_PITCH = DASH_PITCH
GoldGraph.DASH_COUNT = DASH_COUNT
GoldGraph.TARGET_FLIP = TARGET_FLIP

GoldGraph.MAX_BARS = MAX_BARS
GoldGraph.PLOT_H = PLOT_H
-- QM-043: the geometry a suite may pin (the footnote clause must not grow it).
GoldGraph.W = W
GoldGraph.PLOT_W = PLOT_W
GoldGraph.FOOT_H = FOOT_H
GoldGraph.DET_H = DET_H
GoldGraph.DET_NOTE_H = DET_NOTE_H
GoldGraph.MIN_BAR_H = MIN_BAR_H
-- QM-060: the cap's geometry, pinned by the suite (both height branches).
GoldGraph.CAP_MIN_H = CAP_MIN_H
GoldGraph.CAP_FILL_ALPHA, GoldGraph.CAP_SOLID_ALPHA = CAP_FILL_ALPHA, CAP_SOLID_ALPHA
GoldGraph.SLOT_MIN, GoldGraph.SLOT_MAX = SLOT_MIN, SLOT_MAX
GoldGraph.CHIP_W, GoldGraph.CHIP_GAP = CHIP_W, CHIP_GAP
GoldGraph.TARGET_W = TARGET_W
GoldGraph.EMPTY_TEXT = "Not enough history yet - one sample every 15 minutes."
GoldGraph.EMPTY_NOTE = "History starts now; nothing earlier can be backfilled."

-- Everything kept between calls lives in one table: chunk locals are upvalues
-- for every function in this file (Lua 5.1 allows 60 per function).
local S = {
    frame = nil, range = "7d", bars = {}, chips = {},
    model = nil, draws = 0,
}

-- --------------------------------------------------------------- pure parts

-- ------------------------------------------------- QM-040: the y-axis (scale)

--- The two modes in reading order and what their chips say. MIN is today's
--- look (the plot starts just under the series minimum); 0 starts at zero.
GoldGraph.AXIS_ORDER = { "min", "zero" }
GoldGraph.AXIS_LABEL = { min = "MIN", zero = "0" }
GoldGraph.AXIS_PAD = 0.02      -- 2% of headroom above the max and under the min
GoldGraph.FLAT_PAD = 10000     -- 1 gold of span when the whole series is zero
-- QM-057: the target switch's key (it is a view switch, not a range: its label
-- is a word, so it lives outside AXIS_LABEL and its own width applies).
GoldGraph.TARGET_LABEL = "TARGET"

--- The saved mode. "zero" only when the save says exactly so; anything else
--- (no key, an older save, a typo) is "min", which is today's look.
function GoldGraph.Axis()
    local cfg = type(ns.db) == "table" and ns.db.goldGraph or nil
    local mode = type(cfg) == "table" and cfg.axis or nil
    if mode == "zero" then return "zero" end
    return "min"
end

--- QM-057: does the scale follow the target? Only an explicit `true` says yes;
--- no key, an older save or a typo is OFF, which is today's behaviour (bars
--- readable, target pinned, and the header says it is off chart).
function GoldGraph.ShowTarget()
    local cfg = type(ns.db) == "table" and ns.db.goldGraph or nil
    return type(cfg) == "table" and cfg.showTargetScale == true or false
end

--- Store the chosen axis and redraw what is on screen. The page is not
--- rebuilt, the range is not touched and a closed window draws nothing (one
--- path: Tabs.Select draws on reveal, exactly like SetRange).
function GoldGraph.SetAxis(mode)
    if mode ~= "zero" and mode ~= "min" then return false end
    if type(ns.db) ~= "table" then return false end
    local cfg = ns.db.goldGraph
    if type(cfg) ~= "table" then cfg = {}; ns.db.goldGraph = cfg end
    cfg.axis = mode
    if S.frame and S.frame:IsShown() then GoldGraph.Draw() end
    return true
end

--- QM-057: store the TARGET switch and redraw in place -- same one path as
--- SetAxis: no rebuild, no range change, nothing drawn while the page is away.
function GoldGraph.SetShowTarget(on)
    if type(ns.db) ~= "table" then return false end
    local cfg = ns.db.goldGraph
    if type(cfg) ~= "table" then cfg = {}; ns.db.goldGraph = cfg end
    cfg.showTargetScale = on and true or false
    if S.frame and S.frame:IsShown() then GoldGraph.Draw() end
    return true
end

--- Floor and ceiling of the y-axis for a series whose lowest and highest
--- values are `lo` / `hi` (copper), in the chosen mode.
---   "min"  floor = lo * 0.98, ceiling = hi * 1.02   (today's look)
---   "zero" floor = 0,         ceiling = hi * 1.02
--- A series with no span (every value equal, or every purse zero) would divide
--- by zero, so the ceiling always ends at least one gold above its floor --
--- in BOTH modes -- and Heights can divide without a second guard.
--- QM-048: `target` (copper, optional) raises the ceiling to max(hi, target)
--- when the chart can show it, so the dotted reference line lands inside the
--- plot. A target more than twice the data maximum is NOT followed (that would
--- flatten the chart): the data ceiling stays and the line is pinned instead.
--- QM-057: `showTarget` (the TARGET switch) overrides that rule and always
--- carries the target: ceiling = max(hi, target) * (1 + AXIS_PAD), so the line
--- is drawn at its true height and the bars are short but proportional. The
--- reader chose it; nothing is clamped and nothing is dropped.
function GoldGraph.Scale(lo, hi, mode, target, showTarget)
    local axis = (mode == "zero") and "zero" or "min"
    lo, hi = tonumber(lo), tonumber(hi)
    if not lo or not hi then return 0, 0, axis end
    if hi < lo then lo, hi = hi, lo end
    local floor = (axis == "zero") and 0 or lo * (1 - GoldGraph.AXIS_PAD)
    local ceiling = hi * (1 + GoldGraph.AXIS_PAD)
    target = tonumber(target) or 0
    if target > 0 then
        if showTarget then
            ceiling = math.max(hi, target) * (1 + GoldGraph.AXIS_PAD)
        elseif not GoldGraph.TargetPinned(target, hi) then
            ceiling = math.max(hi, target)
        end
    end
    if ceiling <= floor then ceiling = floor + GoldGraph.FLAT_PAD end
    return floor, ceiling, axis
end

--- QM-048: is the target so far above the data (more than twice the series
--- maximum) that scaling the axis up to it would flatten the chart? Then the
--- data scale stays and the line is pinned to the plot's top edge.
function GoldGraph.TargetPinned(target, hi)
    target, hi = tonumber(target), tonumber(hi)
    if not target or not hi or target <= 0 then return false end
    return target > 2 * hi
end

--- QM-048: where the target line sits, in px from the plot's bottom, from the
--- SAME floor/ceiling pair the bars are drawn with (no second scale). A pinned
--- target sits on the top edge. nil when there is no usable pair.
function GoldGraph.TargetY(target, floor, ceiling, plotH, minH, pinned)
    plotH = tonumber(plotH) or PLOT_H
    minH = tonumber(minH) or MIN_BAR_H
    if pinned then return plotH end
    target, floor, ceiling = tonumber(target), tonumber(floor), tonumber(ceiling)
    if not target or not floor or not ceiling or ceiling <= floor then return nil end
    local frac = (target - floor) / (ceiling - floor)
    if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
    return minH + frac * (plotH - minH)
end

--- QM-048: the line's label. "target 12g 50s" in scale; a pinned target says
--- it is above the scale instead ("target 900g ↑" -- U+2191 is in EllesmereUI's
--- default UI font, EUI Highway.ttf, verified from its cmap). nil = no line.
function GoldGraph.TargetText(target, pinned)
    target = tonumber(target) or 0
    if target <= 0 then return nil end
    return "target " .. ns.Gold.Coin(target) .. (pinned and " ↑" or "")
end

--- QM-057: the header line that explains a target the scale left behind. It
--- exists in exactly one state -- a target is set, it is above the ceiling (so
--- the TARGET switch is off) -- and says where the line went instead of leaving
--- the reader to wonder. nil in every other state: no target, target in scale,
--- or the switch on.
function GoldGraph.TargetNote(target, pinned)
    target = tonumber(target) or 0
    if target <= 0 or not pinned then return nil end
    return "target " .. ns.Gold.Coin(target) .. " - off chart"
end

--- QM-043: does this bucket stand for a sample at all? A bucket that carries a
--- numeric total (or a per-character breakdown) is a sample -- even when that
--- total is 0, which is "I had nothing", not "nothing was recorded". Anything
--- else is a bucket the data layer could not fill: the chart marks it on the
--- baseline instead of leaving an invisible slot where a bar should be.
function GoldGraph.HasSample(bar)
    if type(bar) ~= "table" then return false end
    if tonumber(bar.total) ~= nil then return true end
    local per = bar.per
    if type(per) == "table" then
        for _, copper in pairs(per) do
            if tonumber(copper) ~= nil then return true end
        end
    end
    return false
end

--- Where one value sits in px above the plot's baseline, from ONE floor/ceiling
--- pair (`minH` is the sliver a value on the floor still gets). Heights uses it
--- for a whole series and QM-060 uses it for the solid part of a bar whose top is
--- money in transit, so the stack and its cap are measured by the same formula.
function GoldGraph.HeightOf(value, floor, ceiling, plotH, minH)
    plotH = tonumber(plotH) or PLOT_H
    minH = tonumber(minH) or MIN_BAR_H
    value, floor, ceiling = tonumber(value), tonumber(floor), tonumber(ceiling)
    if not value or not floor or not ceiling or ceiling <= floor then return minH end
    local frac = (value - floor) / (ceiling - floor)
    if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
    return minH + frac * (plotH - minH)
end

--- Bar heights (px) for `bars` ({ total = copper, ... }) in a plot `plotH`
--- tall. Every bar's bottom sits on the plot's baseline, which IS the axis
--- floor the mode chose; its height is its distance from that floor in the
--- scale (+ minH, the visible sliver a value sitting exactly on the floor
--- still gets). QM-040: one floor/ceiling pair drives every bar, so switching
--- MIN <-> 0 changes the whole plot and nothing else.
--- Returns heights, lo, hi, floor, ceiling, mode.
function GoldGraph.Heights(bars, plotH, minH, mode, target, showTarget)
    local out = {}
    plotH = tonumber(plotH) or PLOT_H
    minH = tonumber(minH) or MIN_BAR_H
    if minH < 0 then minH = 0 end
    if minH > plotH then minH = plotH end
    local lo, hi
    for _, b in ipairs(bars or {}) do
        -- QM-043: a bucket with no sample has no value to scale -- it is
        -- marked on the baseline and must not drag the axis to 0 behind the
        -- reader's back (a hole is not a zero).
        if GoldGraph.HasSample(b) then
            local v = tonumber(b.total) or 0
            if not lo or v < lo then lo = v end
            if not hi or v > hi then hi = v end
        end
    end
    if not lo then return out, 0, 0, 0, 0, "min" end
    local floor, ceiling, axis = GoldGraph.Scale(lo, hi, mode, target, showTarget)
    for i, b in ipairs(bars) do
        if not GoldGraph.HasSample(b) then
            out[i] = 0                -- QM-043: no sample, no bar -- just the tick
        else
            -- one formula for the whole file (QM-060 reuses it for a bar's solid
            -- part, so the stack and its cap can never be measured differently)
            out[i] = GoldGraph.HeightOf(tonumber(b.total) or 0, floor, ceiling, plotH, minH)
        end
    end
    return out, lo, hi, floor, ceiling, axis
end


--- What a bar says when hovered: "2026-11-30 12:05 · 1,234g 56s · 3 characters".
--- Returns that line and (for a bar standing for several samples) a second one.
--- QM-065: a carried bar's second line says so -- "no sample this hour, carried
--- from ..." -- because the stamp above it is the hour the value is CLAIMED for,
--- not the moment it was read. The player asked for the hole filled; the tooltip
--- never pretends the fill is a reading.
function GoldGraph.TipText(bar)
    if type(bar) ~= "table" then return "", nil end
    local chars = tonumber(bar.chars) or 0
    local line = ("%s · %s · %d %s"):format(
        ns.Gold.Stamp(bar.t), ns.Gold.Coin(bar.total), chars,
        chars == 1 and "character" or "characters")
    local samples = tonumber(bar.samples) or tonumber(bar.merged) or 1
    local more
    if bar.carried then
        more = ("no sample this hour - carried from %s"):format(ns.Gold.Stamp(bar.sampleT or bar.t))
    elseif samples > 1 then
        more = ("closing value of %d samples"):format(samples)
    end
    return line, more
end

--- QM-060: the cap's one line -- "in transit · 14g 50s → Amelia Bankerson". The
--- destination is named only when the ledger's open set is exactly this
--- bucket's amount: an older bucket keeps the bare number rather than borrowing
--- today's names. nil when the bucket carries nothing in transit.
function GoldGraph.TransitText(bar)
    if type(bar) ~= "table" then return nil end
    local transit = tonumber(bar.inTransit) or 0
    -- a settled transfer is not in transit any more (see Paint): the tooltip
    -- follows the same clip, so the line never outlives the cap
    local live = 0
    if type(ns.Gold.InTransit) == "function" then
        local okT, v = pcall(ns.Gold.InTransit)
        if okT then live = math.max(0, math.floor(tonumber(v) or 0)) end
    end
    if transit > live then transit = live end
    if transit <= 0 then return nil end
    local names, total
    local transfers = ns.Transfers
    if type(transfers) == "table" and type(transfers.Destinations) == "function" then
        local ok, list, sum = pcall(transfers.Destinations)
        if ok then names, total = list, tonumber(sum) end
    end
    local tail = ""
    if type(names) == "table" and #names > 0 and total == transit then
        tail = " → " .. table.concat(names, ", ")
    end
    return ("in transit · %s%s"):format(ns.Gold.Coin(transit), tail)
end

--- The footer: "min X · max Y · avg Z · N samples".
function GoldGraph.FooterText(stats)
    stats = stats or {}
    local n = tonumber(stats.count) or 0
    local tail = ("%d sample%s"):format(n, n == 1 and "" or "s")
    if n < 2 then return tail end    -- one sample has no min/max/avg worth printing
    return ("min %s · max %s · avg %s · %s"):format(
        ns.Gold.Coin(stats.min), ns.Gold.Coin(stats.max), ns.Gold.Coin(stats.avg), tail)
end

-- --------------------------------------- QM-063: the projection line, in words

--- "over 2d" / "over 7h" for a span of hours -- days once it is worth days.
local function SpanText(hours)
    hours = tonumber(hours) or 0
    if hours >= 48 then
        return ("%dd"):format(math.floor(hours / 24 + 0.5))
    end
    return ("%dh"):format(math.floor(hours + 0.5))
end

--- QM-063: the one line the GOLD page shows under the chart, from what
--- Gold.Projection answered. Returns a string, or nil when there is no target
--- (the caller then hides the string entirely).
---   to 20g: ~8 days  ·  +1g/day  (rough, linear, 3 samples over 2d)
--- The `~` and the word "rough" are the honesty rules: under five samples the
--- answer is an estimate, and the line says so. Days above two days, hours
--- below, and anything past a year is "over a year" -- never "3,400 days".
function GoldGraph.ProjectionText(proj, target)
    target = tonumber(target)
    if not target or target <= 0 then return nil end          -- no target, no line
    if type(proj) ~= "table" then return nil end
    local n = tonumber(proj.samples) or 0
    -- QM-065: the window is mostly bars, but only some of them are readings.
    -- Wherever the line counts samples it says how much it inferred:
    -- "linear, 5 samples (+18 carried)".
    local carried = tonumber(proj.carried) or 0
    local carryText = carried > 0 and (" (+%d carried)"):format(carried) or ""
    local head = ("to %s: "):format(ns.Gold.Coin(target))
    local state = proj.state
    if state == "reached" then return head .. "target reached" end
    if state == "flat" then return head .. "no growth in this range" end
    if state == "falling" then
        local drop = -(tonumber(proj.ratePerDay) or 0)
        if drop < 0 then drop = 0 end
        return head .. ("falling - %s/day"):format(ns.Gold.Coin(drop))
    end
    if state ~= "ready" then
        return head .. (("need more history (%d sample%s%s)"):format(n, n == 1 and "" or "s", carryText))
    end
    local eta = tonumber(proj.etaSeconds) or 0
    local year = tonumber(ns.Gold and ns.Gold.PROJ_YEAR) or (365 * 86400)
    local when, tilde
    if eta >= year then
        -- "over a year" is a bound, not an estimate: no tilde on a bound.
        when, tilde = "over a year", ""
    elseif eta > 2 * 86400 then
        when, tilde = ("%d days"):format(math.floor(eta / 86400 + 0.5)), "~"
    elseif eta < 3600 then
        when, tilde = "under an hour", ""
    else
        when, tilde = ("%d hours"):format(math.floor(eta / 3600 + 0.5)), "~"
    end
    local rate = tonumber(proj.ratePerDay) or 0
    if rate < 0 then rate = 0 end
    local rough = n < 5 and "rough, " or ""
    return (("%s%s%s  ·  +%s/day  (%slinear, %d sample%s%s over %s)"):format(
        head, tilde, when, ns.Gold.Coin(rate), rough,
        n, n == 1 and "" or "s", carryText, SpanText(proj.spanHours)))
end

-- ------------------------------------------------- QM-039: the stacked bars
-- ------------------------------------- QM-058: the accent ramp

--- WCAG relative luminance of a colour ({ r, g, b } in 0..1). The ramp's
--- spacing is stated in this measure, so it is derived here once instead of
--- eyeballed from hex values.
function GoldGraph.RelLum(col)
    local function ch(v)
        v = tonumber(v) or 0
        if v <= 0 then return 0 end
        if v <= 0.04045 then return v / 12.92 end
        return ((v + 0.055) / 1.055) ^ 2.4
    end
    return 0.2126 * ch(col and col[1]) + 0.7152 * ch(col and col[2]) + 0.0722 * ch(col and col[3])
end

--- How much BRIGHTER `b` is than `a`, as a fraction (WCAG's contrast ratio
--- minus 1). QM-058's rule is "12% relative luminance", and this is that
--- number: adjacent ramp steps must answer >= RAMP_MIN_LUM here.
function GoldGraph.RelLumGap(a, b)
    return (GoldGraph.RelLum(b) + 0.05) / (GoldGraph.RelLum(a) + 0.05) - 1
end

--- QM-058 + QM-064: ONE hue, five lightness steps. Step 1 is the accent
--- itself; each step above it mixes the same fraction of the GROUND into every
--- channel, which darkens the colour and leaves the hue where it was (all three
--- channels move the same fraction of their own distance to the ground, so the
--- channel ratios that define the hue barely move: measured under the 6° rule).
--- QM-064 reversed QM-058's direction. QM-058 mixed toward WHITE, which put the
--- palest, almost-white colour on the TALLEST band (the biggest purse) and the
--- accent on the smallest -- the player's "not enough contrast between each
--- stacked bars ... the tallest bar reads as white". Now the biggest holding
--- wears the full accent and the ladder goes quiet toward the top of the stack.
--- The fractions are wider than QM-058's (0, .22, .44, .64, .82) because the
--- requirement went from 12% to 22% relative luminance between neighbours.
GoldGraph.RAMP_STEPS = 5
GoldGraph.RAMP_TINT = { 0.00, 0.22, 0.44, 0.64, 0.82 }
GoldGraph.RAMP_MIN_LUM = 0.22
--- QM-064: the neighbouring steps must stay recognisably ONE hue. Stated in
--- degrees so a test can assert it instead of eyeballing a swatch.
GoldGraph.RAMP_MAX_HUE = 6
--- QM-064: how much white a hovered band takes (a lift, never a wash): the hue
--- survives, the band reads as picked, and the data is still the data.
GoldGraph.HOVER_LIFT = 0.16
--- The "no breakdown known" band (a sample written before QM-039, and a
--- sample whose purses sum to zero): white, NOT a ramp step, so it can never
--- be mistaken for a character's share.
GoldGraph.NEUTRAL_ALPHA = 0.58

--- One step of the skin's white ramp (Skin.TextAlpha), with the fallback the
--- skin itself uses when EllesmereUI is not there. "primary" is the accent's
--- strength: the current character's segment is not a half-lit band.
local function TextAlpha(step)
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.TextAlpha) == "function" then
        local ok, v = pcall(skin.TextAlpha, step)
        if ok and type(v) == "number" then return v end
    end
    if step == "section" then return 0.41 end
    return 1
end

--- The accent as { r, g, b, a } from the live skin, C.accent when the skin (or
--- its reader) is not there. Read at draw time, never cached: QM-035 rewrites
--- the token in place and the next redraw follows.
local function AccentRGB()
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.Accent) == "function" then
        local ok, r, g, b = pcall(skin.Accent)
        if ok and type(r) == "number" and type(g) == "number" and type(b) == "number" then
            return { r, g, b, 1 }
        end
    end
    return C.accent
end

--- QM-058: the live accent token, alpha included. Skin.T.accent is rewritten
--- IN PLACE by Skin.Derive (QM-035), so reading it per draw is what makes a
--- theme change repaint the bars; AccentRGB covers a load with no skin layer.
local function LiveAccent()
    local skin = ns.Skin
    local t = type(skin) == "table" and type(skin.T) == "table" and skin.T.accent
    if type(t) == "table" and type(t[1]) == "number" then
        return { t[1], t[2], t[3], tonumber(t[4]) or 1 }
    end
    return AccentRGB()
end

--- Mix `t` (0..1) of white into a colour, keeping its alpha. One operation of
--- the whole palette: QM-064 uses it for the HOVER LIFT on a band's own colour
--- (and nothing else -- the ramp shades toward the ground, see ShadeCol).
function GoldGraph.TintCol(accent, t)
    accent = type(accent) == "table" and accent or C.accent
    t = tonumber(t) or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local r, g, b = tonumber(accent[1]) or 0, tonumber(accent[2]) or 0, tonumber(accent[3]) or 0
    local a = tonumber(accent[4]) or 1
    return { r + (1 - r) * t, g + (1 - g) * t, b + (1 - b) * t, a }
end

--- QM-064: the surface a band is drawn ON, as { r, g, b, a }: the page ground
--- (Skin.T.bg, rewritten in place by Skin.Derive, so a theme change moves it).
--- Read per draw, never cached -- the ramp's dark end and the separators are
--- both built from it, so they can never drift apart from the page.
function GoldGraph.GroundCol()
    local skin = ns.Skin
    local t = type(skin) == "table" and type(skin.T) == "table" and skin.T.bg
    if type(t) == "table" and type(t[1]) == "number" then
        return { t[1], t[2], t[3], tonumber(t[4]) or 1 }
    end
    return C.bg
end

--- Mix `t` (0..1) of `ground` into a colour, keeping its alpha -- the ramp's
--- one operation (QM-064). Mixing toward the ground DARKENS: the same hue at
--- lower luminance, which is what makes the ladder read as depth instead of
--- as five tints of white.
function GoldGraph.ShadeCol(col, t, ground)
    col = type(col) == "table" and col or C.accent
    ground = type(ground) == "table" and ground or C.bg
    t = tonumber(t) or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local r, g, b = tonumber(col[1]) or 0, tonumber(col[2]) or 0, tonumber(col[3]) or 0
    local a = tonumber(col[4]) or 1
    return {
        r + ((tonumber(ground[1]) or 0) - r) * t,
        g + ((tonumber(ground[2]) or 0) - g) * t,
        b + ((tonumber(ground[3]) or 0) - b) * t,
        a,
    }
end

--- QM-064: the HSL hue of a colour, in DEGREES (0..360). The ramp is stated in
--- this measure ("same hue within 6°"), so it is derived here once instead of
--- being argued about by eye.
function GoldGraph.Hue(col)
    local r = tonumber(col and col[1]) or 0
    local g = tonumber(col and col[2]) or 0
    local b = tonumber(col and col[3]) or 0
    local mx, mn = math.max(r, g, b), math.min(r, g, b)
    local d = mx - mn
    if d <= 0 then return 0 end
    local h
    if mx == r then h = ((g - b) / d) % 6
    elseif mx == g then h = (b - r) / d + 2
    else h = (r - g) / d + 4 end
    return h * 60
end

--- QM-064: the angular distance between two colours' hues, 0..180 degrees.
function GoldGraph.HueGap(a, b)
    local d = math.abs(GoldGraph.Hue(a) - GoldGraph.Hue(b))
    if d > 180 then d = 360 - d end
    return d
end

--- QM-064: the colour a hovered band wears -- its OWN colour lifted 16% toward
--- white. Never a wash to white: the hue (and the reader's ability to tell the
--- bands apart) survives the hover. A legacy neutral band has no hue of its own
--- to keep, so the lift simply brightens it.
function GoldGraph.HoverCol(col)
    return GoldGraph.TintCol(col, GoldGraph.HOVER_LIFT)
end

--- The ramp step a segment at `index` in a stack wears. The stack is purse
--- order, so the mapping really is "position -> shade"; past five characters
--- the ramp starts again ((index - 1) % 5 + 1).
function GoldGraph.RampStep(index)
    local i = math.floor(tonumber(index) or 1)
    if i < 1 then i = 1 end
    return (i - 1) % GoldGraph.RAMP_STEPS + 1
end

--- QM-064: the five colours the ramp wears RIGHT NOW, derived from the live
--- accent AND the live ground on every call -- nothing is cached at build, so
--- Skin:RefreshTheme repaints the bars with no rebuild. Step 1 is the accent
--- untouched (the biggest purse wears the full colour); each step above it is
--- the same hue shaded toward the ground.
function GoldGraph.SegRamp()
    local accent = LiveAccent()
    local ground = GoldGraph.GroundCol()
    local out = {}
    for i = 1, GoldGraph.RAMP_STEPS do
        out[i] = GoldGraph.ShadeCol(accent, GoldGraph.RAMP_TINT[i] or 0, ground)
    end
    return out
end

--- Colour and alpha of the segment at `index` (1 = the largest purse, on the
--- baseline) and of the tooltip chip that names it. `index` is the segment's
--- POSITION in its stack, never a per-character slot: the shade says how big
--- this purse is in THIS sample, which is exactly what the stack shows.
---   index == nil -> a sample written before QM-039 (no breakdown): one
---                   neutral white band, not a ramp step.
--- A toon whose last-seen epoch is older than the chart window (`span`; false
--- for "all") draws at HALF its alpha: the band is still there, it is just
--- cold. Returns col, alpha.
function GoldGraph.SegColor(index, seenAt, now, span)
    if index == nil then return C.text, GoldGraph.NEUTRAL_ALPHA end
    local col = GoldGraph.SegRamp()[GoldGraph.RampStep(index)]
    local alpha = type(col[4]) == "number" and col[4] or 1
    if span and seenAt and now and (now - seenAt) > span then alpha = alpha / 2 end
    return col, alpha
end


--- One bar's stack: one segment per character, bottom-up, ordered by PURSE --
--- the biggest on the baseline and the smallest on top (QM-044; equal purses
--- keep the alphabetical order, so a redraw never swaps two equals). That is
--- a per-bar order: the same toon sits wherever its purse puts it in each bar.
--- Heights are proportional to that toon's copper and sum EXACTLY to `barH`
--- (each height is a difference of cumulative fractions, so no rounding is
--- left over).
--- A sample with no `per` (written before QM-039) is one neutral band.
--- Returns a list of { name, copper, y, h }; `y` is the offset from the bar
--- bottom and a zero-copper toon's `h` is 0 (it gets no visible band).
function GoldGraph.Stack(bar, barH)
    barH = tonumber(barH) or 0
    if barH < 0 then barH = 0 end
    local per = type(bar) == "table" and bar.per or nil
    local names = {}
    if type(per) == "table" then
        for name, copper in pairs(per) do
            if type(name) == "string" and name ~= "" and tonumber(copper) then
                names[#names + 1] = name
            end
        end
    end
    if #names == 0 then
        local total = type(bar) == "table" and tonumber(bar.total) or 0
        return { { name = nil, legacy = true, copper = total or 0, y = 0, h = barH } }
    end
    -- QM-044: richest first -- segment 1 sits on the baseline and the smallest
    -- purse rides on top of the stack. Value only; ties alphabetical.
    table.sort(names, function(a, b)
        local ca, cb = tonumber(per[a]) or 0, tonumber(per[b]) or 0
        if ca == cb then
            local la, lb = a:lower(), b:lower()
            if la == lb then return a < b end
            return la < lb
        end
        return ca > cb
    end)
    local total = 0
    for _, name in ipairs(names) do total = total + (tonumber(per[name]) or 0) end
    if total <= 0 then
        -- QM-043: a sample whose purses sum to zero is still a SAMPLE. It keeps
        -- the MIN_BAR_H sliver as ONE neutral band: a 2px bar cut into one band
        -- per toon is sub-pixel mush and reads as no bar at all -- "I had
        -- nothing" must not look like "nothing was recorded".
        return { { name = nil, neutral = true, copper = 0, y = 0, h = barH } }
    end
    local out, cum, prev = {}, 0, 0
    for _, name in ipairs(names) do
        local copper = tonumber(per[name]) or 0
        cum = cum + copper
        local top = barH * (cum / total)
        local h = top - prev
        if h < 0 then h = 0 end
        out[#out + 1] = { name = name, copper = copper, y = prev, h = h }
        prev = top
    end
    return out
end

--- The rows a bar's tooltip lists: one per character of THAT sample, richest
--- first, each carrying the colour `SegColor` gives its own segment (the same
--- position -> ramp step the bar drew, so a chip can never name a colour the
--- bar does not wear), its copper and its share OF THE SAMPLE. `you` flags the
--- logged-in character.
--- QM-064: this is the BASE colour -- the one the band wears unhovered. A chip
--- that went white while its band stayed coloured was half the player's hover
--- bug, so the hover lift lives in OnEnter and never reaches this function.
--- A sample with no breakdown (history before QM-039) has no rows.
function GoldGraph.TipRows(bar, model)
    model = type(model) == "table" and model or {}
    local per = type(bar) == "table" and bar.per or nil
    if type(per) ~= "table" then return {} end
    local me = (ns.PlayerName and ns.PlayerName()) or ""
    local at = type(model.at) == "table" and model.at or {}
    local rows, total = {}, 0
    for name, copper in pairs(per) do
        local v = tonumber(copper)
        if type(name) == "string" and name ~= "" and v then
            rows[#rows + 1] = { name = name, copper = v }
            total = total + v
        end
    end
    table.sort(rows, function(a, b)
        if a.copper == b.copper then return a.name < b.name end
        return a.copper > b.copper
    end)
    for i, row in ipairs(rows) do
        row.share = total > 0 and (row.copper / total * 100) or 0
        row.you = type(me) == "string" and me ~= "" and ns.SameToon(row.name, me) or false
        -- QM-058: the colour is the row's POSITION, which is the segment's
        -- position -- a re-sort moves both together.
        row.col, row.alpha = GoldGraph.SegColor(i, at[row.name], model.now, model.span)
    end
    return rows
end

--- The details section's rows: one per character of the CURRENT Syndicator
--- snapshot. Richest first, with the share of the account and where that
--- number came from (`live` = this character's own purse, read with
--- GetMoney(); otherwise Syndicator's record). QM-050: nothing but characters
--- -- the account total is exactly the sum of these rows.
--- Returns rows ({ name, copper, share, live }), the account total.
function GoldGraph.DetailRows(model)
    model = type(model) == "table" and model or {}
    local snap = type(model.snapshot) == "table" and model.snapshot or {}
    local list, total = {}, 0
    for _, row in ipairs(type(snap.rows) == "table" and snap.rows or {}) do
        local copper = tonumber(row.copper)
        if type(row.name) == "string" and row.name ~= "" and copper then
            list[#list + 1] = { name = row.name, copper = copper, live = row.live and true or false }
            total = total + copper
        end
    end
    table.sort(list, function(a, b)
        if a.copper == b.copper then
            local la, lb = a.name:lower(), b.name:lower()
            if la == lb then return a.name < b.name end
            return la < lb
        end
        return a.copper > b.copper
    end)
    for i, entry in ipairs(list) do
        list[i] = {
            name = entry.name, copper = entry.copper, live = entry.live,
            share = total > 0 and (entry.copper / total * 100) or 0,
        }
    end
    return list, total
end

--- The details summary line: "account 1,734g 56s · 30 samples · 7d · as of
--- Syndicator". The provenance is part of the line on purpose (QM-046): the
--- reader never has to guess whose numbers these are.
function GoldGraph.SummaryText(model, total)
    model = model or {}
    local n = tonumber(type(model.stats) == "table" and model.stats.count) or 0
    -- QM-060: the account number is the purses PLUS the money in transit, and
    -- the addition is spelled out instead of folded in -- the rows above stay
    -- each character's own purse, so the difference has to be readable.
    local transit = tonumber(model.inTransit) or 0
    local money = ns.Gold.Coin((tonumber(total) or 0) + transit)
    if transit > 0 then
        money = ("%s (incl. %s in transit)"):format(money, ns.Gold.Coin(transit))
    end
    return ("account %s · %d sample%s · %s · as of Syndicator"):format(
        money, n, n == 1 and "" or "s", tostring(model.range or "all"))
end

-- QM-046: the footnote says what is now true. There is no "last-known" age any
-- more (Syndicator's character record carries no per-money timestamp, and an
-- age QM made up would be a lie). QM-050: the account is the characters, so the
-- footnote names characters and nothing else.
GoldGraph.NOTE = "figures from Syndicator; one row per character, summed."
-- QM-043: the legend has to say what the baseline tick means, or the reader
-- reads a gap as broken spacing all over again. One short clause, same .41
-- step, same 13px note row -- the footnote never grows.
GoldGraph.GAP_NOTE = "· a dash marks a period with no sample."
GoldGraph.FULL_NOTE = GoldGraph.NOTE .. " " .. GoldGraph.GAP_NOTE
GoldGraph.WINDOW_TITLE = "by character"
GoldGraph.DET_MAX = DET_MAX
-- QM-046: no source, no numbers. The one state where the page refuses to draw
-- anything at all rather than show a QM-side guess.
GoldGraph.NO_SYND_TEXT = "gold needs Syndicator"
GoldGraph.NO_SYND_NOTE = "install and enable Syndicator - Facteur keeps no gold of its own."
GoldGraph.NO_SOURCE_FOOTER = "no source"

--- Everything one draw needs, from the saved history for the series and from
--- Syndicator for the account as it stands now. Never throws on an empty model.
function GoldGraph.Model(range, now)
    now = tonumber(now) or ((type(time) == "function") and time() or 0)
    local rows, stats = ns.Gold.History(range, now)
    -- QM-065: the plot draws the HOURLY GRID, not the sampled rows. A bucket
    -- with a reading answers it; a bucket with nothing after the first reading
    -- carries the last known total (Gold.Series), so a logged-off week is drawn
    -- as the bars it was instead of as one bar-step of nothing. Before the
    -- first reading a bucket has no total at all -- that is the no-sample dash,
    -- not a carried zero.
    local series = {}
    local buildSeries = type(ns.Gold.SeriesDrawn) == "function" and ns.Gold.SeriesDrawn
        or (type(ns.Gold.Series) == "function" and ns.Gold.Series or nil)
    if buildSeries then
        local okS, got = pcall(buildSeries, range, now)
        if okS and type(got) == "table" then series = got end
    end
    if #series == 0 then series = rows end   -- no Gold.Series: the sampled rows
    local carried = 0
    for _, p in ipairs(series) do if p.carried then carried = carried + 1 end end
    local bars = ns.Gold.Bucket(series, MAX_BARS)
    local axis = GoldGraph.Axis()
    -- QM-057: the TARGET switch, read from the same per-character db every
    -- draw (no cached copy), so a range click, a theme refresh or a reopen all
    -- see the same choice.
    local showScale = GoldGraph.ShowTarget()
    -- QM-048: the saved target (0 = off). It goes into the SAME Scale the bars
    -- use, so the line and the bars can never disagree about where a value is.
    local target = 0
    if type(ns.Gold.Target) == "function" then
        local okT, v = pcall(ns.Gold.Target)
        if okT and tonumber(v) then target = math.max(0, math.floor(tonumber(v))) end
    end
    local heights, lo, hi, floor, ceiling = GoldGraph.Heights(bars, PLOT_H, MIN_BAR_H, axis, target, showScale)
    -- QM-057: the switch decides which rule runs. With it on, the ceiling
    -- already carries the target, so nothing is pinned: the line is at its true
    -- height. With it off, a target past 2x the data stays pinned AND the header
    -- says "off chart" (TargetNote) -- the two answers to the same question.
    local pinned = false
    if target > 0 and not showScale then pinned = GoldGraph.TargetPinned(target, hi) end
    local targetY
    if target > 0 then
        targetY = GoldGraph.TargetY(target, floor, ceiling, PLOT_H, MIN_BAR_H, pinned)
    end
    -- QM-046: the live account, from the one read path (Gold.Snapshot). The
    -- details rows, the colour slots and the title band all come from it; a
    -- draw never falls back to a number QM remembered.
    local snap = { ok = false, source = "off", rows = {}, per = {}, total = 0, chars = 0 }
    if type(ns.Gold.Snapshot) == "function" then
        local ok, got = pcall(ns.Gold.Snapshot)
        if ok and type(got) == "table" then snap = got end
    end
    -- QM-058: no alphabetical slot map any more. A segment's colour is its
    -- POSITION in the stack (purse order), resolved per draw by SegColor from
    -- the live accent -- so a theme change repaints without a rebuild and the
    -- chart never keeps a stale palette.
    -- QM-060: money the account has mailed to itself and not collected. The
    -- header number and the details summary carry it; the per-character rows do
    -- not (each purse is still exactly what the source says).
    local inTransit = 0
    if type(ns.Gold.InTransit) == "function" then
        local okT, v = pcall(ns.Gold.InTransit)
        if okT then inTransit = math.max(0, math.floor(tonumber(v) or 0)) end
    end
    -- QM-063: the time-to-target projection, computed from THIS range's series
    -- on every draw -- a range click, a new sample or a re-scale all come down
    -- to Paint, so nothing here is ever carried across ranges.
    local proj = nil
    if type(ns.Gold.Projection) == "function" then
        local okP, got = pcall(ns.Gold.Projection, range, now)
        if okP and type(got) == "table" then proj = got end
    end
    return {
        range = range, rows = rows, stats = stats, bars = bars, heights = heights,
        -- QM-065: the drawn grid and how much of it is inference (the same
        -- numbers Gold.SeriesInfo answers, so /fac debug and this page agree).
        series = series, carried = carried, points = #series,
        lo = lo, hi = hi, floor = floor, ceiling = ceiling, axis = axis,
        -- QM-048: the reference line (nil = the feature is off)
        target = target > 0 and target or nil,
        targetPinned = pinned, targetY = targetY,
        -- QM-063: the projection, or nil when the module is not loaded
        projection = proj,
        -- QM-057: the switch in force and whether the line it explains is off
        -- the chart (the header note's one condition).
        showTarget = (showScale and target > 0) or false,
        targetOffChart = pinned,
        empty = stats.count < 2,
        now = now, span = ns.Gold.RANGES[range], at = {},
        -- QM-060: `total` is the account as a reader understands it (purses plus
        -- transit); `known` is the purses alone, exactly what Gold.Snapshot said.
        snapshot = snap, off = not snap.ok,
        known = tonumber(snap.total) or 0,
        inTransit = inTransit,
        total = (tonumber(snap.total) or 0) + inTransit,
    }
end

-- ----------------------------------------------------------------- drawing

local function Solid(parent, layer, sub, col, alpha)
    -- The 4th CreateTexture argument is a draw sublevel, hard-capped to [-8, 7]
    -- on Forever: past it the whole Build aborts silently. Clamp it here.
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil,
        math.max(-8, math.min(7, sub or 0)))
    t:SetTexture(WHITE8X8)
    ns.PaintTex(t, col, alpha)
    return t
end

--- A UI/Skin.lua drawing call, or nothing when the skin layer is absent: the
--- window still works, just plainer.
local function Skin(name, ...)
    local layer = ns.Skin
    if type(layer) == "table" and type(layer[name]) == "function" then
        return layer[name](...)
    end
end

local function Tint(fs, col)
    ns.PaintText(fs, col)
end

--- QM-063: every string on this page states its size in PHYSICAL pixels, the
--- way the window and the SETTINGS / VENDOR pages already do. A Blizzard
--- template size is what the player saw clipped: GameFontNormalSmall is 10 UI
--- px and GameFontNormal 12, so at his uiScale 0.64 (3840x1600) they rasterise
--- at 6.4 and 7.68 DEVICE px -- fractional, and the client snaps the glyph quad
--- and drops the bottom row. The role table is Skin.PX (title 10 / header 9 /
--- body 8 / meta 7); Skin.TextPx divides by the live scale and re-applies every
--- recorded size on UI_SCALE_CHANGED. Degrades to the plain template string
--- without UI/Skin.lua -- tabs [10] pins that the window still builds with the
--- skin out of the picture.
local function PxFor(role)
    local skin = ns.Skin
    local px = type(skin) == "table" and type(skin.PX) == "table" and tonumber(skin.PX[role or "body"])
    return px or 8
end

local function FS(parent, template, role)
    local fs = ns.FontString(parent, nil, "OVERLAY", template)
    local skin = ns.Skin
    if fs and type(skin) == "table" and type(skin.TextPx) == "function" then
        skin.TextPx(fs, PxFor(role))
    end
    return fs
end

--- QM-063: the box a label that owns one must reserve, in UI units, for the
--- physical size it states: the line box the client computes from
--- ceil(PhysPx(px)) PLUS the OUTLINE pixels EUI's face draws above and below it
--- -- and the outline again, because a box that ends exactly where the ink ends
--- still gives the bottom row away (ctafit states it as `ink <= box - 2`, and a
--- box that clears it is line + 4 on an outlined face). Skin.TextBox is the
--- line + outline half, in one place. The old literal 12 here was the QM-042
--- clip pattern in reverse at uiScale 0.5, where a 7 px string is a 14-unit
--- line box. No skin -> the plain 12 the page always used.
local function Box(fs, role)
    if type(fs) ~= "table" or type(fs.SetHeight) ~= "function" then return fs end
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.PhysPx) == "function" then
        local line = math.ceil(skin.PhysPx(PxFor(role)))
        local outlined = type(skin.Outlined) == "function" and skin.Outlined(fs)
        local need = line + (outlined and 4 or 2)
        if type(skin.TextBox) == "function" then
            need = math.max(need, skin.TextBox(fs, PxFor(role)))
        end
        fs:SetHeight(need)
    else
        fs:SetHeight(12)
    end
    return fs
end

local function InCombat()
    local fn = rawget(_G, "InCombatLockdown")
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn)
    return ok and v and true or false
end

--- QM-044: hide every tooltip chip. Called before a bar builds its list and
--- when the mouse leaves it, so a fast sweep across bars never leaves a chip
--- from the previous sample hanging under the new lines.
local function TipHide()
    local pool = S.swatch
    if type(pool) ~= "table" then return end
    -- pairs, not ipairs: the pool is keyed by TOOLTIP LINE NUMBER, so slot 1 is
    -- usually empty and ipairs would stop before it saw a single chip.
    for _, tex in pairs(pool) do tex:Hide() end
end

--- QM-044: the colour chip beside tooltip line `i`. A real texture on the
--- GameTooltip frame -- the tooltip hides its children with itself, so a chip
--- cannot outlive the tip -- anchored LEFT of that line's own FontString, so a
--- re-fonted or wrapped line keeps its chip beside its text. The line comes
--- from the client's own naming, _G["GameTooltipTextLeft"..i], which is how
--- EllesmereUI's tooltip skin reads lines on 16001
--- (EUI_BlizzardSkin_TooltipSkin.lua:705, over :NumLines()). If the line is
--- missing, or its text is not the text this call just added, NO chip is drawn
--- (the list still names every toon) and Info().tipSwatch says which path ran.
local function TipSwatch(i, text, col, alpha)
    local pool = S.swatch
    if not pool then pool = {}; S.swatch = pool end
    local tex = pool[i]
    if not tex then
        tex = GameTooltip:CreateTexture(nil, "ARTWORK")
        tex:SetTexture(WHITE8X8)
        pool[i] = tex
    end
    local fs = _G["GameTooltipTextLeft" .. tostring(i)]
    local ok, got = false, nil
    if type(fs) == "table" and type(fs.GetText) == "function" then
        ok, got = pcall(fs.GetText, fs)
    end
    if not ok or got ~= text then
        S.tipSwatch = "no line"
        tex:Hide()
        return nil
    end
    tex:ClearAllPoints()
    tex:SetPoint("LEFT", fs, "LEFT", 0, 0)
    tex:SetSize(SWATCH, SWATCH)
    ns.PaintTex(tex, col, alpha)
    tex:Show()
    S.tipSwatch = "line"
    return tex
end

--- QM-064: the 1px accent outline a hovered bar wears, so the hover target is
--- unmistakable WITHOUT recolouring its data. One frame per bar (made once,
--- reused), its four edges the file's existing border idiom, and it never takes
--- the mouse (a frame is not mouse-enabled by default), so the bar's own hit
--- area still owns the slot.
local function HoverBox(b)
    local box = b.hoverBox
    if box then return box end
    local frame = CreateFrame("Frame", nil, b.hit)
    box = { frame = frame, edges = Skin("Border", frame, C.accent, 1) }
    if type(box.edges) ~= "table" then box.edges = {} end
    frame:Hide()
    b.hoverBox = box
    return box
end

--- The hit frame for bar slot `i` (made once, reused) plus its segment pool.
--- QM-039: a bar is a STACK -- one texture per character -- so the pool grows
--- as new toons appear and shrinks by hiding, never by destroying.
--- QM-058: the frame is NAMED ("FacteurGoldBar<i>") so the theme audit
--- (tools/harness/euitheme.lua [2]) can name the accent-painted baseline band
--- instead of calling it a stray; `hair` is the 1px separator pool.
local function BarAt(i)
    local b = S.bars[i]
    if b then return b end
    local hit = CreateFrame("Frame", "FacteurGoldBar" .. i, S.plot)
    hit:EnableMouse(true)
    b = { hit = hit, segs = {}, paint = {}, hair = {} }
    hit:SetScript("OnEnter", function(self)
        -- QM-043: a no-sample bucket is a tick, not a sample -- there is no time
        -- to stamp and no breakdown to list, so it says nothing.
        local bar = self.__bar
        if type(bar) ~= "table" or bar.gap then return end
        -- QM-064: a hovered band KEEPS ITS OWN COLOUR -- lifted 16% toward
        -- white, never repainted white. QM-058 washed the whole stack to white
        -- ("on hover, they all become white"), which threw the one thing the
        -- stack exists to show -- the difference between the bands -- away
        -- exactly while the player was looking at it.
        for _, seg in ipairs(self.__segs or {}) do
            if seg.shown then ns.PaintTex(seg.tex, GoldGraph.HoverCol(seg.col), seg.alpha) end
        end
        -- ...and the bar wears a 1px accent outline, so the hover TARGET is
        -- unmistakable without touching the data's colours.
        local top = tonumber(self.__barTop) or 0
        if top > 0 then
            local box = HoverBox(b)
            if box.frame then
                local accent = LiveAccent()
                box.frame:ClearAllPoints()
                box.frame:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", 0, 0)
                box.frame:SetSize(math.max(1, (tonumber(self.__slot) or 1) - 1), top)
                for _, edge in ipairs(box.edges) do
                    ns.PaintTex(edge, accent, 1)
                    edge:Show()
                end
                box.frame:Show()
            end
        end
        local line, more = GoldGraph.TipText(self.__bar)
        if line == "" then return end
        TipHide()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(line, 1, 1, 1)
        -- QM-044: the index of the line just added comes from the client's own
        -- counter (NumLines is real on 16001 -- CampingKit/Camping.lua:594); a
        -- client without it falls back to 1, which is where SetOwner leaves us.
        local n = 1
        if type(GameTooltip.NumLines) == "function" then
            local okCount, count = pcall(GameTooltip.NumLines, GameTooltip)
            if okCount and tonumber(count) then n = tonumber(count) end
        end
        if more then
            GameTooltip:AddLine(more, 0.6, 0.6, 0.65)
            n = n + 1
        end
        -- QM-060: the cap explains itself on the same hover, with NO swatch: it
        -- is money on its way, not a character with a share.
        local transitLine = GoldGraph.TransitText(self.__bar)
        if transitLine then
            GameTooltip:AddLine(transitLine, 1, 1, 1)
            n = n + 1
        end
        -- QM-044: one line per character OF THIS SAMPLE -- chip, name, gold,
        -- share -- the chip painted from the SAME answer the segment got (a
        -- toon last seen outside the window is as cold in the tip as in the
        -- bar). A zero-copper toon is listed too: it owns a colour, not a band.
        for _, row in ipairs(GoldGraph.TipRows(self.__bar, S.model)) do
            local label = row.you and (row.name .. " (you)") or row.name
            local text = ("    %s   %s   %s"):format(label, ns.Gold.Coin(row.copper),
                ("%.1f%%"):format(row.share))
            GameTooltip:AddLine(text, 1, 1, 1)
            n = n + 1
            TipSwatch(n, text, row.col, row.alpha)
        end
        GameTooltip:Show()
    end)
    hit:SetScript("OnLeave", function(self)
        for _, seg in ipairs(self.__segs or {}) do
            if seg.shown then ns.PaintTex(seg.tex, seg.col, seg.alpha) end
        end
        -- QM-064: the outline is a hover state, not part of the data -- it goes
        -- away with the hover.
        local box = b.hoverBox
        if box and box.frame then box.frame:Hide() end
        TipHide()
        GameTooltip:Hide()
    end)
    S.bars[i] = b
    return b
end

--- Segment `k` of a bar: one flat WHITE8X8 rectangle, created on demand.
local function SegAt(b, k)
    local tex = b.segs[k]
    if tex then return tex end
    tex = Solid(b.hit, "ARTWORK", 0, C.text)
    b.segs[k] = tex
    return tex
end

--- QM-060: the in-transit cap's own frame inside bar `b`, made once and reused.
--- A frame rather than a loose pile of textures because the outline is the
--- file's existing border idiom -- Skin("Border", cap, ...), the same helper the
--- axis chips use -- and that helper hangs four 1px edges on a target. It never
--- takes the mouse (no EnableMouse), so a bar's own hover still owns the slot.
local function CapAt(b)
    local cap = b.cap
    if cap then return cap end
    local frame = CreateFrame("Frame", nil, b.hit)
    cap = {
        frame = frame,
        fill = Solid(frame, "ARTWORK", 0, C.accent),
        rule = Solid(frame, "OVERLAY", 1, C.accent),
    }
    cap.edges = Skin("Border", frame, C.accent, 1)
    if type(cap.edges) ~= "table" then cap.edges = nil end
    b.cap = cap
    return cap
end

local function HideCap(b)
    local cap = b.cap
    if cap and cap.frame then cap.frame:Hide() end
end

--- Draw the cap over bar `b` from `y` (the top of the solid stack) `height` px
--- tall, in the live accent (SegRamp()[1] IS the accent, at its own alpha).
--- Two shapes, one meaning:
---   height >= CAP_MIN_H  a hollow box: accent wash at .10 + the 1px outline
---   height <  CAP_MIN_H  four edges at 1px are noise, so: accent wash at .22
---                        and a single 1px accent rule along the top edge.
--- Returns true when something was drawn.
local function DrawCap(b, y, height, slot)
    if not b or not (height and height > 0) then return false end
    local cap = CapAt(b)
    local frame = cap.frame
    frame:ClearAllPoints()
    frame:SetPoint("BOTTOMLEFT", b.hit, "BOTTOMLEFT", 0, y)
    frame:SetSize(math.max(1, slot - 1), height)
    local accent = GoldGraph.SegRamp()[1]
    local solid = height < CAP_MIN_H
    ns.PaintTex(cap.fill, accent, solid and CAP_SOLID_ALPHA or CAP_FILL_ALPHA)
    if solid then
        if cap.edges then
            for _, edge in ipairs(cap.edges) do edge:Hide() end
        end
        cap.rule:ClearAllPoints()
        cap.rule:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
        cap.rule:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
        cap.rule:SetHeight(1)
        ns.PaintTex(cap.rule, accent, accent[4] or 1)
        cap.rule:Show()
    else
        cap.rule:Hide()
        if cap.edges then
            for _, edge in ipairs(cap.edges) do
                ns.PaintTex(edge, accent, accent[4] or 1)
                edge:Show()
            end
        end
    end
    frame:Show()
    return true
end
GoldGraph.DrawCap = DrawCap

--- QM-039: the details section -- one row per character (swatch · name · gold ·
--- share of the account · provenance), then the summary line and the footnote.
--- Reads the SAME model the bars do, so the swatch and the band are one colour.
--- QM-046: with no source (Syndicator absent) the section draws NO numbers at
--- all -- the page's own message is the whole state.
local function DrawDetails(model)
    local det = S.det
    if not det then return end
    if model.off then
        S.detSummary:Hide()
        S.detNote:Hide()
        for i = 1, DET_MAX do
            local r = S.detRows[i]
            if not r then break end
            r.swatch:Hide()
            r.name:Hide() ; r.gold:Hide() ; r.share:Hide() ; r.seen:Hide()
        end
        return
    end
    local rows, total = GoldGraph.DetailRows(model)
    S.detSummary:SetText(GoldGraph.SummaryText(model, total))
    S.detSummary:Show()
    S.detNote:Show()
    local shown, overflow = #rows, 0
    if shown > DET_MAX then
        -- the last row becomes "+N more toon(s)": the section never grows
        shown, overflow = DET_MAX - 1, #rows - (DET_MAX - 1)
    end
    for i = 1, DET_MAX do
        local r = S.detRows[i]
        if not r then break end
        if i <= shown then
            local row = rows[i]
            -- QM-058: the swatch answers the row's POSITION in the ranking,
            -- the same rule the bar segments and their chips follow.
            local col, alpha = GoldGraph.SegColor(i, nil, model.now, model.span)
            ns.PaintTex(r.swatch, col, alpha)
            r.swatch:Show()
            r.name:SetText(row.name)
            r.name:Show()
            r.gold:SetText(ns.Gold.Coin(row.copper))
            r.gold:Show()
            r.share:SetText(("%.1f%%"):format(row.share))
            r.share:Show()
            -- QM-046: where the number came from, never how old it is (the
            -- Syndicator record carries no per-money timestamp).
            r.seen:SetText(row.live and "live" or "syndicator")
            r.seen:Show()
        elseif overflow > 0 and i == shown + 1 then
            r.swatch:Hide()
            r.name:SetText(("+%d more toon%s"):format(overflow, overflow == 1 and "" or "s"))
            r.name:Show()
            r.gold:SetText("") ; r.gold:Show()
            r.share:SetText("") ; r.share:Show()
            r.seen:SetText("") ; r.seen:Show()
        else
            r.swatch:Hide()
            r.name:Hide() ; r.gold:Hide() ; r.share:Hide() ; r.seen:Hide()
        end
    end
end
GoldGraph.DrawDetails = DrawDetails

--- QM-048: the target line. A 1px dotted rule across the plot at the target's
--- own y (the SAME floor/ceiling pair the bars were measured with), plus a
--- right-aligned label in the dim text step. The dashes are the pool BuildPage
--- made; a redraw only moves/shows/hides them -- it never creates a texture.
--- Nothing draws with no target, no history, or no source: the line is a
--- reference mark, never a claim of data.
local function DrawTarget(model)
    local pool = S.dashes
    if type(pool) == "table" then
        for i = 1, #pool do pool[i]:Hide() end
    end
    S.dashShown = 0
    if S.targetFS then S.targetFS:Hide() end
    if type(model) ~= "table" or model.off or model.empty then return end
    local target = tonumber(model.target)
    local y = tonumber(model.targetY)
    if not target or target <= 0 or not y then return end
    if y < 0 then y = 0 elseif y > PLOT_H then y = PLOT_H end
    -- a 1px rule on the plot's own top edge stays INSIDE it: one pixel down
    local base = (y >= PLOT_H) and (PLOT_H - 1) or y
    local alpha = TextAlpha("dim")
    local n = type(pool) == "table" and #pool or 0
    for i = 1, n do
        local x = (i - 1) * DASH_PITCH
        local w = DASH_ON
        if x + w > PLOT_W then w = PLOT_W - x end
        local tex = pool[i]
        if w > 0 then
            tex:ClearAllPoints()
            tex:SetPoint("BOTTOMLEFT", S.plot, "BOTTOMLEFT", x, base)
            tex:SetSize(w, 1)
            ns.PaintTex(tex, C.textDim, alpha)
            tex:Show()
            S.dashShown = S.dashShown + 1
        end
    end
    local fs = S.targetFS
    if not fs then return end
    fs:SetText(GoldGraph.TargetText(target, model.targetPinned))
    fs:ClearAllPoints()
    if y > PLOT_H - TARGET_FLIP then
        -- near the top (or pinned there): the label hangs UNDER the line, so it
        -- never sits on the ceiling label or runs off the plot
        fs:SetPoint("TOPRIGHT", S.plot, "BOTTOMRIGHT", -6, math.floor(y) - 3)
    else
        -- over the line normally, and at the bottom where a label under it
        -- would collide with the baseline/floor text
        fs:SetPoint("BOTTOMRIGHT", S.plot, "BOTTOMRIGHT", -6, math.floor(y) + 3)
    end
    fs:Show()
end
GoldGraph.DrawTarget = DrawTarget

--- QM-063: the projection line, in the footer band. It is rebuilt from the
--- model on every draw -- the model carries the projection THIS range just
--- answered -- so a range click, a new sample, a UI-scale change or a theme
--- refresh can never show a stale ETA. No target and no source both hide it.
local function DrawProjection(model)
    local fs = S.projFS
    if not fs then return end
    local text
    if type(model) == "table" and not model.off then
        text = GoldGraph.ProjectionText(model.projection, model.target)
    end
    if type(text) == "string" and text ~= "" then
        fs:SetText(text)
        fs:Show()
    else
        fs:Hide()
    end
end
GoldGraph.DrawProjection = DrawProjection

--- Lay `model` out on the plot. Never throws on an empty model.
local function Paint(model)
    local f = S.frame
    if not f then return end
    local bars = model.bars
    local n = #bars
    S.draws = S.draws + 1
    S.caps = 0
    S.model = model

    -- QM-048: the reference line draws before the branches below, so the empty,
    -- no-source and no-target states all take the same "hidden" path.
    DrawTarget(model)
    -- QM-063: and the projection line beside the sample stats, from the same
    -- model -- one draw path for the chart and its footnote.
    DrawProjection(model)

    -- QM-046: the band carries Syndicator's live account total. With no source
    -- it carries no number at all -- a 0 would read as an empty account, which
    -- is exactly the kind of QM-side guess this card deleted.
    S.current:SetText(model.off and "-" or ns.Gold.Coin(model.total or 0))
    S.footer:SetText(model.off and GoldGraph.NO_SOURCE_FOOTER or GoldGraph.FooterText(model.stats))

    for _, key in ipairs(ns.Gold.RANGE_ORDER) do
        local chip = S.chips[key]
        if chip then
            Skin("ChipActive", chip, key == model.range)
            Tint(chip.label, key == model.range and C.text or C.textMuted)
        end
    end
    -- QM-040: the y-axis switch wears the same chip language as the range
    -- chips (the accent outline marks the mode in force), never the primary
    -- action's accent fill: it is a view switch, not a CTA.
    for _, mode in ipairs(GoldGraph.AXIS_ORDER) do
        local chip = S.chips[GoldGraph.AXIS_LABEL[mode]]
        if chip then
            Skin("ChipActive", chip, mode == model.axis)
            Tint(chip.label, mode == model.axis and C.text or C.textMuted)
        end
    end
    -- QM-057: the TARGET switch. It is shown only when there is something to
    -- scale TO and a chart to scale (a target and a drawn plot): with no target
    -- it would be a switch that appears to act and does not, and over the empty
    -- or no-source message it would act on nothing.
    local targetChip = S.targetChip
    local chartable = (not model.off) and (not model.empty) and tonumber(model.target) ~= nil
    if targetChip then
        targetChip:SetShown(chartable and true or false)
        if chartable then
            Skin("ChipActive", targetChip, model.showTarget == true)
            Tint(targetChip.label, model.showTarget and C.text or C.textMuted)
        end
    end
    -- QM-057: and the header says where a target the scale left behind went.
    local note = S.targetNote
    if note then
        local text = chartable and GoldGraph.TargetNote(model.target, model.targetOffChart) or nil
        if text then
            note:SetText(text)
            note:Show()
        else
            note:Hide()
        end
    end

    -- the details describe the source's current view, so they draw even when
    -- there is not enough history for bars (that is the one place a player
    -- still sees who has what) -- and draw nothing at all with no source.
    DrawDetails(model)

    -- QM-046: no Syndicator, no chart: one honest line instead of bars drawn
    -- from a number QM would have had to remember.
    if model.off then
        S.emptyFS:SetText(GoldGraph.NO_SYND_TEXT .. "\n" .. GoldGraph.NO_SYND_NOTE)
        S.emptyFS:Show()
        S.maxFS:SetText("")
        S.minFS:SetText("")
        for _, b in pairs(S.bars) do b.hit:Hide() end
        return
    end

    if model.empty then
        S.emptyFS:SetText(GoldGraph.EMPTY_TEXT .. "\n" .. GoldGraph.EMPTY_NOTE)
        S.emptyFS:Show()
        S.maxFS:SetText("")
        S.minFS:SetText("")
        for _, b in pairs(S.bars) do b.hit:Hide() end
        return
    end
    S.emptyFS:Hide()
    S.maxFS:SetText(ns.Gold.Coin(model.ceiling, true))
    -- QM-040: the bottom label names the axis BASE, so the reader never has to
    -- guess which mode is on: a plain 0 on the zero-based axis, otherwise the
    -- padded floor (2% under the series minimum) in gold.
    S.minFS:SetText(model.floor == 0 and "0" or ns.Gold.Coin(model.floor, true))

    local slot = math.max(SLOT_MIN, math.min(SLOT_MAX, math.floor(PLOT_W / n)))
    -- QM-043: the one white step the no-sample tick wears. "section" is the
    -- skin's dimmest text step (.41) and it still reads on the plot ground;
    -- the zero-sample sliver below it is the neutral band (GoldGraph.NEUTRAL_ALPHA),
    -- so a dash (nothing recorded) and a sliver (0g
    -- recorded) are never the same mark.
    local gapAlpha = TextAlpha("section")
    for i = 1, n do
        local b = BarAt(i)
        local hit = b.hit
        hit.__bar = bars[i]
        hit:ClearAllPoints()
        hit:SetPoint("BOTTOMLEFT", S.plot, "BOTTOMLEFT", (i - 1) * slot, 0)
        hit:SetSize(slot, PLOT_H)
        -- QM-064: the hover outline measures the bar with these two.
        hit.__slot = slot
        local h = model.heights[i] or 0
        hit.__barTop = h
        -- a redraw ends any hover: the bands are repainted from their base
        -- colour below, so the outline goes with them.
        if b.hoverBox and b.hoverBox.frame then b.hoverBox.frame:Hide() end
        -- QM-043: a bucket the data layer could not fill is MARKED, never left
        -- as an invisible slot (an empty slot reads as broken spacing, which is
        -- how the player reported it). A sample whose total is 0 is a different
        -- thing: it keeps its MIN_BAR_H sliver (GoldGraph.Stack, neutral step).
        local gap = not GoldGraph.HasSample(bars[i])
        -- QM-060: a bucket that carries an open transfer has its height in two
        -- parts: the solid stack is the purses (exactly what Stack draws) and
        -- the cap above it is the money in transit, so stack + cap = the
        -- bucket's total and the scale (built from that total) already carries
        -- both -- the cap can never clip at the ceiling.
        -- The cap is clipped by what the ledger holds NOW: once the destination's
        -- purse has been read and covers the transfer, the money is no longer on
        -- its way and no bucket keeps a ghost cap -- that bucket draws exactly as
        -- it did before this card.
        local rowTransit = tonumber(bars[i] and bars[i].inTransit) or 0
        local transit = rowTransit
        local live = tonumber(model.inTransit) or 0
        if transit > live then transit = live end
        local solidH = h
        if transit > 0 and not gap then
            local known = tonumber(bars[i].known)
            if not known then known = (tonumber(bars[i].total) or 0) - transit end
            solidH = GoldGraph.HeightOf(known, model.floor, model.ceiling, PLOT_H, MIN_BAR_H)
            if solidH > h then solidH = h elseif solidH < 0 then solidH = 0 end
        end
        -- QM-058: the bar is a stack, bottom-up, one band per character; the
        -- band's colour is its POSITION in that stack (1 = the accent).
        local segs = gap and {} or GoldGraph.Stack(bars[i], solidH)
        local paint = {}
        for k, seg in ipairs(segs) do
            local tex = SegAt(b, k)
            if (seg.h or 0) > 0 then
                local at = type(model.at) == "table" and model.at[seg.name] or nil
                -- a sample with no breakdown (nil name) is the NEUTRAL band, not
                -- a ramp step: SegColor answers white for a nil index.
                local col, alpha = GoldGraph.SegColor(seg.name ~= nil and k or nil, at, model.now, model.span)
                tex:ClearAllPoints()
                -- QM-043: a bar never leaves its own hit frame (its slot) and is
                -- never wider than it -- one slot per bucket, a gap is a gap.
                tex:SetPoint("BOTTOMLEFT", hit, "BOTTOMLEFT", 0, seg.y)
                tex:SetSize(math.max(1, slot - 1), seg.h)
                ns.PaintTex(tex, col, alpha)
                tex:Show()
                paint[k] = { tex = tex, col = col, alpha = alpha, shown = true }
            else
                -- a zero-copper toon: no visible band (it still has a detail row)
                tex:Hide()
                paint[k] = { tex = tex, shown = false }
            end
        end
        for k = #segs + 1, #b.segs do
            b.segs[k]:Hide()
            paint[k] = { tex = b.segs[k], shown = false }
        end
        -- QM-064: EVERY boundary between two drawn bands gets a 1px hairline in
        -- the page's own ground colour, so two steps never touch (QM-058 drew
        -- one only where the ramp restarted, which left the four ordinary
        -- seams -- the steps the player said he could not tell apart -- flush
        -- against each other). n drawn bands -> n-1 separators, drawn at the
        -- band's own base, full slot width minus the gutter, and not part of
        -- `paint` -- a hover must not whiten the separator.
        local ground = GoldGraph.GroundCol()
        local hairShown, bands = 0, 0
        for _, seg in ipairs(segs) do
            if (seg.h or 0) > 0 then
                bands = bands + 1
                if bands > 1 then
                    hairShown = hairShown + 1
                    local tex = b.hair[hairShown]
                    if not tex then
                        tex = Solid(hit, "ARTWORK", 1, C.bg)
                        b.hair[hairShown] = tex
                    end
                    tex:ClearAllPoints()
                    tex:SetPoint("BOTTOMLEFT", hit, "BOTTOMLEFT", 0, math.floor(seg.y))
                    tex:SetSize(math.max(1, slot - 1), 1)
                    ns.PaintTex(tex, ground, 1)
                    tex:Show()
                end
            end
        end
        for k = hairShown + 1, #b.hair do b.hair[k]:Hide() end
        -- QM-060: the cap over the solid stack. Only a bucket that carries an
        -- open transfer gets one; every other bucket is drawn exactly as before.
        local capShown = false
        if not gap and transit > 0 and (h - solidH) > 0 then
            capShown = DrawCap(b, solidH, h - solidH, slot)
        end
        if not capShown then HideCap(b) else S.caps = S.caps + 1 end
        if gap then
            -- QM-043 no-sample: a 2px tick on the baseline, the full slot width
            -- minus the 1px gutter, in the .41 white step. It is a MARK, not a
            -- bar: 2px whatever the axis does, and no tooltip (there is no
            -- sample to describe).
            local tex = b.gapTex
            if not tex then
                tex = Solid(hit, "ARTWORK", 0, C.text)
                b.gapTex = tex
            end
            tex:ClearAllPoints()
            tex:SetPoint("BOTTOMLEFT", hit, "BOTTOMLEFT", 0, 0)
            tex:SetSize(math.max(1, slot - 1), MIN_BAR_H)
            ns.PaintTex(tex, C.text, gapAlpha)
            tex:Show()
            paint[#paint + 1] = { tex = tex, col = C.text, alpha = gapAlpha, shown = true, gap = true }
        elseif b.gapTex then
            b.gapTex:Hide()      -- this bucket has a sample again
        end
        hit.__segs = paint
        hit:Show()
    end
    for i = n + 1, #S.bars do S.bars[i].hit:Hide() end
end

function GoldGraph.Draw()
    -- QM-046: nothing is remembered before a draw -- the model reads the source
    -- (Gold.Snapshot) itself, so revealing the page shows Syndicator as it
    -- stands right now.
    return Paint(GoldGraph.Model(S.range))
end

function GoldGraph.SetRange(range)
    if ns.Gold.RANGES[range] == nil then return false end
    S.range = range
    if S.frame and S.frame:IsShown() then GoldGraph.Draw() end
    return true
end

--- One chip: a square button with its own label. `onClick` defaults to picking
--- that range; `idleCol` is the outline it wears when it is not the one in
--- force (QM-040: the axis chips use the control border, white .30, so they
--- read as a view switch next to the range chips). QM-057: `width` is only for
--- a label longer than a range key (the TARGET switch).
local function MakeChip(parent, key, x, onClick, idleCol, width)
    local chip = CreateFrame("Button", nil, parent)
    chip:SetSize(width or CHIP_W, CHIP_H)
    chip:SetPoint("TOPRIGHT", parent, "TOPRIGHT", x, -(HEAD_H + 6))
    local bg = Solid(chip, "BACKGROUND", -2, C.panelAlt)
    bg:SetAllPoints(chip)
    Skin("Border", chip, idleCol or C.border)
    chip.label = FS(chip, "GameFontNormalSmall", "body")
    chip.label:SetPoint("CENTER", chip, "CENTER", 0, 0)
    Box(chip.label, "body")
    chip.label:SetText(key)
    Skin("ChipPress", chip)
    chip:SetScript("OnClick", onClick or function() GoldGraph.SetRange(key) end)
    S.chips[key] = chip
    return chip
end

--- Build the GOLD page into `parent` (the /fac window) and return it. Called once
--- by Tabs.Install. An opaque, mouse-enabled frame: it hides the bag list under it
--- and eats the clicks aimed at it. No drag handlers, no close button.
function GoldGraph.BuildPage(parent, _, _, pageLevel)
    if S.frame then return S.frame end
    local f = CreateFrame("Frame", "FacteurGoldGraph", parent)
    if pageLevel then f:SetFrameLevel(pageLevel) end   -- before the children exist
    S.frame = f
    f:SetSize(W, H)
    f:SetPoint("TOPLEFT", parent, "TOPLEFT", 1, -62)
    f:EnableMouse(true)

    -- the ground is opaque on purpose (see Tabs.lua); the window's own band and
    -- outline already frame the page
    local ground = Solid(f, "BACKGROUND", -7, C.bg, 1)
    ground:SetAllPoints(f)
    local rule = Solid(f, "BORDER", 1, C.divider)
    rule:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -HEAD_H)
    rule:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, -HEAD_H)
    rule:SetHeight(1)
    Skin("FooterBar", f, FOOT_H)

    local title = FS(f, "GameFontNormal", "header")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -9)
    title:SetText("GOLD")
    Tint(title, C.text)

    S.current = FS(f, "GameFontNormalSmall", "body")
    S.current:SetPoint("LEFT", title, "RIGHT", 12, 0)
    S.current:SetJustifyH("LEFT")
    S.current:SetTextColor(1.0, 0.82, 0.25)

    -- range chips, right-aligned under the header rule: 7d | 30d | all
    local order = ns.Gold.RANGE_ORDER
    for i = #order, 1, -1 do
        MakeChip(f, order[i], -(PAD + (#order - i) * (CHIP_W + CHIP_GAP)))
    end
    -- QM-040: the y-axis switch, left of the range chips: MIN | 0. Same chip
    -- size and language, one gap off the range group so the two read as
    -- separate controls (which window / which scale).
    local axBase = PAD + #order * (CHIP_W + CHIP_GAP) + AXIS_GAP
    for j = #GoldGraph.AXIS_ORDER, 1, -1 do
        local mode = GoldGraph.AXIS_ORDER[j]
        MakeChip(f, GoldGraph.AXIS_LABEL[mode],
            -(axBase + (#GoldGraph.AXIS_ORDER - j) * (CHIP_W + CHIP_GAP)),
            function() GoldGraph.SetAxis(mode) end, C.borderControl)
    end
    -- QM-057: the TARGET switch, left of the axis pair -- one more view switch
    -- in the same language (square, control border idle, accent box when on),
    -- only wider because the word is longer. Hidden until a target is set: a
    -- switch that cannot change anything must not look like it can.
    local targetChip = MakeChip(f, GoldGraph.TARGET_LABEL,
        -(axBase + #GoldGraph.AXIS_ORDER * (CHIP_W + CHIP_GAP)),
        function() GoldGraph.SetShowTarget(not GoldGraph.ShowTarget()) end,
        C.borderControl, TARGET_W)
    S.targetChip = targetChip
    targetChip:Hide()
    -- the note that explains an off-chart target, right-aligned against the
    -- switch so "[target 90g - off chart] [TARGET] [MIN][0]" reads as one
    -- cluster. Explicit height + MIDDLE (a width with no height is the QM-042
    -- clip pattern); never wraps -- it is one short line.
    local targetNote = FS(f, "GameFontNormalSmall", "meta")
    targetNote:SetPoint("RIGHT", targetChip, "LEFT", -8, 0)
    targetNote:SetWidth(240)
    Box(targetNote, "meta")
    targetNote:SetJustifyH("RIGHT")
    targetNote:SetJustifyV("MIDDLE")
    targetNote:SetWordWrap(false)
    Tint(targetNote, C.textMuted)
    targetNote:Hide()
    S.targetNote = targetNote
    local caption = FS(f, "GameFontNormalSmall", "meta")
    caption:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(HEAD_H + 9))
    caption:SetText("account total")
    Tint(caption, C.textMuted)

    -- the plot: hairline baseline, labels at the left, bars on top
    S.plot = CreateFrame("Frame", nil, f)
    S.plot:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PLOT_L, PLOT_BOTTOM)
    S.plot:SetSize(PLOT_W, PLOT_H)
    local base = Solid(S.plot, "BORDER", 0, C.divider)
    base:SetPoint("BOTTOMLEFT", S.plot, "BOTTOMLEFT", 0, -1)
    base:SetPoint("BOTTOMRIGHT", S.plot, "BOTTOMRIGHT", 0, -1)
    base:SetHeight(1)

    S.maxFS = FS(f, "GameFontNormalSmall", "meta")
    S.maxFS:SetPoint("TOPRIGHT", S.plot, "TOPLEFT", -6, 0)
    S.maxFS:SetJustifyH("RIGHT")
    Tint(S.maxFS, C.textDim)
    S.minFS = FS(f, "GameFontNormalSmall", "meta")
    S.minFS:SetPoint("BOTTOMRIGHT", S.plot, "BOTTOMLEFT", -6, 0)
    S.minFS:SetJustifyH("RIGHT")
    Tint(S.minFS, C.textDim)

    -- QM-048: the target line's dash pool, created ONCE here (one texture per
    -- 5px pitch, PLOT_W/5 rounded up) and only ever shown/hidden/moved after
    -- that -- a redraw, a range click or an axis switch cannot grow it. They are
    -- textures of S.plot, so the bars (child frames, higher level) and the axis
    -- labels (fontstrings of the page) all draw in front of the line.
    S.dashes = {}
    for i = 1, DASH_COUNT do
        local tex = Solid(S.plot, "ARTWORK", -1, C.textDim)
        tex:SetSize(DASH_ON, 1)
        tex:Hide()
        S.dashes[i] = tex
    end
    -- the label: right-aligned inside the plot, dim, with an explicit height and
    -- MIDDLE justification (a width with no height is the QM-042 clip pattern).
    S.targetFS = FS(f, "GameFontNormalSmall", "meta")
    S.targetFS:SetWidth(160)
    Box(S.targetFS, "meta")
    S.targetFS:SetJustifyH("RIGHT")
    S.targetFS:SetJustifyV("MIDDLE")
    Tint(S.targetFS, C.textDim)
    S.targetFS:Hide()

    S.emptyFS = FS(f, "GameFontNormalSmall", "body")
    S.emptyFS:SetPoint("CENTER", S.plot, "CENTER", 0, 0)
    S.emptyFS:SetWidth(PLOT_W - 20)
    S.emptyFS:SetJustifyH("CENTER")
    S.emptyFS:SetWordWrap(true)
    Tint(S.emptyFS, C.textMuted)

    S.footer = FS(f, "GameFontNormalSmall", "meta")
    S.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 7)
    S.footer:SetJustifyH("LEFT")
    S.footer:SetWordWrap(false)
    Tint(S.footer, C.textMuted)

    -- QM-063: the projection rides in the footer band, right-aligned on the same
    -- line as the sample stats: it is a footnote about the series above it, not
    -- a control, so it never takes a row of its own and the plot and the
    -- character table keep their heights. Hidden until there is a target.
    S.projFS = FS(f, "GameFontNormalSmall", "meta")
    S.projFS:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, 7)
    S.projFS:SetJustifyH("RIGHT")
    S.projFS:SetWordWrap(false)
    Tint(S.projFS, C.textDim)
    S.projFS:Hide()

    -- QM-039: the details section, between the plot and the footer band.
    -- swatch · name · gold · share of the account · last seen, one row per
    -- character of the newest sample, then the account summary and the footnote.
    -- Built AFTER the footer on purpose: the footer must stay the first
    -- "N samples" string a reader (or the suite) walks into.
    local det = CreateFrame("Frame", "FacteurGoldDetail", f)
    det:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, FOOT_H + 6)
    det:SetSize(W, DET_H)
    S.det = det
    local detRule = Solid(det, "BORDER", 1, C.divider)
    detRule:SetPoint("BOTTOMLEFT", det, "TOPLEFT", PAD, 4)
    detRule:SetPoint("BOTTOMRIGHT", det, "TOPRIGHT", -PAD, 4)
    detRule:SetHeight(1)
    S.detSummary = FS(det, "GameFontNormalSmall", "meta")
    S.detSummary:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", PAD, DET_NOTE_H + 2)
    S.detSummary:SetJustifyH("LEFT")
    Tint(S.detSummary, C.textDim)
    S.detNote = FS(det, "GameFontNormalSmall", "meta")
    S.detNote:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", PAD, 0)
    S.detNote:SetJustifyH("LEFT")
    S.detNote:SetText(GoldGraph.FULL_NOTE)   -- QM-043: the gap clause rides here
    Tint(S.detNote, C.textSection)   -- the .41 step of the skin's white ramp
    S.detRows = {}
    for i = 1, DET_MAX do
        local y = DET_NOTE_H + 2 + DET_SUM_H + (DET_MAX - i) * DET_ROW_H
        local row = {}
        row.swatch = Solid(det, "ARTWORK", 1, C.text)
        row.swatch:SetSize(8, 8)
        row.swatch:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", PAD, y + 2)
        row.name = FS(det, "GameFontNormalSmall", "body")
        row.name:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", PAD + 14, y)
        row.name:SetWidth(180)
        row.name:SetJustifyH("LEFT")
        Tint(row.name, C.text)
        row.gold = FS(det, "GameFontNormalSmall", "body")
        row.gold:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", 220, y)
        row.gold:SetWidth(140)
        row.gold:SetJustifyH("RIGHT")
        Tint(row.gold, C.textDim)
        row.share = FS(det, "GameFontNormalSmall", "meta")
        row.share:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", 366, y)
        row.share:SetWidth(80)
        row.share:SetJustifyH("RIGHT")
        Tint(row.share, C.textMuted)
        row.seen = FS(det, "GameFontNormalSmall", "meta")
        row.seen:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", 452, y)
        row.seen:SetWidth(150)
        row.seen:SetJustifyH("LEFT")
        Tint(row.seen, C.textMuted)
        S.detRows[i] = row
    end

    -- Redrawn by Tabs.Select when the tab is revealed and on a range click; there
    -- is no OnUpdate loop and no OnShow draw (one path, no double paint).
    f:SetScript("OnHide", function() GameTooltip:Hide() end)
    return f
end

--- Open the window on the GOLD tab. A build error is reported by Tabs, never
--- thrown at a click.
function GoldGraph.Open()
    local tabs = ns.Tabs
    if type(tabs) ~= "table" or type(tabs.Show) ~= "function" then
        S.lastError = "tabs module not loaded"
        ns.Print("gold graph failed to open: " .. S.lastError)
        return false
    end
    local ok = tabs.Show("gold")
    if not ok then
        S.lastError = S.lastError or "the GOLD page did not build"
        return false
    end
    return true
end

--- Leave the GOLD tab (back to ITEMS); the window itself stays up.
function GoldGraph.Close()
    local tabs = ns.Tabs
    if type(tabs) == "table" and tabs.Current and tabs.Current() == "gold" then
        tabs.Select("items")
    end
end

--- /fac gold graph: open the window on GOLD, or close the window when it is
--- already showing GOLD.
function GoldGraph.Toggle()
    local tabs = ns.Tabs
    if type(tabs) ~= "table" or type(tabs.Toggle) ~= "function" then
        return GoldGraph.Open()
    end
    return tabs.Toggle("gold")
end

--- Read-only state for /fac debug. Never builds, draws or samples.
function GoldGraph.Info()
    local snap = S.model and S.model.snapshot
    -- QM-065: the carry count of the last draw, or -- before any draw -- of the
    -- range in force right now. Counting the grid is pure arithmetic over the
    -- saved rows; it never samples, writes or builds.
    local carried, points
    if S.model then
        carried, points = S.model.carried, S.model.points
    elseif type(ns.Gold.SeriesInfo) == "function" then
        local ok, c, p = pcall(ns.Gold.SeriesInfo, S.range, (type(time) == "function") and time() or 0, true)
        if ok then carried, points = tonumber(c) or 0, tonumber(p) or 0 end
    end
    return {
        built = S.frame ~= nil, shown = S.frame ~= nil and S.frame:IsShown() or false,
        range = S.range, axis = GoldGraph.Axis(), draws = S.draws, error = S.lastError,
        floor = S.model and S.model.floor, ceiling = S.model and S.model.ceiling,
        bars = S.model and #S.model.bars or 0,
        -- QM-046: which source the last draw read, and what it saw.
        source = type(snap) == "table" and snap.source or nil,
        toons = type(snap) == "table" and snap.chars or nil,
        -- QM-044: which path the last hover took for its colour chips
        -- ("line" = anchored to the client's line, "no line" = text only).
        tipSwatch = S.tipSwatch,
        -- QM-048: the last draw's reference line (nil = no target) and the
        -- pool's size, so /fac debug and a suite can see both without guessing.
        target = S.model and S.model.target,
        targetPinned = S.model and S.model.targetPinned,
        targetY = S.model and S.model.targetY,
        dashes = S.dashes and #S.dashes or 0,
        dashShown = S.dashShown or 0,
        -- QM-065: how many hours of the drawn window are carried inference out
        -- of how many buckets. Read from the last draw; with no draw yet it is
        -- computed for the range in force, so /fac debug answers before the page
        -- was ever opened (the line exists to expose a mostly-inferred series).
        carried = carried,
        points = points,
        -- QM-063: the projection the last draw computed and the line it wrote
        -- (nil when there is no target, no source, or the string is hidden).
        projectionState = S.model and S.model.projection and S.model.projection.state or nil,
        projectionEta = S.model and S.model.projection and S.model.projection.etaSeconds or nil,
        projectionText = S.projFS and S.projFS:IsShown() and S.projFS:GetText() or nil,
        -- QM-057: the TARGET switch as the last draw saw it -- the saved
        -- choice, whether the control is on screen at all (no target = hidden),
        -- and whether the header is carrying the "off chart" note.
        showTarget = GoldGraph.ShowTarget(),
        targetSwitch = S.targetChip ~= nil and S.targetChip:IsShown() or false,
        targetOffChart = S.model and S.model.targetOffChart or false,
        -- QM-060: money in transit as the last draw saw it -- the copper, the
        -- purses it sits on top of, and how many caps the plot actually drew.
        inTransit = S.model and S.model.inTransit or 0,
        known = S.model and S.model.known,
        caps = S.caps or 0,
    }
end

-- ------------------------------------------------------- sampling + events

--- One sample. QM-046: Gold.Sample reads Syndicator itself, so no purse has to
--- be written anywhere first and the order of the event handlers no longer
--- matters.
function GoldGraph.Take()
    local ok, row, how = pcall(ns.Gold.Sample)
    if ok and row and S.frame and S.frame:IsShown() then pcall(GoldGraph.Draw) end
    return ok and row or nil, how
end

-- Its own event frame: sampling must run with the window never opened.
local boot = CreateFrame("Frame")
GoldGraph.boot = boot
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("PLAYER_MONEY")
pcall(boot.RegisterEvent, boot, "PLAYER_REGEN_ENABLED")
-- QM-060: the transfer ledger's witnesses. All three exist on 16001
-- (wow_api_event_search, flavor forever) and they ride THIS frame -- the gold
-- module's own boot frame, made at file load -- so the addon creates no second
-- frame and UI/Main.lua keeps its clean diff.
pcall(boot.RegisterEvent, boot, "MAIL_SEND_SUCCESS")
pcall(boot.RegisterEvent, boot, "MAIL_SEND_INFO_UPDATE")
pcall(boot.RegisterEvent, boot, "MAIL_SHOW")
pcall(boot.RegisterEvent, boot, "MAIL_CLOSED")

--- QM-060: remember the send page's money before the client resets it.
local function StashTransfer()
    local transfers = ns.Transfers
    if type(transfers) == "table" and type(transfers.Stash) == "function" then
        pcall(transfers.Stash)
    end
end
GoldGraph.StashTransfer = StashTransfer
-- QM-046: PLAYER_LOGOUT is NOT registered any more. It was there only to write
-- this character's purse into QM's ledger, and QM keeps no purse at all: the
-- next login reads Syndicator's record plus the live purse instead.
boot:SetScript("OnEvent", function(_, event)
    -- QM-060: the mailbox is where a transfer is born. MAIL_SEND_INFO_UPDATE and
    -- the Send button's own click are the last moments the amount is readable;
    -- MAIL_SEND_SUCCESS is the event that says the money left the purse.
    if event == "MAIL_SEND_INFO_UPDATE" or event == "MAIL_CLOSED" then
        StashTransfer()
        return
    end
    if event == "MAIL_SHOW" then
        local transfers = ns.Transfers
        if type(transfers) == "table" and type(transfers.Arm) == "function" then
            pcall(transfers.Arm)
        end
        StashTransfer()
        return
    end
    if event == "MAIL_SEND_SUCCESS" then
        local transfers = ns.Transfers
        if type(transfers) == "table" and type(transfers.Capture) == "function" then
            pcall(transfers.Capture)
            -- QM-060: PLAYER_MONEY and this event race. If the purse sample landed
            -- first it wrote the drop with no transit -- the fake cliff the player
            -- reported. Rewrite that row in place now that the ledger knows.
            if type(ns.Gold.Refresh) == "function" then pcall(ns.Gold.Refresh) end
        end
        if S.frame and S.frame:IsShown() then pcall(GoldGraph.Draw) end
        return
    end
    if event == "PLAYER_REGEN_ENABLED" then
        -- a sample the fight refused is taken now, not lost
        if ns.Gold.pendingCombat and not InCombat() then GoldGraph.Take() end
        return
    end
    -- A no-op on purpose: some client paths (and every suite) can still deliver
    -- this event, and the last thing a logout may do is append a sample.
    if event == "PLAYER_LOGOUT" then return end
    GoldGraph.Take()
end)

-- /fac gold graph. UI/Main.lua owns the /fac handler and is not touched: this
-- file loads after it and answers the one phrase it owns, passing the rest on.
local function HookSlash()
    local list = rawget(_G, "SlashCmdList")
    local orig = type(list) == "table" and list.FACTEUR or nil
    if type(orig) ~= "function" or GoldGraph.hooked == orig then return false end
    local function handler(msg, ...)
        local m = tostring(msg or ""):lower()
        if m:match("^%s*gold%s+graph") then
            GoldGraph.Toggle()
            return
        end
        return orig(msg, ...)
    end
    list.FACTEUR = handler
    GoldGraph.hooked = handler
    return true
end
GoldGraph.HookSlash = HookSlash
HookSlash()

-- QM-035/058: the accent is read at draw time (GoldGraph.SegRamp ->
-- Skin.T.accent), so a live accent change repaints the bars with no rebuild.
-- The rest of the page's white steps are bound by Skin.Tint; then the ramp is
-- re-derived and the bars repainted with it.
if type(ns.Skin) == "table" and type(ns.Skin.OnRefresh) == "function" then
    pcall(ns.Skin.OnRefresh, function()
        if S.frame and S.frame:IsShown() then pcall(Paint, GoldGraph.Model(S.range)) end
    end)
end
