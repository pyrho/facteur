-- UI/Auction.lua
-- QM-094: the AH helper. While the auction house is open, Facteur opens a small
-- panel beside Blizzard's own AuctionHouseFrame and lists the AUCTION PILE: every
-- stack the scan judges `auction`, one row per item (stacks grouped, like /fac),
-- in bag order, with the very sentence the /fac window shows for it
-- ("AH 14s 82c (78c ea, 3h)") and, when the bank-alt rule routed the item, a
-- "-> <toon>" tag, because on a regular toon putting it up here is an alternative
-- to mailing it.
--
-- The panel is the vendor panel's cousin (UI/Vendor.lua), minus the action:
--   * Facteur NEVER puts anything up for auction. There is no post call, no click
--     sent to Blizzard's sell button, no timer that does either. The player drags
--     and clicks; the drop onto the sell frame is Blizzard's.
--   * Dragging a row picks that row's own stack up onto the cursor through
--     C_Container.PickupContainerItem (the same call the addon's bag writes use).
--   * Recategorize from here: right-click = "not for the AH" (writes the player's
--     `keep` override, the vendor panel's verb). It goes through ns.ApplyVerdict,
--     then the panel redraws, so an item that is no longer `auction` leaves the
--     list in the same frame. QM-142: the row's verdict chip is GONE -- every row
--     here is already the auction verdict, so the chip repeated the panel and ate
--     the width the market line needs. The other verdicts are one /fac window away.
--   * In combat the drag and the right-click refuse, and /fac debug
--     (`ahpanel:`) says why.
--
-- QM-147: on the BANK ALT (and only there, QM-029's rule) the panel also
-- answers the player's own question -- "A needs 3 potions, B needs 4, the bank
-- holds 5, so buy the 2 missing" -- with one row per floored item the account is
-- short of AND the client holds a live quote for, and ONE press per row. The
-- arithmetic is not re-derived here: Logic/Buy.lua (QM-146) answers the
-- shortfall, the quote and the pre-flight, one stable sentence per gate. A press
-- asks B.PreFlight FIRST -- a refusal prints its sentence and buys nothing --
-- and only then makes the calls the plan names, one per planned listing. No
-- queue, no timer that buys, no loop over items. A purchase arrives by MAIL, so
-- the floor stays short until it lands: the row counts down what is still to buy
-- for this session (`state.bought`) instead of pretending the floor moved.
--
-- The price and the route are READ off the judged row (row.reason, and
-- Judge.DeliveryTo), never recomputed: this file asks the price module nothing.
--
-- Client facts (flavor forever): AuctionHouseFrame is a LAZY global, nil at login
-- and loaded on demand, so nothing here touches it at load time -- it is read with
-- rawget inside the placement code, and the panel is built on AUCTION_HOUSE_SHOW
-- only (the QM-024 lesson, one frame over). Auctionator does not replace the
-- frame on this client; the panel anchors to Blizzard's, never to a subframe.

local _, ns = ...

local Panel = {}
ns.AuctionPanel = Panel

local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"
local DOT = "\194\183"             -- U+00B7 middle dot, written as an escape

-- Colour tokens: the live skin, with a literal set only as a fallback if
-- UI/Skin.lua were ever absent.
local C = {
    bg        = { 0.069, 0.058, 0.047, 0.94 },   -- QM-115: the warm ground
    panel     = { 0.097, 0.086, 0.076, 1.00 },
    footer    = { 0.048, 0.041, 0.033, 1.00 },
    text      = { 0.974, 0.974, 0.974, 1.00 },
    textDim   = { 0.793, 0.801, 0.813, 1.00 },
    textMuted = { 0.635, 0.646, 0.663, 1.00 },
    border    = { 1.000, 1.000, 1.000, 0.05 },
    hover     = { 1.000, 1.000, 1.000, 0.07 },
    accent    = { 0.345, 0.647, 1.000, 1.00 },   -- QM-134: the live skin replaces it
}
if ns.Skin and type(ns.Skin.T) == "table" then
    for k, v in pairs(ns.Skin.T) do C[k] = v end
end

-- QM-139: the panel's width follows its text. PANEL_MIN is the pre-0.29.16
-- literal and the floor; the cap is BOTH a constant and a share of the screen,
-- so a wide monitor never gets a 560 UI-unit slab and a narrow one keeps the
-- panel usable. Past the cap a line ends in ELLIPSIS and the row's hover
-- carries the full sentence (never wrap, never overdraw the row's own box).
local PANEL_MIN = 300          -- the panel's width before QM-139, and its floor
local PANEL_WIDE = 560         -- the widest it may grow on a wide screen
local PANEL_SHARE = 0.30       -- ...and never more than 30% of the screen
local ELLIPSIS = "..."         -- ASCII: the client font may lack U+2026
local VALUE_MIN = 20           -- the room "-> toon" keeps when hint and value share
local ROW_H = 30               -- name line + the price line (same as /fac)
local ROW_GAP = 2
local HEAD_H = 30
local FOOT_H = 22
local LIST_MAX = 380           -- the list scrolls past this height
local PAD = 10                 -- inset of the list from the panel edge (UI units)
local EDGE = 1                 -- the scroll's own border inset inside the panel
local GAP = 8                  -- between the AH window and this panel
local BOTTOM_LIFT = 120        -- the park spot's height above the screen's bottom edge
local QUEUE_DELAY = 0.25       -- BAG_UPDATE bursts collapse into one redraw
local RETRY_TICKS = 60         -- ~1s of frames to wait for the AH's real rect
local COUNT_HEX = "|cffa2a5a9" -- the dim tone /fac uses after a name

-- QM-141: the scan spinner. FOUR text frames (`| / - \`), not an animation:
-- Skin ships no circular/arrow texture and inventing art is not this card's
-- call. ONE ticker drives it, started with the panel and cancelled when it
-- closes; the label is the state's sentence, the glyph is the motion.
local SCAN_TICK = 0.25         -- seconds between glyph frames
local SCAN_FRAMES = { "|", "/", "-", "\\" }
local SCAN_GAP = 8             -- title ink -> glyph
local SCAN_LABEL_GAP = 4       -- glyph -> label
local SCAN_GLYPH_W = 10        -- the glyph's box, PHYSICAL px (a stable label x)

-- QM-134: the market view. Every size here is a PHYSICAL pixel count (the QM-061
-- rule); they are turned into UI units through Skin.PhysPx at layout time, so a
-- uiScale change re-lays the same 3px bar instead of scaling the strip.
local BAR_W, BAR_GAP, BAR_MAX, BAR_BARS = 3, 1, 12, 7
-- QM-154: the price LINE. One scan's point is a DASH the width of its own bar
-- column and one physical pixel tall.
-- QM-171: the segment between two scans is a CATMULL-ROM SPLINE through the same
-- vertices -- it INTERPOLATES, so every vertex still lands exactly on a scan's
-- median row and nothing between two records is invented. Rasterised at whole
-- physical px (QM-061): sampled once per physical column, then walked one pixel
-- at a time, so no two drawn pixels are more than 1 px apart on either axis --
-- the QM-167 stair (a flat 3-4 px run per column) is gone. A rotated hairline
-- (QM-017's SetRotation) would antialias into a wedge at 12 px of height and
-- could not be pinned in whole px, so the curve is drawn by the pixel grid.
local LINE_H = 1               -- physical px: a point's / a line pixel's height
local SEG_COLS = BAR_W + BAR_GAP   -- physical px a segment crosses: the column's
                                   -- own 3 px plus the 1 px gap to the next
local VERTEX_X = (BAR_W - 1) / 2   -- a vertex sits on its column's middle pixel
local CR_TENSION = 0.5         -- QM-171: the spline's standard tension (the
                               -- classic uniform Catmull-Rom's 1/2)
local SEG_PX_MAX = 48          -- QM-171: one segment's pixel-pool cap. A walk
                               -- covers <= SEG_COLS columns and each column can
                               -- rise at most BAR_MAX - 1 rows: 4*11 + 1 < 48.
local BAR_ALPHA = 0.55         -- the volume bar: QM-044's TOP white-ramp step
local STRIP_GAP = 6            -- between the name line and the strip (QM-142: the
                               -- strip now ends on the row's inner edge, so this is
                               -- the name's gap, not the old chip's)
local STALE_SECS = 24 * 3600   -- the same 24 h rule the market tooltip uses
local ROW_INSET = 2            -- the row's right inset for the strip / the name
-- QM-152: what a price surface says when a scan is in flight. EMPTY_LINE is the
-- no-record state (a number must never appear without a record behind it);
-- MARK_WORD is the provenance the marker names. Both written as escapes: the
-- client font may lack the typographic dash (the ELLIPSIS rule).
local EMPTY_LINE = "\226\128\148"   -- U+2014 em dash
local MARK_WORD = "last scan"

-- QM-147: the shortfall block. The button's box and the air around it are
-- PHYSICAL pixels (turned into UI units through Px at layout time, the QM-061
-- rule); the gaps are the pile's own so the two blocks stack in one pitch.
local BUY_BTN_PAD = 8          -- air inside the button, either side of BUY
local BUY_BTN_H = 16           -- the button's box height, PHYSICAL px
local BUY_BTN_AIR = 8          -- between the row's ink and the button
local BUY_TITLE_GAP = 4        -- under the block's caption
local BUY_SECTION_GAP = 10     -- between the block and the pile
local ASK_GAP = 5              -- seconds before an unquoted item is asked again
local ASK_MAX = 4              -- search queries one draw may issue

-- QM-139: the LIVE width. Every layout and placement site reads THIS (ListW,
-- SetSize, the placement, emptyFS) -- never a constant -- so a measured need
-- moves the whole panel with it. PANEL_MIN stays the floor.
local panelW = PANEL_MIN
local needW, capW = PANEL_MIN, PANEL_MIN

-- A row's box is EDGE + PAD from the panel's border on both sides (QM-078): the
-- content is inset by PAD inside the scroll, which sits EDGE inside the panel.
local function ListW()
    return panelW - 2 * EDGE - 2 * PAD
end

--- QM-120: a row's height is CONTENT (QM-095's Main.RowBox), read at DRAW time
--- through ns.Main -- this file loads BEFORE UI/Main.lua in Facteur.toc, so
--- ns.Main does not exist at file scope. A Main without RowBox (or none at
--- all) keeps the old literal as the floor. Same five returns as Main.RowBox:
--- height, labelBox, gap, hintBox, topPad.
--- DEFINED HERE, ABOVE Build(): the scroll's OnMouseWheel closure calls
--- RowBox, and a local named below its caller is a GLOBAL (nil) at that
--- closure -- the lint pass caught exactly that (api/unknown, 2026-12-05).
local function RowBox()
    local Main = ns.Main
    if type(Main) == "table" and type(Main.RowBox) == "function" then
        local ok, h, label, gap, hint, topPad = pcall(Main.RowBox)
        if ok and type(h) == "number" and h > 0 and type(label) == "number"
            and type(gap) == "number" and type(hint) == "number"
            and type(topPad) == "number" then
            return h, label, gap, hint, topPad
        end
    end
    -- The old literal, and a two-line block that fits inside it (body 8 px /
    -- meta 7 px at uiScale 1: 13 + 1 + 11 with 2.5 of air on both sides).
    return ROW_H, 13, 1, 11, 2.5
end

--- QM-139: the ONE row height, with (mk) or without the market line -- QM-120's
--- content height plus QM-134's own hint line. Both the measure pass and
--- LayoutRow call this, so the width decision and the drawn box cannot drift.
local function RowH(mk)
    local rowH, _, lineGap, hintBox = RowBox()
    if mk then rowH = rowH + hintBox + lineGap end
    return rowH
end

-- ------------------------------------------------- the market view (QM-134)
-- Every number here comes from Logic/Market.lua's readers (M.Series, M.Scans);
-- this file owns no market state and writes nothing. The switch is read from the
-- saved flags on every draw: a fresh save has no `panelmarket` key and that
-- counts as ON. QM-166: the STORED scans are read whether or not the recorder is
-- running -- recording OFF is a fact about the next scan, never about the
-- history already saved.

--- Is the panel's market view on? The player's Diagnostics switch, and nothing
--- else. It used to require `flags.recorder == true` as well, on the reasoning
--- that there is nothing to show without it: true of a scan not yet made, false
--- of the scans on disk. QM-162 made "recording off" the CPU workaround for a
--- full Auctionator scan, and this gate then blanked every strip and price line
--- on a panel whose history was intact (the 0.29.25 report, QM-166). Recording
--- OFF stops the RECORDING; this view only reads Logic/Market.lua's saved table
--- -- the same cheap half the buy quotes read -- so the two get one switch each.
--- A missing flags table stays OFF: scans can only exist once flags.recorder was
--- written, so that branch can never hide a stored record.
local function MarketOn()
    local db = ns.db
    local flags = type(db) == "table" and db.flags
    if type(flags) ~= "table" then return false end
    return flags.panelmarket ~= false
end
Panel.MarketOn = MarketOn

--- QM-152: is a scan in flight for THIS draw? QM-141's reader is the one
--- signal, read ONCE per draw so every row of one panel is dated the same. A
--- dead request ("stalled") is not a running scan, and a client without the
--- reader never claims one.
local function Scanning()
    local M = ns.Market
    if type(M) ~= "table" or type(M.ScanActive) ~= "function" then return false end
    local ok, a = pcall(M.ScanActive)
    return ok and a == true
end
Panel.Scanning = Scanning

--- One PHYSICAL pixel as UI units at the live scale (Skin.PhysPx is the same
--- divisor every text size goes through; without it the bar is the px count).
local function Px(n)
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.PhysPx) == "function" then
        local ok, v = pcall(skin.PhysPx, n)
        if ok and type(v) == "number" and v > 0 then return v end
    end
    return n
end

--- QM-139: the strip's width in UI units -- the same number LayoutRow sizes it
--- with, so the measure pass and the drawn strip can never disagree.
local function StripW(mk)
    local n = mk and #mk.shown or 0
    if n < 1 then return 0 end
    return (n * BAR_W + (n - 1) * BAR_GAP) * Px(1)
end

--- QM-139: the ink width of what a FontString currently holds, in UI units, or
--- 0 when the client cannot measure it. GetStringWidth is the client's own
--- answer (QM-042); measuring is not guessing at a size.
local function Ink(fs)
    if type(fs) ~= "table" or type(fs.GetStringWidth) ~= "function" then return 0 end
    local ok, w = pcall(fs.GetStringWidth, fs)
    return ok and tonumber(w) or 0
end

--- The house the recorder files under, through the SAME reader the tooltip's
--- market block uses. nil lets Logic/Market.lua resolve its own fallback key.
local function HouseOf()
    local prices = ns.Prices
    if type(prices) ~= "table" or type(prices.HouseKey) ~= "function" then return nil end
    local ok, key = pcall(prices.HouseKey)
    if ok and type(key) == "string" and key ~= "" then return key end
    return nil
end

--- The wall clock at draw time: an age printed by this panel is read once, so
--- two draws in the same second print the same text.
local function Now()
    local fn = rawget(_G, "time")
    if type(fn) == "function" then
        local ok, t = pcall(fn)
        if ok and tonumber(t) then return math.floor(tonumber(t)) end
    end
    return 0
end

--- QM-128's market text builders, exported by UI/Tooltip.lua (Tooltip.MarketText)
--- so the strip's tooltip and this panel's third line can never spell a number or
--- an age differently from the market tooltip. A build without that export falls
--- back to the same ONE money formatter the tooltip itself calls (Prices.Money).
local function Fmt()
    local tip = ns.Tooltip
    local t = type(tip) == "table" and tip.MarketText
    if type(t) == "table" then return t end
    return nil
end

local function Money(copper)
    local f = Fmt()
    if f and type(f.Money) == "function" then
        local ok, text = pcall(f.Money, copper)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    local prices = ns.Prices
    if type(prices) == "table" and type(prices.Money) == "function" then
        local ok, text = pcall(prices.Money, copper)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return ("%dc"):format(math.floor(tonumber(copper) or 0))
end

local function OneDecimal(v, signed)
    local f = Fmt()
    if f and type(f.OneDecimal) == "function" then
        local ok, text = pcall(f.OneDecimal, v, signed)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    local s = (signed and "%+.1f" or "%.1f"):format(tonumber(v) or 0)
    if s:sub(-2) == ".0" then s = s:sub(1, -3) end
    return s
end

local function AgeText(secs)
    local f = Fmt()
    if f and type(f.AgeText) == "function" then
        local ok, text = pcall(f.AgeText, secs)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    local n = math.floor(tonumber(secs) or 0)
    if n < 0 then n = 0 end
    if n < 60 then return ("%ds ago"):format(n) end
    if n < 3600 then return ("%dm ago"):format(math.floor(n / 60)) end
    if n < 86400 then return ("%dh ago"):format(math.floor(n / 3600)) end
    return ("%dd ago"):format(math.floor(n / 86400))
end

--- A sample is honest only when it is a positive number. `units` and `median`
--- both come out of the recorder's packed string, where a field that was never
--- sampled decodes to 0: that is not a small value, it is a HOLE (QM-043 -- a
--- bucket with no sample draws nothing, and inventing a zero would read as "no
--- sales" or "free", two different lies).
local function Sample(v)
    v = tonumber(v)
    if not v or v <= 0 then return nil end
    return v
end
Panel.Sample = Sample

--- One item's history as the strip sees it, or nil when no scan has seen it:
--- `{ n, drawn, shown = last BAR_BARS records (oldest first),
---    vLo, vHi, pLo, pHi, first, last }`.
--- The window is the newest 7 scans that saw the item. QM-154: TWO scales, one
--- per unit -- the bars are the scan's VOLUME (`units`) on the window's own
--- volume range, the line is its MEDIAN price on the window's own median range.
--- A shared range would make one of the two numbers lie: a 90-copper median and
--- a 90-unit stack are not comparable, so each scale is built from its own
--- samples only, and a hole contributes to neither.
local function MarketOf(itemID, house)
    local M = ns.Market
    if type(M) ~= "table" or type(M.Series) ~= "function" then return nil end
    local ok, series = pcall(M.Series, itemID, house)
    if not ok or type(series) ~= "table" then return nil end
    local n = #series
    if n == 0 then return nil end
    local shown = {}
    local vLo, vHi, pLo, pHi, drawn = nil, nil, nil, nil, 0
    for i = math.max(1, n - BAR_BARS + 1), n do
        local rec = series[i]
        shown[#shown + 1] = rec
        local v = Sample(rec.units)
        if v then
            drawn = drawn + 1
            if not vLo or v < vLo then vLo = v end
            if not vHi or v > vHi then vHi = v end
        end
        local p = Sample(rec.median)
        if p then
            if not pLo or p < pLo then pLo = p end
            if not pHi or p > pHi then pHi = p end
        end
    end
    return { n = n, drawn = drawn, shown = shown,
        vLo = vLo, vHi = vHi, pLo = pLo, pHi = pHi,
        first = series[1], last = series[n], lastT = tonumber(series[n].t) or 0 }
end

--- A value's height in PHYSICAL px: 1..BAR_MAX across a window's own min..max,
--- so the window's own floor still draws a 1px line (a vanished bar reads as
--- "no sale", which is a different fact). A flat window is half height: there is
--- no span to scale, and it must never divide by zero. QM-154: the range is
--- handed IN, because volume and price keep one each.
local function BarH(lo, hi, v)
    if not lo or not hi or hi <= lo then return BAR_MAX / 2 end
    local step = (tonumber(v) or lo) - lo
    if step < 0 then step = 0 elseif step > hi - lo then step = hi - lo end
    return 1 + math.floor(step / (hi - lo) * (BAR_MAX - 1) + 0.5)
end
Panel.BarH = BarH

--- QM-154: the bar's height -- the window's OWN volume range.
local function VolH(mk, v) return BarH(mk.vLo, mk.vHi, v) end
Panel.VolH = VolH

--- QM-154: the line's height -- the window's OWN median range, never the
--- volume's: one scale per unit or the drawing lies about one of them.
local function PriceH(mk, v) return BarH(mk.pLo, mk.pHi, v) end
Panel.PriceH = PriceH

--- A height in the strip's own space: BarH's 1..BAR_MAX mapped onto the strip's
--- cap (the row's top room, at most BAR_MAX physical px), never below 1 px.
local function Phys(h, cap)
    local p = math.floor((tonumber(h) or 1) * cap / BAR_MAX + 0.5)
    if p < 1 then p = 1 end
    return p
end
Panel.Phys = Phys

--- The third line, one fixed format:
---   min 1g 47s - median 1g 52s - 5th unit 1g 49s - 33 in 5 lots - +12% / 4 scans
--- The numbers are the NEWEST scan's; the trend is the window's first vs newest
--- min and only exists with 2+ scans. Past 24 h the trend is replaced by
--- `stale N h`, because a percentage over old scans is the more misleading half.
local function MarketLine(mk, now)
    local last = mk.last
    local text = ("min %s - median %s - 5th unit %s - %d in %d lots"):format(
        Money(last.min), Money(last.median), Money(last.d5),
        math.floor(tonumber(last.units) or 0), math.floor(tonumber(last.n) or 0))
    local age = (now or 0) - (mk.lastT or 0)
    if age > STALE_SECS then
        return text .. (" - stale %d h"):format(math.floor(age / 3600))
    end
    if mk.n >= 2 then
        local f = tonumber(mk.first.min)
        if f and f > 0 then
            return text .. (" - %s%% / %d scans"):format(
                OneDecimal(((tonumber(last.min) or 0) - f) / f * 100, true), mk.n)
        end
        return text .. (" - %d scans"):format(mk.n)
    end
    return text .. " - 1 scan"
end
Panel.MarketLine = MarketLine

--- QM-152: the ONE provenance marker a price line wears while a scan runs.
--- PURE: (now, the record's own t) in, one sentence out -- ` · last scan 3h ago`
--- -- or nil when there is no record to date, because a marker must never name
--- an age of nothing. The age wording is AgeText's, the same word the strip's
--- tooltip prints, so the panel and the tooltip can never date one record two
--- ways. Nothing here decides WHEN to draw it: that is `Scanning()`'s call, and
--- a draw without a scan appends nothing at all.
local function ScanMark(now, lastT)
    local t = tonumber(lastT) or 0
    if t <= 0 then return nil end
    local age = (tonumber(now) or 0) - t
    if age < 0 then age = 0 end
    return " " .. DOT .. " " .. MARK_WORD .. " " .. AgeText(age)
end
Panel.ScanMark = ScanMark

--- QM-152: the ONE composition of a price line -- the record's own sentence, and
--- the marker after it while a scan runs. Nothing else may append the marker, so
--- a row can never wear two of them or wear one over someone else's number. A
--- row with no record is NOT this function's business: the caller draws the
--- empty state, because only it knows whether a scan is asking.
local function PriceLine(mk, now, scanning)
    local text = MarketLine(mk, now)
    local mark = scanning and ScanMark(now, mk.lastT) or nil
    if mark then return text .. mark end
    return text
end
Panel.PriceLine = PriceLine

--- The scan records' `auctions` counts keyed by scan time, so the strip tooltip
--- can say how big each remembered scan was (the spec's honest-limit #2: a
--- partial capture has to be visible). One M.Scans() call per draw, not per row.
local function ScanSizes(house)
    local map = {}
    local M = ns.Market
    if type(M) ~= "table" or type(M.Scans) ~= "function" then return map end
    local ok, scans = pcall(M.Scans, house)
    if not ok or type(scans) ~= "table" then return map end
    for i = 1, #scans do
        local sc = scans[i]
        local t = type(sc) == "table" and tonumber(sc.t)
        if t then map[t] = tonumber(sc.auctions) end
    end
    return map
end
Panel.ScanSizes = ScanSizes

--- QM-139: fit `text` into `avail` UI units on `fs`'s own face, cutting at a
--- byte boundary and ending in ELLIPSIS. Returns the text now drawn and whether
--- it was cut. A string that already fits is left alone.
local function FitText(fs, text, avail)
    if type(text) ~= "string" or text == "" then return text, false end
    fs:SetText(text)
    if Ink(fs) <= avail + 0.01 then return text, false end
    local lo, hi = 0, #text
    while lo < hi do
        local mid = math.floor((lo + hi) / 2) + 1
        fs:SetText(text:sub(1, mid) .. ELLIPSIS)
        if Ink(fs) <= avail + 0.01 then lo = mid else hi = mid - 1 end
    end
    -- never split a UTF-8 sequence in half (an item name may carry accents)
    while lo > 0 do
        local b = text:byte(lo + 1)
        if b and b >= 0x80 and b < 0xC0 then lo = lo - 1 else break end
    end
    local out = text:sub(1, lo) .. ELLIPSIS
    fs:SetText(out)
    return out, true
end

--- QM-139: the same fit for a name that carries the stack count. The count is
--- never cut (it is a number the player needs) and the colour codes around it
--- are never split, so only the NAME is shortened.
local function FitName(fs, name, count, avail)
    fs:SetText(name .. count)
    if Ink(fs) <= avail + 0.01 then return false end
    local best = 0
    local lo, hi = 0, #name
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        fs:SetText(name:sub(1, mid) .. ELLIPSIS .. count)
        if Ink(fs) <= avail + 0.01 then best = mid; lo = mid + 1 else hi = mid - 1 end
    end
    fs:SetText(name:sub(1, best) .. ELLIPSIS .. count)
    return true
end

--- QM-139: the panel width this row needs with all of its text shown. The three
--- lines are measured on the row's OWN FontStrings after SetText; the constants
--- are the ones LayoutRow anchors with (icon column 33, the row's 2-unit right
--- inset, the strip's gap and width, then 2*EDGE + 2*PAD for the list's pads).
--- QM-142: the 40-unit verdict chip and its 6-unit gap are GONE from the name
--- line's need -- that is the share the removal freed.
local function RowNeed(row, mk)
    local label = 33 + Ink(row.label) + ROW_INSET
    if mk then label = label + STRIP_GAP + StripW(mk) end
    local hint = 33 + Ink(row.hint) + 6 + Ink(row.value) + ROW_INSET
    local market = mk and (33 + Ink(row.market) + ROW_INSET) or 0
    local need = label
    if hint > need then need = hint end
    if market > need then need = market end
    return need + 2 * EDGE + 2 * PAD
end

--- QM-160: ONE geometry path for both row kinds. A pile row (LayoutRow) and a
--- shortfall row (BuyLayout) used to carry a hand-copied block each -- the same
--- SetSize, the same name-line centre, the same icon column -- which is exactly
--- how two copies of geometry drift apart (QM-120's defect class). The shape is
--- Main.lua's QM-095 layout: the two-line block hangs from the row's TOP
--- (topPad), so nothing can drop below the row; the icon and the quality border
--- are centred on the NAME line (topPad + labelBox/2 below the row's top). Each
--- caller then adds only what is its own: the strip/value/market anchors on a
--- pile row, the BUY press on a shortfall row.
--- Returns the height to stack the next row after, and the box metrics the rest
--- of the caller's anchors are built from.
local function RowGeometry(row, mk)
    local rowH = RowH(mk)
    local _, labelBox, lineGap, hintBox, topPad = RowBox()
    row:SetSize(ListW(), rowH)
    local nameY = rowH / 2 - topPad - labelBox / 2   -- name line centre, above the row's middle
    row.iconBorder:ClearAllPoints()
    row.iconBorder:SetPoint("LEFT", row, "LEFT", PAD - 2, nameY)
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", row, "LEFT", PAD - 1, nameY)
    row.label:ClearAllPoints()
    -- 33 = the icon's column: LEFT 9 (PAD - 1) + 16 wide + 8 of air.
    row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 33, -topPad)
    return rowH, labelBox, lineGap, hintBox, topPad
end

--- QM-171: a solid-colour texture (moved up from below Build so the spline's
--- lazily-created pixel pool can use it from LayoutRow).
local function Solid(parent, layer, sublevel, col, alpha)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, math.max(-8, math.min(7, sublevel or 0)))
    t:SetTexture(WHITE8X8)
    ns.PaintTex(t, col, alpha)
    return t
end

--- QM-171: the uniform Catmull-Rom spline, in its Hermite form: p1/p2 are the
--- two vertices the curve PASSES THROUGH (t=0 -> p1, t=1 -> p2), and the end
--- tangents come from their neighbours p0/p3 at CR_TENSION. This is the classic
--- matrix with the standard 1/2 tension -- written out so the tension is a named
--- constant and the curve's ends are visible where they belong.
local function CatmullRom(p0, p1, p2, p3, t)
    local t2 = t * t
    local t3 = t2 * t
    local m1 = CR_TENSION * (p2 - p0)     -- tangent at p1
    local m2 = CR_TENSION * (p3 - p1)     -- tangent at p2
    return (2 * t3 - 3 * t2 + 1) * p1 + (t3 - 2 * t2 + t) * m1
        + (-2 * t3 + 3 * t2) * p2 + (t3 - t2) * m2
end

--- QM-171: ONE run of consecutive samples as a Catmull-Rom path, at whole
--- physical px. `run` is the sample indices (ascending), `ph` their median rows
--- (1..cap) and `cap` the strip's own top row. Returns a list of
--- `{ s = segment, x = column, y = row }` in WALK order: the first pixel IS the
--- run's first vertex and every later pixel is exactly 1 px from the one before
--- it on either axis (the curve is sampled once per physical column, then each
--- column-to-column rise is walked a pixel at a time). The phantom control
--- points are a REFLECTED clamp (p0 = 2*p1 - p2 at the start, p3 = 2*p2 - p1 at
--- the end): the curve starts and ends ON the first/last median, the end tangent
--- is the chord's own -- so a 2-sample run is the exact straight segment and a
--- longer run does not flatten at its ends -- and the sampled row is clipped to
--- the strip's 1..cap band (a spline may overshoot two records; ink outside the
--- box would be a value the data never had). The caller hands in ONE run only:
--- a hole is never inside it.
local function SplineRun(run, ph, cap)
    local out = {}
    local m = #run
    local px = (run[1] - 1) * SEG_COLS + VERTEX_X
    local py = ph[run[1]]
    out[1] = { s = run[1], x = px, y = py }
    for k = 1, m - 1 do
        local a, b = run[k], run[k + 1]
        local yA, yB = ph[a], ph[b]
        local yP = (k > 1) and ph[run[k - 1]] or (2 * yA - yB)
        local yN = (k + 2 <= m) and ph[run[k + 2]] or (2 * yB - yA)
        local xa = (a - 1) * SEG_COLS + VERTEX_X
        local xb = (b - 1) * SEG_COLS + VERTEX_X
        for x = xa + 1, xb do
            local t = (x - xa) / (xb - xa)      -- uniform x: t is linear in x
            local iy = math.floor(CatmullRom(yP, yA, yB, yN, t) + 0.5)
            if iy < 1 then iy = 1 elseif iy > cap then iy = cap end
            local dy = iy - py
            local steps = (dy < 0) and -dy or dy
            if steps < 1 then steps = 1 end
            -- the column at the right vertex belongs to the NEXT segment (the
            -- one that starts there); the run's last vertex has no segment of
            -- its own, so it stays with this one.
            local s = (x < xb) and a or ((b < run[m]) and b or a)
            for q = 1, steps do
                out[#out + 1] = { s = s, x = x,
                    y = py + math.floor(dy * q / steps + 0.5) }
            end
            py = iy
        end
    end
    return out
end

--- QM-120: a pile row's geometry, applied on EVERY call -- the pool outlives a
--- uiScale change, and the height is content. The shared block is QM-160's
--- RowGeometry; what is left here is the PILE's own: the "-> toon" value rides
--- the HINT line, right-aligned, instead of the row's bottom edge.
--- QM-134: a row WITH market data gains ONE hint line of height (the shim's own
--- hintBox + lineGap, never a literal) and the strip on the name line, right
--- against the row's inner edge; the label then ends before the strip.
--- QM-142: no verdict chip on the row any more, so the strip and the name both
--- end at the row's own inset (ROW_INSET) instead of at the chip's left edge.
--- Returns the height the caller must stack the next row after.
local function LayoutRow(row)
    local mk = rawget(row, "__market")
    local rowH, labelBox, lineGap, hintBox, topPad = RowGeometry(row, mk)
    if mk then
        -- QM-134/QM-142: the strip ends on the row's inner edge; the name ends
        -- before it, one STRIP_GAP away.
        row.label:SetPoint("RIGHT", row.strip, "LEFT", -STRIP_GAP, 0)
        local px = Px(1)
        local n = #mk.shown
        -- QM-134: never taller than the row's own top room (the pad above the
        -- name line plus the line box itself). At 1.0 and 0.64 the cap is 12 px,
        -- the design's number; at 0.5 the name line is thinner and the strip
        -- shrinks with it instead of poking through the row's top edge.
        local cap = math.floor((topPad + labelBox) / px + 0.5)
        if cap > BAR_MAX then cap = BAR_MAX elseif cap < 1 then cap = 1 end
        row.strip:SetSize(StripW(mk), cap * px)
        row.strip:ClearAllPoints()
        -- QM-142: the strip ends on the row's inner edge -- no chip to clear.
        row.strip:SetPoint("RIGHT", row, "RIGHT", -ROW_INSET, 0)
        -- QM-154/QM-167: one column per scan -- VOLUME as the bar (scaled to
        -- the window's own volume range), the MEDIAN price as a connected
        -- polyline on its own range. A scan with no sample draws neither bar nor
        -- point (QM-043: a hole is a hole, never an invented zero) and it BREAKS
        -- the line: the two segments that would have touched it stay hidden.
        local ph = {}                 -- each column's price height, PHYSICAL px
        for i = 1, n do
            local rec = mk.shown[i]
            local m = rec and Sample(rec.median)
            ph[i] = m and Phys(PriceH(mk, m), cap) or nil
        end
        for i = 1, BAR_BARS do
            local bar, dot = row.bars[i], row.dots[i]
            local rec = mk.shown[i]
            local v = rec and Sample(rec.units)
            if bar then
                if v then
                    local phys = Phys(VolH(mk, v), cap)
                    bar:SetSize(BAR_W * px, phys * px)
                    bar:ClearAllPoints()
                    bar:SetPoint("BOTTOMLEFT", row.strip, "BOTTOMLEFT",
                        (i - 1) * (BAR_W + BAR_GAP) * px, 0)
                    ns.PaintTex(bar, C.text, BAR_ALPHA)
                    bar:Show()
                else
                    bar:Hide()
                end
            end
            local y = ph[i]
            if dot then
                if y then
                    dot:SetSize(BAR_W * px, LINE_H * px)
                    dot:ClearAllPoints()
                    dot:SetPoint("BOTTOMLEFT", row.strip, "BOTTOMLEFT",
                        (i - 1) * (BAR_W + BAR_GAP) * px, (y - LINE_H) * px)
                    ns.PaintTex(dot, C.accent, 1)
                    dot:Show()
                else
                    dot:Hide()
                end
            end
        end
        -- QM-171: the median line BETWEEN two scans, as a Catmull-Rom SPLINE
        -- through those same (x, median) vertices. It interpolates, so the line
        -- still passes through every scan's median -- QM-167's honesty rule, no
        -- value invented between two records -- and it bends between them
        -- instead of breaking at each one. The raster walks the curve one
        -- physical pixel at a time, so no two drawn pixels are more than 1 px
        -- apart on either axis: the QM-167 stair is gone. A run of consecutive
        -- samples is its OWN curve -- a hole ends a run, so no segment crosses a
        -- gap (QM-043/QM-154) -- and its ends sit ON the first/last median. Two
        -- samples draw the straight chord (a reflected clamp is the chord), one
        -- sample keeps its dot and draws no segment.
        local segN = {}                -- pixels actually drawn per segment
        for i = 1, BAR_BARS - 1 do
            segN[i] = 0
            local pool = row.segs[i]
            for j = 1, #pool do pool[j]:Hide() end
        end
        do
            local run = {}
            for i = 1, n + 1 do
                local y = ph[i]
                if y then
                    run[#run + 1] = i
                elseif #run > 0 then
                    if #run > 1 then
                        local path = SplineRun(run, ph, cap)
                        for q = 1, #path do
                            local p = path[q]
                            local k = segN[p.s] + 1
                            if k <= SEG_PX_MAX then
                                segN[p.s] = k
                                local pool = row.segs[p.s]
                                local t = pool[k]
                                if not t then
                                    t = Solid(row.strip, "ARTWORK", 1, C.accent)
                                    pool[k] = t
                                end
                                t:SetSize(px, px)
                                t:ClearAllPoints()
                                t:SetPoint("BOTTOMLEFT", row.strip, "BOTTOMLEFT",
                                    p.x * px, (p.y - LINE_H) * px)
                                ns.PaintTex(t, C.accent, 1)
                                t:Show()
                            end
                        end
                    end
                    run = {}
                end
            end
        end
        -- QM-152: a row with no record behind it reserves the price line and
        -- nothing else -- an empty strip is a zero-width button waiting to eat
        -- a click, so it is hidden, not shown at width 0.
        if #mk.shown > 0 then row.strip:Show() else row.strip:Hide() end
        row.market:ClearAllPoints()
        row.market:SetPoint("TOPLEFT", row.hint, "BOTTOMLEFT", 0, -lineGap)
        row.market:SetPoint("RIGHT", row, "RIGHT", -2, 0)
        row.market:Show()
    else
        row.label:SetPoint("RIGHT", row, "RIGHT", -ROW_INSET, 0)
        row.strip:Hide()
        row.market:Hide()
    end
    row.value:ClearAllPoints()
    -- The value's RIGHT point is its vertical MIDDLE: put it on the hint
    -- line's centre. Measured from the row's TOP that centre is
    -- topPad + labelBox + lineGap + hintBox/2 down; the RIGHT anchor point is
    -- the row's MIDDLE (rowH/2 down), so the offset is the difference.
    row.value:SetPoint("RIGHT", row, "RIGHT", -2,
        rowH / 2 - (topPad + labelBox + lineGap + hintBox / 2))
    row.hint:ClearAllPoints()
    row.hint:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -lineGap)
    row.hint:SetPoint("RIGHT", row.value, "LEFT", -6, 0)
    return rowH
end

local frame, scroll, content, titleFS, subFS, hintFS, emptyFS
-- QM-141: the scan spinner's two header strings (built with the panel).
local scanGlyph, scanFS
local pool = {}                -- row buttons, reused
-- QM-147: the shortfall rows are their OWN pool -- they carry the BUY press the
-- pile rows must not have (ahpanel [4] pins "the only Button on a pile row is
-- the market strip"), and the two blocks stack independently.
local shortPool = {}
local buyCaption                -- the block's caption string, built with the panel
local panelH = 240
local refreshQueued = false

-- What the panel last drew and last did. Read-only, for /fac debug: a paste has
-- to say what the panel thinks it is doing.
local state = { rows = {}, shown = false, side = nil, anchored = nil, moved = false,
    picked = 0, recat = 0, refused = 0, clicks = 0,
    bars = 0, lines = 0,     -- QM-134: the last draw's strip/line counts
    lastBlock = nil, lastPick = nil, lastRecat = nil,
    -- QM-147: the shortfall block. `shorts` is what the last draw drew, `bought`
    -- the units this session has paid for per item (they arrive by mail, so the
    -- floor's own number does not move), `askedAt` the per-item search clock.
    shorts = {}, bought = {}, askedAt = {}, asked = 0, lastBuy = nil,
    -- QM-164: the row sell press. `posting` is the SYNCHRONOUS in-flight guard
    -- (set before the post call, released on its answer, so a re-entrant second
    -- press cannot double-post); `postPending` is the client's own unanswered
    -- post (until AUCTION_HOUSE_AUCTION_CREATED / POST_ERROR / the window
    -- closing), which the row draws as "posting..."; `lastPost` is the outcome
    -- /fac debug prints. No timer and no queue: one press, one call.
    posting = false, postPending = nil, lastPost = nil }

-- QM-061: every string states its size in PHYSICAL pixels (Skin.PX role), the
-- template only picks the face.
local function FS(parent, template, role)
    local fs = ns.FontString(parent, nil, "OVERLAY", template)
    if fs and ns.Skin and type(ns.Skin.TextPx) == "function" then
        local PX = ns.Skin.PX or {}
        ns.Skin.TextPx(fs, PX[role or "body"] or 8)
    end
    return fs
end

local function InCombat()
    local fn = rawget(_G, "InCombatLockdown")
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn)
    return ok and v and true or false
end

--- Blizzard's auction window, as a frame. A LAZY global: nil until the client has
--- loaded the auction UI, so it is only ever read here, never at load time.
local function AuctionFrame()
    return rawget(_G, "AuctionHouseFrame")
end

--- Is the auction window on screen? (Read-only, for /fac debug.)
local function AHOpen()
    local f = AuctionFrame()
    if type(f) ~= "table" or type(f.IsShown) ~= "function" then return false end
    local ok, shown = pcall(f.IsShown, f)
    return ok and shown == true
end

--- A frame's rectangle in UI units, or nil when the client cannot say yet.
local function Rect(f)
    if type(f) ~= "table" then return nil end
    local l = type(f.GetLeft) == "function" and f:GetLeft() or nil
    local b = type(f.GetBottom) == "function" and f:GetBottom() or nil
    local w = type(f.GetWidth) == "function" and f:GetWidth() or nil
    local h = type(f.GetHeight) == "function" and f:GetHeight() or nil
    if type(l) ~= "number" or type(b) ~= "number"
        or type(w) ~= "number" or type(h) ~= "number" then return nil end
    -- A frame the client has not laid out yet answers 0x0, not nil: that is "no
    -- geometry yet", exactly like nil (QM-024).
    if w <= 0 or h <= 0 then return nil end
    return { frame = f, left = l, bottom = b, width = w, height = h,
        right = l + w, top = b + h }
end

local function Overlaps(a, b)
    if not a or not b then return false end
    return a.left < b.right and b.left < a.right
        and a.bottom < b.top and b.bottom < a.top
end

--- The screen, in the same units the frames use (UIParent's own rectangle).
local function ScreenRect()
    return Rect(rawget(_G, "UIParent"))
end

--- QM-139: the widest this screen allows. The 560 constant is the design's
--- ceiling, the share keeps a 30%-wide panel on a narrow client, and the floor
--- wins when a screen is too small for even 30% (a 240-wide panel could not
--- show one price sentence, so it is not a width worth honouring).
local function CapWidth()
    local screen = ScreenRect()
    local cap = PANEL_WIDE
    if screen and type(screen.width) == "number" then
        cap = math.min(cap, screen.width * PANEL_SHARE)
    end
    if cap < PANEL_MIN then cap = PANEL_MIN end
    return cap
end

--- QM-139: after a drag, anchor the panel on the corner NEAREST the screen edge
--- it ended up against, so a wider draw grows INWARD instead of off screen. The
--- client's StopMovingOrSizing leaves whichever point it likes; this makes the
--- growth direction follow the player's placement. Reads the rect it holds now.
local function ParkCorner(f)
    local r, s = Rect(f), ScreenRect()
    if not r or not s then return end
    local right = (s.right - r.right) < (r.left - s.left)
    local top = (s.top - r.top) < (r.bottom - s.bottom)
    local hx = right and (r.right - s.right) or (r.left - s.left)
    local vy = top and (r.top - s.top) or (r.bottom - s.bottom)
    local v = top and "TOP" or "BOTTOM"
    local h = right and "RIGHT" or "LEFT"
    f:ClearAllPoints()
    f:SetPoint(v .. h, UIParent, v .. h, hx, vy)
end

--- Is a muted verdict hiding its rows? Mute is display state in /fac and it wins
--- everywhere; an older Main without the reader simply mutes nothing here.
local function Muted(verdict)
    local Main = ns.Main
    if type(Main) ~= "table" or type(Main.IsMuted) ~= "function" then return false end
    local ok, v = pcall(Main.IsMuted, verdict)
    return ok and v == true
end

-- ------------------------------------------------------------------ the list

--- The auction pile: every row whose OWN verdict is `auction`, one group per
--- itemID in first-seen BAG order. A group carries its first stack (the one a drag
--- picks up), that stack's judged sentence (the price text, read as is) and the
--- destination Judge.DeliveryTo routed it to, if any. A vendor / keep / quest /
--- mail row is not here: the verdict decides, never this file.
function Panel.Collect()
    local out, byID = {}, {}
    local Judge = ns.Judge
    if type(Judge) ~= "table" or type(Judge.Verdicts) ~= "function" then return out end
    if Muted("auction") then return out end
    local ok, judged = pcall(Judge.Verdicts, Judge)
    if not ok or type(judged) ~= "table" then return out end
    for _, r in ipairs(judged) do
        local e = type(r) == "table" and type(r.entry) == "table" and r.entry or nil
        if e and r.verdict == "auction" and not r.questItem and e.itemID then
            local group = byID[e.itemID]
            local count = tonumber(e.count) or 1
            if group then
                group.stacks = group.stacks + 1
                group.total = group.total + count
            else
                local to
                if type(Judge.DeliveryTo) == "function" then
                    local okTo, dest = pcall(Judge.DeliveryTo, r)
                    if okTo and type(dest) == "string" and dest ~= "" then to = dest end
                end
                group = {
                    itemID = e.itemID, entry = e, bag = e.bag, slot = e.slot,
                    name = e.name or ("item " .. tostring(e.itemID)),
                    reason = r.reason, to = to, stacks = 1, total = count,
                }
                byID[e.itemID] = group
                out[#out + 1] = group
            end
        end
    end
    return out
end

-- ------------------------------------------- QM-147: the shortfall block
-- The bank alt's half of the panel. It OWNS no arithmetic and takes no decision
-- the logic layer has not already taken: Logic/Buy.lua (QM-146) answers the
-- shortfall, the live quote and the pre-flight, one stable sentence per gate.
-- This half asks, draws, and -- on the player's press -- makes the calls the
-- plan names. The press itself lives with the other two verbs (below), after
-- Refuse: a refusal has to go through the SAME one sentence and counter the
-- drag and the right-click use.

--- Am I the toon the account buys from? QM-029's rule, spelled the way Judge's
--- stock pass spells it: the stored role name and the playing name compare
--- through ns.SameToon, so "Brinwen" and "Brinwen Stonecursed" are one toon.
--- A panel that cannot tell answers NO -- no role means no rows and no press.
local function OnBank()
    local alts = ns.Alts
    if type(alts) ~= "table" or type(alts.Bank) ~= "function" then return false end
    local ok, name = pcall(alts.Bank, alts)
    if not ok or type(name) ~= "string" or name == "" then return false end
    return ns.SameToon(name, ns.PlayerName())
end
Panel.OnBank = OnBank

--- QM-165: the "?" a shortfall row draws while the client's item cache is still
--- filling. INV_Misc_QuestionMark; the row keeps its name and its sentence, so
--- the placeholder is about the ICON only, never the row.
local QUESTION_ICON = 134400

--- QM-165: the ids the last draw could not put an icon on -- [itemID] = true
--- while the row waits for ITEM_DATA_LOAD_RESULT. Rebuilt by every draw (its
--- BindShorts pass), so /fac debug's count is the last draw's truth and a
--- resolved id stops waiting.
local iconWait = {}
--- QM-165: ids the client REFUSED to load (ITEM_DATA_LOAD_RESULT's success ==
--- false). The "?" is final for the session there, and re-asking on every draw
--- would be the poll this card forbids.
local iconDead = {}
local iconAsked = 0            -- load requests issued this session (/fac debug)

--- QM-165: how many drawn rows are waiting for their icon (read-only).
local function WaitCount()
    local n = 0
    for _ in pairs(iconWait) do n = n + 1 end
    return n
end

--- QM-165: ask the client to cache ONE item's data. The call is
--- C_Item.RequestLoadItemDataByID -- the client's own name, taken from this
--- tree's proven uses (Logic/Market.lua:957's QM-131 repair, Logic/ItemIndex.lua:455
--- paces it), never from Classic memory. Fail-open: no API, no request, "?" stays.
local function AskIcon(id)
    id = tonumber(id)
    if not id or iconDead[id] then return false end
    local item = rawget(_G, "C_Item")
    local fn = type(item) == "table" and rawget(item, "RequestLoadItemDataByID")
    if type(fn) ~= "function" then return false end
    local ok = pcall(fn, id)
    if ok then iconAsked = iconAsked + 1 end
    return ok
end

--- One item's face, from the client's own item cache: name, link, icon, quality.
--- READ-ONLY and fail-open: the shortfall number is the fact, the face is
--- decoration, and C_Item.GetItemInfo answers nil until the id is cached
--- (ITEM_DATA_LOAD_RESULT brings the panel back with the face).
--- QM-165: the icon on 16001 is a texture FILE ID -- a NUMBER -- not the string
--- path a Classic-era client answered, so the string-only read this used to do
--- threw the icon away while the name came through: the player's "?" on every
--- shortfall row. The name falls back to the client's own name index, so a row
--- whose ICON is still in flight still reads as the item, never as "item 1234".
local function ItemFace(id)
    local name, link, quality, _, _, _, _, _, _, icon =
        ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, id)
    if type(name) ~= "string" or name == "" then
        name = ns.Call({ "C_Item.GetItemNameByID" }, id)
    end
    if type(name) ~= "string" or name == "" then name = nil end
    if type(link) ~= "string" or link == "" then link = nil end
    if type(icon) ~= "string" and type(icon) ~= "number" then icon = nil end
    if icon == "" then icon = nil end
    return name, link, icon, tonumber(quality)
end

--- The N in B.Quote's short-market refusal ("the market lists only N of the M
--- units"), or nil. The logic layer REFUSES a market that cannot cover the whole
--- want instead of returning a partial plan, so this is the one sentence the
--- panel reads as a NUMBER -- and only to offer "buy what exists", which is what
--- the player asked for. A reworded sentence simply stops matching: the row then
--- offers no partial buy and nothing invents units. Pinned by ahpanel [13].
local function Cover(why)
    if type(why) ~= "string" then return nil end
    local n = why:match("the market lists only (%d+) of the %d+ units")
    return tonumber(n)
end
Panel.Cover = Cover

--- The price sentence on a shortfall row. PURE: numbers in, one sentence out, so
--- the suite pins every branch without inventing a row.
---   AH 1s 20c ea - 3 for 3s 60c                   (a live quote that covers)
---   AH 1s 20c ea - 3 for 3s 60c - the market has 3 (a partial market)
---   AH 1s 20c ea - 5 for 6s 00c - a whole stack overshoots
---   last scan 1s 20c ea - no live listings        (no quote: the estimate)
---   no live quote yet                             (nothing to say)
--- plus "N bought, in the mail" once this session has bought some, because a
--- purchase is delivered by MAIL and the floor stays short until it lands.
function Panel.BuySentence(want, plan, line, bought, cover)
    local parts = {}
    if plan then
        parts[1] = ("AH %s ea - %d for %s"):format(
            Money(plan.minUnit), plan.units, Money(plan.cost))
        if cover and cover < (tonumber(want) or 0) then
            parts[2] = ("the market has %d"):format(cover)
        end
        if plan.overshoot then parts[#parts + 1] = "a whole stack overshoots" end
    elseif line then
        parts[1] = ("last scan %s ea"):format(Money(line.unit))
        parts[2] = "no live listings"
    else
        parts[1] = "no live quote yet"
    end
    if (tonumber(bought) or 0) > 0 then
        parts[#parts + 1] = ("%d bought, in the mail"):format(bought)
    end
    return table.concat(parts, " " .. DOT .. " ")
end

--- Every item the account's floors are short of right now, with what the client
--- can quote for it and how many units the market can actually cover. nil when
--- this toon is not the bank alt or the buy module is absent -- the panel then
--- draws exactly what it drew before QM-147.
--- Returns rows, the ids of short items NOBODY has quoted yet (the caller pumps
--- one search for them: without it the row could never gain a live quote), and
--- how many of the DRAWN rows have no live quote yet (QM-157: every short item
--- the query lists draws a row, quoted or not -- `missing` counts the unquoted
--- rows, never the rows not drawn).
--- READ-ONLY: B.Quote reads the client's cached listings and issues no query;
--- B.Ask is the one read that does, and Panel.PumpAsk paces it.
function Panel.Shortfalls()
    if not OnBank() then return nil, {}, 0 end
    local B = ns.Buy
    if type(B) ~= "table" or type(B.Status) ~= "function"
        or type(B.Quote) ~= "function" then return nil, {}, 0 end
    local ok, st = pcall(B.Status)
    if not ok or type(st) ~= "table" or type(st.rows) ~= "table" then return nil, {}, 0 end
    local out, unquoted, missing = {}, {}, 0
    for i = 1, #st.rows do
        local r = st.rows[i]
        local id = type(r) == "table" and tonumber(r.id) or nil
        local want = type(r) == "table" and tonumber(r.want) or 0
        if id and want > 0 then
            -- What is STILL to buy this session: the units already paid for
            -- belong to the mail, not to the market.
            local bought = tonumber(state.bought[id]) or 0
            local left = math.floor(want) - bought
            if left > 0 then
                local plan, why = B.Quote(id, left)
                local cover = left
                if not plan then
                    local n = Cover(why)
                    if n and n > 0 and n < left then
                        local part = B.Quote(id, n)
                        if part then plan, cover = part, n end
                    end
                end
                -- QM-157: the recorder's newest line, read for BOTH halves of
                -- the block (a quoted row keeps it exactly as before; a
                -- planless row needs it for its own "last scan" sentence).
                local line
                if type(B.MarketLine) == "function" then
                    local okL, l = pcall(B.MarketLine, id)
                    if okL and type(l) == "table" then line = l end
                end
                local name, link, icon, quality = ItemFace(id)
                -- QM-157: the gate sentence a planless row carries -- the
                -- query's own `why` (B.List read it from the recorder) first,
                -- the quote's refusal second, nil when neither has one.
                local rowWhy = nil
                if type(r.why) == "string" and r.why ~= "" then
                    rowWhy = r.why
                elseif type(why) == "string" and why ~= "" then
                    rowWhy = why
                end
                if plan then
                    out[#out + 1] = {
                        itemID = id, want = left, floor = tonumber(r.floor) or 0,
                        bought = bought, plan = plan, cover = cover, line = line,
                        name = name or ("item " .. tostring(id)),
                        link = link, icon = icon, quality = quality,
                        text = Panel.BuySentence(left, plan, line, bought, cover),
                    }
                else
                    -- QM-157: no live quote is no reason to drop the row. The
                    -- query LISTED this item; the row says so in its own
                    -- sentence ("no live quote yet", or the recorder's last
                    -- scan) and carries the gate sentence that would refuse
                    -- the purchase today -- the query's own `why` first, the
                    -- quote's refusal second -- for the press and the hover.
                    missing = missing + 1
                    if type(why) == "string" and why:find("no live listings", 1, true) then
                        unquoted[#unquoted + 1] = id
                    end
                    out[#out + 1] = {
                        itemID = id, want = left, floor = tonumber(r.floor) or 0,
                        bought = bought, plan = nil, cover = left, line = line,
                        name = name or ("item " .. tostring(id)),
                        link = link, icon = icon, quality = quality,
                        text = Panel.BuySentence(left, nil, line, bought, nil),
                        why = rowWhy,
                    }
                end
            end
        end
    end
    return out, unquoted, missing
end

--- The ONE search the panel issues. A short item the client was never asked
--- about has no cached listings to quote, so its row could not exist: B.Ask is a
--- SEARCH (never a purchase), paced per item by ASK_GAP and bounded per draw by
--- ASK_MAX, because the client allows 100 queries a minute. Every refusal it
--- makes (throttled house, combat, closed house) is its own and harmless.
local function PumpAsk(ids)
    local B = ns.Buy
    if type(B) ~= "table" or type(B.Ask) ~= "function" then return 0 end
    local now, sent = Now(), 0
    for i = 1, #ids do
        local id = ids[i]
        local at = state.askedAt[id]
        -- One attempt per OPEN when the clock is unreadable (an unmeasurable
        -- retry would hammer the client's 100/min search budget), and one per
        -- ASK_GAP otherwise.
        if at == nil or (now > 0 and (now - at) >= ASK_GAP) then
            if B.Ask(id) == true then
                -- Stamped ONLY when the query was really issued: a refusal
                -- ("asked a moment ago", a throttled house, combat) must not
                -- cost the item its place in the queue for a whole ASK_GAP.
                state.askedAt[id] = now
                sent = sent + 1
            else
                -- The client is not taking queries this instant: stop the draw
                -- instead of trying (and stamping) the rest of the list.
                break
            end
            if sent >= ASK_MAX then break end
        end
    end
    state.asked = state.asked + sent
    return sent
end
Panel.PumpAsk = PumpAsk

-- ---------------------------------------------------------------- the drawing

local function Build()
    if frame then return frame end
    frame = CreateFrame("Frame", "FacteurAuctionPanel", UIParent)
    frame:SetSize(panelW, panelH)
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    -- The player can park the panel; once dragged, Place() stops auto-anchoring.
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(this)
        state.moved = true
        this:StartMoving()
    end)
    frame:SetScript("OnDragStop", function(this)
        this:StopMovingOrSizing()
        ParkCorner(this)          -- QM-139: grow inward from the near edge
    end)

    -- A dedicated header hit-area: dragging by the title band moves the panel.
    local hdr = CreateFrame("Frame", nil, frame)
    hdr:SetFrameLevel(frame:GetFrameLevel() + 10)
    hdr:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    hdr:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    hdr:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, -HEAD_H)
    hdr:EnableMouse(true)
    hdr:RegisterForDrag("LeftButton")
    hdr:SetScript("OnDragStart", function()
        state.moved = true
        frame:StartMoving()
    end)
    hdr:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        ParkCorner(frame)         -- QM-139: same corner rule as the body drag
    end)

    if ns.Skin then
        ns.Skin.Ground(frame, nil, C.bg)
        ns.Skin.HeaderBar(frame, HEAD_H)
        ns.Skin.AccentRule(frame, HEAD_H)
        ns.Skin.FooterBar(frame, FOOT_H)
    end

    titleFS = FS(frame, "GameFontNormalSmall", "header")
    titleFS:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -10)
    titleFS:SetWordWrap(false)
    titleFS:SetNonSpaceWrap(false)
    ns.PaintText(titleFS, C.text)

    -- QM-141: the scan spinner rides the header band, RIGHT of the title. It
    -- hangs off the title FontString's own right edge, so a font or uiScale
    -- change moves it, and it is measured/cut against the count's ink instead
    -- of ever widening the panel (QM-139: the width comes from the ROWS).
    scanGlyph = FS(frame, "GameFontNormalSmall", "meta")
    scanGlyph:SetPoint("TOPLEFT", titleFS, "TOPRIGHT", SCAN_GAP, 0)
    scanGlyph:SetWidth(Px(SCAN_GLYPH_W))
    scanGlyph:SetJustifyH("CENTER")
    scanGlyph:SetWordWrap(false)
    scanGlyph:SetNonSpaceWrap(false)
    ns.PaintText(scanGlyph, C.textMuted)
    scanGlyph:SetText(SCAN_FRAMES[1])
    scanGlyph:Hide()

    scanFS = FS(frame, "GameFontNormalSmall", "meta")
    scanFS:SetPoint("TOPLEFT", scanGlyph, "TOPRIGHT", SCAN_LABEL_GAP, 0)
    scanFS:SetWordWrap(false)
    scanFS:SetNonSpaceWrap(false)
    ns.PaintText(scanFS, C.textMuted)
    scanFS:Hide()

    subFS = FS(frame, "GameFontNormalSmall", "meta")
    -- QM-120: RIGHT anchors the frame's vertical MIDDLE, so the count sat in
    -- the middle of the LIST (over the last row). The header band is
    -- 0..-HEAD_H; titleFS beside it hangs from TOPLEFT -10.
    subFS:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -10)
    subFS:SetWordWrap(false)
    subFS:SetNonSpaceWrap(false)
    ns.PaintText(subFS, C.textMuted)

    scroll = CreateFrame("ScrollFrame", "FacteurAuctionScroll", frame)
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", EDGE, -(HEAD_H + EDGE))
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -EDGE, FOOT_H + EDGE)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local view = self:GetHeight() or 0
        local range = (self:GetVerticalScrollRange() or 0)
        local rowH = RowBox()      -- QM-120: the step is the content height, read at scroll time
        local at = (self:GetVerticalScroll() or 0) - (delta or 0) * (rowH + ROW_GAP) * 2
        if at < 0 then at = 0 end
        if range > 0 and at > range then at = range end
        if view <= 0 and range <= 0 then at = 0 end
        self:SetVerticalScroll(at)
    end)

    content = CreateFrame("Frame", "FacteurAuctionContent", scroll)
    content:SetPoint("TOPLEFT", scroll, "TOPLEFT", PAD, -PAD)
    content:SetSize(ListW(), 1)
    scroll:SetScrollChild(content)

    emptyFS = FS(frame, "GameFontNormalSmall", "meta")
    emptyFS:SetPoint("TOPLEFT", frame, "TOPLEFT", EDGE + PAD, -(HEAD_H + EDGE + PAD))
    emptyFS:SetWidth(ListW())
    emptyFS:SetJustifyH("LEFT")
    emptyFS:SetWordWrap(true)
    ns.PaintText(emptyFS, C.textMuted)
    emptyFS:SetText("Nothing to put up. No stack in your bags is judged AH right now.")
    emptyFS:Hide()

    hintFS = FS(frame, "GameFontNormalSmall", "meta")
    hintFS:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", EDGE + PAD, 7)
    hintFS:SetWordWrap(false)
    hintFS:SetNonSpaceWrap(false)
    ns.PaintText(hintFS, C.textMuted)
    hintFS:SetText("Drag to the sell box " .. DOT .. " right-click: not for the AH")

    -- QM-147: the shortfall block's caption. Built with the panel and shown only
    -- when the block has rows, in the same muted meta ink as the footer, so the
    -- block reads as a section of THIS list rather than a new surface.
    buyCaption = FS(content, "GameFontNormalSmall", "meta")
    buyCaption:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
    buyCaption:SetJustifyH("LEFT")
    buyCaption:SetWordWrap(false)
    buyCaption:SetNonSpaceWrap(false)
    ns.PaintText(buyCaption, C.textMuted)
    buyCaption:Hide()

    return frame
end

-- ------------------------------------------------------------------ the spinner
-- QM-141: `Market.ScanActive()` is the ONE signal. Nothing here decides what a
-- scan is; this half only says what the header shows and keeps ONE ticker.

local scanTicker, scanToken, scanIx = nil, 0, 0
local scanMode                     -- what the label/ink were last painted for
local scanWas = false              -- QM-152: was a scan live at the last SyncScan?
local SyncScan                     -- forward: the ticker calls it
local SpinnerStop                  -- forward: a replaced module's tick stops itself
local SpinnerStart                 -- forward: SyncScan starts/stops the ONE ticker

--- QM-141: the header's sentence for one phase. Pure, so the suite can pin
--- every branch (the drawn label is this function's answer, cut to the room).
local function ScanLabel(active, phase, frac)
    if phase == "stalled" then return "Scan stalled" end
    if not active then return nil end
    if phase == "reading" then
        if type(frac) == "number" then
            return ("Reading %d%%"):format(math.floor(frac * 100 + 0.5))
        end
        return "Reading..."
    end
    return "Scanning..."
end
Panel.ScanLabel = ScanLabel

--- The room the label has: the panel's right pad and the count's own ink come
--- off, and the header never widens the panel (QM-139 measures the rows), so a
--- label that does not fit is ellipsised like a row line.
local function ScanRoom()
    local x = PAD + Ink(titleFS) + SCAN_GAP + Px(SCAN_GLYPH_W) + SCAN_LABEL_GAP
    local room = panelW - PAD - Ink(subFS) - 8 - x
    if room < 24 then room = 24 end
    return room
end

--- While a scan runs the market line and the price numbers wear the muted ink
--- (they are about to change); the panel's own draw colours come back when it
--- ends. NOTHING moves: no row, no height, no width.
local function ScanInk(active)
    for i = 1, #pool do
        local row = pool[i]
        ns.PaintText(row.value, active and C.textMuted or C.textDim)
        ns.PaintText(row.market, C.textMuted)
    end
end

SyncScan = function(force)
    if not (frame and scanFS and scanGlyph) then return end
    local M = ns.Market
    local active, phase, frac = false, "none", nil
    if type(M) == "table" and type(M.ScanActive) == "function" then
        local ok, a, p, f = pcall(M.ScanActive)
        if ok then active, phase, frac = a == true, p or "none", f end
    end
    local text = ScanLabel(active, phase, frac)
    -- The percent moves INSIDE "reading", so that phase re-labels on every tick;
    -- everything else is repainted only when it changes.
    local mode = tostring(phase)
    if active and phase == "reading" then
        mode = "reading:" .. tostring(type(frac) == "number" and math.floor(frac * 100 + 0.5) or "")
    end
    if force or mode ~= scanMode then
        scanMode = mode
        ScanInk(active)
        if text then
            FitText(scanFS, text, ScanRoom())
            scanFS:Show()
            scanGlyph:Show()
        else
            scanFS:Hide()
            scanGlyph:Hide()
        end
    end
    state.scan = active and true or false
    state.scanphase = phase
    -- QM-152: the marker only exists in a DRAW, and the numbers must name their
    -- age the moment the scan starts -- so the RISING edge asks for one. The
    -- falling edge deliberately does not: the recorder stops the scan BEFORE it
    -- commits (Logic/Market.lua `Finish`), so a redraw there would paint the old
    -- numbers with no marker at all; the 6 s settle redraw lands after the
    -- commit, which is where the marker has to disappear.
    local rose = active and not scanWas
    scanWas = active
    -- QM-141: the ticker runs ONLY while there is something to animate -- the
    -- scan and its 5 s "Scan stalled" tail. No idle timer, so a suite (or a
    -- player) never pays a 4 Hz poll for a panel that is just sitting there.
    if active or phase == "stalled" then
        SpinnerStart()
    else
        SpinnerStop()
    end
    -- The redraw is the panel's own (no timer, no second path); its tail calls
    -- back into this function with scanWas already true, so it cannot recurse.
    if rose and frame and frame:IsShown() and type(Panel.Draw) == "function" then
        Panel.Draw()
    end
end

--- One tick: advance the glyph, then re-read the state. A tick from a module a
--- reload-style rebuild REPLACED stops itself here -- the panel global is the
--- identity of "the module that owns the screen", so an orphaned ticker can
--- never spin beside the new one (the suites load the files twice to prove it).
local function ScanTick()
    if rawget(_G, "FacteurAuctionPanel") ~= frame then
        SpinnerStop()
        return
    end
    scanIx = scanIx % #SCAN_FRAMES + 1
    scanGlyph:SetText(SCAN_FRAMES[scanIx])
    SyncScan()
end

--- QM-141: ONE cancel path. The token invalidates an After chain whose tick is
--- already queued, and the ticker object (when the client has NewTicker) is
--- cancelled, so a close -> reopen, or a reload-style rebuild, can never leave
--- two of them running. The glyph index resets too.
SpinnerStop = function()
    scanToken = scanToken + 1
    local t = scanTicker
    scanTicker = nil
    if type(t) == "table" and type(t.Cancel) == "function" then pcall(t.Cancel, t) end
    scanMode = nil
end

--- Start the ONE ticker while the auction window is up. C_Timer.NewTicker when
--- the client has it (Forever does); the harness stub only has After, so the
--- chain behind the same token is the fallback -- and it is what the suites
--- drive, which is the branch that has to be proven here.
SpinnerStart = function()
    if scanTicker or not (frame and frame:IsShown() and scanFS) then return end
    local timer = rawget(_G, "C_Timer")
    if type(timer) ~= "table" then return end
    if type(timer.NewTicker) == "function" then
        local ok, t = pcall(timer.NewTicker, SCAN_TICK, ScanTick)
        if ok and type(t) == "table" then
            scanTicker = t
            return
        end
    end
    if type(timer.After) ~= "function" then return end
    scanToken = scanToken + 1
    local mine = scanToken
    scanTicker = { Cancel = function() scanToken = scanToken + 1 end }
    local function step()
        if mine ~= scanToken then return end
        ScanTick()
        if mine ~= scanToken then return end
        pcall(timer.After, SCAN_TICK, step)
    end
    pcall(timer.After, SCAN_TICK, step)
end

-- ---------------------------------------------------------------- the rows

--- One reusable row: 16px icon (quality border) | name xTOTAL | the trend strip,
--- and the judged price sentence underneath with the "-> toon" tag at its right
--- end. Drag = pick the stack up. Right-click = not for the AH. QM-142: no verdict
--- chip -- every row is already the auction verdict.
local function RowAt(i)
    local row = pool[i]
    if row then return row end
    row = CreateFrame("Button", nil, content)
    -- sized and anchored by LayoutRow on every draw (QM-120)
    -- The client only delivers an OnClick for a button registered here, and only
    -- a registered drag button starts a drag: both lists are the feature.
    -- QM-164: LEFT (on RELEASE, never on press -- a press-registered left button
    -- would fire at the start of every drag) is the row's sell press; RIGHT is
    -- still `keep`. A drag released over the row is one more press of the same
    -- switch, and the client's own confirm dialog is what stands between it and
    -- a posted auction.
    row:RegisterForClicks("RightButtonUp", "LeftButtonUp")
    row:RegisterForDrag("LeftButton")

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    ns.PaintTex(hl, C.hover)
    hl:SetAllPoints(row)

    row.iconBorder = Solid(row, "BORDER", 0, { 1, 1, 1, 1 })
    row.iconBorder:SetSize(18, 18)                  -- anchored by LayoutRow (QM-120)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)                        -- anchored by LayoutRow (QM-120)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.label = FS(row, "GameFontNormalSmall", "body")
    row.label:SetJustifyH("LEFT")                   -- anchored by LayoutRow (QM-120)
    row.label:SetWordWrap(false)
    row.label:SetNonSpaceWrap(false)
    ns.PaintText(row.label, C.text)

    row.value = FS(row, "GameFontNormalSmall", "meta")
    row.value:SetJustifyH("RIGHT")                  -- anchored by LayoutRow (QM-120)
    row.value:SetWordWrap(false)
    row.value:SetNonSpaceWrap(false)
    ns.PaintText(row.value, C.textDim)

    row.hint = FS(row, "GameFontNormalSmall", "meta")
    row.hint:SetJustifyH("LEFT")                    -- anchored by LayoutRow (QM-120)
    row.hint:SetWordWrap(false)
    row.hint:SetNonSpaceWrap(false)
    ns.PaintText(row.hint, C.textMuted)

    -- QM-134: the strip and the third line. Both are made ONCE per pooled row
    -- and only shown when the recorder has a scan for the item (LayoutRow owns
    -- the geometry). The strip is mouse-enabled so it can carry its own scan
    -- list, and it takes the row's gestures (drag / right-click) so the little
    -- 27px window is not a dead spot for the player's hand.
    -- A Button, not a Frame: RegisterForClicks is Button API on this client, and
    -- a mouse-enabled Frame would take the row's right-click with no way to
    -- claim it back (the strip answers the row's gestures below).
    local strip = CreateFrame("Button", nil, row)
    strip:EnableMouse(true)
    strip:RegisterForClicks("RightButtonUp")
    strip:RegisterForDrag("LeftButton")
    strip:SetScript("OnMouseDown", function() state.clicks = state.clicks + 1 end)
    strip:SetScript("OnDragStart", function() return Panel:DragRow(row) end)
    strip:SetScript("OnClick", function(_, button)
        if button == "RightButton" then return Panel:KeepRow(row) end
    end)
    strip:SetScript("OnEnter", function(self)
        local mk = rawget(row, "__market")
        if not mk or not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local crown = (#mk.shown < mk.n)
            and ("Scans (newest %d of %d, oldest first)"):format(#mk.shown, mk.n)
            or ("Scans (oldest first)")
        GameTooltip:AddLine(crown, 1, 1, 1)
        local now, sizes = Now(), rawget(row, "__auctions") or {}
        for i = 1, #mk.shown do
            local rec = mk.shown[i]
            local t = tonumber(rec.t) or 0
            -- QM-154: BOTH scales, per scan -- the bar's volume and the line's
            -- median. A field with no sample says so instead of printing a 0
            -- that would read as "no sales" or "free" (QM-043's hole rule).
            local v, m, lo = Sample(rec.units), Sample(rec.median), Sample(rec.min)
            local vol = v and ("%d units in %d lots"):format(math.floor(v),
                math.floor(tonumber(rec.n) or 0)) or "no sample"
            local line = ("%s  volume %s  median %s  min %s"):format(
                AgeText(now - t), vol, m and Money(m) or "no sample",
                lo and Money(lo) or "no sample")
            local auc = sizes[t]
            if auc then line = line .. ("  %d auctions"):format(auc) end
            GameTooltip:AddLine(line, ns.Shade(C.textDim))
        end
        GameTooltip:Show()
    end)
    strip:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
    strip:Hide()
    row.strip = strip
    -- QM-154/QM-167/QM-171: the VOLUME bar, the PRICE point (one per column) and
    -- the line's SEGMENTS -- one pool per adjacent pair of scans, holding that
    -- segment's 1 px spline pixels in WALK order. The pixel pools are filled
    -- lazily by the first draw that needs them (a segment is 4..~12 pixels, so
    -- pre-making 48 per pair would be mostly hidden textures); ARTWORK sublevels
    -- keep the line above the bars in the one place they could touch.
    row.bars = {}
    row.dots = {}
    row.segs = {}
    for i = 1, BAR_BARS do
        row.bars[i] = Solid(strip, "ARTWORK", -1, C.text)
        row.bars[i]:Hide()
        row.dots[i] = Solid(strip, "ARTWORK", 0, C.accent)
        row.dots[i]:Hide()
    end
    for i = 1, BAR_BARS - 1 do
        row.segs[i] = {}
    end

    row.market = FS(row, "GameFontNormalSmall", "meta")
    row.market:SetJustifyH("LEFT")
    row.market:SetWordWrap(false)
    row.market:SetNonSpaceWrap(false)
    ns.PaintText(row.market, C.textMuted)
    row.market:Hide()

    row:SetScript("OnEnter", function(self)
        local e = self.__entry
        if not e or not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if type(e.link) == "string" then
            GameTooltip:SetHyperlink(e.link)
        else
            GameTooltip:AddLine(tostring(self.__name or "?"), 1, 1, 1)
        end
        local stacks = tonumber(self.__stacks) or 1
        if stacks > 1 then
            GameTooltip:AddLine(("%d stacks: the drag picks up the first one"):format(stacks),
                ns.Shade(C.textMuted))
        end
        GameTooltip:AddLine("Drag: pick it up, then drop it in the sell box",
            ns.Shade(C.textDim))
        -- QM-164: what the left release now does, and that one press is ONE
        -- stack (the panel posts the stack it would have dragged).
        GameTooltip:AddLine("Left-click: post this stack at the recorder's median - one press, one auction",
            ns.Shade(C.textDim), true)
        GameTooltip:AddLine("Right-click: not for the AH (keep it)", ns.Shade(C.textDim))
        if InCombat() then
            GameTooltip:AddLine("Disabled in combat", ns.Shade(C.textMuted))
        end
        -- QM-139: whatever the panel had to cut for its width is shown in FULL
        -- here -- the row still tells the player the whole sentence.
        local cut = rawget(self, "__cut")
        if type(cut) == "table" then
            for i = 1, #cut do
                GameTooltip:AddLine(tostring(cut[i]), ns.Shade(C.textDim), true)
            end
        end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
    -- Diagnostic: fires before any game logic, so a dead click is visible in
    -- /fac debug even if the action itself never runs.
    row:SetScript("OnMouseDown", function()
        state.clicks = state.clicks + 1
    end)
    row:SetScript("OnDragStart", function(self)
        return Panel:DragRow(self)
    end)
    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            return Panel:KeepRow(self)
        end
        -- QM-164: the left release is this row's ONE sell press.
        if button == "LeftButton" then
            return Panel:SellRow(self)
        end
    end)

    pool[i] = row
    return row
end

local function QualityColor(quality)
    local q = tonumber(quality)
    if q == 2 then return { 0.118, 1.000, 0.000 } end
    if q == 3 then return { 0.000, 0.439, 0.867 } end
    if q == 4 then return { 0.639, 0.208, 0.933 } end
    if q == 5 then return { 1.000, 0.502, 0.000 } end
    return nil
end

-- --------------------------------------------- QM-147: the shortfall rows

--- QM-147: one reusable shortfall row. It is NOT a pile row: those carry a
--- verdict, a stack to pick up and a right-click verb, and none of that is true
--- here -- while this row carries the one control the pile must not have (the
--- BUY press). Same geometry and same inks, so the two blocks read as one list.
local function BuyRowAt(i)
    local row = shortPool[i]
    if row then return row end
    row = CreateFrame("Button", nil, content)

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE8X8)
    ns.PaintTex(hl, C.hover)
    hl:SetAllPoints(row)

    row.iconBorder = Solid(row, "BORDER", 0, { 1, 1, 1, 1 })
    row.iconBorder:SetSize(18, 18)                  -- anchored by BuyLayout
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)                        -- anchored by BuyLayout
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.label = FS(row, "GameFontNormalSmall", "body")
    row.label:SetJustifyH("LEFT")
    row.label:SetWordWrap(false)
    row.label:SetNonSpaceWrap(false)
    ns.PaintText(row.label, C.text)

    row.hint = FS(row, "GameFontNormalSmall", "meta")
    row.hint:SetJustifyH("LEFT")
    row.hint:SetWordWrap(false)
    row.hint:SetNonSpaceWrap(false)
    ns.PaintText(row.hint, C.textMuted)

    -- The press. LEFT button only, and it registers NO drag: the row's own
    -- gestures belong to the pile, and this control does exactly one thing.
    local buy = CreateFrame("Button", nil, row)
    buy:RegisterForClicks("LeftButtonUp")
    local ground = Solid(buy, "BACKGROUND", -4, C.panelAlt)
    ground:SetAllPoints(buy)
    if ns.Skin and type(ns.Skin.Border) == "function" then
        ns.Skin.Border(buy, C.borderControl, Px(1))
    end
    local bhl = buy:CreateTexture(nil, "HIGHLIGHT")
    bhl:SetTexture(WHITE8X8)
    ns.PaintTex(bhl, C.hover)
    bhl:SetAllPoints(buy)
    buy.text = FS(buy, "GameFontNormalSmall", "meta")
    buy.text:SetAllPoints(buy)
    buy.text:SetJustifyH("CENTER")
    buy.text:SetWordWrap(false)
    buy.text:SetNonSpaceWrap(false)
    ns.PaintText(buy.text, C.text)
    buy.text:SetText("BUY")
    if ns.Skin and type(ns.Skin.ChipPress) == "function" then
        pcall(ns.Skin.ChipPress, buy)
    end
    buy:SetScript("OnClick", function(self, button)
        if button ~= nil and button ~= "LeftButton" then return end
        return Panel:BuyRow(row)
    end)
    buy:SetScript("OnEnter", function() return Panel:HoverBuy(row) end)
    buy:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
    row.buy = buy

    row:SetScript("OnEnter", function() return Panel:HoverBuy(row) end)
    row:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)

    shortPool[i] = row
    return row
end

--- QM-147: the width one shortfall row needs, from the row's OWN strings and the
--- button it drew -- the same arithmetic RowNeed does for a pile row (icon
--- column 33, the button and its air, the row's right inset, the list's pads).
local function BuyNeed(row)
    local btn = (tonumber(rawget(row, "__btnW")) or 0) + BUY_BTN_AIR
    local label = 33 + Ink(row.label) + btn + ROW_INSET
    local hint = 33 + Ink(row.hint) + btn + ROW_INSET
    local need = label
    if hint > need then need = hint end
    return need + 2 * EDGE + 2 * PAD
end

--- QM-147: a shortfall row's geometry, applied on EVERY call -- the pool outlives
--- a uiScale change, and the height is content (Main.RowBox's, the pile's own).
--- The box itself is QM-160's RowGeometry, shared with the pile row: the icon and
--- its quality border ride the NAME line, both strings hang from the row's TOP.
--- What is left here is the shortfall row's own: the BUY press sits against the
--- row's right edge, vertically centred. Returns the height to stack after.
local function BuyLayout(row)
    local rowH, _, lineGap = RowGeometry(row, nil)
    local btnW = tonumber(rawget(row, "__btnW")) or Px(34)
    local btnH = math.min(Px(BUY_BTN_H), rowH - 2 * Px(2))
    if btnH < Px(10) then btnH = Px(10) end
    row.buy:SetSize(btnW, btnH)
    row.buy:ClearAllPoints()
    row.buy:SetPoint("RIGHT", row, "RIGHT", -ROW_INSET, 0)
    local room = btnW + BUY_BTN_AIR
    row.label:SetPoint("RIGHT", row, "RIGHT", -(ROW_INSET + room), 0)
    row.hint:ClearAllPoints()
    row.hint:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -lineGap)
    row.hint:SetPoint("RIGHT", row, "RIGHT", -(ROW_INSET + room), 0)
    return rowH
end

--- QM-147: the caption's own box height (the string's line box, rounded up, the
--- QM-070 rule) -- a literal here clipped the descenders of the block above a
--- list once already.
local function CaptionBox()
    local skin = ns.Skin
    if buyCaption and type(skin) == "table" and type(skin.TextBox) == "function" then
        local px = (type(skin.PX) == "table" and skin.PX.meta) or 7
        local ok, h = pcall(skin.TextBox, buyCaption, px)
        if ok and type(h) == "number" and h > 0 then return h end
    end
    return Px(11)
end
Panel.CaptionBox = CaptionBox

--- QM-147 PASS 1: bind every shortfall row, write its FULL text and measure the
--- width it needs. Returns the block's height and its width need; the caller
--- adds both to the pile's own. A pool slot no longer used is hidden here, and
--- an empty block hides the caption (the panel is then the pre-QM-147 one).
local function BindShorts(shorts)
    local need, h = 0, 0
    local rowH = RowH(nil)
    -- QM-165: the waiting set belongs to the DRAW -- cleared here so a draw with
    -- no shortfall block (`shorts` empty, or nil for a non-bank toon) cannot leave
    -- a stale count for /fac debug to print.
    iconWait = {}
    for i = 1, #shorts do
        local d = shorts[i]
        local row = BuyRowAt(i)
        rawset(row, "__short", d)
        rawset(row, "__buyID", d.itemID)
        rawset(row, "__name", d.name)
        rawset(row, "__market", nil)
        row.label:SetText(d.name)
        row.hint:SetText(d.text)
        -- The button's width is its own label's ink plus BUY_BTN_PAD either
        -- side: a word, a box, and the same two numbers the need pass reads.
        rawset(row, "__btnW", Ink(row.buy.text) + 2 * Px(BUY_BTN_PAD))
        local rn = BuyNeed(row)
        if rn > need then need = rn end
        h = h + rowH + ROW_GAP
    end
    for i = #shorts + 1, #shortPool do shortPool[i]:Hide() end
    if #shorts > 0 then
        buyCaption:SetText(("FLOOR SHORTFALL %s %d %s"):format(DOT, #shorts,
            #shorts == 1 and "item" or "items"))
        buyCaption:Show()
        h = h - ROW_GAP + BUY_TITLE_GAP + CaptionBox() + BUY_SECTION_GAP
    else
        buyCaption:Hide()
    end
    return h, need
end
Panel.BindShorts = BindShorts

--- QM-147 PASS 2: cut the shortfall rows' text to the live width (the hover
--- keeps the full sentence), stack them under the caption and return the y the
--- pile starts at. The caption is measured at the same width, so a long line
--- cannot run past the list's inner edge.
local function LayShorts(shorts, Wr)
    local y = 0
    local n = #shorts
    if n == 0 then return y end
    local rowH = RowH(nil)
    buyCaption:SetWidth(Wr)
    y = CaptionBox() + BUY_TITLE_GAP
    for i = 1, n do
        local d, row = shorts[i], shortPool[i]
        local cut = {}
        local avail = Wr - 41 - BUY_BTN_AIR - (tonumber(rawget(row, "__btnW")) or 0)
        if avail < 1 then avail = 1 end
        if FitName(row.label, d.name, "", avail) then cut[#cut + 1] = d.name end
        local _, ch = FitText(row.hint, d.text, avail)
        if ch then cut[#cut + 1] = d.text end
        rawset(row, "__cut", (#cut > 0) and cut or nil)
        BuyLayout(row)
        row:Show()
        row.icon:Show()
        row.iconBorder:Show()
        row.label:Show()
        row.hint:Show()
        row.buy:Show()
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        y = y + rowH + ROW_GAP
        local q = QualityColor(d.quality)
        row.iconBorder:SetVertexColor(q and q[1] or 1, q and q[2] or 1, q and q[3] or 1,
            q and 1 or 0.18)
        -- QM-165: the icon, or the honest "?" while the client's cache fills. A
        -- texture FILE ID is a number on 16001, so BOTH shapes draw; a nil face
        -- keeps the row (name + sentence) and asks for the item ONCE this draw --
        -- the load's ITEM_DATA_LOAD_RESULT redraws the panel through the boot
        -- frame's QueueRefresh, never a frame poll.
        local icon = d.icon
        if type(icon) == "string" and icon ~= "" then
            row.icon:SetTexture(icon)
        elseif type(icon) == "number" then
            row.icon:SetTexture(icon)
        else
            row.icon:SetTexture(QUESTION_ICON)
            if not iconDead[d.itemID] then
                iconWait[d.itemID] = true
                AskIcon(d.itemID)
            end
        end
        if ns.Skin and type(ns.Skin.RowStripe) == "function" then ns.Skin.RowStripe(row, i) end
    end
    return y - ROW_GAP + BUY_SECTION_GAP
end
Panel.LayShorts = LayShorts

--- QM-165: the client answered a load request it cannot satisfy
--- (ITEM_DATA_LOAD_RESULT(id, false)). The row keeps its "?" for the session and
--- STOPS asking -- a re-request on every later draw would be the poll this card
--- forbids. Read-only otherwise: nothing else in the draw changes.
function Panel.IconFailed(id)
    id = tonumber(id)
    if not id or not iconWait[id] then return false end
    iconDead[id] = true
    iconWait[id] = nil
    return true
end

--- QM-139: the room a side has for the panel, in UI units (negative = none).
local function SideRoom(ah, screen, side)
    if side == "RIGHT" then return (screen.right - 2) - (ah.right + GAP) end
    return (ah.left - GAP) - (screen.left + 2)
end

--- QM-139: where the panel goes and how wide it may be there, decided BEFORE
--- the rows are laid out so a shrink cannot leave rows wider than the panel.
--- RIGHT of the auction window when the wanted width fits; else LEFT; else the
--- roomier side shrunk to its free space (never below PANEL_MIN); else the
--- bottom spot at the wanted width. A side that does not fit is never used, so
--- the panel is never anchored over the window's own controls. Pure.
local function Decide(wantW, ph)
    local ah, screen = Rect(AuctionFrame()), ScreenRect()
    if not ah or not screen then
        -- No rectangle to read yet (the window is not laid out, or the lazy
        -- global is still nil): park at the right edge; the retry re-asks.
        return { side = "RIGHT", width = wantW, spot = "screen" }
    end
    local right, left = SideRoom(ah, screen, "RIGHT"), SideRoom(ah, screen, "LEFT")
    if right >= wantW then return { side = "RIGHT", width = wantW, spot = "ah", ah = ah } end
    if left >= wantW then return { side = "LEFT", width = wantW, spot = "ah", ah = ah } end
    local side, room = "RIGHT", right
    if left > right then side, room = "LEFT", left end
    if room >= PANEL_MIN then
        return { side = side, width = math.min(wantW, room), spot = "ah", ah = ah }
    end
    return { side = "BOTTOM", width = wantW, spot = "bottom", ah = ah, screen = screen }
end

--- Apply a decision: anchor only (the caller owns the size), then clamp.
local function ApplyPlace(dec, ph)
    frame:ClearAllPoints()
    if dec.spot == "screen" then
        frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -4, -140)
    elseif dec.side == "RIGHT" then
        frame:SetPoint("TOPLEFT", dec.ah.frame, "TOPRIGHT", GAP, 0)
    elseif dec.side == "LEFT" then
        frame:SetPoint("TOPRIGHT", dec.ah.frame, "TOPLEFT", -GAP, 0)
    else
        -- Centred, BOTTOM_LIFT above the screen's bottom edge. When a low window
        -- would put that spot on top of its own controls, drop the panel to sit
        -- flush under the window instead (never below the edge).
        local screen = dec.screen or ScreenRect()
        local lift = BOTTOM_LIFT
        local mid = screen.left + screen.width / 2
        local spot = { left = mid - dec.width / 2, right = mid + dec.width / 2,
            bottom = screen.bottom + lift, top = screen.bottom + lift + ph }
        if Overlaps(spot, dec.ah) then
            local under = dec.ah.bottom - GAP - ph - screen.bottom
            if under >= 2 then lift = under end
        end
        frame:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, lift)
    end
    frame:SetClampedToScreen(true)
    state.side = dec.side
    state.anchored = (dec.spot == "bottom") and "bottom"
        or (dec.spot == "screen") and "screen" or "ah"
end

--- Place the panel at its current width (the OPEN path and the retry; Draw
--- decides its own width first and then applies that same decision).
local function PlaceNow()
    if not frame then return nil end

    -- Once the player has dragged the panel somewhere, keep the parked spot and
    -- the corner StopMovingOrSizing/ParkCorner gave it: only the width moves.
    if state.moved then
        state.anchored = "player"
        frame:SetClampedToScreen(true)
        return state.side
    end

    local dec = Decide(panelW, panelH)
    local narrowed = dec.width ~= panelW
    panelW = dec.width
    ApplyPlace(dec, panelH)
    return dec.side, narrowed
end

-- The retry. AUCTION_HOUSE_SHOW can beat the client's layout of the window (and
-- the lazy frame may not exist for a frame or two), so PlaceNow() parks the panel
-- at the screen edge and this loop asks again on every frame -- stopping the
-- moment it anchors, the moment the player drags it, or after RETRY_TICKS (~1s).
-- Bounded on purpose: a client that never hands over a rectangle must settle.
local retryTicks = nil         -- nil = no retry armed

local function StopRetry()
    retryTicks = nil
    if frame and type(frame.SetScript) == "function" then frame:SetScript("OnUpdate", nil) end
end

local function RetryTick()
    if not frame then return StopRetry() end
    retryTicks = (retryTicks or 0) - 1
    local _, narrowed = PlaceNow()
    -- QM-139: settling onto the real AH rect can shrink the panel; the rows were
    -- laid out at the old width, so re-lay them at the new one.
    if narrowed then Panel.Draw() end
    if state.anchored ~= "screen" or (retryTicks or 0) <= 0 then StopRetry() end
end

local function ArmRetry()
    if retryTicks ~= nil or not frame then return end
    retryTicks = RETRY_TICKS
    frame:SetScript("OnUpdate", RetryTick)
end

--- Place the panel, and keep trying while it sits on the fallback spot.
function Panel.Place()
    local side = PlaceNow()
    if state.anchored == "screen" and not state.moved then ArmRetry() end
    return side
end

--- QM-139 PASS 2: cut each row's text to the live width (the hover keeps the
--- full sentence) and lay the rows out at that width. Returns the number of
--- rows that had to be cut. Split out of Draw so its upvalue count stays low.
--- QM-147: `y0` is where the pile starts -- under the shortfall block when the
--- bank alt has one, at the top otherwise (the pre-QM-147 call).
local function Lay(list, n, Wr, y0)
    local clipped, y = 0, tonumber(y0) or 0
    for i = 1, n do
        local d, row = list[i], pool[i]
        local mk = rawget(row, "__market")
        local cut = {}
        -- QM-142: no chip column -- 35 = the icon column (33) + the row's right
        -- inset (2); the market strip and its gap come off the name when drawn.
        local labelAvail = Wr - 35
        if mk then labelAvail = labelAvail - STRIP_GAP - StripW(mk) end
        if FitName(row.label, rawget(row, "__name") or "", rawget(row, "__count") or "", labelAvail) then
            cut[#cut + 1] = (rawget(row, "__name") or "") .. (rawget(row, "__count") or "")
        end
        local valueW = Ink(row.value)
        if Wr - 41 - valueW < VALUE_MIN then
            local _, cv = FitText(row.value, rawget(row, "__valuetext") or "", math.max(VALUE_MIN, Wr * 0.5))
            if cv then
                cut[#cut + 1] = rawget(row, "__valuetext")
                valueW = Ink(row.value)
            end
        end
        local _, ch = FitText(row.hint, rawget(row, "__hinttext") or "", Wr - 41 - valueW)
        if ch then
            cut[#cut + 1] = rawget(row, "__hinttext")
        end
        if mk then
            local _, cm = FitText(row.market, rawget(row, "__markettext") or "", Wr - 35)
            if cm then
                cut[#cut + 1] = rawget(row, "__markettext")
            end
        end
        if #cut > 0 then clipped = clipped + 1 end
        rawset(row, "__cut", (#cut > 0) and cut or nil)

        local rowH = LayoutRow(row)
        row:Show()
        -- The strict stub never re-shows a hidden parent's children; on the
        -- client Show() does this for us. Same for a pooled row coming back.
        row.icon:Show()
        row.iconBorder:Show()
        row.label:Show()
        row.value:Show()
        row.hint:Show()
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        y = y + rowH + ROW_GAP
        row.__itemID = d.itemID
        row.__entry = d.entry
        row.__bag = d.bag
        row.__slot = d.slot
        row.__stacks = d.stacks
        row.__to = d.to
        local q = QualityColor(d.entry.quality)
        row.iconBorder:SetVertexColor(q and q[1] or 1, q and q[2] or 1, q and q[3] or 1,
            q and 1 or 0.18)
        if type(d.entry.icon) == "string" and d.entry.icon ~= "" then
            row.icon:SetTexture(d.entry.icon)
        else
            row.icon:SetTexture(tonumber(d.entry.icon) or 134400)
        end
        if ns.Skin then ns.Skin.RowStripe(row, i) end
    end
    return clipped
end

--- Re-scan, then draw. Display + drag + recategorize only: nothing here posts.
--- QM-139: ONE measure pass over the WHOLE list (so scrolling never changes the
--- width), then the placement decides how wide the screen lets the panel be,
--- then the rows are cut to that width and laid out. Same input -> same width.
function Panel.Draw()
    Build()
    local list = Panel.Collect()
    local n = #list
    state.rows = list

    -- QM-134: the switch is read ONCE per draw. Off means no reader is touched at
    -- all (not even the house key), so the panel is the pre-0.29.8 one.
    local market = MarketOn()
    local house, sizes
    if market then
        house = HouseOf()
        sizes = ScanSizes(house)
    end
    local now = Now()
    -- QM-152: ONE read for the whole draw. While a scan runs every price surface
    -- names the age of the record behind it (or says it has none), so the player
    -- is never shown a number that reads fresh and is last scan's.
    local scanning = market and Scanning()
    local bars, lines = 0, 0
    local baseH = RowBox()          -- QM-120: content-derived height

    -- PASS 1: bind every row, write its FULL text, measure the need. Row heights
    -- are content and do not depend on the width, so the placement can be
    -- decided before anything is laid out at it.
    local blocks, shownCount, need = 0, 0, 0
    -- QM-147: the bank alt's shortfall block is measured FIRST -- its height
    -- pushes the pile down and its width can widen the panel like any other row.
    -- `unquoted` is the ids no one has searched for yet: one paced search each,
    -- because without a cached listing no row could exist at all.
    local shorts, unquoted = Panel.Shortfalls()
    state.shorts = shorts or {}
    local shortH = 0
    if shorts then
        local h, sn = BindShorts(shorts)
        shortH = h
        if sn > need then need = sn end
        PumpAsk(unquoted or {})
    end
    for i = 1, n do
        local d = list[i]
        local row = RowAt(i)
        local mk
        if market then mk = MarketOf(d.itemID, house) end
        rawset(row, "__market", mk)
        rawset(row, "__auctions", sizes)
        rawset(row, "__name", d.name)
        rawset(row, "__valuetext", d.to and ("-> " .. d.to) or "")
        rawset(row, "__hinttext", tostring(d.reason or ""))
        -- QM-164: a row whose post the client has taken says so until the
        -- client's own answer lands (CREATED / POST_ERROR / the window closing).
        -- Written into `__hinttext` so Lay's FitText and the hover show it too.
        local pend = state.postPending
        if type(pend) == "table" and pend.itemID == d.itemID then
            rawset(row, "__hinttext", "posting...")
        end
        local count = (d.total > 1) and (" " .. COUNT_HEX .. "x" .. d.total .. "|r") or ""
        rawset(row, "__count", count)
        row.label:SetText(d.name .. count)
        row.value:SetText(rawget(row, "__valuetext"))
        -- The judged sentence, as is: the same text the /fac window shows.
        row.hint:SetText(rawget(row, "__hinttext"))
        if mk then
            local text = PriceLine(mk, now, scanning)
            rawset(row, "__markettext", text)
            row.market:SetText(text)
            -- QM-154: `bars` counts the volume bars actually DRAWN (a hole draws
            -- none), not the columns the window holds.
            bars, lines = bars + (mk.drawn or 0), lines + 1
        elseif scanning then
            -- QM-152: a record with no entry for this item is not a number. The
            -- surface keeps its line (so nothing jumps when the commit lands)
            -- and draws the empty state; the strip stays hidden (no bars).
            local shell = { shown = {}, drawn = 0, n = 0 }
            rawset(row, "__market", shell)
            rawset(row, "__markettext", EMPTY_LINE)
            row.market:SetText(EMPTY_LINE)
            mk = shell
        else
            rawset(row, "__markettext", nil)
            row.market:SetText("")
        end
        local rn = RowNeed(row, mk)
        if rn > need then need = rn end
        blocks = blocks + RowH(mk) + ROW_GAP
        shownCount = shownCount + 1
    end
    for i = n + 1, #pool do pool[i]:Hide() end
    if shownCount > 0 then blocks = blocks - ROW_GAP end   -- the last row needs no gap
    blocks = blocks + shortH
    state.bars, state.lines = bars, lines

    needW = need
    capW = CapWidth()
    local wanted = need
    if wanted < PANEL_MIN then wanted = PANEL_MIN elseif wanted > capW then wanted = capW end

    -- The window height carries the list's pads too (QM-078): the viewport is
    -- panelH - HEAD_H - FOOT_H - 2 * EDGE and the content's own footprint is
    -- PAD + blocks + PAD. LIST_MAX still caps the visible window.
    local viewH = math.min(math.max(blocks, baseH), LIST_MAX)
    panelH = HEAD_H + FOOT_H + 2 * EDGE + 2 * PAD + viewH

    -- QM-139: how wide the screen lets it be, decided BEFORE the rows are laid
    -- out (a shrink here must not leave rows wider than their panel).
    local dec
    if not state.moved then dec = Decide(wanted, panelH) end
    panelW = dec and dec.width or wanted

    -- PASS 2: cut what the live width cannot show (the hover keeps the full
    -- text), then lay the rows out at that width.
    local Wr = ListW()
    local y0 = 0
    if shorts and #shorts > 0 then y0 = LayShorts(shorts, Wr) end
    local clipped = Lay(list, n, Wr, y0)

    content:SetSize(Wr, math.max(blocks + PAD, 1))
    emptyFS:SetWidth(Wr)
    frame:SetSize(panelW, panelH)
    if dec then ApplyPlace(dec, panelH) end
    if state.anchored == "screen" and not state.moved then ArmRetry() end
    state.width, state.need, state.cap, state.clipped = panelW, needW, capW, clipped

    titleFS:SetText("AUCTION HOUSE")
    -- QM-147: the header count is the PILE's (what this panel has always
    -- counted). The shortfall block says its own count on its caption, so a
    -- visitor never reads "0 items" above two rows.
    if shorts and #shorts > 0 then
        subFS:SetText(("%d %s %s %d to buy"):format(n, n == 1 and "item" or "items",
            DOT, #shorts))
    else
        subFS:SetText(("%d %s"):format(n, n == 1 and "item" or "items"))
    end
    emptyFS:SetShown(n == 0 and not (shorts and #shorts > 0))
    -- QM-141: a draw during a scan must not paint the numbers as fresh, and a
    -- draw is the ONE place the label is re-measured at the new width.
    SyncScan(true)
    return n
end
Panel.Refresh = Panel.Draw

--- QM-134: write ns.db.flags.panelmarket (nil is ON, so only an explicit false
--- turns the view off). Returns the stored state, false when there is no db. A
--- shown panel repaints in the same frame, so the switch reads as a switch.
function Panel.SetPanelMarket(on)
    local db = ns.db
    if type(db) ~= "table" then return false end
    if type(db.flags) ~= "table" then db.flags = {} end
    db.flags.panelmarket = on and true or false
    if frame and frame:IsShown() then Panel.Draw() end
    return db.flags.panelmarket
end

--- BAG_UPDATE / a finished post fire in bursts; collapse them into one redraw.
function Panel.QueueRefresh()
    if refreshQueued or not frame or not frame:IsShown() then return end
    refreshQueued = true
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(QUEUE_DELAY, function()
            refreshQueued = false
            if frame and frame:IsShown() then Panel.Draw() end
        end)
    else
        refreshQueued = false
        Panel.Draw()
    end
end

-- QM-134: the recorder commits a finished scan 4 s after the replicate list
-- stops changing and fires NO event of its own (Logic/Market.lua has no commit
-- callback -- reported, not patched: the recorder is not this card's file). So
-- each list update arms ONE delayed redraw and only the NEWEST timer draws:
-- that lands after the commit, once, instead of while the list is still
-- streaming. Nothing is armed while the panel is hidden.
local SCAN_SETTLE = 6          -- > the recorder's 4 s stable window
local scanToken = 0

local function ArmScanRefresh()
    if not frame or not frame:IsShown() then return end
    if type(C_Timer) ~= "table" or type(C_Timer.After) ~= "function" then return end
    scanToken = scanToken + 1
    local mine = scanToken
    C_Timer.After(SCAN_SETTLE, function()
        if mine ~= scanToken then return end
        if frame and frame:IsShown() then Panel.Draw() end
    end)
end

-- -------------------------------------------------------------- the three verbs

--- One refusal: remember why (for /fac debug), count it, say it in chat if asked.
local function Refuse(why, say)
    state.lastBlock = why
    state.refused = state.refused + 1
    if say then ns.Print(say) end
    return false
end

--- The item id a row stands for (nil for anything that is not a bound row).
local function RowItem(row)
    return type(row) == "table" and rawget(row, "__itemID") or nil
end

local function RowName(row, itemID)
    local name = rawget(row, "__name")
    if type(name) ~= "string" or name == "" then name = "item " .. tostring(itemID) end
    return name
end

-- ------------------------------------------------- QM-147: the BUY press

--- The hover on a shortfall row (and on its BUY press): what the press will do,
--- or why it cannot. Reads the row's own data; never asks the client.
function Panel:HoverBuy(row)
    if not GameTooltip then return end
    local d = type(row) == "table" and rawget(row, "__short") or nil
    if type(d) ~= "table" then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    if type(d.link) == "string" then
        GameTooltip:SetHyperlink(d.link)
    else
        GameTooltip:AddLine(tostring(d.name or "?"), 1, 1, 1)
    end
    GameTooltip:AddLine(("The floors are short %d of it."):format(tonumber(d.want) or 0),
        ns.Shade(C.textDim))
    if type(d.plan) == "table" then
        GameTooltip:AddLine(("One press buys %d for %s %s cheapest %s ea."):format(
            d.plan.units, Money(d.plan.cost), DOT, Money(d.plan.minUnit)),
            ns.Shade(C.textDim))
    elseif type(d.why) == "string" and d.why ~= "" then
        -- QM-157: a planless row says on its hover why the press would refuse.
        GameTooltip:AddLine("BUY refused: " .. d.why, ns.Shade(C.textMuted), true)
    end
    if InCombat() then
        GameTooltip:AddLine("Disabled in combat: nothing can be bought.",
            ns.Shade(C.textMuted))
    else
        GameTooltip:AddLine("BUY: this item's shortfall, pre-flighted first. One press, one item.",
            ns.Shade(C.textDim))
    end
    local cut = rawget(row, "__cut")
    if type(cut) == "table" then
        for i = 1, #cut do
            GameTooltip:AddLine(tostring(cut[i]), ns.Shade(C.textDim), true)
        end
    end
    GameTooltip:Show()
end

--- QM-147: ONE press = one item's shortfall. Every gate that can refuse runs
--- FIRST (B.PreFlight's own gates, and the combat gate read here as well so a
--- press in combat never even reaches the logic): a refusal prints its sentence
--- and buys NOTHING. A GO sends one call per planned listing -- a commodity lot
--- in part, an item auction as its whole-stack buyout, which is what the plan
--- already decided -- prints one pasteable line per listing, and redraws: the
--- row then says what is still to buy, and a partial market says so.
--- There is no queue, no timer and no loop over items.
function Panel:BuyRow(row)
    local d = type(row) == "table" and rawget(row, "__short") or nil
    local itemID = type(d) == "table" and tonumber(d.itemID) or nil
    if not itemID then
        return Refuse("row lost its item id", "That row lost its item id.")
    end
    local name = tostring(d.name or ("item " .. tostring(itemID)))
    local want = math.floor(tonumber(d.want) or 0)
    if InCombat() then
        state.lastBuy = { itemID = itemID, name = name, ok = false, why = "in combat" }
        return Refuse("in combat", "Not while in combat: nothing was bought.")
    end
    local B = ns.Buy
    if type(B) ~= "table" or type(B.PreFlight) ~= "function" then
        state.lastBuy = { itemID = itemID, name = name, ok = false,
            why = "the buy logic is not loaded" }
        return Refuse("the buy logic is not loaded",
            "Buy refused: the buy logic is not loaded.")
    end
    if want <= 0 then
        state.lastBuy = { itemID = itemID, name = name, ok = false, why = "nothing to buy" }
        return Refuse("nothing to buy", "Buy refused: nothing to buy.")
    end
    -- The pre-flight, and --- for a market that cannot cover the whole want ---
    -- the SECOND one the logic layer's own sentence asks for ("the market lists
    -- only N of the M units"): buy what exists, and say what is still short.
    local ok, why, plan = B.PreFlight(itemID, want)
    local cover = want
    if not ok then
        local n = Cover(why)
        if n and n > 0 and n < want then
            local ok2, why2, plan2 = B.PreFlight(itemID, n)
            if ok2 then
                ok, why, plan, cover = true, nil, plan2, n
            else
                why = why2 or why
            end
        end
    end
    if ok ~= true or type(plan) ~= "table" then
        -- QM-157: a planless row -- one drawn with no live quote -- refuses
        -- with the gate sentence IT was drawn carrying when it has one; only
        -- a row without one falls back to today's pre-flight words.
        local rowWhy = nil
        if d.plan == nil and type(d.why) == "string" and d.why ~= "" then
            rowWhy = d.why
        end
        local said = tostring(rowWhy or why or "the pre-flight refused it")
        state.lastBuy = { itemID = itemID, name = name, ok = false, why = said,
            want = want, at = Now() }
        return Refuse(said, "Buy refused: " .. said)
    end
    local client = rawget(_G, "C_AuctionHouse")
    if type(client) ~= "table" then
        state.lastBuy = { itemID = itemID, name = name, ok = false,
            why = "no auction house API on this client" }
        return Refuse("no auction house API on this client",
            "Buy refused: no auction house API on this client.")
    end
    local got, spent, lines, failed, dialog = 0, 0, {}, nil, false
    for i = 1, #plan.rows do
        local r = plan.rows[i]
        local okCall, res
        if r.kind == "commodity" then
            okCall, res = ns.PCall("C_AuctionHouse.StartCommoditiesPurchase", itemID, r.quantity)
            if okCall and res ~= false then
                dialog = true
                okCall, res = ns.PCall("C_AuctionHouse.ConfirmCommoditiesPurchase", itemID, r.quantity)
            end
        else
            okCall, res = ns.PCall("C_AuctionHouse.PlaceBid", r.auctionID, r.total)
        end
        if not okCall then
            failed = tostring(res)
            break
        elseif res == false then
            failed = "the client refused it"
            break
        end
        got = got + r.quantity
        spent = spent + (tonumber(r.total) or 0)
        lines[#lines + 1] = ("bought %s x%d @ %s = %s"):format(
            name, r.quantity, Money(r.unit), Money(r.total))
    end
    for i = 1, #lines do ns.Print(lines[i]) end
    if failed then
        -- Never a silent nothing: the client's own words, and the half-state
        -- named (a refused confirm leaves Blizzard's buy dialog up).
        ns.Print(("the client refused: %s - %d of %d units went through")
            :format(failed, got, plan.units))
        if dialog then
            ns.Print("if the auction house's buy dialog is open, close it: nothing more is sent.")
        end
    end
    local left = math.max(0, want - got)
    if got > 0 then
        state.bought[itemID] = (tonumber(state.bought[itemID]) or 0) + got
        state.lastBuy = { itemID = itemID, name = name, ok = true, want = want,
            units = got, cost = spent, rows = #lines, short = left,
            cover = cover, why = failed, at = Now() }
        state.lastBlock = failed
        ns.Print(("bought %d of the %d wanted for %s"):format(got, want, Money(spent)))
        if left > 0 then
            ns.Print(("%d still to buy of %s: the market had only %d")
                :format(left, name, got))
        end
    else
        state.lastBuy = { itemID = itemID, name = name, ok = false,
            why = failed or "the client took nothing", want = want, at = Now() }
        state.lastBlock = failed or "the client took nothing"
    end
    Panel.Draw()
    return got > 0
end

-- -------------------------------------------------- QM-164: the SELL press

--- The plan's input: the DRAWN row keeps its Judge entry under `__entry` (the
--- panel's own private keys), while Posting.RowFields reads `entry` / `itemID`.
--- ONE adapter here, so the logic layer is handed the row shape it documents
--- instead of a widget with this file's field names. The units are the FIRST
--- stack's (a row can fold several) -- exactly the stack the drag would pick up.
local function PlanRow(row)
    local id = RowItem(row)
    if not id then return nil end
    local entry = rawget(row, "__entry")
    return {
        itemID = id,
        entry = type(entry) == "table" and entry or nil,
        bag = rawget(row, "__bag"),
        slot = rawget(row, "__slot"),
        name = RowName(row, id),
    }
end

--- The sell frame this client stages a post in, chosen by the client's OWN
--- dispatcher (Blizzard_AuctionHouseFrame:SetPostItem picks CommoditiesSellFrame
--- or ItemSellFrame from the item's commodity status and sets the item).
--- Returns frame, commodity, nil | nil, nil, why. Every call pcall'd: a client
--- that will not stage the item is a sentence, never a crash.
local function StageSellFrame(plan)
    local ahf = rawget(_G, "AuctionHouseFrame")
    if type(ahf) ~= "table" then return nil, nil, "no auction house frame on this client" end
    local loc = plan.location
    if loc == nil then return nil, nil, "the plan carries no item location" end
    local ah = rawget(_G, "C_AuctionHouse")
    local status
    if type(ah) == "table" and type(ah.GetItemCommodityStatus) == "function" then
        local ok, v = pcall(ah.GetItemCommodityStatus, loc)
        status = ok and tonumber(v) or nil
    end
    if status == nil then
        return nil, nil, "the client does not know whether this item is a commodity"
    end
    local commodity = (status == 1)     -- Enum.ItemCommodityStatus.Commodity
    -- The client's own dispatcher, read off the LAZY frame with rawget (this
    -- file's one way of touching AuctionHouseFrame) and type-checked: it picks
    -- the sell frame for this item kind and sets the item. It spends nothing --
    -- the auction action is the player's click on the frame's own Post button --
    -- and the src/ guardrails skip this one spelling for that reason.
    local dispatch = rawget(ahf, "SetPostItem")
    if type(dispatch) == "function" then
        pcall(dispatch, ahf, loc)
    end
    local frame = nil
    if commodity then
        frame = rawget(ahf, "CommoditiesSellFrame")
    else
        frame = rawget(ahf, "ItemSellFrame")
    end
    if type(frame) ~= "table" then
        -- NEVER the other frame: its price box means something else (per unit
        -- vs the whole auction), and a fill into the wrong one is a wrong price.
        return nil, commodity, "the sell frame is not built yet"
    end
    if type(frame.SetItem) == "function" then
        -- The dispatcher may refuse (a client that will not stage this item);
        -- the sub-frame's own SetItem is the last honest attempt, and the price
        -- write below is what the player reads either way.
        pcall(frame.SetItem, frame, loc)
    end
    return frame, commodity, nil
end

--- QM-164's NO-GO shape: put the item and the plan's median into Blizzard's OWN
--- sell frame and let the player press its Post button. ONE attempt: no retry,
--- no timer. Returns true, commodity, price | false, commodity, why.
function Panel:FillSellFrame(plan)
    plan = type(plan) == "table" and plan or {}
    local unit = tonumber(plan.unitPrice)
    local units = tonumber(plan.units) or 1
    if not unit or unit < 1 then return false, nil, "the plan carries no price" end
    local frame, commodity, why = StageSellFrame(plan)
    if not frame then return false, commodity, why end
    -- A commodity's box is PER UNIT; the item frame's box is the whole auction's
    -- buyout (PostItem takes a buyout, and the client's own GetPostDetails feeds
    -- that box's amount straight in). Same money, two shapes.
    local price = commodity and unit or unit * units
    local box = rawget(frame, "PriceInput")
    if type(box) ~= "table" or type(box.SetAmount) ~= "function" then
        return false, commodity, "the sell frame has no price box"
    end
    pcall(box.SetAmount, box, price)
    local qty = rawget(frame, "QuantityInput")
    if commodity and type(qty) == "table" and type(qty.SetQuantity) == "function" then
        pcall(qty.SetQuantity, qty, units)
    end
    local dur = rawget(frame, "Duration")
    if type(dur) == "table" and type(dur.SetDuration) == "function" and tonumber(plan.duration) then
        pcall(dur.SetDuration, dur, tonumber(plan.duration))
    end
    if type(frame.UpdatePostState) == "function" then pcall(frame.UpdatePostState, frame) end
    return true, commodity, price
end

--- QM-164: ONE press on a pile row = ONE planned auction. The plan runs FIRST
--- (the recorder's median, the money floors and the eight pre-flight gates, all
--- as data): a plan refusal prints its own gate sentence and NOTHING is called.
--- A plan that passes tries the client's post call ONCE -- the client's confirm
--- dialog, which the PLAYER clicks, is the confirmation: never a second call from
--- here -- and on ANY refusal (no API, a throw, no answer) the press falls back
--- to filling Blizzard's sell frame with the same median, so a press always ends
--- somewhere the player can see. No queue, no timer, no loop over rows; a second
--- press while one is in flight refuses.
function Panel:SellRow(row)
    local id = RowItem(row)
    if not id then return Refuse("row lost its item id", "That row lost its item id.") end
    local name = RowName(row, id)
    local P = ns.Posting
    local function said(ok, why)
        state.lastPost = { itemID = id, name = name, ok = ok, why = why, at = Now() }
    end
    if InCombat() then
        said(false, "in combat")
        return Refuse("in combat", "Not while in combat: nothing was posted.")
    end
    if state.posting then
        said(false, "already posting")
        return Refuse("already posting",
            "Post refused: already posting - the first press has not been answered yet.")
    end
    if type(P) ~= "table" or type(P.PostPlan) ~= "function" then
        said(false, "the posting logic is not loaded")
        return Refuse("the posting logic is not loaded",
            "Post refused: the posting logic is not loaded.")
    end
    -- The client took an earlier post and has not answered: its dialog (or the
    -- answer) is still out, so a second call would be a second auction.
    if type(P.Held) == "function" and P.Held() == true then
        said(false, "already posting")
        return Refuse("already posting",
            "Post refused: already posting - the client's confirmation is still up " ..
            "(close the auction house and reopen it to clear it).")
    end
    local plan, why = P.PostPlan(PlanRow(row))
    if type(plan) ~= "table" then
        local gate = tostring(why or "the pre-flight refused it")
        said(false, gate)
        return Refuse(gate, "Post refused: " .. gate)
    end
    if type(P.PostAuction) ~= "function" then
        said(false, "the posting logic cannot post")
        return Refuse("the posting logic cannot post", "Post refused: the posting logic cannot post.")
    end
    -- The synchronous in-flight flag: set BEFORE the call and released on its
    -- answer, so a press that re-enters from inside the call cannot double-post.
    state.posting = true
    local ok, res, word, whyCall = P.PostAuction(plan)
    state.posting = false
    if ok then
        state.postPending = { itemID = id, name = name, units = plan.units,
            unitPrice = plan.unitPrice, at = Now() }
        state.lastPost = { itemID = id, name = name, ok = true, mode = "posted",
            call = word, res = res, units = plan.units, unitPrice = plan.unitPrice, at = Now() }
        state.lastBlock = nil
        if res == true then
            ns.Print(("posting %s x%d at %s per unit - confirm it in the client's dialog")
                :format(name, plan.units, Money(plan.unitPrice)))
        else
            ns.Print(("posted %s x%d at %s per unit - the client posted it without asking")
                :format(name, plan.units, Money(plan.unitPrice)))
        end
        Panel.Draw()
        return true
    end
    -- ANY refusal: the honest NO-GO shape, same median, Blizzard's own Post.
    local filled, commodity, extra = Panel:FillSellFrame(plan)
    if filled then
        state.lastPost = { itemID = id, name = name, ok = true, mode = "filled",
            why = whyCall, commodity = commodity, units = plan.units,
            unitPrice = plan.unitPrice, at = Now() }
        state.lastBlock = nil
        ns.Print(("median %s filled into the sell frame - review and confirm")
            :format(Money(plan.unitPrice)))
        Panel.Draw()
        return true
    end
    local sentence = tostring(whyCall or "the client refused it")
    said(false, sentence .. " - and the sell frame: " .. tostring(extra or "could not be filled"))
    return Refuse(sentence, "Post refused: " .. sentence)
end

--- QM-164: the client's answer landed (AUCTION_HOUSE_AUCTION_CREATED, its own
--- POST_ERROR, or the window closed): nothing is pending, the row stops saying
--- "posting..." and the pre-flight's `pending` gate reopens. Idempotent, no
--- timer, and safe with the window already hidden.
function Panel:PostSettled(why)
    if type(state.lastPost) == "table" then state.lastPost.settled = why end
    state.postPending = nil
    if type(ns.Posting) == "table" and type(ns.Posting.Settle) == "function" then
        pcall(ns.Posting.Settle)
    end
    if frame and frame:IsShown() and state.shown then Panel.Draw() end
    return true
end

--- Drag start: pick the row's own stack up onto the cursor. Never posts: the drop
--- on Blizzard's sell frame is Blizzard's. Refused in combat. The slot is re-read
--- first, so a stack that moved since the row was drawn is not picked up blind.
--- Returns true when the stack went to the cursor.
function Panel:DragRow(row)
    local itemID = RowItem(row)
    local bag = type(row) == "table" and rawget(row, "__bag") or nil
    local slot = type(row) == "table" and rawget(row, "__slot") or nil
    if not itemID or bag == nil or slot == nil then
        return Refuse("row lost its stack")
    end
    if InCombat() then
        return Refuse("in combat", "Not while in combat.")
    end
    local info = ns.Call({ "C_Container.GetContainerItemInfo" }, bag, slot)
    if type(info) ~= "table" or info.itemID ~= itemID then
        Refuse("stack moved (itemID=" .. tostring(itemID) .. ")", "That stack moved. The list is redrawn.")
        Panel.Draw()
        return false
    end
    local ok, err = ns.PCall({ "C_Container.PickupContainerItem" }, bag, slot)
    if not ok then
        return Refuse("pickup failed: " .. tostring(err))
    end
    state.picked = state.picked + 1
    state.lastPick = { itemID = itemID, name = RowName(row, itemID), bag = bag, slot = slot }
    state.lastBlock = nil          -- this attempt worked: no stale block to report
    return true
end

--- Write one verdict for a row's item and redraw. ns.ApplyVerdict loops
--- Judge:SetOverride, refreshes /fac (Main.Refresh returns early with the window
--- closed, so the panel's own Draw is what repaints THIS list) and chats one line.
local function Recategorize(row, itemID, verdict, to)
    local name = RowName(row, itemID)
    local n = ns.ApplyVerdict({ itemID }, verdict, to, name)
    if (tonumber(n) or 0) < 1 then
        return Refuse(verdict .. " refused")
    end
    state.recat = state.recat + 1
    state.lastRecat = { itemID = itemID, name = name, verdict = verdict, to = to }
    state.lastBlock = nil
    Panel.Draw()
    return true
end

--- Right-click: "this is not for the AH". The player's own `keep` override (the
--- vendor panel's verb); the row has to leave the panel NOW. Refused in combat.
--- QM-142: this is the ONLY verdict change the panel still offers -- every row is
--- already `auction`, and the chip that walked the other verdicts is gone.
function Panel:KeepRow(row)
    local itemID = RowItem(row)
    if not itemID then return Refuse("row lost its item id") end
    if InCombat() then return Refuse("in combat", "Not while in combat.") end
    if type(ns.ApplyVerdict) ~= "function" then return Refuse("no ApplyVerdict") end
    return Recategorize(row, itemID, "keep", nil)
end

-- ------------------------------------------------------------------ the panel

--- AUCTION_HOUSE_SHOW: build (lazily, only now), fill with the AH pile and show.
--- The panel is plain display + drag, so it opens in combat too.
function Panel:Open()
    Build()
    -- QM-147: a new visit may face a market that moved while the window was
    -- shut, so each short item is asked about once more (B.Ask's own per-item
    -- gap and the client's rate limit still apply).
    state.askedAt = {}
    Panel.Draw()
    frame:Show()
    state.shown = true
    -- QM-141: the observer pings the panel on a request/end (no polling); the
    -- draw above already started the ticker if a scan was in flight.
    local MK = ns.Market
    if type(MK) == "table" and type(MK.SetScanWatch) == "function" then
        pcall(MK.SetScanWatch, function() SyncScan() end)
    end
    -- The client lays the auction window out on the frame AFTER this event, so
    -- ask again once it has run one (the OnUpdate retry covers a slower client).
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(0, function()
            if frame and frame:IsShown() then Panel.Place() end
        end)
    end
    return true
end

--- AUCTION_HOUSE_CLOSED: put it away. The frame is kept for the next visit.
function Panel:Close()
    state.shown = false
    -- QM-164: a post the client never answered does not outlive the window.
    if state.postPending then Panel:PostSettled("closed") end
    if frame and frame:IsShown() then frame:Hide() end
    -- QM-141: the observer must not ping a closed panel, and the ONE ticker
    -- dies with the window (both idempotent).
    local MK = ns.Market
    if type(MK) == "table" and type(MK.SetScanWatch) == "function" then
        pcall(MK.SetScanWatch, nil)
    end
    SpinnerStop()
    SyncScan(true)
    StopRetry()            -- a hidden panel gets no OnUpdate; drop the loop anyway
    return true
end

--- QM-147: units this session has paid for, all items together (the Dump's
--- number). READ-ONLY: reads the session table, never the client.
local function BoughtUnits()
    local n = 0
    for _, v in pairs(state.bought) do n = n + (tonumber(v) or 0) end
    return n
end

--- Read-only, for /fac debug.
function Panel.Info()
    -- QM-141: the spinner's state, asked at dump time (the reader is counter-free
    -- and answers with the recorder OFF too).
    local scanning, phase = false, "none"
    local MK = ns.Market
    if type(MK) == "table" and type(MK.ScanActive) == "function" then
        local okS, a, p = pcall(MK.ScanActive)
        if okS then scanning, phase = a == true, (p or "none") end
    end
    return {
        shown = (frame and frame:IsShown()) and true or false,
        built = frame ~= nil,
        side = state.side,
        anchored = state.anchored,
        rows = #state.rows,
        list = state.rows,
        picked = state.picked,
        recat = state.recat,
        refused = state.refused,
        lastPick = state.lastPick,
        lastRecat = state.lastRecat,
        lastBlock = state.lastBlock,
        moved = state.moved and true or false,
        clicks = state.clicks,
        retryTicks = retryTicks,
        ahOpen = AHOpen(),
        -- QM-134: read-only market view state (flags + the last draw's counts).
        market = MarketOn(),
        bars = state.bars or 0,
        lines = state.lines or 0,
        -- QM-139: the width the last draw settled on, and what asked for it.
        w = panelW,
        need = needW,
        cap = capW,
        clipped = state.clipped or 0,
        -- QM-141: the scan spinner (the header's label is the drawn proof).
        scanning = scanning,
        scanphase = phase,
        scantext = (scanFS and scanFS:IsShown()) and (scanFS:GetText() or "") or "",
        -- QM-147: the shortfall block. Read from what the last draw drew and what
        -- this session did, so a press that bought nothing is visible without a
        -- screenshot. Every reader here is a read.
        buyRows = #(state.shorts or {}),
        bought = BoughtUnits(),
        buyAsked = state.asked or 0,
        lastBuy = state.lastBuy,
        -- QM-165: the icons still in flight and the load requests asked for.
        -- Both are reads; the count is the LAST draw's waiting set.
        iconsPending = WaitCount(),
        iconsAsked = iconAsked,
        -- QM-164: the row sell press -- the last outcome (posted / filled /
        -- refused + why) and the client's unanswered post, if any.
        lastPost = state.lastPost,
        postPending = state.postPending,
        posting = state.posting and true or false,
    }
end

Panel.IsShown = function() return (frame and frame:IsShown()) and true or false end

-- The panel follows the auction window. AUCTION_HOUSE_SHOW / _CLOSED are the pair
-- on this client; a finished post and a bag change keep the list live while it is
-- up; UI_SCALE_CHANGED re-places it; ITEM_DATA_LOAD_RESULT is the cold item cache
-- filling (the QM-024 lesson: the first open can otherwise draw zero rows).
-- Nothing at all is created at login beyond this event frame.
local boot = CreateFrame("Frame")
pcall(boot.RegisterEvent, boot, "AUCTION_HOUSE_SHOW")
pcall(boot.RegisterEvent, boot, "AUCTION_HOUSE_CLOSED")
pcall(boot.RegisterEvent, boot, "AUCTION_HOUSE_AUCTION_CREATED")
-- QM-164: the client's OTHER answer to a post -- its own error -- so "posting..."
-- cannot outlive the attempt.
pcall(boot.RegisterEvent, boot, "AUCTION_HOUSE_POST_ERROR")
pcall(boot.RegisterEvent, boot, "BAG_UPDATE")
pcall(boot.RegisterEvent, boot, "UI_SCALE_CHANGED")
pcall(boot.RegisterEvent, boot, "ITEM_DATA_LOAD_RESULT")
-- QM-134: the AH replicate list moving means a scan is streaming; the panel
-- redraws once, after the recorder has committed it.
pcall(boot.RegisterEvent, boot, "REPLICATE_ITEM_LIST_UPDATE")
-- QM-147: the client's own search results are what a shortfall row is quoted
-- from. They land after B.Ask's one query; the panel then re-draws once (the
-- handler's tail queues it, collapsing a burst of rows into one draw).
pcall(boot.RegisterEvent, boot, "ITEM_SEARCH_RESULTS_ADDED")
pcall(boot.RegisterEvent, boot, "COMMODITY_SEARCH_RESULTS_RECEIVED")
pcall(boot.RegisterEvent, boot, "AUCTION_HOUSE_NEW_RESULTS_RECEIVED")
boot:SetScript("OnEvent", function(_, event, itemID, success)
    if event == "AUCTION_HOUSE_SHOW" then
        Panel:Open()
        return
    end
    if event == "AUCTION_HOUSE_CLOSED" then
        Panel:Close()
        return
    end
    if event == "REPLICATE_ITEM_LIST_UPDATE" then
        return ArmScanRefresh()
    end
    -- QM-164: the client answered a post (it landed, or its own error). Either
    -- way nothing is pending any more; the redraw is PostSettled's own.
    if event == "AUCTION_HOUSE_AUCTION_CREATED" then
        return Panel:PostSettled("created")
    end
    if event == "AUCTION_HOUSE_POST_ERROR" then
        return Panel:PostSettled("failed")
    end
    if event == "UI_SCALE_CHANGED" then
        -- QM-120: the pooled rows carry the OLD scale's geometry; re-lay them.
        -- Skin's own UI_SCALE_CHANGED watcher has already refreshed the scale
        -- and every sized string (Skin.lua loads first), so RowBox() reads the
        -- new scale here. Draw() ends in Place(), so the placement follows too.
        if frame and frame:IsShown() then Panel.Draw() end
        return
    end
    if event == "ITEM_DATA_LOAD_RESULT" then
        -- QM-165: a FAILED load is the client saying this id has no data to give.
        -- The shortfall row keeps its "?" for the session and stops asking; no
        -- redraw is needed (no new face arrived), the next draw prints the count.
        if success == false then
            Panel.IconFailed(itemID)
            return
        end
    end
    Panel.QueueRefresh()
end)
