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
-- account, provenance. QM-067: every amount comes from Facteur's own purse
-- ledger (ns.Gold.Snapshot reads it on each draw and refreshes the character
-- you are on from GetMoney()); no other addon is consulted for gold, so a row
-- can only ever show a reading Facteur actually took. A purse that is not the
-- toon you are on says its age (a bare `2d`; the row's tooltip words it "read
-- 2d ago") instead of pretending to be live. QM-050: the characters ARE the account -- no account-bank row, no
-- account-bank figure, because Forever has none.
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
-- QM-057/QM-112: the target rule has NO switch -- the player's call ("this
--   toggle is redundant with the ETA toggle now"). A target within twice the
--   data maximum pulls the ceiling up to itself, so the dashed line is drawn at
--   its true height. A target beyond that 2x pin is NOT followed (the bars would
--   be a sliver): the data ceiling stays, the line sits on the plot's top edge,
--   and the header SAYS so -- "target 90g - off chart". A line that vanishes
--   with no explanation is the bug this note answers.
--   QM-111's ETA switch is the ONE control that changes the scale: when the
--   trend is on and a fit is ready, the ceiling carries the target so the line
--   has somewhere to end (the same carry the old chip used to offer). QM-112
--   deleted that chip and its accessors; `ns.db.goldGraph.showTargetScale` is
--   no longer read anywhere -- an old save keeps the key and it cannot turn
--   anything on.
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
-- QM-066: money mailed between your own characters is a CREDIT to the
-- destination, not a loss: the bucket's total already carries it (Gold.Sample
-- writes Gold.Snapshot's total), so the bar is the same stack, slightly taller,
-- and the credited character's details row names the mail. Nothing is drawn for
-- it -- no cap, no separate band, no legend entry -- because the money is
-- already counted where it is going.
--
-- CreateFrame is a global, not a frame method.

local _, ns = ...

local GoldGraph = {}
ns.GoldGraph = GoldGraph

local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"

-- Colour tokens: the live skin, with a literal set as the fallback so a missing
-- token never aborts Build (0.19.5 lost a whole window to one nil colour).
local C = {
    -- QM-115: the warm ground and what derives from it (Skin.Ladder), only for a
    -- Skin-less load -- the copy loop below replaces every one of them.
    bg          = { 0.069, 0.058, 0.047, 0.94 },
    panel       = { 0.097, 0.086, 0.076, 1.00 },
    panelAlt    = { 0.089, 0.080, 0.072, 0.60 },
    footer      = { 0.048, 0.041, 0.033, 1.00 },
    text        = { 0.957, 0.961, 0.969, 1.00 },
    textDim     = { 0.761, 0.773, 0.800, 1.00 },
    textMuted   = { 0.569, 0.584, 0.620, 1.00 },
    border      = { 1.000, 1.000, 1.000, 0.05 },
    borderControl = { 1.000, 1.000, 1.000, 0.30 },   -- QM-040: an idle view chip
    divider     = { 1.000, 1.000, 1.000, 0.08 },
    accent      = { 0.345, 0.651, 1.000, 0.90 },
    accentPress = { 0.345, 0.651, 1.000, 0.18 },
}
if ns.Skin and type(ns.Skin.T) == "table" then
    for k, v in pairs(ns.Skin.T) do C[k] = v end
end

local W, H = 618, 497                 -- QM-032: the page under the title band + tab bar
local HEAD_H = 30
local PAD = 10
local CHIP_W, CHIP_H, CHIP_GAP = 38, 18, 4
local AXIS_GAP = 10                  -- QM-040: between the axis pair and the range chips
local PLOT_L, PLOT_R = 70, 12        -- room for the min / max labels on the left
-- QM-110: the air between a y-axis label's RIGHT edge and the plot's LEFT edge.
-- Every gutter label (the marks, the max, the min) anchors to the plot with this
-- ONE number; the room left of it (PLOT_L - AXIS_GUTTER) is the widest box any of
-- them may wear (GoldGraph.AxisBoxWidth). DrawTarget's -6 is the plot's RIGHT
-- edge, a different gutter, and keeps its own literal.
local AXIS_GUTTER = 6
local PLOT_TOP = 62                  -- from the window top
-- QM-076: the foot band is MEASURED, never typed. `FOOT_H = 24` was a literal
-- that was never derived from the strings the band holds, so at the player's
-- uiScale 0.64 an 8 physical px OUTLINED line is 16.125 UI units and the rows
-- did not fit 24: the lowest descenders were cut by the window's bottom edge.
-- QM-114: the band is ONE line now -- the sample stats (`min  max  avg`, three
-- numbers), the dash legend (`dash = no sample`, only when the draw put a dash
-- on the plot) and the projection sentence, all on a single row -- and the two
-- sentences of prose that made it a wall moved into tooltips. The band is
-- pad + that row + pad (the projection takes a row of its own only when the
-- three do not fit), built by GoldGraph.FootPlan from the strings' own boxes
-- (Skin.TextBox owns the outline charge -- this file never re-states it) and
-- re-built on UI_SCALE_CHANGED by GoldGraph.Relayout. FOOT_PAD / FOOT_GAP /
-- FOOT_SEP are UI units; FOOT_PX is PHYSICAL pixels (the page's body size).
local FOOT_PX = 8                     -- body: the foot is read at 8, not meta-7
local FOOT_PAD, FOOT_GAP = 4, 4       -- air under/over the band, and between rows
local FOOT_SEP = 16                   -- the min air between two strings on one row
local LEGEND_GAP = 2 * FOOT_SEP          -- QM-114: stats -> the dash legend (a clause apart)
local FOOT_DET_AIR = 6                -- band top -> the details block
local FOOT_PLOT_AIR = 8               -- details block -> the plot
-- The band's height and the block the plot/det are anchored on. Relayout owns
-- both; these seeds are what the same plan answers at load, before the strings
-- exist (no page: the box rule alone).
local FOOT_H, FOOT_RESERVE = 24, 24
-- QM-039: the details section sits between the plot and the footer band. Its
-- height is FIXED (DET_MAX rows + summary), so the plot height does not move as
-- characters are added -- a chart that jumps when a toon logs on would be worse
-- than a shorter one. QM-076: the footnote moved DOWN into the foot band (its
-- 13-unit row could not hold a body-8 box either -- the same clip, one row up),
-- so the block is rows + summary + air and the note rides with the band.
-- QM-114: the rows are numbers only. One grid at every scale, in UI units, laid
-- from the plot's right edge back: name (left) 180, gold + mail credit 140,
-- share 80, age 60 (all right-aligned but the name), 6 units of air between.
local DET_ROW_H, DET_MAX = 14, 6
local DET_SUM_H = 13
local DET_H = DET_MAX * DET_ROW_H + DET_SUM_H + 4      -- 101
local DET_COLS = {
    swatch = { x = PAD },
    name   = { x = PAD + 14, w = 180 },
    gold   = { x = W - PLOT_R - 60 - 6 - 80 - 6 - 140, w = 140 },
    share  = { x = W - PLOT_R - 60 - 6 - 80, w = 80 },
    age    = { x = W - PLOT_R - 60, w = 60 },
}
local PLOT_W = W - PLOT_L - PLOT_R   -- 536
-- QM-076: the plot's bottom comes off the band's RESERVE -- its worst case, the
-- stats and the projection each on their own row -- and never off its ACTUAL
-- height. That is acceptance 6: a projection sentence that grows a word (or
-- appears at all) must not move the chart, exactly like QM-039's fixed details
-- block. QM-072's PROJ_ROW_H is gone: the projection's row is part of this band.
local PLOT_BOTTOM = FOOT_RESERVE + FOOT_DET_AIR + DET_H + FOOT_PLOT_AIR
local PLOT_H = H - PLOT_TOP - PLOT_BOTTOM
local MIN_BAR_H = 2                  -- the lowest bar is still a visible sliver
local SWATCH = 8                     -- QM-044: the tooltip's colour chip, px
-- QM-073: the bar row is laid out in WHOLE DEVICE PIXELS. These three numbers
-- are DEVICE pixels, not UI units -- a slot floored in UI units is a fractional
-- device size at uiScale 0.64 (1 UI unit = 1.5625 device px), so its 1-unit
-- "gap" is drawn as alternating 1 px / 2 px columns: exactly the player's
-- "inconsistent gaps" report. `SLOT_MAX` is the widest one bar's slot may be;
-- `GAP_DEV` is the space after EVERY bar; `SLOT_MIN` is the narrowest slot that
-- still shows a 2 px bar plus that gap, and it is the divisor the bucket cap is
-- derived from (below). GoldGraph.RowLayout does the arithmetic.
local SLOT_MIN, SLOT_MAX, GAP_DEV = 3, 16, 1
-- QM-073: the bucket cap, unchanged at 89. It is the number of bars that still
-- fit at the SMALLEST scale the page supports (0.5): 536 UI * 0.5 = 268 device
-- px, and floor(268 / SLOT_MIN 3) = 89 -- the same 89 the old UI-unit
-- derivation (`floor(PLOT_W / 6)`) gave, so the data layer buckets exactly as
-- before and no chart re-draws itself wider or narrower.
local MIN_SCALE = 0.5
local MAX_BARS = math.floor(math.floor(PLOT_W * MIN_SCALE + 1e-6) / SLOT_MIN)
-- QM-074: the graded y-axis. The player asked for "a mark every 10g", and 10g is
-- the default -- but a 10g grid on a 900g span is 89 hairlines (unreadable) and on
-- a sub-3g span it labels nothing. The steps are ROUND 10g values on the way up
-- and down, never equal divisions of the span: `floor` is `min * (1 - AXIS_PAD)`,
-- so dividing the span evenly prints labels like "7g 43s", which is the opposite
-- of a scale. AXIS_STEPS is ordered widest-first for the "step up" walk; 1g is the
-- floor (a silver mark is noise on a gold page, and `ns.Gold.Coin(k, true)` can
-- state any mark this rule makes). AXIS_MAX_MARKS is also the pool size: one
-- texture + one label per possible mark, built ONCE in BuildPage (QM-048/QM-072's
-- rule) -- a range change moves the pool, it never grows it. AXIS_MIN_GAP is
-- DEVICE pixels between two labels: at uiScale 0.5 the plot is 130 device px tall
-- and 8 marks are 9 steps of 14.5, which is exactly why the cap is 8.
local GOLD_STEP = 10 * 10000
local AXIS_STEPS = { 100 * 10000, 50 * 10000, 20 * 10000, 10 * 10000, 5 * 10000, 1 * 10000 }
local AXIS_MAX_MARKS = 8
local AXIS_MIN_GAP = 14
-- QM-074: the gridline's white step. `TextAlpha("section")` is 0.41 on this page
-- (the no-sample tick's ink); a gridline at text strength competes with the data,
-- so a mark wears a THIRD of it -- 0.12 with the skin's own fallback steps, and it
-- follows a live skin because TextAlpha is read per draw.
local AXIS_INK = 0.30
-- QM-048/QM-111: the gold-target reference line. QM-111 turns its glyph into a
-- line of LONG, muted dashes -- 6px on, 4px off (a 10px pitch) -- so a dash is
-- clearly longer than the forecast's 1px dots (2-on/3-off) and the two marks
-- cannot be read as one line. One texture per pitch across the plot, created
-- once in BuildPage and only shown/hidden after that; a redraw never creates one.
local TARGET_DASH_ON, TARGET_DASH_OFF = 6, 4
local TARGET_DASH_PITCH = TARGET_DASH_ON + TARGET_DASH_OFF
local TARGET_DASH_COUNT = math.ceil(PLOT_W / TARGET_DASH_PITCH)
-- QM-072: the forecast line's dots, unchanged by QM-111 -- 1 device px, stepped
-- on/off at the 2-on/3-off pitch the target rule used to wear. The trend owns
-- the short glyph now; the reference rule owns the long one.
local DASH_ON, DASH_OFF = 2, 3
local DASH_PITCH = DASH_ON + DASH_OFF
local TARGET_FLIP = 12               -- px: closer than this to an edge, the label flips
-- QM-072: the projection line. It is drawn as 1 device px dots stepped along its
-- own length, on/off at a 2-on/3-off pitch; QM-111 gave the reference rule a
-- LONGER glyph of its own, so the accent slanted line and the dim horizontal
-- rule can never be read as one mark. One
-- dot per on-step: the step count is the segment's Chebyshev length, which
-- cannot exceed max(PLOT_W, PLOT_H - 1), so the pool is sized for that and built
-- ONCE in BuildPage -- DrawProjection only moves, paints and shows them.
local PROJ_STEPS = math.max(PLOT_W, PLOT_H - 1)
local PROJ_DOTS = math.ceil(PROJ_STEPS / DASH_PITCH) * DASH_ON + DASH_ON
-- ...at 0.55 alpha: strong enough to read over the bars, quiet enough that the
-- target's own dashes stay the reference mark and this stays a forecast.
local PROJ_ALPHA = 0.55
-- ...and the arrowhead it puts on the plot's right edge when the fit crosses the
-- target off-chart: five 1px dots, a chevron pointing right.
local PROJ_ARROW = { { 0, 0 }, { -2, 1 }, { -2, -1 }, { -4, 2 }, { -4, -2 } }

GoldGraph.DASH_ON, GoldGraph.DASH_OFF = DASH_ON, DASH_OFF
GoldGraph.DASH_PITCH = DASH_PITCH
-- QM-111: the target rule's own long-dash geometry -- the suite measures a dash
-- against these, never against the forecast's pitch.
GoldGraph.TARGET_DASH_ON, GoldGraph.TARGET_DASH_OFF = TARGET_DASH_ON, TARGET_DASH_OFF
GoldGraph.TARGET_DASH_PITCH = TARGET_DASH_PITCH
GoldGraph.TARGET_DASH_COUNT = TARGET_DASH_COUNT
GoldGraph.TARGET_FLIP = TARGET_FLIP

GoldGraph.MAX_BARS = MAX_BARS
GoldGraph.PLOT_H = PLOT_H
-- QM-076: the foot band's public numbers. Relayout keeps them live (a scale
-- change re-measures), so a suite reads what the page is drawing NOW rather than
-- a load-time snapshot: the band's actual height, the block the plot and the
-- details are anchored on, the row rules, and the projection row's own y.
-- QM-072's PROJ_ROW_H is gone with the constant it exported.
GoldGraph.FOOT_H, GoldGraph.FOOT_RESERVE = FOOT_H, FOOT_RESERVE
GoldGraph.FOOT_PX, GoldGraph.FOOT_PAD, GoldGraph.FOOT_GAP = FOOT_PX, FOOT_PAD, FOOT_GAP
GoldGraph.FOOT_SEP = FOOT_SEP
GoldGraph.FOOT_ROW_W = PLOT_W
GoldGraph.FOOT_DET_AIR, GoldGraph.FOOT_PLOT_AIR = FOOT_DET_AIR, FOOT_PLOT_AIR
GoldGraph.FOOT_CONTRAST_MIN = 4.5
-- the ground the band's ink is judged against: the page's own, not the darker
-- footer strip under it (the lighter of the two is the honest one).
GoldGraph.FOOT_GROUND = C.bg
GoldGraph.PROJ_Y = 0
GoldGraph.PROJ_DOTS = PROJ_DOTS
GoldGraph.PROJ_ALPHA = PROJ_ALPHA
GoldGraph.PROJ_ARROW = PROJ_ARROW
-- QM-043: the geometry a suite may pin (the footnote clause must not grow it).
GoldGraph.W = W
GoldGraph.H = H
GoldGraph.PLOT_W = PLOT_W
GoldGraph.PLOT_L = PLOT_L
GoldGraph.AXIS_GUTTER = AXIS_GUTTER
GoldGraph.PLOT_TOP = PLOT_TOP
GoldGraph.PLOT_BOTTOM = PLOT_BOTTOM
GoldGraph.DET_H = DET_H
GoldGraph.DET_COLS = DET_COLS
GoldGraph.MIN_BAR_H = MIN_BAR_H
GoldGraph.SLOT_MIN, GoldGraph.SLOT_MAX = SLOT_MIN, SLOT_MAX
-- QM-073: the row's unit story is part of the contract the suites pin: the pitch
-- constants are DEVICE px, the gap is GAP_DEV device px at every scale, and the
-- bucket cap is derived from the narrowest supported scale.
GoldGraph.GAP_DEV = GAP_DEV
GoldGraph.MIN_SCALE = MIN_SCALE
-- QM-074: the y-axis contract a suite pins: the default step is 10g, the
-- candidate set, the pool/label cap (8) and the minimum label gap in DEVICE px.
GoldGraph.GOLD_STEP = GOLD_STEP
GoldGraph.AXIS_STEPS = AXIS_STEPS
GoldGraph.AXIS_MAX_MARKS = AXIS_MAX_MARKS
GoldGraph.AXIS_MIN_GAP = AXIS_MIN_GAP
GoldGraph.AXIS_INK = AXIS_INK
GoldGraph.CHIP_W, GoldGraph.CHIP_GAP = CHIP_W, CHIP_GAP
GoldGraph.EMPTY_TEXT = "Not enough history yet - one sample every 15 minutes."
GoldGraph.EMPTY_NOTE = "History starts now; nothing earlier can be backfilled."

-- Everything kept between calls lives in one table: chunk locals are upvalues
-- for every function in this file (Lua 5.1 allows 60 per function).
local S = {
    frame = nil, range = "7d", bars = {}, chips = {},
    model = nil, draws = 0,
    -- QM-073: the row layout of the LAST draw (GoldGraph.RowLayout). The
    -- projection reads it, so the forecast can never be drawn on a pitch the
    -- bars were not drawn with -- a range change moves it.
    layout = nil,
}

-- --------------------------------------------------------------- pure parts

-- ------------------------------------------------- QM-040: the y-axis (scale)

--- The two modes in reading order and what their chips say. MIN is today's
--- look (the plot starts just under the series minimum); 0 starts at zero.
GoldGraph.AXIS_ORDER = { "min", "zero" }
GoldGraph.AXIS_LABEL = { min = "MIN", zero = "0" }
GoldGraph.AXIS_PAD = 0.02      -- 2% of headroom above the max and under the min
GoldGraph.FLAT_PAD = 10000     -- 1 gold of span when the whole series is zero
-- QM-111: ONE switch for the trend and the axis. The player's call: on = draw
-- the trend and widen the axis to the crossing, off = neither. The reason it is
-- one decision: with the axis fixed, a trend trail clips at the plot's right
-- edge and its ETA cannot be read. QM-112 dropped the neighbouring TARGET chip
-- (redundant with this one), so ETA owns the first free slot of the view
-- cluster -- left of MIN | 0; three glyphs fit the standard 38 px chip.
GoldGraph.ETA_LABEL = "ETA"
local ETA_W = 38
-- QM-089: how far the x-domain may grow when the switch is on: 4x the selected
-- range, and never past 366 days. Past either, the axis stops at the cap and the
-- line falls back to QM-072's clip + arrowhead (and the sentence says so).
local PROJ_CAP_MULT, PROJ_CAP_DAYS = 4, 366
GoldGraph.PROJ_CAP_MULT, GoldGraph.PROJ_CAP_DAYS = PROJ_CAP_MULT, PROJ_CAP_DAYS
-- QM-099: the future the axis ALWAYS shows, in seconds. The player's report
-- ("the projection line looks weird ... always show at least 7 days ahead") has
-- two halves and this is the second: every chart that draws a projection
-- reserves this much room past its newest drawn bar, switch on or off. It is a
-- FLOOR on `extra`, never a cap -- a longer ETA (PROJ on) still gets its own
-- room, and QM-089's 4x cap still stops a 400-day fit from eating the plot.
local PROJ_MIN_AHEAD = 7 * 86400
GoldGraph.PROJ_MIN_AHEAD = PROJ_MIN_AHEAD

--- The saved mode. "zero" only when the save says exactly so; anything else
--- (no key, an older save, a typo) is "min", which is today's look.
function GoldGraph.Axis()
    local cfg = type(ns.db) == "table" and ns.db.goldGraph or nil
    local mode = type(cfg) == "table" and cfg.axis or nil
    if mode == "zero" then return "zero" end
    return "min"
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

-- ------------------------------------------------- QM-111: ONE ETA switch
-- The player's decision, verbatim: "Merge into one ETA chip: on = draw the trend
-- and widen the axis to the crossing, off = neither." The reason it is one
-- decision: with the axis fixed, a trend trail clips at the plot's right edge,
-- so its ETA cannot be read -- QM-089's PROJ chip and QM-108's AXIS chip were
-- always toggled together.
--
-- STORED PER CHARACTER. `ns.db` is the account-wide FacteurDB, so a plain
-- boolean here would be one answer for every toon -- unlike the gold graph's
-- range/axis, which are view state. The book is keyed by Gold.PurseKey's rule
-- (first word, lowercased), the same key the purse ledger uses, so "Brinwen"
-- and "Brinwen Stonecursed" are ONE character and a renamed-surname save keeps
-- its choice.
--
-- MIGRATION, exactly once, on the first read for a toon with no boolean yet:
--   eta = (extendAxis == true) or (showProjection == true)
-- QM-108 shipped a per-character extendAxis BOOK and QM-089 a plain
-- showProjection flag, so both shapes are read ONCE here and never again --
-- after this card nothing else in the addon reads either old key. The old keys
-- stay in the save (harmless; deleting them would be a second migration).

--- The toon being played, as the purse ledger spells it. nil when the client
--- has not answered a name yet (then the switch is simply OFF and writes
--- nothing -- never a shared fallback key that would leak across toons).
local function EtaKey()
    local gold = ns.Gold
    if type(gold) ~= "table" or type(gold.PurseKey) ~= "function" then return nil end
    local name = type(ns.PlayerName) == "function" and ns.PlayerName() or nil
    if type(name) ~= "string" or name == "" then return nil end
    local ok, key = pcall(gold.PurseKey, name)
    if ok and type(key) == "string" and key ~= "" then return key end
    return nil
end
GoldGraph.EtaKey = EtaKey

--- The old answer for this toon, read ONLY by the migration. A plain boolean
--- `extendAxis` is what the card's text names; a book under the toon's key is
--- what QM-108 actually shipped; showProjection was the plain QM-089 flag.
local function LegacyEta(cfg, key)
    if cfg.extendAxis == true or cfg.showProjection == true then return true end
    local book = cfg.extendAxis
    return type(book) == "table" and key ~= nil and book[key] == true
end

--- Is the trend/axis switch ON for the toon being played? Only an explicit
--- `true` under ITS key says yes: no key, an older save, a book from another
--- toon or a typo is OFF -- an existing save must never suddenly re-squash the
--- chart, and a save with no goldGraph at all is never written by a read.
function GoldGraph.Eta()
    local cfg = type(ns.db) == "table" and ns.db.goldGraph or nil
    if type(cfg) ~= "table" then return false end
    if type(cfg.eta) == "boolean" then return cfg.eta end   -- a hand-written save
    local key = EtaKey()
    if not key then return false end
    local book = cfg.eta
    if type(book) ~= "table" then book = {}; cfg.eta = book end
    if type(book[key]) ~= "boolean" then book[key] = LegacyEta(cfg, key) end
    return book[key] == true
end

--- Store the switch for the toon being played and redraw in place -- the same
--- one path SetAxis / SetEta take (no rebuild, no range change, nothing
--- drawn while the page is away).
function GoldGraph.SetEta(on)
    if type(ns.db) ~= "table" then return false end
    local key = EtaKey()
    if not key then return false end
    local cfg = ns.db.goldGraph
    if type(cfg) ~= "table" then cfg = {}; ns.db.goldGraph = cfg end
    local book = cfg.eta
    if type(book) ~= "table" then
        -- a plain boolean save becomes the per-character book, keeping its answer
        book = {}
        if cfg.eta == true then book[key] = true end
        cfg.eta = book
    end
    book[key] = on and true or false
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
--- QM-057/QM-112: `carryTarget` is the one flag that overrides that pin --
--- ceiling = max(hi, target) * (1 + AXIS_PAD), the line at its true height and
--- the bars short but proportional. QM-112's Model passes it when ETA is on and
--- a fit is ready (the axis was widened to the crossing, so the target must be
--- inside it); there is no chip and no saved key any more.
function GoldGraph.Scale(lo, hi, mode, target, carryTarget)
    local axis = (mode == "zero") and "zero" or "min"
    lo, hi = tonumber(lo), tonumber(hi)
    if not lo or not hi then return 0, 0, axis end
    if hi < lo then lo, hi = hi, lo end
    local floor = (axis == "zero") and 0 or lo * (1 - GoldGraph.AXIS_PAD)
    local ceiling = hi * (1 + GoldGraph.AXIS_PAD)
    target = tonumber(target) or 0
    if target > 0 then
        if carryTarget then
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

--- QM-057/QM-112: the header line that explains a target the scale left behind.
--- It exists in exactly one state -- a target is set, it is past the 2x pin and
--- no ready fit is carrying the ceiling -- and says where the line went instead
--- of leaving the reader to wonder. nil in every other state: no target, target
--- in scale, or the ETA trend carrying the target.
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
--- pair (`minH` is the sliver a value on the floor still gets). Heights measures
--- every bar with it, so the stack and the axis can never disagree.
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
--- QM-112: the trailing `carryTarget` is Scale's carry flag, passed straight
--- through -- the Heights maths itself never reads the switch state.
function GoldGraph.Heights(bars, plotH, minH, mode, target, carryTarget)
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
    local floor, ceiling, axis = GoldGraph.Scale(lo, hi, mode, target, carryTarget)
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

--- The footer: "min X    max Y    avg Z" -- three numbers and a fixed gap (four
--- spaces) between them. QM-114: no bullets and no trailing "N samples" (the
--- summary line over the rows already counts them). One sample has no min / max
--- / avg worth printing, so the band says the count and nothing else.
GoldGraph.FOOT_STAT_GAP = "    "
function GoldGraph.FooterText(stats)
    stats = stats or {}
    local n = tonumber(stats.count) or 0
    if n < 2 then return ("%d sample%s"):format(n, n == 1 and "" or "s") end
    local gap = GoldGraph.FOOT_STAT_GAP
    return ("min %s%smax %s%savg %s"):format(
        ns.Gold.Coin(stats.min), gap, ns.Gold.Coin(stats.max), gap, ns.Gold.Coin(stats.avg))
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

--- QM-089: how wide the plot's x-domain is.
--- QM-111: and it is the ETA switch's own arithmetic -- built only while that
--- switch is on with a ready fit, and then it makes room BOTH for QM-099's
--- 7-day floor and for the fit's own crossing (`ceil(eta / perBar)` bars).
---   `history`     the drawn bar count (the axis' own window)
---   `perBar`      one bar's duration in seconds (`merged` rows * ROLLUP)
---   `eta`         the fit's seconds to the target
---   `spanSeconds` the selected range in seconds, nil for "all"
---   `useEta`      true while the ETA switch is on
---
--- Returns { history, extra, ahead, buckets, capped, want, capExtra, capSeconds,
--- capText } or nil when there is no bar to expand.
---
--- * `extra` is the wider of the 7-day floor and the ETA, in BARS:
---   ceil(span / perBar), not in hours. A 7d window is downsampled to 2-hour
---   bars, and an hour count there would reserve half the distance the line
---   actually runs.
--- * the cap is 4x the selected range and never past PROJ_CAP_DAYS: an unbounded
---   axis turns a 7d chart into a 400-bucket sliver of bars. It may never cut
---   into the floor, though (4 x a 1-day range is 4 days, not the 7 the reader
---   asked for), so it is at least base + the floor's own seconds.
--- * `capText` is what the sentence's "(runs past 28d)" clause states -- the
---   CAP's own duration, spelled with the sentence's own SpanText.
function GoldGraph.ProjectionDomain(history, perBar, eta, spanSeconds, useEta)
    history = math.floor(tonumber(history) or 0)
    perBar = tonumber(perBar) or 0
    eta = tonumber(eta) or 0
    if history < 1 or perBar <= 0 then return nil end
    local ahead = math.ceil(PROJ_MIN_AHEAD / perBar)
    if ahead < 1 then ahead = 1 end       -- a bar longer than 7 days still shows its slot
    local want = ahead
    if useEta and eta > 0 then
        local etaBars = math.ceil(eta / perBar)
        if etaBars > want then want = etaBars end
    end
    -- The 4x cap is measured against the range the reader picked; "all" has no
    -- pick, so its own drawn window is the base.
    local base = tonumber(spanSeconds)
    if not base or base <= 0 then base = history * perBar end
    local capSeconds = base * PROJ_CAP_MULT
    local floorSeconds = base + ahead * perBar
    if capSeconds < floorSeconds then capSeconds = floorSeconds end
    -- The 366-day ceiling is above base + 7d for every range this client builds
    -- (base <= 30d, one bar <= ~9h), so the floor always fits under the cap.
    local yearSeconds = PROJ_CAP_DAYS * 86400
    if capSeconds > yearSeconds then capSeconds = yearSeconds end
    local capExtra = math.floor((capSeconds - base) / perBar)
    if capExtra < 1 then capExtra = 1 end       -- a capped axis still shows the divider
    local capped = want > capExtra
    local extra = capped and capExtra or want
    return {
        history = history, extra = extra, ahead = ahead, buckets = history + extra,
        capped = capped, want = want,
        capExtra = capExtra, capSeconds = base + capExtra * perBar,
        capText = SpanText((base + capExtra * perBar) / 3600),
    }
end

--- QM-063: the one line the GOLD page shows under the chart, from what
--- Gold.Projection answered. Returns a string, or nil when there is no target
--- (the caller then hides the string entirely).
---   to 20g: ~8 days  ·  +1g/day  (rough, linear, 3 samples over 2d)
--- The `~` and the word "rough" are the honesty rules: under five samples the
--- answer is an estimate, and the line says so. Days above two days, hours
--- below, and anything past a year is "over a year" -- never "3,400 days".
--- QM-072: `clipped` says the drawn line ran off the plot's right edge (the ETA
--- is further out than the plotted window). The sentence then trails off after
--- the ETA -- "~25 days …" -- because the line it describes ends at the edge and
--- the reader must not read that edge as the crossing point.
--- QM-089: `capText` names the expanded axis' cap ("28d") when the switch is on
--- and the fit runs past it: "~400 days … (runs past 28d)". The dash is only
--- honest when the reader can see WHY it is there.
function GoldGraph.ProjectionText(proj, target, clipped, capText)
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
    -- QM-072: the line ends at the plot's right edge, not at the crossing: the
    -- ellipsis is the reader's warning that the ETA is off the drawn window.
    -- QM-089: with the switch on, the ellipsis says how far the axis was allowed
    -- to grow before it stopped.
    local trail = ""
    if clipped then
        trail = (type(capText) == "string" and capText ~= "")
            and (" … (runs past " .. capText .. ")") or " …"
    end
    return (("%s%s%s%s  ·  +%s/day  (%slinear, %d sample%s%s over %s)"):format(
        head, tilde, when, trail, ns.Gold.Coin(rate), rough,
        n, n == 1 and "" or "s", carryText, SpanText(proj.spanHours)))
end

--- QM-073: the live UI scale, as a number. `Skin` owns the answer (`C_CVar`
--- "uiScale") and `Main.Scale()` is the reader UI/Main.lua's physical-pixel
--- text already goes through, so the row and the strings can never disagree
--- about what one device pixel is. 1 when neither is present (a shell without
--- the window still has to draw).
function GoldGraph.UIScale()
    local main = ns.Main
    if type(main) == "table" and type(main.Scale) == "function" then
        local ok, v = pcall(main.Scale)
        v = ok and tonumber(v) or nil
        if v and v > 0 then return v end
    end
    return 1
end

--- QM-073: the bar row, planned in WHOLE DEVICE PIXELS. The player's report --
--- "the gaps between the stacked bars is inconsistent" -- was a unit bug: the
--- slot was floored in UI units, so at his uiScale 0.64 (1 UI unit = 1.5625
--- device px) the "1 px" gap was 1.5625 px and the client snapped bar edges to
--- 1 / 2 / 1 / 2 device columns. Every on-screen quantity is a DEVICE quantity:
--- the row is planned here in device pixels and converted back to UI units once,
--- at the draw site (`x = devX * devUi`).
---
---   * `slotDev` is the PITCH (bar + gap) in device pixels: the widest whole
---     pitch that fits the plot, clamped to SLOT_MAX -- never floored per bar in
---     UI units.
---   * `barDev` = slotDev - gapDev, drawn from the slot's LEFT edge, so the gap
---     after EVERY bar is exactly `gapDev` device px.
---   * slack goes to the GROUP: `startDev` centres the row (the extent centred
---     is `n * slotDev - gapDev`, because the pitch's trailing gap is not
---     drawn). Per-bar slack (one bar a pixel wider) is the same bug at a
---     smaller amplitude.
---   * a plot too narrow for the design floor gives up the gap first (`gapDev`
---     = 0 at a pitch of 1) and then draws a 1 device px column per bucket, so
---     the row still fits at every scale this client can report: `Skin.Scale`
---     clamps uiScale to >= 0.25, where the plot is 134 device px and MAX_BARS
---     is 89 columns of 1.
---
--- Heights, the stack, the separators and the colour ramp are not this
--- function's business: horizontal layout only.
function GoldGraph.RowLayout(n, scale)
    n = math.floor(tonumber(n) or 0)
    if n < 1 then n = 1 end
    scale = tonumber(scale) or 1
    if scale ~= scale or scale <= 0 then scale = 1 end
    local devUi = 1 / scale                        -- one device px, in UI units
    local plotDev = math.floor(PLOT_W * scale + 1e-6)
    local fitDev = math.floor(plotDev / n)         -- widest whole pitch that fits
    local slotDev = math.min(SLOT_MAX, fitDev)
    if slotDev < 1 then slotDev = 1 end
    local gapDev = GAP_DEV
    if slotDev < GAP_DEV + 1 then gapDev = 0 end   -- squeezed: the gap is the first thing to go
    local barDev = slotDev - gapDev
    if barDev < 1 then barDev = 1 end
    -- The group's EXTENT is the bars plus the gaps BETWEEN them: the pitch's
    -- trailing gap is never drawn, so centring `n * slotDev` would sit the row
    -- one device pixel high of centre and the last bar would look 2 px short of
    -- the right margin at an odd slack.
    local extent = n * slotDev - gapDev
    local slack = plotDev - extent
    if slack < 0 then slack = 0 end
    return {
        n = n, scale = scale, devUi = devUi, plotDev = plotDev,
        slotDev = slotDev, barDev = barDev, gapDev = gapDev,
        usedDev = n * slotDev, extentDev = extent, startDev = math.floor(slack / 2),
        pitch = slotDev * devUi,                   -- UI units: one slot
        barW = barDev * devUi,                     -- UI units: the drawn bar
        gapUi = gapDev * devUi,
    }
end

--- QM-074: how many multiples of `step` sit STRICTLY inside (floor, ceiling),
--- and the first of them. Strict on purpose: the two ends are the axis labels'
--- own numbers (`S.maxFS` / `S.minFS`), and a mark at `ceiling` would print the
--- same value twice. Works on floats (a padded floor is `min * 0.98`), so the
--- two while-loops nudge a multiple that lands exactly on an end back inside
--- instead of trusting `floor`/`ceil` at the boundary. Returns count, firstK.
local function AxisSpan(step, floor, ceiling)
    step = tonumber(step) or 0
    floor, ceiling = tonumber(floor), tonumber(ceiling)
    if step <= 0 or not floor or not ceiling or ceiling <= floor then return 0, 0 end
    local k0 = math.floor(floor / step) + 1
    local k1 = math.ceil(ceiling / step) - 1
    while k0 * step <= floor do k0 = k0 + 1 end
    while k1 * step >= ceiling do k1 = k1 - 1 end
    if k1 < k0 then return 0, k0 end
    return k1 - k0 + 1, k0
end
GoldGraph.AxisSpan = AxisSpan

--- QM-074: the y-axis' marks, as ROUND gold values. The player asked for "a mark
--- every 10g"; the whole point of a scale is that its numbers are round, so a
--- span is never divided into N equal parts -- `floor` is `min * (1 - AXIS_PAD)`,
--- a padded number, and equal divisions of it print "7g 43s" labels.
---
--- `floor` / `ceiling` are the SAME pair the bars were measured with
--- (`GoldGraph.Scale`); `plotH` is the plot's UI height and `scale` the live
--- uiScale, because the 14-px rule below is a DEVICE-pixel rule (1 UI unit is
--- 1.5625 device px at 0.64, which is how QM-073's "1 px" gap became 1/2/1/2).
---
--- The rule, in order:
---   1. 10g. If 10g would draw more than AXIS_MAX_MARKS (8) labels, walk UP:
---      20g -> 50g -> 100g, the first that fits. Past 100g it doubles (a gold
---      page can hold thousands of gold; the card's candidate set stops at 100g,
---      this is the safety step for spans its set cannot describe).
---   2. A span under 3 * 10g cannot carry a 10g grid: walk DOWN to 5g, then 1g,
---      the first that puts at least one round value inside. A 0g87s span can
---      still straddle 22g, and that one label is worth drawing; a span with no
---      round gold in it gets NO mark (an invented one would be a lie).
---   3. If two labels would sit closer than AXIS_MIN_GAP device px, the step
---      moves UP (a gridline with a label on top of the next one is unreadable).
---      At uiScale 0.5 the plot is 130 device px tall, so 8 marks are 9 steps of
---      14.5 -- the <= 8 cap and the 14 px rule are the same constraint there.
---
--- Returns { step, count, values, ys, span }: `values` are copper, `ys` are whole
--- DEVICE pixel rows measured with the bars' own `GoldGraph.HeightOf` (the caller
--- converts them once with the layout's `devUi`, QM-073's rule for every drawn y).
function GoldGraph.AxisMarks(floor, ceiling, plotH, scale)
    floor, ceiling = tonumber(floor), tonumber(ceiling)
    plotH = tonumber(plotH) or PLOT_H
    scale = tonumber(scale) or 1
    if scale ~= scale or scale <= 0 then scale = 1 end
    local out = { step = GOLD_STEP, count = 0, values = {}, ys = {}, span = 0 }
    if not floor or not ceiling or ceiling <= floor then return out end
    local span = ceiling - floor
    out.span = span
    local step, count
    local baseCount = AxisSpan(GOLD_STEP, floor, ceiling)
    if baseCount > AXIS_MAX_MARKS then
        -- a large span: the first candidate ABOVE 10g that fits (20g, 50g, 100g)
        for i = 3, 1, -1 do
            local cand = AXIS_STEPS[i]
            local c = AxisSpan(cand, floor, ceiling)
            if c <= AXIS_MAX_MARKS then step, count = cand, c; break end
        end
        step = step or AXIS_STEPS[1]
        count = AxisSpan(step, floor, ceiling)
    elseif span < 3 * GOLD_STEP then
        -- a tiny span: 5g, then 1g -- the first with a mark inside
        for i = 5, 6 do
            local cand = AXIS_STEPS[i]
            local c = AxisSpan(cand, floor, ceiling)
            if c >= 1 and c <= AXIS_MAX_MARKS then step, count = cand, c; break end
        end
        step = step or AXIS_STEPS[6]
        count = AxisSpan(step, floor, ceiling)
    else
        step, count = GOLD_STEP, baseCount
    end

    local function draw(stepNow, countNow)
        local values, ys = {}, {}
        local _, k0 = AxisSpan(stepNow, floor, ceiling)
        for i = 1, countNow do
            local v = (k0 + i - 1) * stepNow
            values[i] = v
            local y = GoldGraph.HeightOf(v, floor, ceiling, plotH, GoldGraph.MIN_BAR_H)
            ys[i] = math.floor(y * scale + 0.5)      -- whole DEVICE row
        end
        return values, ys
    end

    local values, ys = draw(step, count)
    -- 3. the device-pixel label rule, and the pool's hard cap. One loop: a step
    -- that breaks either rule moves up to the next candidate, then doubles.
    for _ = 1, 12 do
        local tight = false
        for i = 2, #ys do
            if ys[i] - ys[i - 1] < AXIS_MIN_GAP then tight = true; break end
        end
        if count <= AXIS_MAX_MARKS and not tight then break end
        if count <= 1 and not tight then break end
        local nextStep
        for i = #AXIS_STEPS, 1, -1 do
            if AXIS_STEPS[i] > step then nextStep = AXIS_STEPS[i]; break end
        end
        step = nextStep or (step * 2)
        count = AxisSpan(step, floor, ceiling)
        values, ys = draw(step, count)
    end
    out.step, out.count, out.values, out.ys = step, count, values, ys
    return out
end

--- QM-074: one mark's label. Short gold ("40g") ONLY for a whole gold value --
--- `Coin(k, true)` truncates to the gold, so on a 5g step (20g50s, 21g50s) it
--- would print "20g", "20g" ... two different lines wearing one number. Anything
--- with silver or copper in it states the full coin text ("20g 50s"), which is
--- exactly the card's "1g 20s" rule for a step below 10g.
function GoldGraph.AxisLabel(value)
    value = tonumber(value) or 0
    if math.abs(value / 10000 - math.floor(value / 10000 + 1e-9)) < 1e-9 then
        return ns.Gold.Coin(value, true)
    end
    return ns.Gold.Coin(value)
end

--- QM-110: the ONE box width every y-axis gutter label wears -- the widest label
--- the axis is about to draw, clamped to the room left of the plot (the page's
--- left inset minus the gutter, so the box can never leave the page). `widths`
--- are INK widths in UI units, measured by DrawAxis on the labels' own face this
--- draw: the same text is 1/scale wider in UI units at a small uiScale, so the
--- answer is recomputed every draw and never cached. Pure: no frame, no state.
function GoldGraph.AxisBoxWidth(widths)
    local widest = 1
    for i = 1, #widths do
        local w = tonumber(widths[i])
        if w and w > widest then widest = w end
    end
    local room = PLOT_L - AXIS_GUTTER          -- 64
    return math.min(widest, room)
end

--- QM-074: the two end labels, in ONE place: the axis strings (S.maxFS /
--- S.minFS) and the mark rule that refuses to print one of them twice read the
--- same two functions (see DrawAxis).
function GoldGraph.CeilingLabel(ceiling)
    return ns.Gold.Coin(tonumber(ceiling) or 0, true)
end

function GoldGraph.FloorLabel(floor)
    floor = tonumber(floor) or 0
    return floor == 0 and "0" or ns.Gold.Coin(floor, true)
end

--- QM-072: where the fitted projection runs, in the plot's own pixels.
--- Starts at the newest MEASURED bar's top (`x` = that bar's drawn centre, `y` =
--- its height) and runs to where the fit crosses the target's own line, at
--- `etaSeconds` further along the axis. `layout` is the `GoldGraph.RowLayout`
--- Paint laid THIS draw out with -- the same table the bars were drawn from
--- (QM-073), never a second derivation of the pitch: a grouped-and-centred row
--- has no `(i-1) * slot + (slot-1)/2` centre, and re-deriving one is how the
--- line would drift off its own bar at a fractional scale.
---   * a bucket is `merged` hours of the drawn series (a 7d window is 168 hours
---     downsampled to MAX_BARS buckets), so the ETA becomes bars at THAT pitch;
---     etaSeconds / ROLLUP is only the count when one bar is one hour.
--- QM-099: ONE geometry. The segment ALWAYS ends where the fit crosses the
--- target (`x0 + (eta / perBar) * pitch`, `y1` = the target's own y). The axis'
--- width never defines the slope: `model.domain` (ProjectionDomain) exists to
--- make ROOM for the crossing, never to redefine it. The old branch that pinned
--- `x1` to `PLOT_W - PAD` was only right when the expansion happened to be
--- exactly the ETA's distance -- on a 7-day axis with a 2-day ETA it drew a
--- segment that disagreed with its own sentence and with the bars.
---   * only the DRAW clips. When the crossing is past the axis' right edge
---     (a capped fit, or an ETA longer than the room PROJ bought), the segment
---     stops ON that edge with the y the straight line has there and
---     `clipped = true` puts QM-072's arrowhead on it; nothing is drawn between
---     the edge and the crossing.
---   * the edge is the LAYOUT's own boundary (`startDev + buckets * slotDev`),
---     not `PLOT_W - PAD`: the row is centred (QM-073), so a wide domain ends
---     before the plot's frame and the forecast must stop with it.
--- nil for every state that has no crossing to draw: insufficient / flat /
--- falling (a line for a refusal would be a lie: the sentence carries the
--- reason), reached (nothing to cross), no target, no measured bar.
function GoldGraph.ProjectionLine(model, layout)
    if type(model) ~= "table" or model.off or model.empty then return nil end
    local proj = model.projection
    if type(proj) ~= "table" or proj.state ~= "ready" then return nil end
    local eta = tonumber(proj.etaSeconds)
    local target = tonumber(model.target)
    local targetY = tonumber(model.targetY)
    if not eta or eta < 0 or not target or target <= 0 or not targetY then return nil end
    local bars, heights = model.bars, model.heights
    if type(bars) ~= "table" or type(heights) ~= "table" then return nil end
    -- QM-065/QM-072: the newest MEASURED bar. A carried bar repeats a reading
    -- the fit already has -- it is inference, not a measurement, and the line
    -- must not claim the fit started from one.
    local index
    for i = #bars, 1, -1 do
        local bar = bars[i]
        if type(bar) == "table" and not bar.carried and GoldGraph.HasSample(bar) then
            index = i
            break
        end
    end
    if not index then return nil end
    local y0 = tonumber(heights[index])
    if not y0 or y0 <= 0 then return nil end
    -- QM-073: the drawn geometry, from the layout and nowhere else.
    if type(layout) ~= "table" then return nil end
    local slotDev, barDev = tonumber(layout.slotDev), tonumber(layout.barDev)
    local devUi, startDev, pitch = tonumber(layout.devUi), tonumber(layout.startDev), tonumber(layout.pitch)
    if not (slotDev and barDev and devUi and startDev and pitch) or pitch <= 0 then return nil end
    local x0 = (startDev + (index - 1) * slotDev) * devUi + (barDev * devUi) / 2
    local rollup = (type(ns.Gold) == "table" and tonumber(ns.Gold.ROLLUP)) or 3600
    local perBar = (tonumber(bars[index].merged) or 1) * rollup
    if perBar <= 0 then return nil end
    -- QM-099: the crossing, from the fit's own rate and nothing else.
    local dx = (eta / perBar) * pitch
    local y1 = (targetY >= PLOT_H) and (PLOT_H - 1) or targetY
    if y1 < 0 then y1 = 0 end
    local x1 = x0 + dx
    -- the axis' right edge, off the layout that drew the row (see above)
    local edge = PLOT_W - 1
    local dom = model.domain
    if type(dom) == "table" then
        local domainEdge = (startDev + dom.buckets * slotDev) * devUi
        if domainEdge < edge then edge = domainEdge end
    end
    if edge < x0 then edge = x0 end
    local clipped = false
    if x1 > edge then
        clipped = true
        if x1 > x0 then y1 = y0 + (edge - x0) * (y1 - y0) / (x1 - x0) end
        x1 = edge
    end
    if x1 < x0 then x1 = x0 end
    if y1 < 0 then y1 = 0 elseif y1 > PLOT_H - 1 then y1 = PLOT_H - 1 end
    return {
        x0 = x0, y0 = y0, x1 = x1, y1 = y1,
        clipped = clipped, expanded = (type(dom) == "table") or nil,
        index = index, slot = pitch, merged = perBar / rollup, edge = edge,
    }
end

--- QM-072: the dots of one dashed segment -- the drawing half of
--- `ProjectionLine`, and pure like it. Steps along the line (Chebyshev: one step
--- per pixel of its longer axis) and keeps a step when `k % DASH_PITCH` is an
--- ON step, so the dashes are the target rule's 2-on/3-off pitch measured along
--- the line rather than across the plot. A 1px dot per kept step is a 1 device
--- px line; the dots are what the pool holds.
function GoldGraph.DashPoints(x0, y0, x1, y1)
    local pts = {}
    x0, y0 = tonumber(x0) or 0, tonumber(y0) or 0
    x1, y1 = tonumber(x1) or 0, tonumber(y1) or 0
    local dx, dy = x1 - x0, y1 - y0
    local steps = math.max(math.ceil(math.abs(dx)), math.ceil(math.abs(dy)))
    if steps < 1 then return pts end
    local lastX, lastY
    for k = 0, steps do
        if (k % DASH_PITCH) < DASH_ON then
            local t = k / steps
            local x = math.floor(x0 + dx * t + 0.5)
            local y = math.floor(y0 + dy * t + 0.5)
            -- two steps can round to the same pixel; one dot, not two
            if x ~= lastX or y ~= lastY then
                pts[#pts + 1] = { x = x, y = y }
                lastX, lastY = x, y
            end
        end
    end
    return pts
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

--- The details section's rows: one per character in the purse ledger, richest
--- first, with the share of the account and where that number came from:
--- `live` for the character you are on (its purse was just read with
--- GetMoney()), the bare age (`14h`) for every other reading (QM-067 -- a purse
--- is a reading, and the row says when it was taken). QM-050: nothing but
--- characters -- the account total is exactly the sum of these rows.
--- QM-066: a row that owns an optimistic credit counts the credit as part of
--- its number (`copper` stays the purse that was actually read; `credit` is the
--- mail the account believes arrived, and `value` is the two added). The rows
--- still sum to the account total -- that is the point of putting the credit on
--- the row instead of over the bar.
--- Returns rows ({ name, copper, credit, value, share, live, at }), the account total.
function GoldGraph.DetailRows(model)
    model = type(model) == "table" and model or {}
    local snap = type(model.snapshot) == "table" and model.snapshot or {}
    local list, total = {}, 0
    for _, row in ipairs(type(snap.rows) == "table" and snap.rows or {}) do
        local copper = tonumber(row.copper)
        if type(row.name) == "string" and row.name ~= "" and copper then
            local credit = math.max(0, math.floor(tonumber(row.credit) or 0))
            list[#list + 1] = {
                name = row.name, copper = copper, credit = credit,
                value = copper + credit, live = row.live and true or false,
                at = tonumber(row.at),
            }
            total = total + copper + credit
        end
    end
    table.sort(list, function(a, b)
        if a.value == b.value then
            local la, lb = a.name:lower(), b.name:lower()
            if la == lb then return a.name < b.name end
            return la < lb
        end
        return a.value > b.value
    end)
    for i, entry in ipairs(list) do
        list[i] = {
            name = entry.name, copper = entry.copper, credit = entry.credit,
            value = entry.value, live = entry.live, at = entry.at,
            share = total > 0 and (entry.value / total * 100) or 0,
        }
    end
    return list, total
end

--- The details summary line: "52g 9s · 3 characters · 50 samples". QM-114:
--- numbers only -- the range is the highlighted chip and needs no word here, and
--- the provenance (QM-067: Facteur's own purse ledger) moved into this line's
--- tooltip (GoldGraph.NOTE) where a curious reader still finds it.
--- QM-066: `total` is already the account total (the rows carry their own
--- credits), so nothing is added here and no "incl." suffix is needed.
function GoldGraph.SummaryText(model, total)
    model = model or {}
    local n = tonumber(type(model.stats) == "table" and model.stats.count) or 0
    local money = ns.Gold.Coin(tonumber(total) or 0)
    local chars = #(GoldGraph.DetailRows(model))
    return ("%s · %d character%s · %d sample%s"):format(
        money, chars, chars == 1 and "" or "s", n, n == 1 and "" or "s")
end

--- QM-114: the gold column's text -- the purse that was READ, then (only when
--- the account believes mail arrived that the purse has not shown yet) the
--- credit as a SUFFIX in the accent, one space away: `46g 42s +1g 88s`. It is
--- never a column of its own and never the word "mail" (the row's tooltip says
--- it). The colour is an inline escape on the one string, so the column stays
--- one right-aligned number.
function GoldGraph.GoldText(row)
    row = type(row) == "table" and row or {}
    local text = ns.Gold.Coin(tonumber(row.copper) or 0)
    local credit = math.max(0, math.floor(tonumber(row.credit) or 0))
    if credit > 0 then
        local a = LiveAccent()
        local function hex(v)
            v = math.floor((tonumber(v) or 0) * 255 + 0.5)
            return math.max(0, math.min(255, v))
        end
        text = text .. (" |cff%02x%02x%02x+%s|r"):format(
            hex(a[1]), hex(a[2]), hex(a[3]), ns.Gold.Coin(credit))
    end
    return text
end

--- QM-114: the sentence the row's columns lost, for its tooltip:
--- "Amelia — purse 46g 42s, plus 1g 88s in the mail, read 14h ago" (and
--- "read live" for the character you are on).
function GoldGraph.RowTip(row, now)
    row = type(row) == "table" and row or {}
    local text = ("%s — purse %s"):format(tostring(row.name or "?"), ns.Gold.Coin(tonumber(row.copper) or 0))
    local credit = math.max(0, math.floor(tonumber(row.credit) or 0))
    if credit > 0 then
        text = text .. (", plus %s in the mail"):format(ns.Gold.Coin(credit))
    end
    if row.live then return text .. ", read live" end
    local at = tonumber(row.at)
    if not at then return text .. ", read at an unknown time" end
    return text .. (", read %s ago"):format(GoldGraph.AgeText(at, now))
end

--- QM-067: how old one purse reading is, in the shortest honest form: "3d",
--- "5h", "12m", "40s". The age is the whole point of the ledger -- a purse is
--- a reading, and the row that shows it must not imply it is live. The
--- formatter itself lives in Logic/Gold.lua so /fac gold and the page cannot
--- word the same age two ways.
function GoldGraph.Age(seconds)
    if type(ns.Gold) == "table" and type(ns.Gold.Age) == "function" then
        return ns.Gold.Age(seconds)
    end
    seconds = tonumber(seconds)
    if not seconds then return nil end
    if seconds < 0 then seconds = 0 end
    if seconds < 60 then return ("%ds"):format(math.floor(seconds)) end
    if seconds < 3600 then return ("%dm"):format(math.floor(seconds / 60)) end
    if seconds < 86400 then return ("%dh"):format(math.floor(seconds / 3600)) end
    return ("%dd"):format(math.floor(seconds / 86400))
end

--- QM-067: how old a purse that is not the character you are on is. QM-114:
--- the BARE token the age column prints -- "14h", "12m", "2d" -- with no "as of"
--- and no "ago" (the column is the age; the row's tooltip words it). The toon
--- being played never asks for this (its purse was read on the draw, so the
--- row prints `live`), and a reading with no timestamp prints "?" rather than
--- guessing an age.
function GoldGraph.AgeText(at, now)
    at = tonumber(at)
    if not at then return "?" end
    now = tonumber(now) or ((type(time) == "function") and time() or 0)
    return tostring(GoldGraph.Age(now - at) or "?")
end

-- QM-067 / QM-114: the provenance the summary line used to print, now the
-- summary's TOOLTIP, verbatim. Every number is a purse reading Facteur took
-- itself; the age on each row says when. QM-050: the account is the characters.
GoldGraph.NOTE = "Figures read from your own purses; one row per character, summed."
-- QM-043 / QM-114: the legend has to say what the baseline tick means, or the
-- reader reads a gap as broken spacing all over again. One short muted clause
-- in the foot band, and it exists ONLY while the draw has put at least one dash
-- on the plot (Paint decides; no dashes, no legend, no empty gap).
GoldGraph.GAP_NOTE = "dash = no sample"
-- The page's footnote sentence is NOTE now (it moved into the summary's tooltip),
-- so `FULL_NOTE` -- the name goldgraph [15] pins ("the footnote speaks about
-- characters, not an account bank") -- is that same sentence. The legend is a
-- separate string (GAP_NOTE) and is no longer concatenated into it.
GoldGraph.FULL_NOTE = GoldGraph.NOTE
GoldGraph.WINDOW_TITLE = "by character"
GoldGraph.DET_MAX = DET_MAX
-- QM-067: an empty ledger is not an error and not a missing addon -- it is the
-- honest state of an account Facteur has not seen a purse on yet. One plain
-- line, no fix-it instruction beyond "log in", no throw.
GoldGraph.NO_READINGS_TEXT = "no readings yet"
GoldGraph.NO_READINGS_NOTE = "log in on a character and Facteur reads its purse - no other addon needed."
GoldGraph.NO_SOURCE_FOOTER = "no readings yet"

--- Everything one draw needs, from the saved history for the series and from
--- the purse ledger for the account as it stands now. Never throws on an empty
--- model.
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
    -- QM-048: the saved target (0 = off). It goes into the SAME Scale the bars
    -- use, so the line and the bars can never disagree about where a value is.
    local target = 0
    if type(ns.Gold.Target) == "function" then
        local okT, v = pcall(ns.Gold.Target)
        if okT and tonumber(v) then target = math.max(0, math.floor(tonumber(v))) end
    end
    -- QM-063: the time-to-target projection, computed from THIS range's series
    -- on every draw -- a range click, a new sample or a re-scale all come down
    -- to Paint, so nothing here is ever carried across ranges.
    -- QM-089: it is read BEFORE the heights now, because the PROJ switch decides
    -- whether the y-axis has to carry the target for this draw.
    local proj = nil
    if type(ns.Gold.Projection) == "function" then
        local okP, got = pcall(ns.Gold.Projection, range, now)
        if okP and type(got) == "table" then proj = got end
    end
    -- QM-111: ONE switch. OFF is the fixed span the player picked -- no domain,
    -- no trail, no sentence (the target rule keeps its own 2x pin and note). ON
    -- *and* a ready fit builds QM-099's 7-day floor and buys room for the fit's
    -- own crossing, so the whole dashed line is drawn; every refusal state still
    -- draws nothing and still says why, and an ETA past the cap keeps the capped
    -- axis and the clip + arrowhead.
    local eta = GoldGraph.Eta()
    local projReady = type(proj) == "table" and proj.state == "ready"
    local useEta = eta and projReady and target > 0
    local domain
    if useEta then
        local newest
        for i = #bars, 1, -1 do
            local bar = bars[i]
            if type(bar) == "table" and not bar.carried and GoldGraph.HasSample(bar) then
                newest = i
                break
            end
        end
        local rollup = (type(ns.Gold) == "table" and tonumber(ns.Gold.ROLLUP)) or 3600
        local perBar = newest and ((tonumber(bars[newest].merged) or 1) * rollup) or rollup
        local rsp = type(ns.Gold.RANGES) == "table" and ns.Gold.RANGES[range] or nil
        domain = GoldGraph.ProjectionDomain(#bars, perBar, proj.etaSeconds, rsp, true)
    end
    -- QM-111/QM-112: with ETA on and a line to draw, the ceiling must contain
    -- the target or the line has nowhere to end. `carryTarget` is that ONE fact
    -- and nothing else: a ready fit that extended the axis (`domain ~= nil`,
    -- which already means ETA is on). With no fit, QM-048/QM-057 stay in force:
    -- a target within 2x pulls the ceiling up to itself, and one beyond 2x stays
    -- pinned with the header's "off chart" note.
    local carryTarget = (domain ~= nil)
    local heights, lo, hi, floor, ceiling = GoldGraph.Heights(bars, PLOT_H, MIN_BAR_H, axis, target, carryTarget)
    -- QM-112: when the ceiling already carries the target (a ready fit widened
    -- the axis), nothing is pinned and the line is at its true height. Otherwise
    -- a target past 2x the data stays pinned AND the header says "off chart"
    -- (TargetNote) -- the two answers to the same question.
    local pinned = false
    if target > 0 and not carryTarget then pinned = GoldGraph.TargetPinned(target, hi) end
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
    -- QM-089: a page with no chart at all (no purse source) does not widen its
    -- axis -- the empty message owns the plot, and a divider there would mark a
    -- boundary between two kinds of nothing.
    if not snap.ok then domain = nil end
    -- QM-058: no alphabetical slot map any more. A segment's colour is its
    -- POSITION in the stack (purse order), resolved per draw by SegColor from
    -- the live accent -- so a theme change repaints without a rebuild and the
    -- chart never keeps a stale palette.
    -- QM-066: the account total already includes the optimistic per-toon credit
    -- (Gold.Snapshot's `total`); `known` and `credit` are the split, so a header
    -- or a debug line can say how much of the number is a purse and how much is
    -- a mail the account believes arrived. Nothing is drawn for it: the stack is
    -- the characters, and a credit belongs to one of them.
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
        -- QM-089: the x-domain the switch asked for -- nil while it is off or
        -- while the fit has no crossing to draw, so "expanded" is one fact the
        -- layout, the line and the divider all read (never three guesses).
        domain = domain,
        -- QM-112: whether the line is off the chart -- the header note's ONE
        -- condition (a target past the 2x pin with no ready fit carrying it).
        targetOffChart = pinned,
        -- QM-111: the ONE trend/axis switch as this draw saw it (the chip's
        -- active box, the /fac debug line and "did the domain expand" all read
        -- this one fact).
        eta = eta,
        empty = stats.count < 2,
        now = now, span = ns.Gold.RANGES[range], at = {},
        -- QM-066: `total` is the account as the player reads it (purses plus the
        -- optimistic credits); `known` is the purses alone, exactly what the
        -- Snapshot summed, and `credit` is the difference.
        snapshot = snap, off = not snap.ok,
        known = tonumber(snap.known) or 0,
        credit = tonumber(snap.credit) or 0,
        total = tonumber(snap.total) or 0,
    }
end

-- ----------------------------------------------------------------- drawing

local function Solid(parent, layer, sub, col, alpha, name)
    -- The 4th CreateTexture argument is a draw sublevel, hard-capped to [-8, 7]
    -- on Forever: past it the whole Build aborts silently. Clamp it here.
    -- QM-072: `name` is optional -- the projection's pool is NAMED so the theme
    -- audit and the target-line helpers can tell its 1px accents from the
    -- target rule's 1px-clipped last dash instead of guessing from size.
    local t = parent:CreateTexture(name, layer or "BACKGROUND", nil,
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

local function FS(parent, template, role, name)
    local fs = ns.FontString(parent, name, "OVERLAY", template)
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

--- QM-114: the one-sentence tooltip the details block's hit frames wear (a row's
--- "Amelia — purse ..." line, the summary's provenance line). The frame carries
--- its sentence as `__tip` (DrawDetails writes it on every draw); no sentence,
--- no tooltip. A GoldGraph field, not a chunk local: this file is close to the
--- chunk's local ceiling.
function GoldGraph.TextTip(self)
    local text = type(self) == "table" and self.__tip or nil
    if type(text) ~= "string" or text == "" then return end
    TipHide()
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(text, 1, 1, 1, true)
    GameTooltip:Show()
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
                -- QM-073: the outline is the BAR's rect -- the slot minus the
                -- gap, in UI units, straight from the layout (never __slot-1,
                -- which is only right when one UI unit is one device pixel).
                local barW = tonumber(self.__barW)
                if not barW then barW = math.max(1, (tonumber(self.__slot) or 1) - 1) end
                box.frame:SetSize(barW, top)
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

--- QM-039: the details section -- one row per character (swatch · name · gold ·
--- share of the account · age), then the summary line. QM-114: numbers only; the
--- sentences are tooltips (GoldGraph.TextTip on each row's and the summary's hit frame).
--- Reads the SAME model the bars do, so the swatch and the band are one colour.
--- QM-067: with no readings at all (an empty purse ledger) the section draws NO
--- numbers at all -- the page's own message is the whole state.
local function DrawDetails(model)
    local det = S.det
    if not det then return end
    if model.off then
        S.detSummary:Hide()
        S.detSummaryHit.__tip = nil
        S.detSummaryHit:Hide()
        for i = 1, DET_MAX do
            local r = S.detRows[i]
            if not r then break end
            r.swatch:Hide()
            r.name:Hide() ; r.gold:Hide() ; r.share:Hide() ; r.seen:Hide()
            r.hit.__tip = nil
            r.hit:Hide()
        end
        return
    end
    local rows, total = GoldGraph.DetailRows(model)
    S.detSummary:SetText(GoldGraph.SummaryText(model, total))
    S.detSummary:Show()
    -- QM-114: the provenance sentence lives in the summary's tooltip.
    S.detSummaryHit.__tip = GoldGraph.NOTE
    S.detSummaryHit:Show()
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
            -- QM-114: the purse that was read, plus the mail the account
            -- believes arrived but the purse has not shown yet as an accent
            -- SUFFIX (`46g 42s +1g 88s`) -- the same number the row summed
            -- into the account total, never a column of its own.
            r.gold:SetText(GoldGraph.GoldText(row))
            r.gold:Show()
            r.share:SetText(("%.1f%%"):format(row.share))
            r.share:Show()
            -- QM-067: `live` only for the character you are on -- its purse was
            -- read on THIS draw. Everyone else shows the age of their last
            -- reading: a purse is a reading, and QM-046's "never an age" rule
            -- existed only because the source had no timestamp to show.
            -- QM-114: a BARE token (`14h`); `live` stays a word because a blank
            -- there reads as a missing value.
            local from
            if row.live then
                from = "live"
            else
                from = GoldGraph.AgeText(row.at, model.now)
            end
            r.seen:SetText(from)
            r.seen:Show()
            -- ...and the sentence the columns lost rides on the row's tooltip.
            r.hit.__tip = GoldGraph.RowTip(row, model.now)
            r.hit:Show()
        elseif overflow > 0 and i == shown + 1 then
            r.swatch:Hide()
            r.name:SetText(("+%d more toon%s"):format(overflow, overflow == 1 and "" or "s"))
            r.name:Show()
            r.gold:SetText("") ; r.gold:Show()
            r.share:SetText("") ; r.share:Show()
            r.seen:SetText("") ; r.seen:Show()
            r.hit.__tip = nil
            r.hit:Hide()
        else
            r.swatch:Hide()
            r.name:Hide() ; r.gold:Hide() ; r.share:Hide() ; r.seen:Hide()
            r.hit.__tip = nil
            r.hit:Hide()
        end
    end
end
GoldGraph.DrawDetails = DrawDetails

--- QM-048/QM-111: the target line. A 1px rule across the plot at the target's
--- own y (the SAME floor/ceiling pair the bars were measured with), dashed LONG
--- -- 6 px on, 4 px off -- so it reads as a reference rule and never as the
--- forecast's short dotted trail. Right-aligned label in the dim text step. The
--- dashes are the pool BuildPage made; a redraw only moves/shows/hides them --
--- it never creates a texture. Nothing draws with no target, no history, or no
--- source: the line is a reference mark, never a claim of data.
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
        local x = (i - 1) * TARGET_DASH_PITCH
        local w = TARGET_DASH_ON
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

--- QM-110: the ink width of one gutter label, in UI units, measured on the hidden
--- probe string BuildPage made on the labels' own face (GameFontNormalSmall,
--- "meta"). 0 with no probe (a page that has not been built), which
--- AxisBoxWidth floors at 1.
local function AxisInk(text)
    local probe = S.axisProbe
    if type(probe) ~= "table" then return 0 end
    probe:SetText(text)
    return tonumber(probe:GetStringWidth()) or 0
end

--- QM-074: the graded y-axis. One 1-DEVICE-px hairline per round 10g value (or the
--- step the span chose: GoldGraph.AxisMarks) across the plot, with its number in
--- the left gutter. The pool was built in BuildPage -- 8 textures + 8 strings --
--- so a redraw only moves, paints and shows them, never creates one (QM-048's
--- rule, and the card's acceptance 6).
---
--- The ORDER is the point, and it is stated in the two draw layers rather than in
--- call order: the marks are BACKGROUND textures of the plot, the bars are ARTWORK
--- textures of child FRAMES of the plot (a child frame always draws above its
--- parent), so a gridline can never cover a bar. The target's dashes and the
--- projection's dots are ARTWORK of the plot itself, so they draw OVER a mark:
--- that is the card's preferred answer to "a mark within 10 px of a dash" -- the
--- dash wins, no mark is skipped, and the target is still the one mark that reads
--- as a line of its own.
local function DrawAxis(model)
    local pool, labels = S.axisTex, S.axisFS
    if type(pool) == "table" then for i = 1, #pool do pool[i]:Hide() end end
    if type(labels) == "table" then for i = 1, #labels do labels[i]:Hide() end end
    S.axisShown, S.axisStep = 0, nil
    if type(model) ~= "table" or model.off or model.empty then
        if type(model) == "table" then model.axisStep = nil end
        return
    end
    local L = S.layout
    if type(L) ~= "table" or not S.plot then return end
    local marks = GoldGraph.AxisMarks(model.floor, model.ceiling, PLOT_H, L.scale)
    -- the chosen step is part of the model: the suite asserts it, /fac debug
    -- reports it, and both read the same answer the draw just used.
    model.axisStep = marks.step
    S.axisStep = marks.step
    local alpha = TextAlpha("section") * AXIS_INK
    local endFloor = GoldGraph.FloorLabel(model.floor)
    local endCeil = GoldGraph.CeilingLabel(model.ceiling)
    local n = math.min(marks.count, type(pool) == "table" and #pool or 0,
        type(labels) == "table" and #labels or 0)
    -- QM-110, pass 1: pick the marks that earn a label and MEASURE every label
    -- the gutter is about to hold -- those marks AND the two end labels -- on
    -- the probe (the labels' own face). The widths are UI units at THIS draw's
    -- scale, so nothing here is cached: a UI_SCALE_CHANGED repaint lands here
    -- again and measures the same text wider.
    local keep = {}
    local widths = { AxisInk(endFloor), AxisInk(endCeil) }
    for i = 1, n do
        local v = marks.values[i]
        local text = GoldGraph.AxisLabel(v)
        -- both ends own their number. A mark never duplicates an end VALUE (the
        -- rule keeps marks strictly inside), but in a sub-gold column it can
        -- repeat an end's TEXT: the page prints a 22g21s ceiling as "22g" (the
        -- axis labels have always truncated to the gold), and a 22g mark would
        -- say "22g" 17 px lower. The end keeps the number; the mark's hairline
        -- that close to the top edge was not worth reading anyway.
        if text ~= endFloor and text ~= endCeil and #keep < #pool and #keep < #labels then
            keep[#keep + 1] = { i = i, text = text }
            widths[#widths + 1] = AxisInk(text)
        end
    end
    if S.axisProbe then S.axisProbe:SetText("") end
    local boxW = GoldGraph.AxisBoxWidth(widths)
    -- A zero measurement (a client that answers 0 for a hidden string, or a page
    -- built without the probe) must never become a 1-unit box: the room is the
    -- safe answer, because the box only ever CLIPS and a wide right-justified box
    -- paints nothing. Measured ink is what the suite pins; this is the fallback.
    if boxW <= 1 then boxW = PLOT_L - AXIS_GUTTER end
    -- the max / min labels wear the SAME box as the marks: one width, one rule.
    S.maxFS:SetWidth(boxW)
    S.minFS:SetWidth(boxW)
    -- pass 2: place them.
    local shown = 0
    for _, m in ipairs(keep) do
        shown = shown + 1
        -- QM-073's unit rule: the y was computed in DEVICE rows, so it
        -- converts back exactly once -- the hairline is 1 device px, never
        -- "1 UI unit" (which is 1.5625 at the player's 0.64 and draws as
        -- 1 px / 2 px rows).
        local y = marks.ys[m.i] * L.devUi
        local tex = pool[shown]
        tex:ClearAllPoints()
        tex:SetPoint("BOTTOMLEFT", S.plot, "BOTTOMLEFT", 0, y)
        tex:SetSize(L.plotDev * L.devUi, L.devUi)
        ns.PaintTex(tex, C.text, alpha)
        tex:Show()
        local fs = labels[shown]
        fs:SetText(m.text)
        fs:SetWidth(boxW)
        fs:ClearAllPoints()
        -- RIGHT anchors the box's vertical MIDDLE on the hairline, and y is a
        -- distance from the plot's BOTTOM (the same y the hairline got, in
        -- device rows) -- so the relative point must name that same origin.
        -- QM-113: "LEFT" is the edge's vertical MIDDLE, not its foot: it
        -- resolved every number PLOT_H / 2 above its gridline and painted the
        -- top half of the axis over the page header. AXIS_GUTTER is the same
        -- gutter the max / min labels sit in.
        fs:SetPoint("RIGHT", S.plot, "BOTTOMLEFT", -AXIS_GUTTER, y)
        fs:Show()
    end
    S.axisShown = shown
end
GoldGraph.DrawAxis = DrawAxis

--- QM-063: the projection line, in the footer band. It is rebuilt from the
--- model on every draw -- the model carries the projection THIS range just
--- answered -- so a range click, a new sample, a UI-scale change or a theme
--- refresh can never show a stale ETA. No target and no source both hide it.
--- QM-072: and it is now DRAWN: the same call paints the sentence and the dashed
--- accent segment, from one geometry answer. The pool was built in BuildPage, so
--- a redraw moves/paints/shows -- it never creates a texture (QM-048's rule), and
--- the arrowhead is part of the same pool story.
local function HideAll(pool)
    if type(pool) ~= "table" then return end
    for i = 1, #pool do pool[i]:Hide() end
end

local function DrawProjection(model)
    local dots, arrow = S.projDots, S.projArrow
    HideAll(dots)
    HideAll(arrow)
    -- QM-089: the measured / predicted divider and its one label. Hidden on every
    -- path first, so a range click or a refusal can never leave one behind.
    if S.nowDiv then S.nowDiv:Hide() end
    if S.nowFS then S.nowFS:Hide() end
    S.nowShown, S.nowX = 0, nil
    S.projDotsShown, S.projArrowShown, S.projLine = 0, 0, nil
    -- QM-111: OFF is neither -- no trail, no arrow, no sentence, no divider.
    -- (The target rule is a different switch and draws on its own path.)
    local showEta = type(model) == "table" and model.eta == true
    local line, dom
    if showEta and not model.off and not model.empty then
        -- QM-073: the row Paint laid out THIS draw -- the same table the bars
        -- were drawn from, never a pitch re-derived here.
        dom = model.domain
        line = GoldGraph.ProjectionLine(model, S.layout)
    end
    local fs = S.projFS
    local text
    if showEta and type(model) == "table" and not model.off then
        text = GoldGraph.ProjectionText(model.projection, model.target,
            line ~= nil and line.clipped or false,
            (type(dom) == "table" and dom.capped and dom.capText) or nil)
    end
    if fs then
        if type(text) == "string" and text ~= "" then
            fs:SetText(text)
            fs:Show()
        else
            fs:Hide()
        end
    end
    -- QM-089: ONE device px between the measured hours and the predicted ones,
    -- at the boundary the expanded row laid out -- read off the layout's own
    -- arithmetic (QM-073), never a second derivation of the pitch. In the skin's
    -- divider step, and labelled once ("now") at the foot of the line.
    local L = S.layout
    if type(dom) == "table" and S.plot and type(L) == "table" then
        local x = (L.startDev + dom.history * L.slotDev) * L.devUi
        if x > PLOT_W - 1 then x = PLOT_W - 1 end
        if x < 0 then x = 0 end
        S.nowX = x
        if S.nowDiv then
            S.nowDiv:ClearAllPoints()
            S.nowDiv:SetPoint("BOTTOMLEFT", S.plot, "BOTTOMLEFT", x, 0)
            S.nowDiv:SetSize(L.devUi, PLOT_H)      -- 1 DEVICE px wide, at every scale
            ns.PaintTex(S.nowDiv, C.divider, nil)   -- the token's OWN alpha (the divider step)
            S.nowDiv:Show()
            S.nowShown = 1
        end
        if S.nowFS then
            S.nowFS:ClearAllPoints()
            S.nowFS:SetPoint("BOTTOMLEFT", S.plot, "BOTTOMLEFT", x + 2 * L.devUi, 0)
            S.nowFS:Show()
        end
    end
    if not line or not S.plot then return end
    S.projLine = line
    -- the accent is read at draw time (QM-035 rewrites the token in place), so a
    -- theme change repaints the forecast with the bars.
    local accent = LiveAccent()
    local shown = 0
    if type(dots) == "table" then
        for _, p in ipairs(GoldGraph.DashPoints(line.x0, line.y0, line.x1, line.y1)) do
            shown = shown + 1
            local tex = dots[shown]
            if not tex then break end   -- the pool covers the longest segment; never grow it
            tex:ClearAllPoints()
            tex:SetPoint("BOTTOMLEFT", S.plot, "BOTTOMLEFT", p.x, p.y)
            tex:SetSize(1, 1)
            ns.PaintTex(tex, accent, PROJ_ALPHA)
            tex:Show()
        end
    end
    S.projDotsShown = shown
    if not line.clipped or type(arrow) ~= "table" then return end
    -- the crossing is off the plotted window: the line ends on the right edge and
    -- a chevron says "it goes on". The axis is not reseated for it.
    local arrowShown = 0
    for i = 1, #arrow do
        local off = PROJ_ARROW[i]
        local tex = arrow[i]
        if not off or not tex then break end
        tex:ClearAllPoints()
        tex:SetPoint("BOTTOMLEFT", S.plot, "BOTTOMLEFT",
            math.max(0, line.x1 + off[1]), math.max(0, line.y1 + off[2]))
        tex:SetSize(1, 1)
        ns.PaintTex(tex, accent, PROJ_ALPHA)
        tex:Show()
        arrowShown = arrowShown + 1
    end
    S.projArrowShown = arrowShown
end
GoldGraph.DrawProjection = DrawProjection

--- Lay `model` out on the plot. Never throws on an empty model.
local function Paint(model)
    local f = S.frame
    if not f then return end
    local bars = model.bars
    local n = #bars
    S.draws = S.draws + 1
    S.model = model
    -- QM-073: the bar row is laid out ONCE, here, in WHOLE DEVICE PIXELS, and
    -- everything that reads the plot's horizontal geometry reads THIS table: the
    -- bars, the projection (DrawProjection runs below, from the same S.layout)
    -- and QM-064's hover outline via hit.__slot/__barW. A slot floored in UI
    -- units is a fractional device pitch at 0.64, which the client rasterises as
    -- alternating 1 px / 2 px gaps -- the player's report. The draw calls run
    -- before the bar loop, so a pitch read off hit.__slot would be the PREVIOUS
    -- draw's on a range change.
    -- QM-089: with the PROJ switch on the row is laid out across the EXPANDED
    -- domain (history + the ETA's bars), so the real bars keep their width and
    -- sit at the left of it, under the measured hours, and nothing is stretched
    -- to fill the forecast. The bar loop below still runs over the real buckets
    -- only: a future bucket has no bar, no hit frame and no tooltip.
    local L = GoldGraph.RowLayout((model.domain and model.domain.buckets) or n, GoldGraph.UIScale())
    S.layout = L
    S.slot = L.pitch

    -- QM-048: the reference line draws before the branches below, so the empty,
    -- no-source and no-target states all take the same "hidden" path.
    DrawTarget(model)
    -- QM-074: the graded y-axis, from the same floor/ceiling pair and the same
    -- layout (its marks are BACKGROUND on the plot, so the bars -- ARTWORK of
    -- child frames -- and the target's dashes -- ARTWORK of the plot -- both draw
    -- over them). Runs before the branches below: an empty or no-source model
    -- only hides the pool.
    DrawAxis(model)
    -- QM-063: and the projection line beside the sample stats, from the same
    -- model -- one draw path for the chart and its footnote.
    DrawProjection(model)

    -- QM-067: the band carries the account total from the purse ledger. With an
    -- empty ledger it carries no number at all -- a 0 would read as an empty
    -- account, which is exactly the kind of guess QM-046 deleted and QM-067
    -- keeps out.
    S.current:SetText(model.off and "-" or ns.Gold.Coin(model.total or 0))
    S.footer:SetText(model.off and GoldGraph.NO_SOURCE_FOOTER or GoldGraph.FooterText(model.stats))
    -- QM-114: the dash legend exists ONLY when this draw puts at least one dash
    -- (a bucket with no sample) on the plot. An empty / no-source model returns
    -- below before any bar is drawn, so it has none by construction. The legend
    -- is decided HERE, before the plan, so the band measures what it will show.
    local dashes = 0
    if not model.off and not model.empty then
        for i = 1, n do
            if not GoldGraph.HasSample(bars[i]) then dashes = dashes + 1 end
        end
    end
    S.gapCount = dashes          -- NOT S.dashes: that is the target rule's texture pool
    if dashes > 0 then
        S.legend:SetText(GoldGraph.GAP_NOTE)
        S.legend:Show()
    else
        S.legend:SetText("")
        S.legend:Hide()
    end
    -- QM-076: every band string is written now, so the plan is measured against
    -- what they SAY: a projection long enough to collide with the stats (and the
    -- legend) takes a row of its own. The plot does not move (it is anchored on
    -- the band's reserve) -- acceptance 6.
    GoldGraph.Relayout(false)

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
    -- QM-112: the ONE view switch (ETA) is shown only when there is something
    -- to scale TO and a chart to scale (a target and a drawn plot): with no
    -- target it would be a switch that appears to act and does not, and over the
    -- empty or no-source message it would act on nothing. `chartable` gates the
    -- off-chart note too, so both halves of the header agree on one condition.
    local chartable = (not model.off) and (not model.empty) and tonumber(model.target) ~= nil
    -- QM-111: the ETA switch, in the same language as the range and axis chips:
    -- its accent box says the trend is being drawn and the axis widened to its
    -- crossing.
    local etaChip = S.etaChip
    if etaChip then
        etaChip:SetShown(chartable and true or false)
        if chartable then
            Skin("ChipActive", etaChip, model.eta == true)
            Tint(etaChip.label, model.eta and C.text or C.textMuted)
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

    -- QM-067: an empty ledger draws one honest line instead of a chart: there
    -- is nothing to plot, nothing to sum, and nothing wrong -- Facteur has just
    -- never seen a purse on this account yet.
    if model.off then
        S.emptyFS:SetText(GoldGraph.NO_READINGS_TEXT .. "\n" .. GoldGraph.NO_READINGS_NOTE)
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
    S.maxFS:SetText(GoldGraph.CeilingLabel(model.ceiling))
    -- QM-110: state the ends' visibility with the number: the page's Hide/Show
    -- cycle (Tabs hides every page at install) leaves a child's own shown flag as
    -- the stub and the client both read it, so a label that carries a number is
    -- shown here, never left to the parent's inheritance.
    S.maxFS:Show()
    -- QM-040: the bottom label names the axis BASE, so the reader never has to
    -- guess which mode is on: a plain 0 on the zero-based axis, otherwise the
    -- padded floor (2% under the series minimum) in gold.
    S.minFS:SetText(GoldGraph.FloorLabel(model.floor))
    S.minFS:Show()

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
        -- QM-073: the slot's left edge comes back from DEVICE pixels ONCE, and
        -- the hit frame IS the bar (barDev wide), not the slot: the space it
        -- leaves before the next hit frame is the gap, exactly GAP_DEV device px
        -- at every scale.
        local x = (L.startDev + (i - 1) * L.slotDev) * L.devUi
        hit:SetPoint("BOTTOMLEFT", S.plot, "BOTTOMLEFT", x, 0)
        hit:SetSize(L.barW, PLOT_H)
        -- QM-064's hover outline reads these: the PITCH (one bar + its gap, the
        -- same number the projection is drawn on) and the bar's own width.
        hit.__slot = L.pitch
        hit.__barW = L.barW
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
        -- QM-058: the bar is a stack, bottom-up, one band per character; the
        -- band's colour is its POSITION in that stack (1 = the accent).
        -- QM-066: the bar's height is the bucket's total, which already carries
        -- its optimistic credit, and Stack scales the characters to the bar --
        -- so a credited hour is the same stack, slightly taller, with no extra
        -- mark. There is nothing to draw for money the account believes arrived.
        local segs = gap and {} or GoldGraph.Stack(bars[i], h)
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
                -- QM-073: the bar is the layout's device-exact width, so the
                -- space it leaves in the slot is exactly GAP_DEV device px at
                -- EVERY scale -- that space IS the gap the player saw flicker.
                tex:SetSize(L.barW, seg.h)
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
                    tex:SetSize(L.barW, 1)
                    ns.PaintTex(tex, ground, 1)
                    tex:Show()
                end
            end
        end
        for k = hairShown + 1, #b.hair do b.hair[k]:Hide() end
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
            tex:SetSize(L.barW, MIN_BAR_H)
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
    -- QM-067: nothing is remembered before a draw -- the model reads the purse
    -- ledger (Gold.Snapshot) itself, so revealing the page shows every purse as
    -- it stands right now, with the character you are on read live.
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
--- read as a view switch next to the range chips). `width` is optional (nil =
--- the standard range chip); QM-112 keeps it for a view switch whose word ever
--- outgrows 38.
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

-- ------------------------------------------- QM-076: the foot band, measured

--- WCAG's contrast RATIO between an INK and the colour behind it (1..21), out
--- of the relative luminance QM-058 already computes for the ramp. The page's
--- ink tokens are WHITE AT AN ALPHA (Skin.T: text 1.0, textDim/textMuted 0.53,
--- textSection 0.41), so alpha IS part of the contrast: the ink is composited
--- over the ground first, then both luminances are taken. Comparing raw RGB
--- would score a 41 %-alpha footnote at 19:1 to a near-black page and hide
--- exactly the step the player cannot read -- which is the report.
local function Over(col, ground)
    ground = (type(ground) == "table") and ground or { 0, 0, 0, 1 }
    local a = tonumber(col and col[4]) or 1
    if a >= 1 then return col end
    local function mix(i)
        return a * (tonumber(col and col[i]) or 0) + (1 - a) * (tonumber(ground[i]) or 0)
    end
    return { mix(1), mix(2), mix(3), 1 }
end
GoldGraph.Over = Over

function GoldGraph.Contrast(ink, ground)
    local la = GoldGraph.RelLum(Over(ink, ground))
    local lb = GoldGraph.RelLum(ground)
    if la < lb then la, lb = lb, la end
    return (la + 0.05) / (lb + 0.05)
end

--- QM-076: the band's ink -- the BRIGHTEST of the skin's muted steps that still
--- answers FOOT_CONTRAST_MIN (4.5:1) against the page ground. `textDim` is the
--- brightest a footnote may go, `textMuted` the dimmest; the muted step the page
--- shipped with was the wrong one BY THE NUMBER, not by taste, so the choice is
--- made here and the ratio is published with it. A theme whose panel is light
--- enough to fail both falls back to full-strength `text`: legible beats muted.
function GoldGraph.FootInk(ground)
    ground = (type(ground) == "table") and ground or C.bg
    local steps = { { C.textDim, "textDim" }, { C.textMuted, "textMuted" } }
    for i = 1, #steps do
        local col = steps[i][1]
        if type(col) == "table" then
            local ratio = GoldGraph.Contrast(col, ground)
            if ratio >= GoldGraph.FOOT_CONTRAST_MIN then
                return col, ratio, steps[i][2]
            end
        end
    end
    return C.text, GoldGraph.Contrast(C.text, ground), "text"
end

--- QM-076: `FOOT_PX` physical pixels as a WHOLE UI line box. This is only the
--- line term (so a wrapped block can be counted in lines); the OUTLINE charge is
--- Skin.TextBox's, below -- this file never re-states that rule.
local function FootLine(scale)
    local s = tonumber(scale) or 1
    if s ~= s or s <= 0 then s = 1 end
    local n = math.ceil(FOOT_PX / s - 1e-9)
    if n < 1 then n = 1 end
    return n
end

--- QM-076: the box ONE line of a foot string needs, in UI units. Box() is the
--- page's ONE box rule (QM-062/QM-070): it takes Skin.TextBox -- ceil(line box)
--- + the outline's 2 PHYSICAL px -- and never less than the headroom audit's
--- line + 2 UI units a side, because a box that is exactly the ink gives the
--- bottom row away. Using THAT helper is the point: the band must not state a
--- second outline rule of its own (ctafit fails a boxed outlined string at
--- uiScale 1.25 when only Skin.TextBox's 2 device px are reserved). Before the
--- strings exist (module load) the same rule runs on the band's own face -- all
--- three rows are OUTLINED by construction (FootString).
local function FootBox(fs, scale)
    if type(fs) == "table" and type(fs.SetHeight) == "function" then
        Box(fs, "body")
        local h = tonumber(fs:GetHeight())
        if h then return h end
    end
    return FootLine(scale) + 4
end

--- QM-076: put the measuring face on the probe -- the same face, size and flags
--- as the string it is about to measure, so the wrap the band reserves is the
--- wrap the renderer draws.
local function SameFace(probe, fs)
    if type(probe) ~= "table" or type(fs) ~= "table" then return end
    if type(probe.SetFont) ~= "function" or type(fs.GetFont) ~= "function" then return end
    local ok, face, size, flags = pcall(fs.GetFont, fs)
    if ok and type(face) == "string" and face ~= "" then
        pcall(probe.SetFont, probe, face, tonumber(size) or 12, flags or "")
    end
end

--- QM-076: how many lines `text` takes in `avail` UI units, wrapped at spaces and
--- measured with the CLIENT's own metric through a hidden probe fontstring. The
--- gap note is 106 characters at 8 physical px -- wider than the page at uiScale
--- 0.64 -- so "one note row" was never one row, and a reserve of one line is the
--- clip again, one row up.
local function WrapLines(probe, text, avail)
    text = type(text) == "string" and text or ""
    if text == "" or type(probe) ~= "table" or (tonumber(avail) or 0) <= 0 then return 1 end
    if type(probe.GetStringWidth) ~= "function" then return 1 end
    local function widthOf(s)
        probe:SetText(s)
        local ok, w = pcall(probe.GetStringWidth, probe)
        return ok and tonumber(w) or 0
    end
    local lines, line = 1, nil
    for word in text:gmatch("%S+") do
        local candidate = line and (line .. " " .. word) or word
        if line and widthOf(candidate) > avail then
            lines = lines + 1
            line = word
        else
            line = candidate
        end
    end
    return lines
end

--- QM-076: one foot string -- the page's BODY size, the band's one face and one
--- flag (QM-070: neighbours may differ in fill and ink, never in face, size or
--- flags), a width so no sentence can leave the page, and wrap ON so a long one
--- takes a second line instead of being cut. The OUTLINE is stated here once for
--- all three rows: it is what buys 8 px ink its 2 device px, and it is what
--- Skin.TextBox charges the band for.
local function FootString(parent, name)
    local fs = FS(parent, "GameFontNormalSmall", "body", name)
    if type(fs) ~= "table" then return fs end
    local skin = ns.Skin
    if type(fs.GetFont) == "function" then
        local ok, face, size = pcall(fs.GetFont, fs)
        size = ok and tonumber(size) or nil
        if not size and type(skin) == "table" and type(skin.PhysPx) == "function" then
            size = skin.PhysPx(FOOT_PX)
        end
        if type(face) == "string" and face ~= "" then
            pcall(fs.SetFont, fs, face, tonumber(size) or 12, "OUTLINE")
        end
    end
    fs:SetWidth(W - 2 * PAD)
    fs:SetWordWrap(true)
    fs:SetJustifyV("BOTTOM")
    return fs
end

--- QM-076: the live scale the band is measured at -- the skin's reader (the one
--- every physical-pixel string goes through), then the row layout's.
local function FootScale()
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.Scale) == "function" then
        local ok, v = pcall(skin.Scale)
        v = ok and tonumber(v) or nil
        if v and v > 0 then return v end
    end
    return GoldGraph.UIScale()
end

--- QM-076: the band's plan, in UI units, from the strings' own measured boxes
--- and widths. QM-114: ONE line --
---
---   stats (left)   legend (after a clause-wide gap)        projection (right)
---   FOOT_PAD under it
---
--- The legend (`dash = no sample`) is in the plan only while it is shown. The
--- projection shares the row only when `statsW + [LEGEND_GAP + legendW] + FOOT_SEP
--- + projW` fits the band's row budget (the plot's width: the foot is the chart's
--- footnote, so it is never wider than the thing it annotates). When it does not
--- it takes a row of its own and FOOT_H grows by its box plus the gap -- never an
--- overlap, never a wrapped sentence. `reserve` is the same sum with BOTH rows
--- always: that is what the plot and the details block are anchored on, so a
--- sentence that grows a word (or the legend appearing) cannot move the chart
--- (acceptance 6).
--- The first argument is the LEGEND string (it was the footnote until QM-114).
function GoldGraph.FootPlan(legendFS, statsFS, projFS, rowW, scale)
    scale = tonumber(scale) or 1
    if scale ~= scale or scale <= 0 then scale = 1 end
    local budget = tonumber(rowW) or PLOT_W
    local wrapW = W - 2 * PAD                 -- the widest row the page allows
    local probe = S.probe
    local function textOf(fs)
        if type(fs) ~= "table" or type(fs.GetText) ~= "function" then return "" end
        local ok, t = pcall(fs.GetText, fs)
        return ok and tostring(t or "") or ""
    end
    local function visible(fs)
        if type(fs) ~= "table" then return false end
        if type(fs.IsShown) == "function" then return fs:IsShown() and true or false end
        return true
    end
    local function widthOf(fs)
        if type(probe) ~= "table" or type(probe.GetStringWidth) ~= "function" then return 0 end
        local text = textOf(fs)
        if text == "" then return 0 end
        SameFace(probe, fs)
        probe:SetText(text)
        local ok, w = pcall(probe.GetStringWidth, probe)
        return ok and tonumber(w) or 0
    end
    local function blockOf(fs)
        local box = FootBox(fs, scale)
        if type(fs) ~= "table" then return box end
        SameFace(probe, fs)
        local lines = WrapLines(probe, textOf(fs), wrapW)
        return box + (lines - 1) * FootLine(scale)
    end
    local legendShown = visible(legendFS) and textOf(legendFS) ~= ""
    local legendBox, statsBox, projBox = blockOf(legendFS), blockOf(statsFS), blockOf(projFS)
    local statsW = widthOf(statsFS)
    local legendW = legendShown and widthOf(legendFS) or 0
    local projW = visible(projFS) and widthOf(projFS) or 0
    -- the widths the strings are SET to (ink + 2 units of slack, never past the
    -- page): the rects the suites read, so two strings' rects never overlap.
    local function setW(w) return math.min(wrapW, math.ceil(w) + 2) end
    local statsSet = statsW > 0 and setW(statsW) or 0
    local legendSet = legendW > 0 and setW(legendW) or 0
    local projSet = projW > 0 and setW(projW) or 0
    local need = statsSet
    if legendSet > 0 then need = need + LEGEND_GAP + legendSet end
    if projSet > 0 then need = need + FOOT_SEP + projSet end
    local stacked = projSet > 0 and need > budget
    -- row 1 holds the stats and (when shown) the legend: the legend is the same
    -- box as the stats, so it never makes the row taller than the stats alone.
    local rowOne = statsBox
    if legendShown and legendBox > rowOne then rowOne = legendBox end
    local rowA = rowOne
    if projBox > rowA then rowA = projBox end
    local statsY, projY = FOOT_PAD, FOOT_PAD
    local footH = FOOT_PAD + rowA + FOOT_PAD
    if stacked then
        projY = FOOT_PAD + rowOne + FOOT_GAP
        footH = projY + projBox + FOOT_PAD
    end
    local legendX = PAD + statsSet + LEGEND_GAP       -- from the page's left edge
    local reserve = FOOT_PAD + statsBox + FOOT_GAP + projBox + FOOT_PAD
    -- never overlap beats never move: a block that outgrows the reserve (a
    -- sentence wider than the whole page, wrapped to a third line) pushes the
    -- details block up instead of printing over it. Only that can do it.
    if footH > reserve then reserve = footH end
    -- the probe is a MEASURING tool, not a string on the page: leaving the last
    -- measured sentence in it would make it a second copy of that sentence for
    -- every reader (and every suite's text search) to trip over.
    if type(probe) == "table" and type(probe.SetText) == "function" then
        pcall(probe.SetText, probe, "")
    end
    return {
        legendBox = legendBox, statsBox = statsBox, projBox = projBox, rowA = rowA,
        statsY = statsY, legendY = statsY, projY = projY, legendX = legendX,
        footH = footH, reserve = reserve, stacked = stacked, legendShown = legendShown,
        statsW = statsW, legendW = legendW, projW = projW,
        statsSet = statsSet, legendSet = legendSet, projSet = projSet,
        rowW = budget, wrapW = wrapW, scale = scale,
        pad = FOOT_PAD, gap = FOOT_GAP, sep = FOOT_SEP, legendGap = LEGEND_GAP,
    }
end

--- QM-076: apply the plan -- the band's three strings, the band's ground, the
--- details block and the plot -- from ONE place: the end of BuildPage and again
--- on UI_SCALE_CHANGED. `restate` asks the skin to re-state every physical size
--- first (QM-061's path), so the order of the two scale watches cannot matter.
--- Creates nothing: every widget it touches exists already (QM-048's rule).
function GoldGraph.Relayout(restate)
    local f = S.frame
    if not f then return nil end
    local skin = ns.Skin
    if restate and type(skin) == "table" then
        if type(skin.Scale) == "function" then pcall(skin.Scale, true) end
        if type(skin.RefreshSizes) == "function" then pcall(skin.RefreshSizes) end
    end
    local plan = GoldGraph.FootPlan(S.legend, S.footer, S.projFS, PLOT_W, FootScale())
    FOOT_H, FOOT_RESERVE = plan.footH, plan.reserve
    local ink, ratio, step = GoldGraph.FootInk(C.bg)
    GoldGraph.FOOT_INK, GoldGraph.FOOT_RATIO, GoldGraph.FOOT_INK_STEP = ink, ratio, step
    GoldGraph.FOOT_GROUND = C.bg
    -- one ink for the band (QM-070's rule): the stats, the legend and the
    -- sentence are the same kind of footnote and have to read as one block.
    -- QM-114: each string is SET to its own measured width (a string as wide as
    -- the page would overlap its neighbours' rects on one row): the stats from the
    -- left edge, the legend one clause (LEGEND_GAP) after them, the projection
    -- against the right edge.
    local rows = {
        { S.footer, plan.statsY, plan.statsBox, plan.statsSet, "BOTTOMLEFT", PAD },
        { S.legend, plan.legendY, plan.legendBox, plan.legendSet, "BOTTOMLEFT", plan.legendX },
        { S.projFS, plan.projY, plan.projBox, plan.projSet, "BOTTOMRIGHT", -PAD },
    }
    for i = 1, #rows do
        local fs = rows[i][1]
        if type(fs) == "table" then
            fs:SetHeight(rows[i][3])
            if rows[i][4] > 0 then fs:SetWidth(rows[i][4]) end
            fs:ClearAllPoints()
            fs:SetPoint(rows[i][5], f, rows[i][5], rows[i][6], rows[i][2])
            Tint(fs, ink)
        end
    end
    -- the band's ground: Skin.FooterBar creates it once and then answers the same
    -- texture, so this only ever moves its height. Painted at the RESERVE: what a
    -- reader sees under the footnote is the block the plot is anchored on.
    local px = 1
    if type(skin) == "table" and type(skin.Pixel) == "function" then
        local ok, v = pcall(skin.Pixel, f)
        px = ok and tonumber(v) or 1
    end
    local bar = Skin("FooterBar", f, FOOT_RESERVE, px)
    if type(bar) == "table" and type(bar.SetHeight) == "function" then
        bar:SetHeight(math.max(px, FOOT_RESERVE - px))
    end
    if S.det then
        S.det:ClearAllPoints()
        S.det:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, FOOT_RESERVE + FOOT_DET_AIR)
    end
    PLOT_BOTTOM = FOOT_RESERVE + FOOT_DET_AIR + DET_H + FOOT_PLOT_AIR
    PLOT_H = H - PLOT_TOP - PLOT_BOTTOM
    if S.plot then
        S.plot:ClearAllPoints()
        S.plot:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PLOT_L, PLOT_BOTTOM)
        S.plot:SetSize(PLOT_W, PLOT_H)
    end
    GoldGraph.FOOT_H, GoldGraph.FOOT_RESERVE = FOOT_H, FOOT_RESERVE
    GoldGraph.FOOT_PAD, GoldGraph.FOOT_GAP = FOOT_PAD, FOOT_GAP
    GoldGraph.PROJ_Y = plan.projY
    GoldGraph.PLOT_H, GoldGraph.PLOT_BOTTOM = PLOT_H, PLOT_BOTTOM
    GoldGraph.DET_H = DET_H
    S.footPlan = plan
    return plan
end

-- QM-076: and the same plan at LOAD, before the page (and its strings) exist, so
-- a reader that only computes heights -- a suite, /fac debug -- sees the geometry
-- the page will have instead of a seed. Same rule, from the box rule alone.
do
    local plan = GoldGraph.FootPlan(nil, nil, nil, PLOT_W, FootScale())
    FOOT_H, FOOT_RESERVE = plan.footH, plan.reserve
    PLOT_BOTTOM = FOOT_RESERVE + FOOT_DET_AIR + DET_H + FOOT_PLOT_AIR
    PLOT_H = H - PLOT_TOP - PLOT_BOTTOM
    GoldGraph.FOOT_H, GoldGraph.FOOT_RESERVE = FOOT_H, FOOT_RESERVE
    GoldGraph.PLOT_H, GoldGraph.PLOT_BOTTOM = PLOT_H, PLOT_BOTTOM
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
    -- QM-076: the footer band's ground is painted by Relayout() at the END of this
    -- function, once the three strings exist and the plan knows the RESERVE -- it
    -- is the block the plot is anchored on, not the band's actual height.
    -- The measuring probe: a hidden string that wears the face of whatever it is
    -- asked about, so the wrap the band reserves is the wrap the renderer draws.
    S.probe = ns.FontString(f, "FacteurGoldFootMeasure", "OVERLAY", "GameFontNormalSmall")
    if type(ns.Skin) == "table" and type(ns.Skin.TextPx) == "function" then
        -- the probe is a page string too: it wears the skin's face and states the
        -- band's size, so it is counted by the same audits as the band it measures
        pcall(ns.Skin.TextPx, S.probe, FOOT_PX)
    end
    if type(S.probe) == "table" then S.probe:Hide() end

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
    -- QM-111/QM-112: the ONE ETA switch owns the first free slot of the view
    -- cluster -- left of MIN | 0, the slot the deleted TARGET chip used to
    -- occupy -- in the same language and on the same visibility rule: it only
    -- means something when there is a target and a chart. Off by default, so the
    -- axis does not jump and no trend is drawn the first time the tab is opened.
    -- Its tooltip states the whole behaviour -- the trend and the axis are one
    -- control.
    local etaX = axBase + #GoldGraph.AXIS_ORDER * (CHIP_W + CHIP_GAP)
    local etaChip = MakeChip(f, GoldGraph.ETA_LABEL, -etaX,
        function() GoldGraph.SetEta(not GoldGraph.Eta()) end,
        C.borderControl, ETA_W)
    etaChip:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("draw the trend and extend the chart to the date the target is projected to be met",
            1, 1, 1, true)
        GameTooltip:Show()
    end)
    etaChip:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
    S.etaChip = etaChip
    etaChip:Hide()
    -- the note that explains an off-chart target, right-aligned against the
    -- switch cluster so "[target 90g - off chart]   [ETA][MIN][0]" reads as one
    -- group. QM-112: the note only draws while `chartable`, which is exactly the
    -- condition that shows the ETA chip -- so ETA IS the cluster's left edge in
    -- every state that has a note, and the anchor needs no second case.
    -- Explicit height + MIDDLE (a width with no height is the QM-042 clip
    -- pattern); never wraps -- it is one short line.
    local targetNote = FS(f, "GameFontNormalSmall", "meta")
    targetNote:SetPoint("RIGHT", etaChip, "LEFT", -CHIP_GAP, 0)
    -- the width comes from the room LEFT of the cluster, not a literal: the note
    -- is right-justified, so its left edge lands on PAD and a control added or
    -- removed never starts it off the page.
    targetNote:SetWidth(math.max(120, W - etaX - ETA_W - PAD - CHIP_GAP))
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

    -- QM-110: the gutter labels are children of the PAGE and live LEFT of the
    -- plot, so the plot can never clip them. Second line of defence behind
    -- AxisBoxWidth (the first): the page clips its children to its own rect, so
    -- a label that ever did leave the page is cut at the page's edge instead of
    -- floating over the game's main UI. Guarded: the offline stub has no such
    -- method; the client's Frame does (wow_api_diff, flavor forever).
    if type(f.SetClipsChildren) == "function" then f:SetClipsChildren(true) end

    -- QM-110: the hidden probe DrawAxis measures every gutter label on (same
    -- face and "meta" size as the labels, so a scale change re-sizes it with them).
    S.axisProbe = FS(f, "GameFontNormalSmall", "meta", "FacteurGoldAxisProbe")
    S.axisProbe:Hide()

    S.maxFS = FS(f, "GameFontNormalSmall", "meta", "FacteurGoldMaxLabel")
    S.maxFS:SetPoint("TOPRIGHT", S.plot, "TOPLEFT", -AXIS_GUTTER, 0)
    S.maxFS:SetJustifyH("RIGHT")
    Tint(S.maxFS, C.textDim)
    S.minFS = FS(f, "GameFontNormalSmall", "meta", "FacteurGoldMinLabel")
    S.minFS:SetPoint("BOTTOMRIGHT", S.plot, "BOTTOMLEFT", -AXIS_GUTTER, 0)
    S.minFS:SetJustifyH("RIGHT")
    Tint(S.minFS, C.textDim)

    -- QM-074: the graded y-axis' pool -- one hairline + one gutter label per
    -- possible mark, at most AXIS_MAX_MARKS (8), built ONCE here. DrawAxis only
    -- moves, paints and shows them, so a range / axis / scale change can never
    -- create a texture (QM-048's rule, acceptance 6).
    --   * texture: BACKGROUND on the PLOT, above the page ground (BACKGROUND -7
    --     on the page) and under the bars, which are ARTWORK textures of child
    --     FRAMES of the plot -- that is what keeps a gridline from covering data.
    --   * label: the same face and the same meta (7 physical px) size the max /
    --     min labels use, right-aligned in the same 6px gutter, centred on its
    --     hairline.
    S.axisTex, S.axisFS = {}, {}
    for i = 1, AXIS_MAX_MARKS do
        local tex = Solid(S.plot, "BACKGROUND", 0, C.text, nil, "FacteurGoldAxisMark" .. i)
        tex:SetSize(1, 1)
        tex:Hide()
        S.axisTex[i] = tex
        local fs = FS(f, "GameFontNormalSmall", "meta", "FacteurGoldAxisLabel" .. i)
        -- QM-110: no literal width here; DrawAxis sets the measured one per draw.
        fs:SetJustifyH("RIGHT")
        fs:SetJustifyV("MIDDLE")
        Box(fs, "meta")
        Tint(fs, C.textDim)
        fs:Hide()
        S.axisFS[i] = fs
    end

    -- QM-048/QM-111: the target line's dash pool, created ONCE here (one texture
    -- per 10px pitch, PLOT_W/10 rounded up) and only ever shown/hidden/moved
    -- after that -- a redraw, a range click or a switch cannot grow it. They are
    -- textures of S.plot, so the bars (child frames, higher level) and the axis
    -- labels (fontstrings of the page) all draw in front of the line.
    S.dashes = {}
    for i = 1, TARGET_DASH_COUNT do
        local tex = Solid(S.plot, "ARTWORK", -1, C.textDim)
        tex:SetSize(TARGET_DASH_ON, 1)
        tex:Hide()
        S.dashes[i] = tex
    end
    -- QM-072: the projection's own pool -- 1px accent dots, one per on-step of
    -- the longest segment the plot can hold, plus the five of the arrowhead.
    -- Same rule as the target's: built here, only moved/painted/shown after.
    -- Sublevel 0 (above the target's -1) so a crossing point reads as the
    -- forecast over the rule, never the other way round.
    S.projDots = {}
    for i = 1, PROJ_DOTS do
        local tex = Solid(S.plot, "ARTWORK", 0, C.accent, nil, "FacteurGoldProjDot" .. i)
        tex:SetSize(1, 1)
        tex:Hide()
        S.projDots[i] = tex
    end
    S.projArrow = {}
    for i = 1, #PROJ_ARROW do
        local tex = Solid(S.plot, "ARTWORK", 0, C.accent, nil, "FacteurGoldProjArrow" .. i)
        tex:SetSize(1, 1)
        tex:Hide()
        S.projArrow[i] = tex
    end
    -- QM-089: the "now" divider -- ONE texture, built here (a redraw moves and
    -- paints it, it never creates one: QM-048's rule), and the one label at its
    -- foot. Both are hidden until the PROJ switch expands the domain.
    S.nowDiv = Solid(S.plot, "ARTWORK", -2, C.divider, nil, "FacteurGoldNowDivider")
    S.nowDiv:SetSize(1, PLOT_H)
    S.nowDiv:Hide()
    S.nowFS = FS(f, "GameFontNormalSmall", "meta", "FacteurGoldNowLabel")
    S.nowFS:SetText("now")
    S.nowFS:SetJustifyH("LEFT")
    S.nowFS:SetJustifyV("BOTTOM")
    S.nowFS:SetWidth(40)
    Box(S.nowFS, "meta")
    Tint(S.nowFS, C.textMuted)
    S.nowFS:Hide()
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

    -- QM-076/QM-114: the foot band. Three strings, ONE face, ONE flag, ONE ink
    -- (see FootString / GoldGraph.FootInk), measured and placed by Relayout() on
    -- ONE line:
    --   left            the sample stats (min / max / avg)      <- S.footer
    --   after the stats the dash legend, only with a dash       <- S.legend
    --   right           the projection sentence                 <- S.projFS
    -- (the projection takes a second row only when the three do not fit).
    -- S.footer is created FIRST on purpose: the first stats string a reader (or
    -- a suite) walks into stays the sample stats.
    S.footer = FootString(f)
    S.footer:SetJustifyH("LEFT")
    S.footer:SetText("")            -- nothing to say until the first draw

    -- QM-063: the projection sentence. QM-072 took it out of the stats' corner;
    -- QM-076 keeps it right-aligned inside the band and gives it the stats' row
    -- when the two fit (measured, 16 units of air) and a row of its own when they
    -- do not. Hidden until there is a target.
    S.projFS = FootString(f)
    S.projFS:SetJustifyH("RIGHT")
    S.projFS:Hide()

    -- QM-043/QM-114: the dash legend. Hidden and empty until a draw puts a dash
    -- on the plot (Paint owns that decision).
    S.legend = FootString(f)
    S.legend:SetJustifyH("LEFT")
    S.legend:SetText("")
    S.legend:Hide()

    -- QM-039: the details section, between the plot and the footer band.
    -- swatch · name · gold · share of the account · last seen, one row per
    -- character of the newest sample, then the account summary. QM-076: the
    -- footnote is the BAND's top row now, so this block is rows + summary and it
    -- is anchored on the band's RESERVE (Relayout re-points it on a scale change)
    -- -- not on the band's actual height, or the chart would move whenever the
    -- projection took a row of its own.
    local det = CreateFrame("Frame", "FacteurGoldDetail", f)
    det:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, FOOT_RESERVE + FOOT_DET_AIR)
    det:SetSize(W, DET_H)
    S.det = det
    local detRule = Solid(det, "BORDER", 1, C.divider)
    detRule:SetPoint("BOTTOMLEFT", det, "TOPLEFT", PAD, 4)
    detRule:SetPoint("BOTTOMRIGHT", det, "TOPRIGHT", -PAD, 4)
    detRule:SetHeight(1)
    S.detSummary = FS(det, "GameFontNormalSmall", "meta")
    S.detSummary:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", PAD, 2)
    S.detSummary:SetJustifyH("LEFT")
    Tint(S.detSummary, C.textDim)
    -- QM-114: the summary's hover target (its tooltip is the provenance
    -- sentence). A frame, not a FontString: a string has no mouse.
    S.detSummaryHit = CreateFrame("Frame", nil, det)
    S.detSummaryHit:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", PAD, 2)
    S.detSummaryHit:SetSize(300, DET_SUM_H)
    S.detSummaryHit:EnableMouse(true)
    S.detSummaryHit:SetScript("OnEnter", GoldGraph.TextTip)
    S.detSummaryHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
    S.detRows = {}
    for i = 1, DET_MAX do
        local y = 2 + DET_SUM_H + (DET_MAX - i) * DET_ROW_H
        local row = {}
        row.swatch = Solid(det, "ARTWORK", 1, C.text)
        row.swatch:SetSize(8, 8)
        row.swatch:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", DET_COLS.swatch.x, y + 2)
        row.name = FS(det, "GameFontNormalSmall", "body")
        row.name:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", DET_COLS.name.x, y)
        row.name:SetWidth(DET_COLS.name.w)
        row.name:SetJustifyH("LEFT")
        Tint(row.name, C.text)
        row.gold = FS(det, "GameFontNormalSmall", "body")
        row.gold:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", DET_COLS.gold.x, y)
        row.gold:SetWidth(DET_COLS.gold.w)
        row.gold:SetJustifyH("RIGHT")
        Tint(row.gold, C.textDim)
        row.share = FS(det, "GameFontNormalSmall", "meta")
        row.share:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", DET_COLS.share.x, y)
        row.share:SetWidth(DET_COLS.share.w)
        row.share:SetJustifyH("RIGHT")
        Tint(row.share, C.textMuted)
        row.seen = FS(det, "GameFontNormalSmall", "meta")
        row.seen:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", DET_COLS.age.x, y)
        row.seen:SetWidth(DET_COLS.age.w)
        row.seen:SetJustifyH("RIGHT")
        Tint(row.seen, C.textMuted)
        -- QM-114: the row's hover target, the whole row's width; its tooltip is
        -- the sentence the columns lost (written by DrawDetails as `__tip`).
        row.hit = CreateFrame("Frame", nil, det)
        row.hit:SetPoint("BOTTOMLEFT", det, "BOTTOMLEFT", PAD, y)
        row.hit:SetSize(W - 2 * PAD, DET_ROW_H)
        row.hit:EnableMouse(true)
        row.hit:SetScript("OnEnter", GoldGraph.TextTip)
        row.hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
        S.detRows[i] = row
    end

    -- Redrawn by Tabs.Select when the tab is revealed and on a range click; there
    -- is no OnUpdate loop and no OnShow draw (one path, no double paint).
    f:SetScript("OnHide", function() GameTooltip:Hide() end)
    -- QM-076: the last word on the page's vertical geometry. Every box in the
    -- foot band, the band's ground, the details block and the plot are placed
    -- from the ONE plan, measured against the strings that now exist.
    GoldGraph.Relayout(true)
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
    -- QM-072: the projection's own state/counts, for "where is my projection" in
    -- a dump. Same shape as `carried` above: the last draw's answer, or -- before
    -- any draw -- the pure Gold.Projection call for the range in force, so the
    -- line answers before the page was ever opened.
    local proj = S.model and S.model.projection or nil
    if type(proj) ~= "table" and type(ns.Gold.Projection) == "function" then
        local okP, got = pcall(ns.Gold.Projection, S.range, (type(time) == "function") and time() or 0)
        if okP and type(got) == "table" then proj = got end
    end
    local line = S.projLine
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
        -- QM-072: plus the counts the drawn line and the /fac debug line read.
        projectionState = type(proj) == "table" and proj.state or nil,
        projectionEta = S.model and S.model.projection and S.model.projection.etaSeconds or nil,
        projectionSamples = type(proj) == "table" and tonumber(proj.samples) or nil,
        projectionCarried = type(proj) == "table" and tonumber(proj.carried) or nil,
        projectionText = S.projFS and S.projFS:IsShown() and S.projFS:GetText() or nil,
        -- QM-072: the drawn segment, its pool and what it showed -- nil / 0 when
        -- no line was drawn (every non-ready state, no target, no measured bar).
        projLine = line,
        projClipped = line ~= nil and line.clipped == true or false,
        projDots = S.projDots and #S.projDots or 0,
        projDotsShown = S.projDotsShown or 0,
        projArrow = S.projArrow and #S.projArrow or 0,
        projArrowShown = S.projArrowShown or 0,
        projSlot = S.slot,
        -- QM-111: the ONE ETA switch as the last draw saw it -- the box, the
        -- domain it asked for (nil while off / not ready) and the divider that
        -- marks the measured/predicted boundary. `domainBuckets` is the plot's
        -- x-domain either way, so "the axis did not move" is one number to read.
        eta = S.model and S.model.eta == true or GoldGraph.Eta(),
        etaSwitch = S.etaChip ~= nil and S.etaChip:IsShown() or false,
        domainBuckets = (S.model and S.model.domain and S.model.domain.buckets)
            or (S.model and #S.model.bars) or 0,
        projExtra = S.model and S.model.domain and S.model.domain.extra or 0,
        projCapped = S.model and S.model.domain and S.model.domain.capped == true or false,
        projCapText = S.model and S.model.domain and S.model.domain.capText or nil,
        nowShown = S.nowShown or 0,
        nowX = S.nowX,
        -- QM-074: the graded y-axis as the last draw chose it -- the step in
        -- copper, the pool's size and how many marks it showed. 0 shown is a
        -- real answer (an empty page, or a span with no round gold inside it).
        axisStep = S.axisStep,
        axisMarks = S.axisTex and #S.axisTex or 0,
        axisShown = S.axisShown or 0,
        -- QM-112: no switch and no saved key any more -- whether the header is
        -- carrying the "off chart" note (a target past the 2x pin, no ready fit
        -- carrying it) is the one target fact /fac debug needs.
        targetOffChart = S.model and S.model.targetOffChart or false,
        -- QM-066: the optimistic credit as the last draw saw it -- copper the
        -- account believes arrived in a mail, and the purses it sits on top of.
        credit = S.model and S.model.credit or 0,
        known = S.model and S.model.known,
    }
end

-- ------------------------------------------------------- sampling + events

--- One sample. QM-067: Gold.Sample reads the purse ledger itself (and refreshes
--- this character from GetMoney), so no purse has to be written anywhere first
--- and the order of the event handlers no longer matters.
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

--- QM-066: remember the send page's money before the client resets it.
local function StashCredit()
    local credits = ns.Credits
    if type(credits) == "table" and type(credits.Stash) == "function" then
        pcall(credits.Stash)
    end
end
GoldGraph.StashCredit = StashCredit
-- QM-067: PLAYER_LOGOUT is NOT registered either, and needs no hook at all: a
-- purse enters the ledger the moment it is read (Gold.PurseRead, from every
-- snapshot -- login, PLAYER_MONEY, the sample tick), so there is nothing left
-- to save at logout and no sample is appended by a logout.
boot:SetScript("OnEvent", function(_, event)
    -- QM-066: the mailbox is where a credit is born. MAIL_SEND_INFO_UPDATE and
    -- the Send button's own click are the last moments the amount is readable;
    -- MAIL_SEND_SUCCESS is the event that says the money left the purse.
    if event == "MAIL_SEND_INFO_UPDATE" or event == "MAIL_CLOSED" then
        StashCredit()
        return
    end
    if event == "MAIL_SHOW" then
        local credits = ns.Credits
        if type(credits) == "table" and type(credits.Arm) == "function" then
            pcall(credits.Arm)
        end
        StashCredit()
        return
    end
    if event == "MAIL_SEND_SUCCESS" then
        local credits = ns.Credits
        if type(credits) == "table" and type(credits.Capture) == "function" then
            pcall(credits.Capture)
            -- QM-066: PLAYER_MONEY and this event race. If the purse sample landed
            -- first it wrote the drop with no credit -- the fake cliff the player
            -- reported. Rewrite that row in place now that the credit is known.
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

-- QM-076: the band is measured at the LIVE scale, so a scale change re-plans it.
-- Skin's own watch (UI/Skin.lua) re-states every physical-pixel size; this one
-- re-measures afterwards and re-draws the chart, because a taller band shortens
-- the plot and every bar's height comes from it. Relayout(true) asks the skin to
-- re-state first, so the order of the two watches cannot matter.
do
    local watch = CreateFrame("Frame", "FacteurGoldFootWatch", rawget(_G, "UIParent"))
    pcall(watch.RegisterEvent, watch, "UI_SCALE_CHANGED")
    watch:SetScript("OnEvent", function()
        GoldGraph.Relayout(true)
        if S.frame and S.frame:IsShown() then pcall(GoldGraph.Draw) end
    end)
    S.scaleWatch = watch
end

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
