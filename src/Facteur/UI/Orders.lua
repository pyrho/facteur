-- UI/Orders.lua
-- QM-080: the ORDERS page -- a priced shopping list for the bank alt.
--
-- It is a PAGE of the one /fac window (UI/Tabs.lua builds it, exactly like the
-- SETTINGS and GOLD pages), never a window of its own, and it is only built
-- when the feature flag is on (ns.db.flags.orders). While the flag is off the
-- module is not built at all: no frame, no rows, no strings -- the frame count
-- of a client with the flag off is identical to one where this file is absent.
--
-- QM-233 (player's pick, proposal A): ONE line per order and every cell labelled.
--
--   dot + item         a 7 px state dot, then the item name
--   NEED               the order's standing requirement (r.requested)
--   HAVE               units the bank alt holds ("?" in warn ink before it reports)
--   PRICE / unit       "6s 30c" (amber over the cap) | "—" (no price)
--   CAP                the order's own per-unit ceiling | "—" (none typed)
--   TOTAL              buy x price | "—" (unpriced; never a guessed number)
--   ACTIONS            ONE button whose word is the state's verb -- BUY
--                      (requested) / SEND (ready) / SENT 5/15 disabled (in
--                      transit) / nothing (filled) -- plus the row's X.
--
-- The state stops being a text cell: five states are five dot inks, and the
-- sentence the cell used to carry lives in the dot's tooltip verbatim (the `?`
-- on HAVE carries its own). A legend line under the table says what each number
-- is, in the page's dim ink, so the row needs no second tier of words.
--
-- Header: the title `ORDERS`, then the subtitle with its numbers only --
-- `N open · M units · est. Xg Ys` (QM-140: the page drops the leading
-- `ORDERS · ` that repeated the title; Logic/Orders owns the sentence) plus
-- "· 1 item unpriced" / "· 1 item over cap", a `+ ORDER` button and
-- `ORDERS · FILL`. The column header is ONE line of seven words, and QM-149's
-- rule stands: header labels and row cells read ONE anchor table, so a label
-- cannot drift off its column.
--
-- Primitives are Vendor.lua's and Tabs.lua's: the skin palette
-- (ns.Skin.T), PHYSICAL-pixel text (ns.Skin.TextPx over Skin.PX), pooled rows
-- and the QM-078 padding rule -- the inset is applied to the POSITION, not only
-- to the width, so both edges of every row land the same distance inside the
-- page (PAD on the left, PAD on the right).
--
-- Facteur computes; the player clicks. The BUY button writes one chat line and
-- nothing else (no transaction call exists in this file -- tools/harness/
-- orders.lua greps the tree for one).

local _, ns = ...

local UI = {}
ns.OrdersUI = UI

local WHITE8X8 = "Interface\\Buttons\\WHITE8X8"

-- QM-078: ONE inset, one home. Every row's box is PAD from the page's left edge
-- and PAD from its right edge, and the row content is anchored to that box.
local PAD = 12
-- QM-233: ONE line per row now, so the row is a single line box plus its air
-- (26 = an 0.64-scale body line of 13 UI + 13 of breathing room; -- the row is
-- 40 in 0.29.x only because it carried TWO lines). The pitch stays ROW_H + ROW_GAP
-- and both are pinned by the suite.
local ROW_H = 26
local ROW_GAP = 2
local HEAD_TOP = 8
local POOL = 10
-- QM-140: the header's bands, measured from the live font metrics at draw time
-- (see LayoutHeader). The subtitle band keeps 0.29.14's y; the ONE header line
-- clears it by a stated gap, and the row table starts one ROW_GAP under it --
-- the same gap that separates two rows, so the dead band above the first row is
-- gone. QM-148: the band's own height is the SUBTITLE's line box now -- the
-- `+N suggested` chip that used to define it is retired with its block.
local BAND_TOP = HEAD_TOP + 40  -- the subtitle's band; QM-148: was the suggested chip's
local HDR_GAP = 8          -- subtitle band bottom -> the header line (the spec asks >= 6 px)
-- QM-082: a recipe group is a header band above its reagent rows, and a tracked
-- recipe that has no order yet is one line in the TRACKED RECIPES section.
local GROUP_H = 28
local GROUP_POOL = 6
local TRACK_H = 22
local TRACK_POOL = 4

-- QM-148: the SUGGESTED block is RETIRED (QM-130 -> QM-147). The bank alt's AH
-- panel sells the floor shortfall with one press, so a second copy of the same
-- fact under the Orders table is a duplicate: this page draws MANUAL orders
-- only. The Logic half stays -- Judge.StockPass is what QM-146/147 read.

-- QM-149/QM-233: ONE anchor table. Every row cell and every header label reads
-- THESE numbers, so a label can never drift off the column it names. The row is
-- ONE line now, so a column is one word over one cell -- seven columns, seven
-- words, no second tier to zig-zag against.
--
-- `x` is DERIVED, never typed twice: a left column follows the running cursor,
-- the last column hangs off the table's RIGHT edge (so it cannot slide with a
-- page width) and reserves the button group it draws (the verb + the X). Widths
-- are UI units sized from the strings the page actually emits at the player's
-- 0.64 (`InkWidth = #text * (px/scale * 0.55)`): `PRICE / unit` 72, the widest
-- coin 42, `HAVE (Coppegate)` 96, a four-digit have 24, `SENT 5/15` 54.
--
-- The ITEM column's drawn content starts at the STATE DOT, so the ITEM label is
-- placed over the dot and the name is inset by the dot + its gap: one anchor for
-- the dot and one constant inset, never a per-row literal.
local X_W = 26                                   -- the row's cancel button (one glyph)
local ACT_GAP = 4
local VB_MIN = 40                                -- the verb chip never dips under BUY
local DOT_PX, DOT_GAP = 7, 4                     -- the state dot, DEVICE pixels, then air
local TABLE_W = 594                              -- Tabs.PAGE_W (618) less PAD on both edges
local COL_GAP = 6
local COLUMNS = {
    { key = "item",  head = "ITEM",         cell = "name",  grow = true },
    { key = "need",  head = "NEED",         cell = "need",  w = 32 },
    { key = "have",  head = "HAVE",         cell = "have",  w = 56, headGrow = true },
    { key = "price", head = "PRICE / unit", cell = "price", w = 74 },
    { key = "cap",   head = "CAP",          cell = "cap",   w = 48 },
    { key = "total", head = "TOTAL",        cell = "total", w = 56 },
    { key = "act",   head = "ACTIONS",      right = true },   -- w = the drawn group
}
-- QM-197: the table width is the PAGE's live width now (the window resizes), so
-- the x values are recomputed by LayoutColumns from the same COLUMNS table the
-- header and the rows both read. A load-time computation is what would let a
-- header label slide off its column the moment the window grew.
--
-- QM-229/QM-233: ONE function answers a column's box -- left edge and width --
-- from the live table width, the drawn button group and the HAVE header's own
-- ink, and BOTH the header label and the row cell are placed from that box with
-- a single LEFT-family anchor. That is the structural fix for the player's
-- 0.29.39 screenshot (PRICE ~10 px right of its values, COST parked at the
-- page's right edge while the money sat 138 px left): two LEFT edges from one
-- number cannot drift.
local function PlaceColumns(tableW, actW, haveW, priceW)
    local tw = math.max(tonumber(tableW) or TABLE_W, 240)
    local aw = math.max(tonumber(actW) or 0, VB_MIN + ACT_GAP + X_W)
    -- HAVE grows to its header's ink: a box narrower than its word is what the
    -- client wraps (QM-229 round 2), and the word carries the bank alt's name.
    local have = math.max(56, tonumber(haveW) or 0)
    local price = math.max(74, tonumber(priceW) or 0)
    local wanted = { need = 32, have = have, price = price, cap = 48, total = 56 }
    local gaps = COL_GAP * (#COLUMNS - 1)
    local item = tw - aw - gaps
    for _, w in pairs(wanted) do item = item - w end
    if item < 90 then item = 90 end
    local boxes = {
        item = item, need = wanted.need, have = wanted.have, price = wanted.price,
        cap = wanted.cap, total = wanted.total, act = aw,
    }
    local cursor = 0
    for _, c in ipairs(COLUMNS) do
        c.w = boxes[c.key] or c.w
        if c.right then
            -- the right column's width IS the drawn button group (the verb
            -- chip + its gap + the X), so TOTAL's right edge cannot slide with
            -- the page's state.
            c.x = tw - c.w
        else
            c.x = cursor
            cursor = c.x + c.w + COL_GAP
        end
    end
    return tw
end
PlaceColumns(TABLE_W, VB_MIN + ACT_GAP + X_W, 78)

--- One column by its own key (the row builder and the readers ask by key).
local function ColumnOf(key)
    for _, c in ipairs(COLUMNS) do
        if c.key == key then return c end
    end
    return nil
end

-- The row's own field name per cell: PaintRow and the suite address a cell by
-- its column's `cell` key (`__cells` is keyed the same way).
local CELLFS = {
    name = "fsName", need = "fsNeed", have = "fsHave",
    price = "fsPrice", cap = "fsCap", total = "fsTotal",
}

-- QM-233: the five state inks, declared ONCE. The skin publishes greys plus a
-- single accent, so the state hues are stated here next to the rule that uses
-- them (the AMBER comment this replaces said the same about the one warning
-- colour). The values are the proposal's own palette
-- (scratch/orders-ux-proposal.html), which the player approved.
local AMBER = { 0.910, 0.694, 0.208, 1.00 }   -- #e8b135  no bank reading / over cap
local CYAN  = { 0.208, 0.784, 0.910, 1.00 }   -- #35c8e8  ready to send
local BLUE  = { 0.353, 0.663, 0.910, 1.00 }   -- #5aa9e8  in transit
local GREEN = { 0.373, 0.816, 0.541, 1.00 }   -- #5fd08a  filled

local C = {}
if type(ns.Skin) == "table" and type(ns.Skin.T) == "table" then
    for k, v in pairs(ns.Skin.T) do C[k] = v end
end
local function Ink(name) return ns.Ink(name) end

--- Physical-pixel text: the size is stated in DEVICE pixels and divided by the
--- live uiScale, so 0.5 / 0.64 / 0.75 / 1.0 all rasterise the same string.
local function Px(fs, which)
    local PXs = ns.Skin and ns.Skin.PX
    local n = (PXs and PXs[which]) or 8
    if type(fs) == "table" and type(ns.Skin.TextPx) == "function" then ns.Skin.TextPx(fs, n) end
    return fs
end

local function FS(parent, template, which, text)
    local fs = ns.FontString(parent, nil, "OVERLAY", template or "GameFontNormalSmall")
    if not fs then return nil end
    Px(fs, which)
    fs:SetJustifyH("LEFT")
    if text then fs:SetText(text) end
    return fs
end

local function Solid(parent, layer, sub, col, alpha)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil,
        math.max(-8, math.min(7, sub or 0)))
    t:SetTexture(WHITE8X8)
    ns.PaintTex(t, col, alpha)
    return t
end

--- QM-218: a thin mark in DEVICE pixels (the selection bar's 2 px). A bare 2
--- in SetWidth is 3.13 device px at the player's uiScale 0.64.
local function DevPx(n)
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.PhysPx) == "function" then
        return skin.PhysPx(n)
    end
    return n
end

-- ------------------------------------------------------------------- the state

local S = {
    frame = nil, rows = {}, header = nil, empty = nil, banner = nil,
    add = nil, buttons = {}, built = 0, draws = 0,
    shown = {},                      -- last drawn row texts, for the suite
    headers = {},                    -- last drawn recipe-group headers
    tracked = {},                    -- last drawn TRACKED RECIPES lines
    groupPool = nil, trackPool = nil, trackTitle = nil,
    legend = nil,                    -- QM-233: the one legend line under the table
    verbProbe = nil,                 -- QM-233: measures a verb's ink before the draw
    actW = nil, verbW = nil,         -- QM-233: the drawn ACTIONS group's two numbers
    lastTip = nil,                   -- QM-233: the last text handed to GameTooltip
    fills = 0,
}

-- ------------------------------------------------- the row's own vocabulary
-- QM-233: one place each. The row, the legend, the tooltips and the suite read
-- THESE, so a state's ink and a column's word cannot disagree between the table,
-- its key and the sentence a hover shows.

--- The five state inks, in one order; the dot paints index STATE_DOT[key].
local STATE_INK = {
    { key = "neutral", col = Ink("textMuted") },   -- requested
    { key = "amber",   col = AMBER },              -- no readings yet
    { key = "cyan",    col = CYAN },               -- ready
    { key = "blue",    col = BLUE },               -- in transit
    { key = "green",   col = GREEN },              -- filled
}
local STATE_DOT = {
    requested = 1, missing = 2, ready = 3, in_transit = 4, filled = 5,
    cancelled = 1,
}

--- The dot's key: `missing` is the no-reading case of `requested`, and it is the
--- one the player must act on, so it gets its own ink.
local function DotKey(r)
    if type(r) ~= "table" then return "requested" end
    if r.missing then return "missing" end
    local s = r.state
    if s == "ready" or s == "in_transit" or s == "filled" then return s end
    return "requested"
end

--- The state's verb -- the words the ONE action button wears. `filled` has none:
--- the row is done, and only its X is left. SENT's pair is `sent / due`, where
--- `due` is what the order still had to move (requested - what the bank holds):
--- `SENT 5/15` on a 20-unit order the bank alt already covers 5 of.
local function VerbOf(r)
    if type(r) ~= "table" then return "" end
    if r.state == "ready" then return "SEND" end
    if r.state == "in_transit" then
        local sent = math.floor(tonumber(r.intransit) or 0)
        local due = math.floor((tonumber(r.requested) or 0) - (tonumber(r.held) or 0))
        if due < sent then due = sent end
        return ("SENT %d/%d"):format(sent, due)
    end
    if r.state == "requested" then return "BUY" end
    return ""
end

--- The rows' own coin clause ("3s 82c"), from Logic/Orders so there is ONE
--- formatter; the fallback is the same shape (a price CoinOf can parse).
local function ShortCoin(copper)
    local orders = ns.Orders
    local fmt = type(orders) == "table" and orders.ShortCoin or nil
    if type(fmt) == "function" then
        local ok, text = pcall(fmt, copper)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return tostring(math.floor(tonumber(copper) or 0)) .. "c"
end

--- A coin cell: the value, or the em dash when the model has none. A zero is
--- `0c`, never `0s 0c` (ShortCoin drops zero parts; the suite pins it).
local function CoinText(copper)
    local n = tonumber(copper)
    if not n then return "\226\128\148" end
    return ShortCoin(n)
end

--- The bank alt's name, or nil. ns.Alts:Bank() is the ONE roster answer the
--- Logic uses as the order source, so the column and the mail path agree.
local function BankName()
    local alts = ns.Alts
    if type(alts) ~= "table" or type(alts.Bank) ~= "function" then return nil end
    local ok, name = pcall(alts.Bank, alts)
    if ok and type(name) == "string" and name ~= "" then return name end
    return nil
end

--- `HAVE (Amelia)` -- whose stock the column is -- or plain HAVE with no alt.
local function HaveHeadText()
    local name = BankName()
    if name then return ("HAVE (%s)"):format(name) end
    return "HAVE"
end

--- QM-233: the one legend line under the table, in the page's dim ink.
local function LegendText()
    local name = BankName() or "you"
    return "Need = still missing \194\183 Have = held by " .. name
        .. " \194\183 Cap = most you'll pay per unit \194\183 Total = Buy x Price"
end

--- The `?` on HAVE: whose silence it is, and what to do about it.
local function HaveTipText()
    local name = BankName()
    if name then
        return ("%s hasn't reported this item yet \226\128\148 open the bank alt once"):format(name)
    end
    return "The bank alt hasn't reported this item yet \226\128\148 open the bank alt once"
end

--- Re-read everything the page shows. Cheap: the model is a table walk.
local function Rows()
    local orders = ns.Orders
    if type(orders) ~= "table" then return {}, nil end
    -- QM-180: `Deficits(now, filter)` has no self -- an `orders` first argument
    -- becomes `now` and eats the filter (the old `pcall(orders.Deficits, orders,
    -- nil, {...})` always asked for the default list and made the empty-state
    -- branch below read the OPEN list to decide what "all" held).
    local ok, list = pcall(orders.Deficits, nil, { state = "open" })
    if not ok or type(list) ~= "table" then return {}, nil end
    local okT, total = pcall(orders.Total, list)
    return list, (okT and total or nil)
end

--- QM-150: a press ALWAYS answers. `S.rows` is the model the table drew, indexed
--- by the frame's own slot (`__row`); a pooled frame whose slot no longer holds a
--- row says so instead of doing nothing.
local function RowOf(host)
    local r = S.rows[host.__row or 0]
    if type(r) ~= "table" then
        ns.Print("orders: that row is stale - reopen the page")
        return nil
    end
    return r
end

--- QM-150: call one Logic entry point. QM-168: the call's own returns come
--- back to the caller (`true, ...`), so a handler that hands the VERDICT on
--- (CancelGroup's `(false, why)`) can say it instead of dropping it.
--- QM-180: a call that CANNOT be made -- the module or the function is not
--- there, or the call throws -- comes back `false, why` and prints NOTHING
--- here. The caller states its press and the refusal in ONE line (`Refused`),
--- so a failed funnel fire can never be the bare `return` that kept the
--- player's X silent: QM-168 fixed that one row lower and left it here.
local function Fire(module, name, ...)
    local mod = rawget(ns, module)
    local fn = type(mod) == "table" and rawget(mod, name) or nil
    if type(fn) ~= "function" then
        return false, ("%s.%s is missing - reload the interface"):format(module, name)
    end
    local ok, a, b = pcall(fn, ...)
    if not ok then
        return false, ("%s.%s failed - %s"):format(module, name, tostring(a))
    end
    return true, a, b
end

--- QM-180: the ONE line a refused press prints -- what was pressed, and why
--- the funnel refused it (`Fire`'s reason, or a Logic function's own `false,
--- why`). QM-150's rule (a press always answers) and QM-168's (exactly one
--- line) live in this one place, so no button can go back to a silent return.
local function Refused(what, why)
    ns.Print(("orders: %s refused - %s"):format(tostring(what), tostring(why)))
end

--- One pooled row: ONE line -- a state dot, six cells, the verb button, the X.
--- QM-233: the second line is gone; it carried numbers with no label of their own.
local function MakeRow(page, i)
    local row = CreateFrame("Button", nil, page)
    -- QM-233: the row's own marker. The suite (and any reader) finds order rows
    -- by this field, never by a cell that may be renamed.
    row.__ordersRow = true
    row:SetHeight(ROW_H)
    -- QM-078: the padding is the POSITION. Both edges are anchored PAD inside
    -- the page, so the row's left and right insets are the same number; the
    -- width is never padded on its own (that is the shipped bug this rule ends).
    row:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -(HEAD_TOP + 92 + (i - 1) * (ROW_H + ROW_GAP)))
    row:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -(HEAD_TOP + 92 + (i - 1) * (ROW_H + ROW_GAP)))
    row:EnableMouse(true)
    row.__index = i
    -- QM-140: the row is the page's own `panelAlt` rung, never the black stripe
    -- (`stripeOdd` is black + alpha): three black slabs were the heaviest thing
    -- on the page, and an order row is the LEAST important data on it.
    row.wash = Solid(row, "BACKGROUND", -6, C.panelAlt or C.panel, 0.5)
    row.wash:SetAllPoints(row)
    -- QM-229: two ADJACENT rows must separate -- with `panelAlt` alone every row
    -- wore the same ground and a list of three read as one slab. The stripe is
    -- the skin's own alternating wash (stripeOdd 0.10 / stripeEven 0.20) over
    -- that rung: no new colour, no second vocabulary, and the alternation is the
    -- row's pool slot, which is the order the list draws in.
    local stripe = ((i % 2) == 0) and (C.stripeEven or { 0, 0, 0, 0.20 })
        or (C.stripeOdd or { 0, 0, 0, 0.10 })
    row.stripe = Solid(row, "BACKGROUND", -5, stripe)
    row.stripe:SetAllPoints(row)
    row.__ground = { wash = C.panelAlt or C.panel, stripe = stripe, parity = i % 2 }

    -- QM-149/QM-233: every cell comes from the ONE anchor table, so a header
    -- label and the value it names cannot disagree about x. ONE cell per column,
    -- LEFT-anchored on the column's own box, vertically centred: the name is
    -- inset by the state dot + its gap, and nothing else is inset at all.
    local dotInset = DevPx(DOT_PX) + DevPx(DOT_GAP)
    row.__cells = {}
    for _, c in ipairs(COLUMNS) do
        if c.cell then
            local face, which = "GameFontNormalSmall", "meta"
            if c.cell == "name" then face, which = "GameFontNormal", "body" end
            local off = (c.cell == "name") and dotInset or 0
            local fs = FS(row, face, which)
            fs:SetPoint("LEFT", row, "LEFT", c.x + off, 0)
            fs:SetWidth(math.max(10, c.w - off))
            fs:SetJustifyH("LEFT")
            row[CELLFS[c.cell]] = fs
            row.__cells[c.cell] = fs
        end
    end

    -- QM-233: the STATE DOT -- a 7 device-px disc in the state's ink, before the
    -- name, carrying the sentence the old STATE cell showed in its tooltip. It is
    -- the ITEM cell's own origin, so the column's label sits over it.
    local dot = CreateFrame("Frame", nil, row)
    dot:SetSize(DevPx(DOT_PX), DevPx(DOT_PX))
    dot:SetPoint("LEFT", row, "LEFT", ColumnOf("item").x, 0)
    dot.tex = dot:CreateTexture(nil, "ARTWORK")
    dot.tex:SetTexture(WHITE8X8)
    dot.tex:SetAllPoints(dot)
    dot:EnableMouse(true)
    dot:SetScript("OnEnter", function(self) UI.Tip(self, rawget(self, "__tip")) end)
    dot:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    row.dot, row.dotTex = dot, dot.tex

    -- QM-233: the `?` on HAVE carries its own sentence. The hover box exists for
    -- the whole cell but is up ONLY while the bank alt has not reported the item
    -- (PaintRow shows/hides it), so a hover never explains a number that is there.
    local hc = ColumnOf("have")
    local hov = CreateFrame("Frame", nil, row)
    hov:SetSize(hc.w, ROW_H)
    hov:SetPoint("LEFT", row, "LEFT", hc.x, 0)
    hov:EnableMouse(true)
    hov:SetScript("OnEnter", function(self) UI.Tip(self, rawget(self, "__tip")) end)
    hov:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    hov:Hide()
    row.haveTip = hov

    -- QM-233: ONE action button whose word is the state's verb, right of the X.
    -- Each button reads the MODEL row through its OWN frame's slot (`row.__row`),
    -- never through `self`: self is the button, and a pooled button that guessed
    -- its slot would fire the action for the row above it.
    local btnY = -(ROW_H - 18) / 2
    local verb = CreateFrame("Button", nil, row)
    verb:SetSize(VB_MIN, 18)
    verb:SetPoint("TOPRIGHT", row, "TOPRIGHT", -(X_W + ACT_GAP), btnY)
    verb.label = FS(verb, "GameFontNormalSmall", "meta")
    verb.label:SetPoint("CENTER", verb, "CENTER", 0, 0)
    verb.label:SetJustifyH("CENTER")
    -- a verb cell is ONE word ("SENT 5/15"), never a wrapped pair
    verb.label:SetWordWrap(false)
    verb.label:SetNonSpaceWrap(false)
    ns.PaintText(verb.label, Ink("textDim"))
    verb:SetScript("OnClick", function()
        local r = RowOf(row)
        if not r then return end
        if r.state == "ready" then
            -- QM-150: the row's OWN order, never the page's whole queue.
            local ok, why = Fire("Orders", "Fill", nil, r)
            if not ok then Refused("SEND on " .. tostring(r.name), why) return end
            UI.Draw()
        elseif r.state == "requested" then
            -- QM-180: a failed funnel fire states its gate (what was pressed,
            -- what refused, why) -- never a silent return.
            local ok, why = Fire("Orders", "Buy", r)
            if not ok then Refused("BUY on " .. tostring(r.name), why) return end
            UI.Draw()
        end
    end)
    row.verb = verb

    local cancel = CreateFrame("Button", nil, row)
    cancel:SetSize(X_W, 18)
    cancel:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, btnY)
    cancel.label = FS(cancel, "GameFontNormalSmall", "meta", "X")
    cancel.label:SetPoint("CENTER", cancel, "CENTER", 0, 0)
    cancel.label:SetJustifyH("CENTER")
    ns.PaintText(cancel.label, Ink("textDim"))
    cancel:SetScript("OnClick", function()
        local r = RowOf(row)
        if not r then return end
        -- QM-180: the row X names its press on a failed fire, so a dead button
        -- can never be silent (QM-150 one level up).
        local ok, why = Fire("Orders", "Cancel", r.toon, r.itemID)
        if not ok then Refused("X on " .. tostring(r.name), why) return end
        UI.Draw()
    end)
    row.cancel = cancel
    return row
end

local function Bind(row, i)
    row.__row = i
end

--- QM-233: the row's public vocabulary, so the suite (and /fac debug) can drive
--- one rule instead of re-deriving a string. `VerbOf`, `CoinText` and `DotFor`
--- are the SAME functions the row paints from.
UI.CoinText = CoinText
UI.VerbOf = VerbOf
UI.STATE_INK, UI.STATE_DOT = STATE_INK, STATE_DOT
function UI.DotFor(r)
    local key = DotKey(r)
    local idx = STATE_DOT[key] or 1
    return key, idx, STATE_INK[idx].col
end
UI.LegendText = LegendText
UI.HaveHeadText = HaveHeadText
UI.HaveTipText = HaveTipText

--- Paint one row from one order row. Every string is set through SetText so a
--- pooled row never keeps the previous order's number.
local function PaintRow(row, r)
    local missing = r.missing == true
    row.fsName:SetText(r.name or "?")
    -- NEED is the order's standing requirement; HAVE is what the bank alt holds
    -- today -- the pair is what makes TOTAL (`buy x price`) legible.
    row.fsNeed:SetText(tostring(math.floor(tonumber(r.requested) or 0)))
    row.fsHave:SetText(missing and "?" or tostring(math.floor(tonumber(r.held) or 0)))
    row.fsPrice:SetText(CoinText(r.price))
    row.fsCap:SetText(CoinText(r.maxUnit))
    row.fsTotal:SetText(CoinText(r.cost))
    -- QM-238: the DOT is the state, the name is not. The name wears the row's
    -- own primary ink in every state, so the one state colour in the row is the
    -- dot: an amber dot beside a white name IS the signal. (QM-233 painted the
    -- name amber for `missing`, which put the state in the row's most readable
    -- string twice and left the dot reading as decoration.) The price wears the
    -- warn ink above the cap; the rest rides the page's ramp.
    ns.PaintText(row.fsName, Ink("text"))
    ns.PaintText(row.fsNeed, Ink("text"))
    ns.PaintText(row.fsHave, missing and AMBER or Ink("textDim"))
    ns.PaintText(row.fsPrice, r.fit == "over" and AMBER
        or Ink(r.fit == "none" and "textDim" or "text"))
    ns.PaintText(row.fsCap, Ink("textDim"))
    ns.PaintText(row.fsTotal, Ink("text"))

    -- QM-233: the dot's ink IS the state, and its tooltip carries the sentence
    -- the STATE cell used to show -- verbatim, never a second wording.
    local key = DotKey(r)
    local idx = STATE_DOT[key] or 1
    local ink = STATE_INK[idx]
    ns.PaintTex(row.dotTex, ink.col, 1)
    row.dot.__tip = r.stateText or ""
    row.dotKey, row.dotInkKey = key, ink.key
    row.haveTip.__tip = HaveTipText()
    if missing then row.haveTip:Show() else row.haveTip:Hide() end

    -- ONE verb button: BUY (requested) / SEND (ready) / SENT n/m disabled (in
    -- transit) / nothing (filled). The gates QM-150/180 shipped are kept: a ready
    -- order whose source IS its own toon is never mailed from itself, and a row
    -- with nothing to buy draws no BUY.
    local verb = VerbOf(r)
    local show = verb ~= ""
    if r.state == "ready" and r.sameSource then show = false end
    if r.state == "requested" and not ((r.buy or 0) > 0) then show = false end
    row.verb.label:SetText(verb)
    -- the drawn group's verb box is ONE width for the whole page (S.verbW, the
    -- widest verb this draw paints), so a state cannot move TOTAL's edge.
    row.verb:SetWidth(S.verbW or VB_MIN)
    if show then row.verb:Show() else row.verb:Hide() end
    if r.state == "in_transit" then
        row.verb:Disable()
        ns.PaintText(row.verb.label, Ink("textMuted"))
    else
        row.verb:Enable()
        ns.PaintText(row.verb.label, Ink("textDim"))
    end
    -- a cancelled row is a decision, not garbage: its X is always up
    row.cancel:Show()
end

-- ------------------------------------------------- QM-082: recipe group rows
-- A group header is a band of its own: `Name · 4 crafts · 2 reagents` on line
-- one, the yield / the state sentence on line two, and the three controls the
-- card needs -- the CRAFTS box + APPLY (re-derives every reagent), RE-APPLY
-- (re-derives after a change or a manual fix) and X (cancel the group).
-- It is PAD-anchored on both edges, exactly like a row (QM-078's one rule).

--- Put a frame at one row of the page's vertical flow, PAD in from both edges.
local function Place(frame, page, y)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -y)
    frame:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -y)
end

--- A small action button for a header band / tracked line.
local function Chip(parent, label, width, offset, handler)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, 18)
    b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", offset, -3)
    b.label = FS(b, "GameFontNormalSmall", "meta", label)
    b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.label:SetJustifyH("CENTER")
    ns.PaintText(b.label, Ink("textDim"))
    b:SetScript("OnClick", function() handler() end)
    return b
end

--- QM-116: ONE field builder. The popup's four fields and every crafts box are
--- EditBoxes the player is meant to click into, so each one carries what the
--- working filter box (`UI/Main.lua:3377-3416`) carries: a font object (a bare
--- EditBox draws no text and no caret), the body size in PHYSICAL pixels, text
--- insets, a ground to aim at and a control border. An optional placeholder is
--- a child hint that shows while the field is empty and unfocused, exactly the
--- filter row's "filter by name" pattern. One composition point, so a restyle
--- is one edit (QM-116; UI/Skin.lua stays QM-115's card).
local function Field(parent, w, h, placeholder)
    local box = CreateFrame("EditBox", nil, parent)
    box:SetSize(w or 120, h or 20)
    box:SetAutoFocus(false)
    box:SetMaxLetters(120)
    box:SetFontObject(_G.GameFontHighlightSmall or "GameFontHighlightSmall")
    Px(box, "body")
    box:SetTextInsets(6, 6, 0, 0)
    ns.PaintText(box, Ink("text"))
    local ground = Solid(box, "BACKGROUND", -4, C.footer or C.panelAlt or C.panel, 1)
    ground:SetAllPoints(box)
    if type(ns.Skin) == "table" and type(ns.Skin.Border) == "function" then
        ns.Skin.Border(box, C.borderControl or C.border, 1)
    end
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    if type(placeholder) == "string" and placeholder ~= "" then
        local hint = FS(box, "GameFontNormalSmall", "meta", placeholder)
        if hint then
            hint:SetPoint("LEFT", box, "LEFT", 6, 0)
            hint:SetWidth(box:GetWidth() and (box:GetWidth() - 12) or (w or 120))
            ns.PaintText(hint, Ink("textMuted"))
            box.placeholder = hint
            local function SyncHint()
                local empty = (box:GetText() or "") == ""
                if empty and not box:HasFocus() then hint:Show() else hint:Hide() end
            end
            box.SyncHint = SyncHint
            box:SetScript("OnTextChanged", SyncHint)
            box:SetScript("OnEditFocusGained", SyncHint)
            box:SetScript("OnEditFocusLost", SyncHint)
            SyncHint()
        end
    end
    return box
end

--- A crafts box: "4" = 4 crafts, "4 items" = the target quantity of the
--- crafted item (the yield does the division).
local function CraftsBox(parent, offset)
    local box = Field(parent, 52, 18)
    box:SetPoint("TOPRIGHT", parent, "TOPRIGHT", offset, -3)
    box:SetMaxLetters(12)
    box:SetText("")
    return box
end

local function MakeGroupHeader(page, i)
    local host = CreateFrame("Frame", nil, page)
    host:SetHeight(GROUP_H)
    host.wash = Solid(host, "BACKGROUND", -6, C.panelAlt or C.panel, 0.7)
    host.wash:SetAllPoints(host)
    host.fsTitle = FS(host, "GameFontNormal", "body")
    host.fsTitle:SetPoint("TOPLEFT", host, "TOPLEFT", 4, -3)
    host.fsTitle:SetWidth(340)
    host.fsState = FS(host, "GameFontNormalSmall", "meta")
    host.fsState:SetPoint("TOPLEFT", host, "TOPLEFT", 4, -16)
    host.fsState:SetWidth(430)
    host.crafts = CraftsBox(host, -156)
    host.apply = Chip(host, "APPLY", 52, -100, function()
        UI.SubmitCrafts(host.__recipeID, host.crafts:GetText(), host.__toon)
    end)
    host.again = Chip(host, "RE-APPLY", 60, -36, function()
        -- QM-180: through the funnel like every other press, so a missing
        -- module or a throw states its gate instead of a bare return.
        local ok, done, why = Fire("Orders", "Reapply", host.__toon, host.__recipeID)
        if not ok then
            Refused(("RE-APPLY on recipe %s"):format(tostring(host.__recipeID)), done)
            return
        end
        if not done then
            Refused(("RE-APPLY on recipe %s"):format(tostring(host.__recipeID)), why)
        end
        UI.Draw()
    end)
    host.cancel = Chip(host, "X", 20, -8, function()
        -- QM-168: the band's X goes through the same funnel as the row X.
        -- QM-180: a failed fire PRINTS its gate -- what was pressed, what
        -- refused, why -- never the bare `return` that made this button a
        -- silent no-op (QM-168 fixed that one row lower and left it here).
        -- And the group it cancels leaves the page with its rows: O.Page draws
        -- no band for a group that has no live order left (see Logic/Orders).
        local recipe = host.__recipeID
        local ok, cancelled, n = Fire("Orders", "CancelGroup", host.__toon, recipe)
        if not ok then
            Refused(("X on recipe %s"):format(tostring(recipe)), cancelled)
            return
        end
        if cancelled then
            local rows = math.floor(tonumber(n) or 0)
            ns.Print((("orders: cancelled %d row%s of recipe %s"):format(rows,
                rows == 1 and "" or "s", tostring(recipe))))
        else
            -- CancelGroup's own `false, why` ("no open order", ...)
            Refused(("X on recipe %s"):format(tostring(recipe)), n)
        end
        UI.Draw()
    end)
    return host
end

--- Bind a header band to one group's identity; the crafts box keeps what the
--- player typed while the identity is unchanged.
local function BindGroup(host, g)
    if host.__recipeID ~= g.recipeID or host.__toon ~= g.toon then
        host.__recipeID = g.recipeID
        host.__toon = g.toon
        if host.crafts then host.crafts:SetText(tostring(g.crafts or 0)) end
    elseif host.crafts and not host.crafts:HasFocus() then
        host.crafts:SetText(tostring(g.crafts or 0))
    end
end

local function PaintGroup(host, g)
    host.fsTitle:SetText(g.header or ("recipe " .. tostring(g.recipeID)))
    local changed = g.state == "changed"
    ns.PaintText(host.fsTitle, changed and AMBER or (g.state == "ok" and Ink("text") or Ink("textMuted")))
    local bits = {}
    if g.yieldText then bits[#bits + 1] = g.yieldText end
    if g.state == "changed" then
        bits[#bits + 1] = "the recipe no longer matches - RE-APPLY re-derives it"
    elseif g.state == "unresolved" then
        bits[#bits + 1] = "cannot read the recipe now - the quantities stay as they are"
    elseif g.state == "untracked" then
        bits[#bits + 1] = "no longer tracked - the order stays"
    elseif g.detached > 0 then
        bits[#bits + 1] = "a reagent you edited is kept - RE-APPLY re-derives it"
    end
    host.fsState:SetText(table.concat(bits, " \194\183 "))
    ns.PaintText(host.fsState, Ink("textDim"))
    local offers = (g.state ~= "ok") or (g.detached or 0) > 0
    if offers then host.again:Show() else host.again:Hide() end
end

--- One TRACKED RECIPES line: the client says the player tracks this recipe, no
--- order exists yet. Tracking is the intent; `+ ORDER` with a count is the
--- confirmation -- nothing is auto-created (the card's mutant (g)).
local function MakeTrackRow(page, i)
    local host = CreateFrame("Frame", nil, page)
    host:SetHeight(TRACK_H)
    host.fsName = FS(host, "GameFontNormalSmall", "body")
    host.fsName:SetPoint("TOPLEFT", host, "TOPLEFT", 4, -5)
    host.fsName:SetWidth(360)
    host.crafts = CraftsBox(host, -156)
    host.order = Chip(host, "+ ORDER", 52, -100, function()
        UI.SubmitCrafts(host.__recipeID, host.crafts:GetText(), nil)
    end)
    return host
end

local function BindTrack(host, t)
    if host.__recipeID ~= t.recipeID then
        host.__recipeID = t.recipeID
        if host.crafts then host.crafts:SetText("") end
    end
end

local function PaintTrack(host, t)
    local text = t.name
    if t.yieldMax then
        text = text .. ((t.yieldMin and t.yieldMin ~= t.yieldMax)
            and (" \194\183 yields %d-%d"):format(t.yieldMin, t.yieldMax)
            or (" \194\183 yields %d"):format(t.yieldMax))
    end
    if not t.readable then text = text .. " \194\183 recipe unresolved" end
    host.fsName:SetText(text)
    ns.PaintText(host.fsName, t.readable and Ink("text") or Ink("textMuted"))
end

--- QM-140: the line box a `meta` string will occupy at the LIVE ui scale, in UI
--- units -- the same measurement Skin.TextBox makes for its own bands. The page
--- used to place its header with literals (56, 74, 92) that only fitted a scale
--- of 1: at the player's 0.64 the chip's 11-unit line box reached the header and
--- the two read as one smeared row. Everything below is derived from this.
local function LineBoxOf(fs)
    local Skin = ns.Skin
    local PXs = type(Skin) == "table" and Skin.PX or nil
    local px = (PXs and PXs.meta) or 7
    if type(Skin) == "table" and type(Skin.TextBox) == "function" then
        local ok, h = pcall(Skin.TextBox, fs, px)
        if ok and type(h) == "number" and h > 0 then return h end
    end
    return math.ceil(px)
end

--- QM-140: the title already says ORDERS, so the line under it starts with its
--- numbers. O.Total still composes the whole sentence (the model owns the
--- words); the PAGE drops only the repeated leading `ORDERS · `.
local function Subtitle(text)
    local t = tostring(text or "")
    t = t:gsub("^ORDERS%s*\194\183%s*", "", 1)
    return t
end

--- QM-233: the ink of one verb, read from the probe fontstring -- the same
--- GetStringWidth the header box uses, so the layout and the drawn chip cannot
--- disagree about how wide "SENT 120/500" is.
local function VerbInk(text)
    local p = S.verbProbe
    if not p or type(text) ~= "string" or text == "" then return 0 end
    p:SetText(text)
    return tonumber(p:GetStringWidth()) or 0
end

--- QM-233: the width of the page's right column, from the verbs the rows WILL
--- draw: ONE chip (the widest verb this draw paints) + its gap + the X. The
--- ACTIONS word and TOTAL's right edge both read this ONE number, so no state
--- can move a column.
local function ActGroupWidth(entries)
    local vb = VB_MIN
    for _, e in ipairs(entries) do
        local r = (e.kind == "row") and e.row or nil
        if r then
            local ink = VerbInk(VerbOf(r))
            if ink > vb then vb = ink end
        end
    end
    S.verbW = vb
    return vb + ACT_GAP + X_W
end

--- QM-229 round 2: the ACTIONS box's width -- the X's own width, or the word's
--- ink, whichever is wider. A box narrower than its ink is what the client
--- wraps ("ACTI ONS") or overruns; GetStringWidth is the same measure the
--- suite pins, so the fix and the check cannot disagree.
local function HeadActionsW()
    local w = X_W
    local ink = S.actionsHead and tonumber(S.actionsHead:GetStringWidth()) or 0
    if ink and ink > w then w = ink end
    return w
end

--- QM-140/QM-233: place the ONE header line and every band that hangs off it.
--- The line clears the subtitle's band by HDR_GAP and the row table starts one
--- ROW_GAP under it. Called from Build and on every Draw, so a scale change
--- lands on the next draw instead of leaving literals behind. QM-149: each label
--- is placed at ITS COLUMN's x from the one anchor table (COLUMNS), with the
--- column's own width -- the header and the rows read the same numbers.
local function LayoutHeader()
    local page = S.frame
    if not page or not S.headLine or not S.headLine[1] then return end
    local line = LineBoxOf(S.headLine[1].fs)
    -- QM-148: the band above the header is the subtitle's, read from the same
    -- measurement -- nothing else is drawn there since the chip retired.
    local bandBox = (S.header and LineBoxOf(S.header)) or line
    local top1 = BAND_TOP + bandBox + HDR_GAP
    for _, h in ipairs(S.headLine) do
        h.fs:ClearAllPoints()
        -- QM-229: one TOPLEFT anchor from the column's own box, for every
        -- column. No TOPRIGHT branch survives here: that asymmetry is what let a
        -- label and its cell disagree.
        h.fs:SetPoint("TOPLEFT", page, "TOPLEFT", PAD + h.col, -top1)
        h.fs:SetWidth(h.w)
    end
    local hdrBottom = top1 + line
    if S.actionsHead then
        -- QM-229: ACTIONS names the row's own controls, so it is centred over the
        -- X -- the group's right-hand button -- never a centred word straddling
        -- the verb and the X. QM-229 round 2: the box is at least the word's INK
        -- (one button wide wrapped the 42.1 px word at uiScale 0.64).
        local w = HeadActionsW()
        S.actionsHead:ClearAllPoints()
        S.actionsHead:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD + (w - X_W) / 2, -top1)
        S.actionsHead:SetWidth(w)
    end
    if S.banner then
        S.banner:ClearAllPoints()
        S.banner:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -(hdrBottom + 2))
    end
    S.hdr1Top, S.hdrLine = top1, line
    S.bannerTop = hdrBottom + 2
end

--- QM-197/QM-233: one cell, re-placed from the CURRENT COLUMNS entry. The
--- creation rules live here as well, so a resize cannot leave a cell on the old
--- x: every cell is LEFT-anchored on the column's own box, the name inset by the
--- state dot + its gap.
local function PlaceCell(row, c)
    local fs = row.__cells and row.__cells[c.cell]
    if not fs then return end
    local off = (c.cell == "name") and (DevPx(DOT_PX) + DevPx(DOT_GAP)) or 0
    fs:ClearAllPoints()
    fs:SetPoint("LEFT", row, "LEFT", c.x + off, 0)
    fs:SetWidth(math.max(10, c.w - off))
end

--- QM-233: the dot and the HAVE hover box read the SAME boxes as the cells, so a
--- resize moves the marker with the column it belongs to.
local function PlaceMarker(row)
    local item, have = ColumnOf("item"), ColumnOf("have")
    if row.dot and item then
        row.dot:ClearAllPoints()
        row.dot:SetPoint("LEFT", row, "LEFT", item.x, 0)
    end
    if row.haveTip and have then
        row.haveTip:ClearAllPoints()
        row.haveTip:SetPoint("LEFT", row, "LEFT", have.x, 0)
        row.haveTip:SetSize(have.w, ROW_H)
    end
end

--- QM-233: a column never narrower than its own header word (the box IS
--- `HAVE (<bank alt>)` / `PRICE / unit` when that is wider than the numbers under
--- it). Measured from the header's own face at the live scale.
local function HeadInkW(key, floor)
    local fs = S.headFs and S.headFs[key]
    local ink = fs and tonumber(fs:GetStringWidth()) or 0
    return math.max(tonumber(floor) or 0, ink + 2)
end
local function HaveHeadW() return HeadInkW("have", 56) end

--- QM-197/QM-233: the page's ONE anchor table against the LIVE page width.
--- Called at the top of every Draw and again by Tabs.Resize, so header labels,
--- cells, the dot and the HAVE hover box are re-placed from the same numbers
--- after the page grew.
local function LayoutColumns()
    local page = S.frame
    local w = tonumber(S.relayoutW)
    if not w then w = (page and type(page.GetWidth) == "function") and tonumber(page:GetWidth()) or nil end
    if w and w > 0 then
        local tableW = w - 2 * PAD
        if tableW < 240 then tableW = 240 end
        TABLE_W = tableW
    end
    PlaceColumns(TABLE_W, S.actW or (VB_MIN + ACT_GAP + X_W), HaveHeadW(), HeadInkW("price", 74))
    for _, h in ipairs(S.headLine or {}) do
        for _, c in ipairs(COLUMNS) do
            if c.key == h.key then h.col, h.w = c.x, c.w end
        end
    end
    for _, row in ipairs(S.pool or {}) do
        for _, c in ipairs(COLUMNS) do
            if c.cell then PlaceCell(row, c) end
        end
        PlaceMarker(row)
    end
    return TABLE_W
end

--- QM-197: the window resized (or the UI scale moved): re-derive the columns
--- and the two page-wide lines, then redraw. Registered on the page as
--- `__qmRelayout` at build, so Tabs.Resize can call it without knowing this
--- module. The row/group anchors are on the page's own edges already.
function UI.Relayout(page, width, height)
    if not S.frame then return false end
    -- `width` is Tabs' answer for the anchored page; a direct call falls back to
    -- the page's own live width.
    S.relayoutW = tonumber(width) or nil
    LayoutColumns()
    -- 360 / 560 are the text lines' own widths, not layout columns: the subtitle
    -- shares its band with the top-right buttons, so it must NOT grow into them;
    -- the banner and the empty line are body text and follow the table.
    if S.banner then S.banner:SetWidth(math.max(560, TABLE_W)) end
    if S.empty then S.empty:SetWidth(math.max(560, TABLE_W)) end
    UI.Draw()
    return true
end

--- Re-draw the page from the model. No second scan, no second ledger.
function UI.Draw()
    local page = S.frame
    if not page then return 0 end
    S.draws = S.draws + 1
    -- QM-082: the page is `O.Page`'s ordered entries (each recipe group's header
    -- above its reagent rows, then every manual order). Plain manual orders give
    -- the same order and the same positions QM-080 drew; a group only adds a
    -- band, and the header/numbers still come from the same Deficits rows.
    -- ONE Deficits pass: Page already computed the rows and the total.
    local list, total, entries = {}, nil, {}
    local model
    if type(ns.Orders.Page) == "function" then
        local okPage, got = pcall(ns.Orders.Page, nil, { state = "open" })
        if okPage and type(got) == "table" then model = got end
    end
    if model then
        list = type(model.rows) == "table" and model.rows or {}
        total = model.total
        entries = type(model.entries) == "table" and model.entries or {}
    else
        list, total = Rows()
    end
    if #entries == 0 then
        for i, r in ipairs(list) do entries[i] = { kind = "row", row = r, index = i } end
    end
    S.rows = list
    -- QM-233: the HAVE header names the bank alt, and it is set BEFORE the
    -- columns are measured -- the HAVE column is as wide as its own word, so a
    -- label that says `HAVE (Coppegate)` cannot wrap or overrun its numbers.
    if S.headFs and S.headFs.have then S.headFs.have:SetText(HaveHeadText()) end
    -- QM-233: the right column is the button group this draw paints -- ONE verb
    -- chip (as wide as the widest verb on the page) + the X -- read from the
    -- model BEFORE the header is placed, so the ACTIONS word and TOTAL's edge
    -- share one number in every state.
    S.actW = ActGroupWidth(entries)
    -- QM-197/229: the columns come from the page's LIVE width AND the group this
    -- draw will paint, and they are computed BEFORE the header is placed --
    -- otherwise a draw that changes the widest verb re-places the cells with the
    -- previous draw's width. Cheap (seven entries), idempotent.
    LayoutColumns()
    LayoutHeader()

    -- header: `ORDERS · N open · M units · est. Xg Ys` (+ the honesty counters)
    if S.header then
        local text = total and total.text
            or "ORDERS \194\183 0 open \194\183 0 units \194\183 est. 0c"
        S.header:SetText(Subtitle(text))
        ns.PaintText(S.header, Ink("textDim"))
    end

    -- the incoming-ORDER banner (crafter side): one line, only when there is one
    local incoming = {}
    if type(ns.Orders.Incoming) == "function" then
        local ok, got = pcall(ns.Orders.Incoming)
        incoming = ok and got or {}
    end
    if S.banner then
        if #incoming > 0 then
            local parts = {}
            for i, inc in ipairs(incoming) do
                if i > 2 then parts[#parts + 1] = "+" .. (#incoming - 2) .. " more" break end
                parts[#parts + 1] = ("%s x%d"):format(inc.name, inc.count)
            end
            S.banner:SetText("INCOMING \194\183 " .. table.concat(parts, ", "))
            S.banner:Show()
        else
            S.banner:SetText("")
            S.banner:Hide()
        end
    end

    local shown, headers = {}, {}
    -- QM-140/QM-233: the row table starts one ROW_GAP under the ONE header line
    -- (or under the incoming banner when it is up, which owns its own band
    -- between the header and the rows). Same number in every mode: rows or none.
    local rowsTop = S.hdr1Top + S.hdrLine + ROW_GAP
    if S.banner and S.banner:IsShown() then rowsTop = S.bannerTop + S.hdrLine + ROW_GAP end
    S.rowsTop = rowsTop
    local y = rowsTop
    local rn, gn = 0, 0
    for _, e in ipairs(entries) do
        if e.kind == "group" then
            local host = S.groupPool and S.groupPool[gn + 1]
            if host then
                gn = gn + 1
                BindGroup(host, e.group)
                PaintGroup(host, e.group)
                Place(host, page, y)
                host:Show()
                headers[gn] = {
                    header = host.fsTitle:GetText(), stateText = host.fsState:GetText(),
                    state = e.group.state, crafts = e.group.crafts,
                    detached = e.group.detached, total = e.group.total,
                    reapply = host.again:IsShown() and true or false,
                    recipeID = e.group.recipeID, toon = e.group.toon,
                }
            end
            y = y + GROUP_H
        elseif rn < POOL then
            rn = rn + 1
            local row = S.pool and S.pool[rn]
            if row then
                Bind(row, e.index or rn)
                PaintRow(row, e.row)
                Place(row, page, y)
                row:Show()
                shown[rn] = {
                    -- QM-233: every drawn cell, by the word it wears, plus the
                    -- ink the dot painted and the two tooltip sentences. The
                    -- frame is handed over too, so a pin can read what is really
                    -- on screen instead of re-deriving it.
                    name = row.fsName:GetText(), need = row.fsNeed:GetText(),
                    have = row.fsHave:GetText(), price = row.fsPrice:GetText(),
                    cap = row.fsCap:GetText(), total = row.fsTotal:GetText(),
                    verb = row.verb.label:GetText(),
                    verbShown = row.verb:IsShown() and true or false,
                    verbEnabled = row.verb:IsEnabled() and true or false,
                    stateText = e.row.stateText,
                    state = e.row.state, itemID = e.row.itemID, toon = e.row.toon,
                    recipe = e.row.recipe, detached = e.row.detached,
                    orText = e.row.orText,
                    -- QM-233: the dot's own state and the ink it painted.
                    dot = row.dotKey, dotInk = row.dotInkKey,
                    dotCol = rawget(row.dotTex, "__col"),
                    stateTip = row.dot.__tip,
                    haveTip = row.haveTip.__tip,
                    haveTipShown = row.haveTip:IsShown() and true or false,
                    -- the model's numbers, for a reader that wants the values a
                    -- cell was formatted from rather than its string
                    needValue = e.row.requested, haveValue = e.row.held,
                    buy = e.row.buy,
                    frame = row,
                    -- QM-229: the ground this row actually painted (the suite
                    -- composes ink-over-ground from these tokens and requires
                    -- neighbours to differ) -- read off the frame, not a copy.
                    ground = row.__ground,
                    inkDim = Ink("textDim"),
                }
            end
            y = y + ROW_H + ROW_GAP
        end
    end
    for i = rn + 1, POOL do
        if S.pool and S.pool[i] then S.pool[i]:Hide() end
    end
    for i = gn + 1, GROUP_POOL do
        if S.groupPool and S.groupPool[i] then S.groupPool[i]:Hide() end
    end
    -- QM-140: ACTIONS follows the buttons that are really drawn on the rows: X
    -- always, SEND when a row is ready, BUY when there is something to buy.
    -- QM-149: that number is S.actW, computed from the model BEFORE the draw, so
    -- QM-140/149: that number is S.actW, computed from the model BEFORE the draw,
    -- so the word, the buttons and the COST column under it all read one width.
    -- QM-140: ACTIONS labels buttons, so it is hidden while no row draws them.
    -- QM-229: it is ONE BUTTON WIDE and sits over the X (the group's right-hand
    -- button) -- a centred word over the whole group straddles BUY and X, which
    -- is what the player photographed.
    if S.actionsHead then
        if rn > 0 then
            S.actionsHead:SetWidth(HeadActionsW())
            S.actionsHead:Show()
        else
            S.actionsHead:Hide()
        end
    end
    S.shown = shown
    S.headers = headers

    -- QM-148: the SUGGESTED block used to draw here (QM-130). It is retired -- the
    -- bank alt's AH panel owns the floor shortfall now -- so TRACKED RECIPES
    -- follows the table directly.

    -- QM-233: the legend under the table. It is the row's KEY, not a hover, so it
    -- is drawn on every page in the dim ink and says whose stock HAVE is.
    local legLine = S.hdrLine or 11
    if S.legend then
        S.legend:SetText(LegendText())
        S.legend:ClearAllPoints()
        S.legend:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -(y + 4))
        S.legend:SetWidth(math.max(240, TABLE_W))
        ns.PaintText(S.legend, Ink("textDim"))
        S.legend:Show()
        legLine = LineBoxOf(S.legend)
    end

    -- TRACKED RECIPES: the client tracks it, no order exists yet. One line each,
    -- with a crafts box and `+ ORDER` -- the player sets the count, never us.
    local want = {}
    if type(ns.Orders.TrackedRecipes) == "function" then
        local okT, got = pcall(ns.Orders.TrackedRecipes)
        for _, t in ipairs(okT and type(got) == "table" and got or {}) do
            if not t.hasGroup then want[#want + 1] = t end
        end
    end
    local trackedShown = {}
    if S.trackTitle and S.trackPool then
        local maxY = (page:GetHeight() or 490) - 22
        -- QM-148: TRACKED RECIPES follows the legend, which follows the table.
        local ty = y + 4 + legLine + 6
        local n = 0
        if #want > 0 and ty <= maxY then
            S.trackTitle:ClearAllPoints()
            S.trackTitle:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -ty)
            S.trackTitle:Show()
            ty = ty + 16
            for i = 1, TRACK_POOL do
                local host = S.trackPool[i]
                local t = want[i]
                if host and t and ty <= maxY then
                    BindTrack(host, t)
                    PaintTrack(host, t)
                    Place(host, page, ty)
                    host:Show()
                    trackedShown[i] = {
                        name = host.fsName:GetText(), recipeID = t.recipeID,
                        hasGroup = t.hasGroup, readable = t.readable,
                    }
                    ty = ty + TRACK_H
                    n = n + 1
                elseif host then
                    host:Hide()
                end
            end
        else
            S.trackTitle:Hide()
        end
        if n == 0 then S.trackTitle:Hide() end
    end
    S.tracked = trackedShown

    if S.empty then
        if #S.rows == 0 then
            local noReading, onlyFloors = false, false
            local orders = ns.Orders
            if type(orders) == "table" and type(orders.Deficits) == "function" then
                -- QM-180: same argument bug as Rows() -- `Deficits(now, filter)`
                -- takes NO self, so `orders` swallowed the filter and this
                -- branch measured the OPEN list: the "No open orders" sentence
                -- could never fire (it needs all > 0 and open == 0).
                local ok, all = pcall(orders.Deficits, nil, { state = "all" })
                noReading = ok and type(all) == "table" and #all > 0
                -- QM-180: the player's page drew his save's KEEP floors as
                -- `ready` orders with NEED 0 / BUY 0, so the page could never be
                -- cleared and the X looked dead. A floor is a minimum, not an
                -- order: those rows are not listed any more, and the empty line
                -- says what they are instead of pretending they were cancelled.
                onlyFloors = noReading
                if ok and type(all) == "table" then
                    for _, r in ipairs(all) do
                        if (tonumber(r.requested) or 0) > 0 then onlyFloors = false break end
                    end
                end
            end
            if onlyFloors then
                S.empty:SetText("No open orders. Those rows are KEEP floors, not orders - nothing to cancel here.")
            elseif noReading then
                S.empty:SetText("No open orders. Cancelled and filled ones stay on the list.")
            else
                S.empty:SetText("No orders. + ORDER adds one (item link or id).")
            end
            S.empty:Show()
        else
            S.empty:Hide()
        end
    end
    -- QM-081: the shared list's button counts what the model says NOW, so a
    -- cancelled order drops off it on the same draw the row does.
    UI.SyncAuctionator()
    return #S.rows
end

--- Build the page into the /fac window and return it. nil when the flag is off:
--- the tab is never created in that case (UI/Tabs.lua asks first).
function UI.BuildPage(parent, width, height, pageLevel)
    if S.frame then return S.frame end
    local orders = ns.Orders
    if type(orders) ~= "table" or not orders.On() then return nil end

    local page = CreateFrame("Frame", "FacteurOrders", parent)
    if pageLevel then page:SetFrameLevel(pageLevel) end
    page:SetSize(width or 618, height or 490)
    page:EnableMouse(true)
    S.frame = page
    S.built = S.built + 1

    local ground = Solid(page, "BACKGROUND", -7, C.bg or C.panel, 1)
    ground:SetAllPoints(page)

    local title = FS(page, "GameFontNormal", "title", "ORDERS")
    title:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -HEAD_TOP)
    ns.PaintText(title, Ink("text"))
    if type(ns.Skin) == "table" and type(ns.Skin.TitleRule) == "function" then
        ns.Skin.TitleRule(page, title)
    end
    S.title = title

    S.header = FS(page, "GameFontNormalSmall", "meta")
    -- QM-218: the status line sits UNDER the header buttons and spans the page.
    -- It used to ride the buttons' own band with a fixed 360 width, so the third
    -- button (AUCTIONATOR, 168) covered its tail -- "3 items unpriced" ran under
    -- the button and simply vanished, on every draw with a price gap. The
    -- buttons end at HEAD_TOP + 24; BAND_TOP still clears this line by more than
    -- HDR_GAP, so the column tiers keep their own spacing.
    local SUB_TOP = HEAD_TOP + 28
    S.header:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -SUB_TOP)
    S.header:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -SUB_TOP)
    -- one line, stated: LayoutHeader measures ONE line box for the band
    S.header:SetWordWrap(false)
    S.header:SetNonSpaceWrap(false)
    S.header:SetJustifyH("LEFT")
    ns.PaintText(S.header, Ink("textDim"))

    -- `+ ORDER`: the door is a button (the player does not type commands)
    local add = CreateFrame("Button", nil, page)
    add:SetSize(84, 22)
    add:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -HEAD_TOP - 2)
    add.label = FS(add, "GameFontNormalSmall", "meta", "+ ORDER")
    add.label:SetPoint("CENTER", add, "CENTER", 0, 0)
    add.label:SetJustifyH("CENTER")
    ns.PaintText(add.label, Ink("text"))
    add.ground = Solid(add, "BACKGROUND", -5, C.panelAlt or C.panel, 1)
    add.ground:SetAllPoints(add)
    if type(ns.Skin) == "table" and type(ns.Skin.ChipPress) == "function" then
        add:SetScript("OnMouseDown", function() ns.Skin.ChipPress(add) end)
    end
    add:SetScript("OnClick", function() UI.AddOpen() end)
    -- QM-123 5b: an item dropped on the closed popup's door opens it already
    -- filled (the drop is the player's; the code only reads the cursor and hands
    -- the item back).
    add:SetScript("OnReceiveDrag", function() UI.AddDropOpen() end)
    add:SetScript("OnMouseUp", function() UI.AddDropOpen() end)
    S.buttons.add = add

    -- `ORDERS · FILL`: mails everything in `ready` (the existing mail path)
    local fill = CreateFrame("Button", nil, page)
    fill:SetSize(132, 22)
    fill:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD - 92, -HEAD_TOP - 2)
    fill.label = FS(fill, "GameFontNormalSmall", "meta", "ORDERS \194\183 FILL")
    fill.label:SetPoint("CENTER", fill, "CENTER", 0, 0)
    fill.label:SetJustifyH("CENTER")
    ns.PaintText(fill.label, Ink("text"))
    fill.ground = Solid(fill, "BACKGROUND", -5, C.panelAlt or C.panel, 1)
    fill.ground:SetAllPoints(fill)
    fill:SetScript("OnClick", function()
        local ordersMod = ns.Orders
        if type(ordersMod) ~= "table" or type(ordersMod.Fill) ~= "function" then return end
        S.fills = S.fills + 1
        pcall(ordersMod.Fill)
        UI.Draw()
    end)
    S.buttons.fill = fill

    -- QM-081: the ONE list Facteur writes into Auctionator (`Facteur orders`,
    -- Logic/Auctionator.lua). QM-212: the label and the click name the LIST --
    -- a press creates/refreshes it and says so; the batch-string box is only
    -- the fallback for a table write that could not take.
    -- Auctionator absent = the label says so and the press still falls back to
    -- the batch string (QM-212); it is never a dead button and never a silent no-op.
    local auc = CreateFrame("Button", nil, page)
    auc:SetSize(168, 22)
    auc:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD - 232, -HEAD_TOP - 2)
    auc.label = FS(auc, "GameFontNormalSmall", "meta", "FACTEUR ORDERS \194\183 0 items")
    auc.label:SetPoint("CENTER", auc, "CENTER", 0, 0)
    auc.label:SetJustifyH("CENTER")
    ns.PaintText(auc.label, Ink("text"))
    auc.ground = Solid(auc, "BACKGROUND", -5, C.panelAlt or C.panel, 1)
    auc.ground:SetAllPoints(auc)
    auc:SetScript("OnEnter", function(self) UI.AuctionatorTip(self) end)
    auc:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    auc:SetScript("OnClick", function() UI.AuctionatorClick() end)
    S.buttons.auc = auc

    -- QM-149/QM-233: the column header comes from the SAME anchor table the rows
    -- read (COLUMNS): ONE label per column, at the column's own left edge, all on
    -- ONE line -- the two-tier band is gone (eight words for five columns is what
    -- made it unreadable).
    S.headLine, S.headFs = {}, {}
    for _, c in ipairs(COLUMNS) do
        local fs1 = FS(page, "GameFontNormalSmall", "meta", c.head)
        S.headFs[c.cell or c.key] = fs1
        -- one line, stated: a wrapped label is what the client draws for a box
        -- narrower than its ink (QM-229 round 2)
        fs1:SetWordWrap(false)
        fs1:SetNonSpaceWrap(false)
        ns.PaintText(fs1, Ink("textMuted"))
        if c.cell then
            S.headLine[#S.headLine + 1] = { fs = fs1, col = c.x, w = c.w, key = c.key }
        else
            -- the ACTIONS word names the row's own controls, so it is a centred box
            -- over the X; LayoutHeader anchors it to the page's right edge.
            fs1:SetJustifyH("CENTER")
            fs1:SetWidth(X_W * 2 + ACT_GAP)
            S.actionsHead = fs1
        end
    end

    -- QM-233: the verb probe -- a fontstring that is never shown, only measured,
    -- so ActGroupWidth reads the same GetStringWidth the header box does.
    S.verbProbe = FS(page, "GameFontNormalSmall", "meta", "")
    if S.verbProbe then S.verbProbe:Hide() end

    -- QM-233: the legend line. Built once, drawn under the table on every Draw.
    S.legend = FS(page, "GameFontNormalSmall", "meta")
    S.legend:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -(HEAD_TOP + 92))
    S.legend:SetWidth(560)
    S.legend:SetJustifyH("LEFT")
    ns.PaintText(S.legend, Ink("textDim"))

    S.banner = FS(page, "GameFontNormalSmall", "meta")
    S.banner:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -(HEAD_TOP + 74))
    S.banner:SetWidth(560)
    ns.PaintText(S.banner, Ink("badge"))
    S.banner:Hide()

    S.empty = FS(page, "GameFontNormal", "body")
    S.empty:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, -(HEAD_TOP + 120))
    S.empty:SetWidth(560)
    ns.PaintText(S.empty, Ink("textMuted"))

    S.pool = {}
    for i = 1, POOL do
        local row = MakeRow(page, i)
        row:Hide()
        S.pool[i] = row
    end

    -- QM-082: the recipe group bands and the TRACKED RECIPES section.
    S.groupPool = {}
    for i = 1, GROUP_POOL do
        local host = MakeGroupHeader(page, i)
        host:Hide()
        S.groupPool[i] = host
    end
    S.trackTitle = FS(page, "GameFontNormalSmall", "meta", "TRACKED RECIPES \194\183 set a craft count, then + ORDER")
    ns.PaintText(S.trackTitle, Ink("textMuted"))
    S.trackTitle:Hide()
    S.trackPool = {}
    for i = 1, TRACK_POOL do
        local host = MakeTrackRow(page, i)
        host:Hide()
        S.trackPool[i] = host
    end

    -- QM-148: the SUGGESTED block's chip, header band and row pool are not built
    -- at all. It used to draw a floor shortfall as clickable rows; the AH panel
    -- (QM-147) owns that flow now, and this page draws MANUAL orders only.

    -- QM-121: the character select's sizes are physical-px derivations, so a
    -- scale change re-paints the open select (Skin's own watcher has already
    -- refreshed the scale and the fonts when this event fires). QM-197: the
    -- window resized or scaled, so the columns re-derive against the page's live
    -- width as well.
    local toonScaleWatch = CreateFrame("Frame", nil, page)
    toonScaleWatch:RegisterEvent("UI_SCALE_CHANGED")
    toonScaleWatch:SetScript("OnEvent", function()
        UI.ToonScaleChanged()
        UI.Relayout()
    end)

    -- QM-197: a FIELD on the page, so Tabs.Resize calls this page's relayout
    -- without knowing which module built it.
    page.__qmRelayout = function(p, w, h) return UI.Relayout(p, w, h) end

    UI.BuildAdd(page)
    UI.BuildCopy(page)
    UI.Draw()
    return page
end

-- ------------------------------------------------------------- the + ORDER box
-- The item box takes an item LINK (paste from the bags) or an item ID. Names
-- cannot be resolved offline: this client has no name -> id index, so a typed
-- name is answered with what to do instead, not with a guess.
local function CoinOf(text)
    local money = ns.Prices
    if type(money) == "table" and type(money.ParseCoin) == "function" then
        local ok, copper = pcall(money.ParseCoin, text)
        if ok then return copper end
    end
    -- "12s" / "1g 20s 5c" / a bare number = SILVER (the box says "cap (s)")
    local s = tostring(text or ""):lower():match("^%s*(.-)%s*$")
    if s == "" then return nil end
    local g = tonumber(s:match("(%d+)%s*g"))
    local sil = tonumber(s:match("(%d+)%s*s"))
    local cop = tonumber(s:match("(%d+)%s*c"))
    if not g and not sil and not cop then
        local bare = tonumber(s)
        if not bare then return nil end
        return math.floor(bare * 100)
    end
    return (g or 0) * 10000 + (sil or 0) * 100 + (cop or 0)
end
UI.CoinOf = CoinOf

-- --------------------------------------------------- QM-123: the ITEM search
-- The ITEM field is a SEARCH field now. A typed name is answered by
-- ns.ItemIndex (QM-122) with a result list under the field; a pasted link or a
-- bare id still resolves at once; an item dragged in from the bags, dropped on
-- the `+ ORDER` button or shift-clicked while the field has focus is a pick with
-- no typing at all. Nothing here writes an order: a pick is `S.add.itemID` (a
-- NUMBER, never hidden text) and ADD is still the only write.
--
-- Why the pick is STATE and not the box's text: the box may hold a name, a link
-- or an id, and UI.ResolveItem must answer the same id for all three. The next
-- edit clears the pick, so a stale id can never ride along with new text.
local SEARCH_MIN_CHARS = 2     -- one character answers nothing (too many rows)
local SEARCH_VIEW_ROWS = 8     -- at most 8 rows visible; the wheel pages beyond
local SEARCH_PAGE = 48         -- what one Search call may bring back
local SEARCH_PAD = 4           -- ONE pad, a POSITION on both edges (QM-078)
local SEARCH_ICON_PX = 16      -- a row's icon, in DEVICE pixels
local FIELD_INSET = 6          -- Field's own text inset
local FIELD_GAP = 4            -- air between the pick icon and the name, in DEVICE px
local DROP_POLL = 0.1          -- the cursor poll while the popup is shown
-- QM-144: the FIELD's own pick icon -- defined with the result list below, but
-- needed by PickSet above it, so the local is declared here.
local FieldIconFit

--- Item quality -> the ink the name wears. The palette Main and Vendor state
--- (GetItemInfo's 3rd return); poor/common keep the field's own ink.
local function QualityColor(quality)
    local q = tonumber(quality)
    if q == 2 then return { 0.118, 1.000, 0.000 } end
    if q == 3 then return { 0.000, 0.439, 0.867 } end
    if q == 4 then return { 0.639, 0.208, 0.933 } end
    if q == 5 then return { 1.000, 0.502, 0.000 } end
    if q == 6 then return { 0.902, 0.800, 0.502 } end
    if q == 7 then return { 0.000, 0.800, 1.000 } end
    return nil
end

--- name, icon, quality for one id, from the client's own 18 returns.
local function ItemInfo(id)
    local name, _, quality, _, _, _, _, _, _, icon =
        ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, id)
    return (type(name) == "string" and name ~= "") and name or nil,
        (type(icon) == "string" or type(icon) == "number") and icon or nil,
        tonumber(quality)
end

--- The pick, as a number or nil.
local function PickedID()
    local pop = S.add
    if type(pop) ~= "table" then return nil end
    local id = tonumber(pop.itemID)
    if id and id > 0 then return math.floor(id) end
    return nil
end
UI.PickedID = PickedID

--- Drop the pick. The box's text is the player's business -- an edit keeps it.
local function PickClear(pop)
    pop = pop or S.add
    if type(pop) ~= "table" then return end
    pop.itemID, pop.itemName = nil, nil
    local box = type(pop.boxes) == "table" and pop.boxes.item or nil
    if type(box) ~= "table" then return end
    local icon = rawget(box, "itemIcon")
    if icon then icon:Hide() end
    box:SetTextInsets(FIELD_INSET, 6, 0, 0)
    if type(box.SyncHint) == "function" then box.SyncHint() end
end

-- --------------------------------------------------- QM-217: the Midas cap
-- The player asks for a ceiling per unit; Midas already knows a fair price for
-- the item. When a pick resolves, the cap box is FILLED with that fair price --
-- in the same coin clause the rows print (`Logic/Orders.ShortCoin`, "3s 82c"),
-- which is a format CoinOf already parses -- and the box's label names the
-- source. Two rules keep it honest:
--
--   * it fills a FREE box only (empty, or still holding exactly the string this
--     code wrote), so a ceiling the player typed is never replaced;
--   * no answer is an answer: an absent/unready MidasAPI leaves the box AND its
--     label alone, and a ready Midas with no price for the item says
--     `CAP (no Midas price)` -- never a guessed 0c. A string THIS code wrote for
--     an earlier item is cleared on that answer (it would be saved as the wrong
--     item's ceiling); a typed cap stays.
--
-- Display only: AddSubmit still parses the box through CoinOf, exactly as if it
-- had been typed, and nothing here writes the save.
local CAP_LABEL = "CAP (s/unit)"          -- the box's own unit: the shipped label
local CAP_LABEL_NONE = "CAP (no Midas price)"

--- QM-233: ShortCoin moved up to the row vocabulary (one definition; the cap box
--- and the coin cells must round the same number the same way).

--- MidasAPI, only when it says it is ready -- UI/Stock.lua's own read (the
--- API is the GLOBAL; it answers IsReady() false before PLAYER_LOGIN and every
--- getter answers nil then). nil here means "cannot ask", NOT "no price".
local function MidasReady()
    local api = rawget(_G, "MidasAPI")
    if type(api) ~= "table" then return nil end
    local ready = rawget(api, "IsReady")
    if type(ready) == "function" then
        local ok, on = pcall(ready)
        if not ok or on ~= true then return nil end
    end
    return api
end

--- Midas's FAIR price for one id, read ONCE per (popup, id): `capMarket[id]`
--- holds a number, or `false` for "asked, no price", so three keystrokes on the
--- same id cost one GetMarketInfo -- never three. The reader is the existing
--- one (UI/Stock.lua's Market: GetMarketInfo, nil for no data, no fallback).
local function CapFair(pop, id)
    id = tonumber(id)
    if not id or id <= 0 then return nil end
    local cache = rawget(pop, "capMarket")
    if type(cache) ~= "table" then cache = {}; rawset(pop, "capMarket", cache) end
    local got = cache[id]
    if got ~= nil then return got or nil end
    local stock = ns.StockUI
    local read = type(stock) == "table" and rawget(stock, "Market") or nil
    local info = type(read) == "function" and select(2, pcall(read, math.floor(id))) or nil
    local fair = type(info) == "table" and tonumber(info.fair) or nil
    if not fair or fair <= 0 then fair = nil end
    cache[id] = fair or false
    return fair
end

--- Paint the cap box's label; nil/"" is the default (the box's own unit).
local function CapLabel(pop, text)
    local lab = rawget(pop, "capLabel")
    if type(lab) ~= "table" or type(lab.SetText) ~= "function" then return end
    lab:SetText((type(text) == "string" and text ~= "") and text or CAP_LABEL)
end

--- Forget the autofill for a FRESH popup. Our own number belonged to the last
--- order and is cleared (else the next pick would find a full box and could not
--- fill); a number the PLAYER typed is theirs and stays. The per-open cache and
--- id go either way, so the next pick asks Midas again.
local function CapReset(pop)
    pop = pop or S.add
    if type(pop) ~= "table" then return end
    local auto = rawget(pop, "capAuto")
    local cap = type(pop.boxes) == "table" and pop.boxes.cap or nil
    if type(auto) == "string" and type(cap) == "table" and type(cap.GetText) == "function"
        and type(cap.SetText) == "function" and tostring(cap:GetText() or "") == auto then
        pop.__capSyncing = true
        cap:SetText("")
        pop.__capSyncing = nil
    end
    pop.capAuto, pop.capItemID, pop.capMarket = nil, nil, nil
    CapLabel(pop, CAP_LABEL)
end

--- The autofill: called once per resolved pick (PickSet is the one funnel every
--- path -- paste, bare id, row click, drop, prefill -- goes through). Returns
--- the string written, or nil (no pick / no API / the box is the player's /
--- the item is unpriced).
local function CapSync(pop)
    pop = pop or S.add
    if type(pop) ~= "table" or type(pop.boxes) ~= "table" then return nil end
    local cap = pop.boxes.cap
    if type(cap) ~= "table" or type(cap.GetText) ~= "function" then return nil end
    local id = tonumber(pop.itemID)
    if not id or id <= 0 then return nil end
    if tonumber(rawget(pop, "capItemID")) == id then return nil end   -- already answered
    if not MidasReady() then return nil end                          -- cannot ask: touch nothing
    pop.capItemID = math.floor(id)
    local fair = CapFair(pop, id)
    local held = tostring(cap:GetText() or "")
    local auto = rawget(pop, "capAuto")
    if not fair then
        -- Asked, no price. A number THIS code wrote for an earlier item is ours:
        -- clearing it (through __capSyncing, so the player-edit hook does not see
        -- a player) keeps ADD from saving item A's ceiling for item B while the
        -- label says there is none. A typed cap is the player's and stays.
        if type(auto) == "string" and held == auto then
            pop.__capSyncing = true
            cap:SetText("")
            pop.__capSyncing = nil
        end
        pop.capAuto = nil
        CapLabel(pop, CAP_LABEL_NONE)
        return nil
    end
    local text = ShortCoin(fair)
    -- FREE means EMPTY, or still holding exactly what the autofill last wrote.
    if held ~= "" and (type(auto) ~= "string" or held ~= auto) then
        CapLabel(pop, nil)              -- the player's number: the unit label, not fair
        return nil
    end
    pop.__capSyncing = true
    cap:SetText(text)
    pop.__capSyncing = nil
    pop.capAuto = text
    CapLabel(pop, "CAP (fair " .. text .. ")")
    return text
end

--- Store a pick: the id is the answer, the name and icon are what the player
--- sees. Never rewrites the text -- a paste keeps the link the player pasted,
--- a row click writes the name through PickLabel below.
local function PickSet(pop, id, name, icon)
    pop = pop or S.add
    id = tonumber(id)
    if type(pop) ~= "table" or not id or id <= 0 then return false end
    pop.itemID = math.floor(id)
    pop.itemName = (type(name) == "string" and name ~= "") and name or nil
    -- QM-217: the ONE hook every pick path reaches -- the cap answers the item.
    CapSync(pop)
    local box = type(pop.boxes) == "table" and pop.boxes.item or nil
    if type(box) ~= "table" then return true end
    local tex = rawget(box, "itemIcon")
    if tex then
        if icon ~= nil then
            tex:SetTexture(icon)
            tex:Show()
            -- QM-144: the icon is sized from the FIELD, not from the row's
            -- 16 device px -- and the name's inset comes from the SAME helper,
            -- so the two can never disagree by a scale change.
            local size, inset = FieldIconFit(box)
            tex:SetSize(size, size)
            box:SetTextInsets(inset, 6, 0, 0)
        else
            tex:Hide()
            box:SetTextInsets(FIELD_INSET, 6, 0, 0)
        end
    end
    return true
end

--- Show the pick in the box: the item's NAME (spec 2).
local function PickLabel(pop)
    pop = pop or S.add
    if type(pop) ~= "table" or not pop.itemID then return false end
    local box = type(pop.boxes) == "table" and pop.boxes.item or nil
    if type(box) ~= "table" then return false end
    pop.__syncing = true
    box:SetText(pop.itemName or tostring(pop.itemID))
    pop.__syncing = nil
    if type(box.SyncHint) == "function" then box.SyncHint() end
    return true
end

--- QM-123 5d: shift-click inserts an item LINK into whatever has focus. The
--- client's entry is ChatFrameUtil.InsertLink; ChatEdit_InsertLink does not
--- exist on this client and ActivateChat is PROTECTED (the client refuses an
--- addon's call with ADDON_ACTION_FORBIDDEN and no Lua error, so pcall cannot
--- make it safe). This is a POST-hook that only LISTENS -- nothing here switches
--- the chat frame's mode or focus. Absent API = the feature simply is not there.
local insertHooked = false
local function EnsureInsertHook()
    if insertHooked then return true end
    local util = rawget(_G, "ChatFrameUtil")
    local fn = type(util) == "table" and rawget(util, "InsertLink") or nil
    local hook = rawget(_G, "hooksecurefunc")
    if type(fn) ~= "function" or type(hook) ~= "function" then return false end
    local ok = pcall(hook, util, "InsertLink", function(text)
        local pop = S.add
        local box = type(pop) == "table" and type(pop.boxes) == "table"
            and pop.boxes.item or nil
        if type(box) ~= "table" or type(text) ~= "string" or text == "" then return end
        if type(box.HasFocus) ~= "function" or not box:HasFocus() then return end
        pop.__syncing = true
        box:SetText(text)
        pop.__syncing = nil
        UI.SearchChanged(box, true)     -- a paste: resolves at once, no list
    end)
    insertHooked = ok
    return ok
end
--- What /fac debug and the suite read: was the listening hook installed?
function UI.InsertLinkHooked() return insertHooked end

--- Open the + ORDER popup. `prefill` (optional) is { itemID = n, qty = n }: the
--- drop on the closed popup's door (AddDropOpen) fills it before it shows, so
--- there is one popup path and nothing is written until ADD
--- (UI.AddSubmit -> O.Add).
function UI.AddOpen(prefill)
    if not S.add then return false end
    local pop = S.add
    if not pop:IsShown() then
        if S.copy and S.copy:IsShown() then UI.CopyClose() end   -- both sit at the page's top right
        pop:Show()
        -- QM-121: the character select resets on EVERY open -- button mode, the
        -- playing toon selected, any open list closed. The old blank-means-me rule
        -- is gone (there is no blank), and a stale pick must not survive into the
        -- next order.
        UI.ToonReset()
        -- QM-123: the same rule for the item -- a pick from the last order is not
        -- this order's item. The TEXT stays (it is the player's), but the id is
        -- dropped, so nothing stale rides along: whatever the box holds is
        -- resolved again from scratch on the next ADD.
        PickClear(pop)
        UI.SearchClose()
        -- QM-217: a fresh popup asks Midas again, and the autofill starts from
        -- nothing (the box's TEXT is the player's; only the state is dropped).
        CapReset(pop)
    end
    -- QM-123 5c: the drop target reads the cursor ONLY while the popup is up;
    -- UI.AddClose (through the popup's OnHide) removes the poll again.
    if type(pop.SetScript) == "function" then pop:SetScript("OnUpdate", UI.DropPoll) end
    -- QM-123 5d: install the InsertLink listener once, if the client has one.
    EnsureInsertHook()
    -- the prefill is an EDIT of the fields, never a write: the player still
    -- presses ADD. QM-148: the drop on the closed popup's door (AddDropOpen) is
    -- the caller now that the suggested block is retired.
    local boxes = pop.boxes
    if type(prefill) == "table" and type(boxes) == "table" then
        if prefill.itemID and boxes.item then
            -- QM-123: a prefill is a PICK -- the box shows the item's name and
            -- ADD reads the id (not the id as text, which the search field would
            -- re-resolve on the next keystroke).
            local name, icon = ItemInfo(prefill.itemID)
            PickSet(pop, prefill.itemID, name, icon)
            PickLabel(pop)
        end
        if prefill.qty and boxes.qty then boxes.qty:SetText(tostring(prefill.qty)) end
    end
    -- QM-116: a hidden popup takes its children's shown flags with it, so the
    -- placeholders are re-synced on open -- an empty field must say what it
    -- wants the moment the box appears.
    if type(boxes) == "table" then
        for _, key in ipairs({ "toon", "item", "qty", "cap" }) do
            local box = boxes[key]
            if box and type(box.SyncHint) == "function" then box.SyncHint() end
        end
    end
    return true
end

function UI.AddClose()
    if S.add then S.add:Hide() end
end

--- Resolve the order box: the PICK first (a row, a drop, a shift-click or a
--- paste -- QM-123), then ns.ItemIndex (a name exactly ONE item carries, a
--- numeric id, an item link), then the pre-index sentence. A typed name is never
--- answered with a guess: the index's own sentence is passed through.
function UI.ResolveItem(text)
    text = tostring(text or "")
    local picked = PickedID()
    if picked then return picked end
    local index = ns.ItemIndex
    if type(index) == "table" and type(index.Resolve) == "function" then
        local ok, id, why = pcall(index.Resolve, text)
        if ok then
            if tonumber(id) then return math.floor(tonumber(id)) end
            if type(why) == "string" and why ~= "" then return nil, why end
        end
    end
    -- the pre-index path, and the soft-dependency answer when QM-122's module is
    -- absent (disabled or an older install): an id or a link still works.
    local id = tonumber(text)
    if not id then id = tonumber(text:match("item:(%d+)")) end
    if not id then return nil, "paste an item link or type the item id" end
    return math.floor(id)
end

--- Submit the box. Returns ok, what (so the suite drives the player path).
function UI.AddSubmit()
    local orders = ns.Orders
    if type(orders) ~= "table" or not orders.On() then return false, "orders off" end
    local function text(box)
        if type(box) ~= "table" or type(box.GetText) ~= "function" then return "" end
        return box:GetText() or ""
    end
    local id, why = UI.ResolveItem(text(S.add.item))
    if not id then
        ns.Print("order: " .. tostring(why))
        return false, why
    end
    local qty = tonumber(text(S.add.qty))
    -- QM-121: the TOON control carries the selection. Button mode reads
    -- S.add.toonValue (there is no blank any more); Other-character mode reads
    -- the fallback field. An empty value is refused with a sentence -- O.Add
    -- would refuse it too, but the popup names the problem at the control.
    local toon
    if S.add.other then
        toon = text(S.add.toon):match("^%s*(.-)%s*$") or ""
    else
        toon = S.add.toonValue or ""
    end
    if toon == "" then
        ns.Print("order: pick a character for the order")
        return false, "no toon"
    end
    local cap = CoinOf(text(S.add.cap))
    local ok, err = orders.Add(toon, id, qty, cap, text(S.add.note))
    if not ok then
        ns.Print("order: " .. tostring(err))
        return false, err
    end
    ns.Print(("order added: %d x %s for %s"):format(math.floor(qty), orders.Name(id), toon))
    UI.AddClose()
    UI.Draw()
    return true, id
end

-- ------------------------------------------------ QM-121: the character select
-- The popup's TOON control is a dropdown now. The button keeps the field's
-- exact rect (376x20 at 12,-28, same ground and border) so the popup does not
-- change size; a click opens the roster (Orders.Toons()) directly under it.
-- One row per toon -- name left, a you/bank tag dim at the right, the selected
-- row marked by an accent bar at its left edge -- and a last row
-- "Other character..." that swaps the button for the old text field, so an
-- order for a toon the roster has never seen is still possible. At most 8
-- rows visible; more scroll with the mouse wheel (the addon's own pooled-row
-- scroll -- the offset is state, so the wheel is testable). Padding is a
-- POSITION (QM-078): the rows sit TOON_LIST_PAD inside the list on BOTH edges.
-- The list closes on pick, on Escape (the LIST first, the popup on the next
-- press, never the window), on a click anywhere else (a full-screen catcher
-- below the list, above the popup) and when the popup hides. No frame here is
-- in UISpecialFrames: CloseSpecialWindows hides EVERY shown entry, and one ESC
-- must not close the window with its selection (0.19.5). Everything is built
-- LAZILY on first open, so a world that never opens the list gains no frames
-- and no EditBoxes at all.

local TOON_LIST_W = 376     -- the field column's width (the rect it replaces)
local TOON_VIEW_ROWS = 8    -- at most 8 rows visible; more scroll
local TOON_LIST_PAD = 4     -- ONE pad, a POSITION on both edges (QM-078)
local TOON_H = 20           -- the field height the button keeps

--- The row's height, DERIVED from its own string: Skin.TextBox's line box (the
--- outlined face's +2 rides inside it) plus 2 physical px of air -- the
--- Main.RowBox() rule, never a literal. Read again on every layout, so a
--- scale change lands on the next open / wheel / UI_SCALE_CHANGED.
local function ToonRowH(fs)
    local skin = ns.Skin
    local box = 10
    if type(skin) == "table" and type(skin.TextBox) == "function" then
        box = skin.TextBox(fs, (type(skin.PX) == "table" and skin.PX.body) or 8)
    end
    local air = 2
    if type(skin) == "table" and type(skin.PhysPx) == "function" then
        air = skin.PhysPx(1) * 2
    end
    return box + air
end

--- A roster entry's tag: you / bank / "you bank", or "" when neither.
local function ToonTagOf(entry)
    if type(entry) ~= "table" or entry.other then return "" end
    local t = ""
    if entry.me then t = "you" end
    if entry.bank then t = (t == "") and "bank" or (t .. " bank") end
    return t
end

--- The selected entry's tag, looked up in the roster snapshot taken at open.
local function ToonTagText(pop)
    local v = pop.toonValue
    if type(v) ~= "string" or v == "" then return "" end
    for _, e in ipairs(type(pop.toonRoster) == "table" and pop.toonRoster or {}) do
        if not e.other and ns.SameToon(e.name, v) then return ToonTagOf(e) end
    end
    return ""
end

--- The caret: three WHITE8X8 rows (5/3/1 PHYSICAL px wide, one px tall) -- a
--- pixel triangle no font has to cover (the shipped faces prove only the
--- middot and the em dash). Re-sized on every paint, so a scale change lands
--- on the next paint, never a stale size.
local function ToonPaintCaret(btn)
    if not rawget(btn, "caret") then
        btn.caret = {}
        for i = 1, 3 do
            local t = btn:CreateTexture(nil, "OVERLAY", nil, 7)
            t:SetTexture(WHITE8X8)
            btn.caret[i] = t
        end
    end
    local px = 1
    if type(ns.Skin) == "table" and type(ns.Skin.PhysPx) == "function" then
        px = ns.Skin.PhysPx(1)
    end
    local widths = { 5, 3, 1 }
    local top = -(TOON_H - 3 * px) / 2
    for i = 1, 3 do
        local t = btn.caret[i]
        t:SetWidth(widths[i] * px)
        t:SetHeight(px)
        t:SetPoint("TOP", btn, "TOPRIGHT", -10 * px, top - (i - 1) * px)
        t:Show()
    end
end

--- The button's paint: the selected toon's short name, its tag dim on the
--- right (re-anchored, so a scale change re-positions it too) and the caret.
local function ToonPaintButton(pop)
    local btn = rawget(pop, "toonBtn")
    if type(btn) ~= "table" then return end
    btn.fsName:SetText(pop.toonValue or "")
    btn.fsTags:SetText(ToonTagText(pop))
    local px = 1
    if type(ns.Skin) == "table" and type(ns.Skin.PhysPx) == "function" then
        px = ns.Skin.PhysPx(1)
    end
    btn.fsTags:ClearAllPoints()
    btn.fsTags:SetPoint("TOPRIGHT", btn, "TOPRIGHT", -16 * px, 0)
    ToonPaintCaret(btn)
end

--- The model: Orders.Toons() (the ONE roster) plus the Other character... row
--- that hands the old field back. Snapshot taken at open, so the order counts
--- and the tags are what the model says NOW.
local function ToonSnapshot(pop)
    local roster = {}
    local orders = ns.Orders
    if type(orders) == "table" and type(orders.Toons) == "function" then
        local ok, list = pcall(orders.Toons)
        if ok and type(list) == "table" then roster = list end
    end
    pop.toonRoster = roster
    local model = {}
    for _, e in ipairs(roster) do model[#model + 1] = e end
    model[#model + 1] = { name = "Other character...", other = true }
    return model
end

--- Lay the visible rows out. Only TOON_VIEW_ROWS buttons ever exist; the
--- offset decides which model rows they show. The height comes from the first
--- row's own string, read NOW (never a stale literal), and the list is sized
--- to the viewport: min(#model, 8) rows plus one pad on top and bottom.
local function ToonLayRows(pop)
    local list = rawget(pop, "toonList")
    if type(list) ~= "table" then return end
    local model = type(pop.toonModel) == "table" and pop.toonModel or {}
    local rows = type(pop.toonRows) == "table" and pop.toonRows or {}
    local rowH = TOON_H
    if rows[1] then rowH = ToonRowH(rows[1].fsName) end
    local off = tonumber(pop.toonOffset) or 0
    for i = 1, TOON_VIEW_ROWS do
        local row = rows[i]
        if not row then break end
        local entry = model[off + i]
        if entry then
            row:ClearAllPoints()
            row:SetHeight(rowH)
            row:SetPoint("TOPLEFT", list, "TOPLEFT", TOON_LIST_PAD,
                -TOON_LIST_PAD - (i - 1) * rowH)
            row:SetPoint("TOPRIGHT", list, "TOPRIGHT", -TOON_LIST_PAD,
                -TOON_LIST_PAD - (i - 1) * rowH)
            row.fsName:SetText(entry.name or "?")
            row.fsTags:SetText(ToonTagOf(entry))
            local selected = (not entry.other) and pop.toonValue ~= nil
                and ns.SameToon(entry.name, pop.toonValue) or false
            if selected then
                row.selBar:SetVertexColor(C.accent and C.accent[1] or 0.3,
                    C.accent and C.accent[2] or 0.65, C.accent and C.accent[3] or 1, 1)
                row.selBar:Show()
                row.__selAccent = true
            else
                row.selBar:Hide()
                row.__selAccent = nil
            end
            row:Show()
        else
            row:Hide()
        end
    end
    local visible = math.min(#model, TOON_VIEW_ROWS)
    list:SetSize(TOON_LIST_W, visible * rowH + 2 * TOON_LIST_PAD)
end

--- Build the list ONCE, on first open: the frame, the full-screen catcher
--- (below the list, above the popup), the ESC sink and the row pool.
local function ToonEnsureList(pop)
    if rawget(pop, "toonList") then return pop.toonList end
    local popLevel = (pop.GetFrameLevel and pop:GetFrameLevel() or 1)

    local list = CreateFrame("Frame", "FacteurOrderToonList", pop)
    -- ABOVE the popup: same strata, level + 20, so the popup's own fields
    -- never draw through the rows (the popover lesson, pointed the other way).
    list:SetFrameStrata("DIALOG")
    list:SetFrameLevel(popLevel + 20)
    -- directly under the TOON button, the same width, so the roster hangs off
    -- the control that opened it.
    list:SetPoint("TOPLEFT", rawget(pop, "toonBtn") or pop, "BOTTOMLEFT", 0, -2)
    list:EnableMouse(true)
    list:EnableMouseWheel(true)
    local lground = Solid(list, "BACKGROUND", -4, C.panel or C.bg, 1)
    lground:SetAllPoints(list)
    if type(ns.Skin) == "table" and type(ns.Skin.Border) == "function" then
        ns.Skin.Border(list, C.borderControl or C.border, 1)
    end

    -- the catcher: full screen, BELOW the list (level + 10), ABOVE the popup.
    -- A click anywhere else closes the list; the click itself is eaten (the
    -- next click lands normally on whatever was under it).
    local catcher = CreateFrame("Frame", "FacteurOrderToonCatcher", pop)
    catcher:SetFrameStrata("DIALOG")
    catcher:SetFrameLevel(popLevel + 10)
    catcher:EnableMouse(true)
    local uiParent = rawget(_G, "UIParent")
    if uiParent then
        catcher:SetPoint("TOPLEFT", uiParent, "TOPLEFT", 0, 0)
        catcher:SetPoint("BOTTOMRIGHT", uiParent, "BOTTOMRIGHT", 0, 0)
    end
    catcher:SetScript("OnMouseDown", function() UI.ToonListClose() end)

    -- the ESC sink: an invisible dressed EditBox INSIDE the list (Field is the
    -- one builder, so it has a face, a ground and insets). Focused while the
    -- list is open, its OnEscapePressed closes the LIST -- never the popup,
    -- never the window -- and refocuses the item field, so the NEXT Escape
    -- closes the popup through the field path the popup already has.
    local sink = Field(list, 12, 12)
    sink:SetAlpha(0)
    sink:SetPoint("BOTTOMLEFT", list, "BOTTOMLEFT", 2, 2)
    sink:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        UI.ToonListClose()
        if type(S.add) == "table" and S.add.item then S.add.item:SetFocus() end
    end)

    -- the row pool: at most TOON_VIEW_ROWS buttons; the offset picks the model
    -- rows they show (the wheel moves it, see UI.ToonScroll).
    pop.toonRows = {}
    for i = 1, TOON_VIEW_ROWS do
        local row = CreateFrame("Button", nil, list)
        row:SetPoint("TOPLEFT", list, "TOPLEFT", TOON_LIST_PAD, -TOON_LIST_PAD)
        row:SetPoint("TOPRIGHT", list, "TOPRIGHT", -TOON_LIST_PAD, -TOON_LIST_PAD)
        row:EnableMouse(true)
        row.selBar = Solid(row, "BACKGROUND", -5, C.accent or C.panelAlt, 1)
        row.selBar:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
        row.selBar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
        row.selBar:SetWidth(DevPx(2))
        row.selBar:Hide()
        row.fsName = FS(row, "GameFontNormalSmall", "body")
        row.fsName:SetPoint("LEFT", row, "LEFT", 6, 0)
        row.fsName:SetJustifyH("LEFT")
        row.fsTags = FS(row, "GameFontNormalSmall", "meta")
        row.fsTags:SetPoint("RIGHT", row, "RIGHT", -6, 0)
        row.fsTags:SetJustifyH("RIGHT")
        ns.PaintText(row.fsName, Ink("text"))
        ns.PaintText(row.fsTags, Ink("textDim"))
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(WHITE8X8)
        hl:SetAllPoints(row)
        ns.PaintTex(hl, C.hover or C.panelAlt, 0.35)
        row:SetScript("OnClick", function() UI.ToonPick(i) end)
        pop.toonRows[i] = row
    end

    list:SetScript("OnMouseWheel", function(_, delta) UI.ToonScroll(delta) end)
    list:Hide()
    catcher:Hide()
    pop.toonList = list
    pop.toonCatcher = catcher
    pop.toonSink = sink
    return list
end

--- Open the roster under the TOON button. The model is snapshotted HERE, so
--- the order counts and the tags are current; the offset restarts at the top.
function UI.ToonListOpen()
    local pop = S.add
    if type(pop) ~= "table" or pop:IsShown() ~= true then return false end
    -- QM-123: the two lists never share the popup (the search list closes it in
    -- the other direction, in SearchOpen).
    if UI.SearchIsOpen() then UI.SearchClose() end
    ToonEnsureList(pop)
    pop.toonModel = ToonSnapshot(pop)
    pop.toonOffset = 0
    ToonLayRows(pop)
    pop.toonList:Show()
    pop.toonCatcher:Show()
    if rawget(pop, "toonSink") then pop.toonSink:SetFocus() end
    return true
end

function UI.ToonListClose()
    local pop = S.add
    if type(pop) ~= "table" then return end
    if rawget(pop, "toonSink") then pop.toonSink:ClearFocus() end
    if rawget(pop, "toonList") then pop.toonList:Hide() end
    if rawget(pop, "toonCatcher") then pop.toonCatcher:Hide() end
end

function UI.ToonListToggle()
    if UI.ToonListIsOpen() then return UI.ToonListClose() end
    return UI.ToonListOpen()
end

function UI.ToonListIsOpen()
    local pop = S.add
    return type(pop) == "table" and rawget(pop, "toonList") ~= nil
        and pop.toonList:IsShown() == true
end

--- One roster row was clicked (the PLAYER path: the button's OnClick). Slot i
--- resolves through the offset, so a scrolled row picks what its label says.
function UI.ToonPick(i)
    local pop = S.add
    if type(pop) ~= "table" then return end
    local model = type(pop.toonModel) == "table" and pop.toonModel or {}
    local entry = model[(tonumber(pop.toonOffset) or 0) + (tonumber(i) or 0)]
    if type(entry) ~= "table" then return end
    if entry.other then
        -- the OLD field comes back, focused: an order for a toon the roster
        -- has never seen is still possible.
        pop.other = true
        if rawget(pop, "toonBtn") then pop.toonBtn:Hide() end
        if type(pop.boxes) == "table" and pop.boxes.toon then
            pop.boxes.toon:Show()
            pop.boxes.toon:SetFocus()
        end
    else
        pop.other = false
        pop.toonValue = entry.name
        ToonPaintButton(pop)
    end
    UI.ToonListClose()
end

--- The wheel: one row per notch, clamped to the model. A no-op while the list
--- is closed, so a stray wheel never opens anything.
function UI.ToonScroll(delta)
    local pop = S.add
    if type(pop) ~= "table" or not UI.ToonListIsOpen() then return end
    local model = type(pop.toonModel) == "table" and pop.toonModel or {}
    local maxOff = #model - TOON_VIEW_ROWS
    if maxOff < 0 then maxOff = 0 end
    local off = (tonumber(pop.toonOffset) or 0) - (tonumber(delta) or 0)
    if off < 0 then off = 0 end
    if off > maxOff then off = maxOff end
    pop.toonOffset = off
    ToonLayRows(pop)
end

--- Reset the select: button mode, the playing toon selected, the fallback
--- field cleared and hidden, any open list closed. Runs on every AddOpen.
function UI.ToonReset()
    local pop = S.add
    if type(pop) ~= "table" then return end
    UI.ToonListClose()
    pop.other = false
    pop.toonValue = ""
    if rawget(pop, "toonBtn") then
        pop.toonBtn:Show()
        if type(pop.boxes) == "table" and pop.boxes.toon then
            pop.boxes.toon:SetText("")
            pop.boxes.toon:Hide()
        end
    end
    local roster = ToonSnapshot(pop)
    local meName = ""
    for _, e in ipairs(roster) do
        if e.me then meName = e.name break end
    end
    if meName == "" and roster[1] then meName = roster[1].name end
    pop.toonValue = meName
    ToonPaintButton(pop)
end

--- A scale change re-derives every physical-px size here: the button's paint
--- (tags, caret) and, if the list is open, its row heights and its size.
function UI.ToonScaleChanged()
    local pop = S.add
    if type(pop) ~= "table" or pop:IsShown() ~= true then return end
    ToonPaintButton(pop)
    if UI.ToonListIsOpen() then
        pop.toonOffset = 0
        ToonLayRows(pop)
    end
end

-- ------------------------------------------------- QM-123: the result list
-- The list hangs off the ITEM field, covers the QTY/CAP row while it is open,
-- and is built LAZILY on the first search (a world that never types gains no
-- frames). It follows the QM-121 TOON roster's shape: its own strata above the
-- popup, a full-screen catcher under it, an invisible ESC sink, a row pool, and
-- no entry in UISpecialFrames (one ESC must never close the window). The two
-- lists are mutually exclusive: opening one closes the other.
--
-- Repaint is driven by ns.ItemIndex.OnReady, so a name that lands in the cold
-- cache fills its row without a keystroke.

local SearchEnsureList, SearchRepaint, SearchClose, SearchOpen

--- A row's icon, in UI units (the physical-pixel rule: 16 DEVICE px).
local function SearchIconPx()
    local skin = ns.Skin
    if type(skin) == "table" and type(skin.PhysPx) == "function" then
        return skin.PhysPx(SEARCH_ICON_PX)
    end
    return SEARCH_ICON_PX
end

--- QM-144: the FIELD's own pick icon, in UI units, and the name's left inset.
--- The field is a TEXT-height box (20 UI units, whatever the scale), so the row
--- rule (16 DEVICE px = 25 UI units at 0.64) is bigger than the box and the icon
--- crossed both borders. Derive it from the BOX: the interior (height less the
--- one-physical-px border a side) less ONE physical pixel of air above and below
--- (2 total), CAPPED at SearchIconPx() so a tall field still keeps the row's own
--- icon. The inset clears the icon by FIELD_GAP device px; one helper, so the
--- icon's size and the name's inset can never disagree. Read off `GetHeight`, so
--- a restyled field and the live scale both land on the next pick.
FieldIconFit = function(box)
    local skin = ns.Skin
    local phys = (type(skin) == "table" and type(skin.PhysPx) == "function") and skin.PhysPx or nil
    local border = phys and phys(1) or 1       -- Skin.Border's hairline, in UI units
    local air = phys and phys(2) or 2          -- ONE physical px a side
    local gap = phys and phys(FIELD_GAP) or FIELD_GAP
    local h = 20
    if type(box) == "table" and type(box.GetHeight) == "function" then
        h = box:GetHeight() or 20
    end
    if h < 1 then h = 20 end         -- an unlaid-out box: the Field builder's own height
    local size = h - 2 * border - air
    local cap = SearchIconPx()
    if size > cap then size = cap end
    if size < 1 then size = 1 end
    return size, FIELD_INSET + size + gap
end

--- Fit one string into `width` by MEASURING it (the client answers
--- GetStringWidth), never by counting characters: an overrun wraps, and a
--- wrapped row is a row whose second line is clipped.
local function FitText(fs, text, width)
    if type(fs) ~= "table" or type(text) ~= "string" then return text end
    fs:SetText(text)
    if type(width) ~= "number" or width <= 0 or type(fs.GetStringWidth) ~= "function" then
        return text
    end
    if (fs:GetStringWidth() or 0) <= width then return text end
    for i = #text - 1, 1, -1 do
        local cut = text:sub(1, i) .. "..."
        fs:SetText(cut)
        if (fs:GetStringWidth() or 0) <= width then return cut end
    end
    fs:SetText("...")
    return "..."
end

--- The dim tags on a row's right: units held, then which pools know the item.
local function SearchTags(hit)
    local parts = {}
    local held = tonumber(hit.held)
    if held and held > 0 then parts[#parts + 1] = ("held %d"):format(held) end
    local src = type(hit.sources) == "table" and hit.sources or {}
    for _, key in ipairs({ "recipe", "order", "ah" }) do
        for _, s in ipairs(src) do
            if s == key then
                parts[#parts + 1] = (key == "ah") and "AH" or key
                break
            end
        end
    end
    return table.concat(parts, " \194\183 ")
end

--- Build the list ONCE, on the first search: the frame, the catcher (below it,
--- above the popup), the ESC sink and the row pool.
SearchEnsureList = function(pop)
    if rawget(pop, "searchList") then return pop.searchList end
    local popLevel = (pop.GetFrameLevel and pop:GetFrameLevel() or 1)
    local field = type(pop.boxes) == "table" and pop.boxes.item or nil
    local fieldW = 376
    if type(field) == "table" and field.GetWidth and field:GetWidth() then
        fieldW = field:GetWidth()
    end

    local list = CreateFrame("Frame", "FacteurOrderSearchList", pop)
    -- ABOVE the popup: the TOON list's rule (same strata, level + 20), so the
    -- QTY/CAP row under it never draws through a result row.
    list:SetFrameStrata("DIALOG")
    list:SetFrameLevel(popLevel + 20)
    if type(field) == "table" then
        list:SetPoint("TOPLEFT", field, "BOTTOMLEFT", 0, -2)
    else
        list:SetPoint("TOPLEFT", pop, "TOPLEFT", 12, -92)
    end
    list:SetSize(fieldW, 20)
    list:EnableMouse(true)
    list:EnableMouseWheel(true)
    local ground = Solid(list, "BACKGROUND", -4, C.panel or C.bg, 1)
    ground:SetAllPoints(list)
    if type(ns.Skin) == "table" and type(ns.Skin.Border) == "function" then
        ns.Skin.Border(list, C.borderControl or C.border, 1)
    end

    -- the catcher: a click anywhere else closes the list (below the list, above
    -- the popup, so the click itself is eaten and the next one lands normally)
    local catcher = CreateFrame("Frame", "FacteurOrderSearchCatcher", pop)
    catcher:SetFrameStrata("DIALOG")
    catcher:SetFrameLevel(popLevel + 10)
    catcher:EnableMouse(true)
    local uiParent = rawget(_G, "UIParent")
    if uiParent then
        catcher:SetPoint("TOPLEFT", uiParent, "TOPLEFT", 0, 0)
        catcher:SetPoint("BOTTOMRIGHT", uiParent, "BOTTOMRIGHT", 0, 0)
    end
    catcher:SetScript("OnMouseDown", function() SearchClose() end)

    -- the ESC sink: a dressed EditBox (Field is the one builder) inside the
    -- list, focused while the list is open. Its Escape closes the LIST and hands
    -- focus back to the item field, where the NEXT Escape closes the popup.
    local sink = Field(list, 12, 12)
    sink:SetAlpha(0)
    sink:SetPoint("BOTTOMLEFT", list, "BOTTOMLEFT", 2, 2)
    sink:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        SearchClose()
        if type(pop.boxes) == "table" and pop.boxes.item then pop.boxes.item:SetFocus() end
    end)

    pop.searchRows = {}
    local iconPx = SearchIconPx()
    for i = 1, SEARCH_VIEW_ROWS do
        local row = CreateFrame("Button", nil, list)
        row:SetPoint("TOPLEFT", list, "TOPLEFT", SEARCH_PAD, -SEARCH_PAD)
        row:SetPoint("TOPRIGHT", list, "TOPRIGHT", -SEARCH_PAD, -SEARCH_PAD)
        row:EnableMouse(true)
        row.selBar = Solid(row, "BACKGROUND", -5, C.accent or C.panelAlt, 1)
        row.selBar:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
        row.selBar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
        row.selBar:SetWidth(DevPx(2))
        row.selBar:Hide()
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(iconPx, iconPx)
        row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)
        row.icon:Hide()
        row.fsName = FS(row, "GameFontNormalSmall", "body")
        row.fsName:SetPoint("LEFT", row, "LEFT", 4 + iconPx + 4, 0)
        row.fsName:SetJustifyH("LEFT")
        row.fsTags = FS(row, "GameFontNormalSmall", "meta")
        row.fsTags:SetPoint("RIGHT", row, "RIGHT", -6, 0)
        row.fsTags:SetJustifyH("RIGHT")
        ns.PaintText(row.fsName, Ink("text"))
        ns.PaintText(row.fsTags, Ink("textDim"))
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetTexture(WHITE8X8)
        hl:SetAllPoints(row)
        ns.PaintTex(hl, C.hover or C.panelAlt, 0.35)
        row:SetScript("OnClick", function() UI.SearchPick(i) end)
        pop.searchRows[i] = row
    end

    list:SetScript("OnMouseWheel", function(_, delta) UI.SearchScroll(delta) end)
    list:Hide()
    catcher:Hide()
    pop.searchList, pop.searchCatcher, pop.searchSink = list, catcher, sink

    -- QM-122's report hook: a name that lands repaints an OPEN list, so a cold
    -- cache fills in without retyping. Registered once, with the frame.
    local index = ns.ItemIndex
    if type(index) == "table" and type(index.OnReady) == "function" then
        pcall(index.OnReady, function() if UI.SearchIsOpen() then SearchRepaint() end end)
    end
    return list
end

--- Paint the page the list is showing. `pop.searchHits` is the page the row
--- clicks read, so a scrolled row always picks what its label says.
SearchRepaint = function()
    local pop = S.add
    if type(pop) ~= "table" then return end
    local list = rawget(pop, "searchList")
    if type(list) ~= "table" then return end
    local query = tostring(pop.searchQuery or "")
    local hits, pending, known, ahPool = {}, 0, 0, 0
    local index = ns.ItemIndex
    if type(index) == "table" then
        if type(index.Search) == "function" then
            local ok, got = pcall(index.Search, query, SEARCH_PAGE)
            if ok and type(got) == "table" then hits = got end
        end
        if type(index.Status) == "function" then
            local ok, st = pcall(index.Status)
            if ok and type(st) == "table" then
                pending = tonumber(st.pending) or 0
                known = tonumber(st.known) or 0
                ahPool = tonumber(type(st.pools) == "table" and st.pools.ah) or 0
            end
        end
    end
    pop.searchHits = hits
    local rows = type(pop.searchRows) == "table" and pop.searchRows or {}
    if not rows[1] then return end
    local rowH = ToonRowH(rows[1].fsName)
    local off = tonumber(pop.searchOffset) or 0
    local maxOff = #hits - SEARCH_VIEW_ROWS
    if maxOff < 0 then maxOff = 0 end
    if off > maxOff then off = maxOff end
    if off < 0 then off = 0 end
    pop.searchOffset = off

    local shown = math.min(#hits, SEARCH_VIEW_ROWS)
    local emptyText
    if #hits == 0 then
        -- the empty state is a SENTENCE, not a result row: not clickable, and
        -- it says whether the index is still filling or the query is wrong.
        -- QM-161: the honest limit -- a name Facteur has never seen cannot be
        -- found, and the sentence quotes HOW MANY names the index does know, so
        -- "not in my index" never reads as "not in the game".
        -- QM-231: the pass is TERMINAL (pending hits 0 and stays there), so this
        -- row can no longer say "indexing names..." forever; it names the AH pool
        -- too, because the auction house's items are the half a player expects to
        -- be searchable, and an empty pool is the one case he can fix himself.
        if pending > 0 then
            emptyText = ("indexing names... %d left"):format(pending)
        elseif ahPool > 0 then
            emptyText = ("no match for \"%s\" in %d known names \194\183 AH: %d items scanned by Auctionator")
                :format(query, known, ahPool)
        else
            emptyText = ("no match for \"%s\" in %d known names \194\183 no Auctionator AH data: run a scan")
                :format(query, known)
        end
        shown = 1
    end

    local iconPx = SearchIconPx()
    local listW = list:GetWidth() or 376
    local nameX = 4 + iconPx + 4
    for i = 1, SEARCH_VIEW_ROWS do
        local row = rows[i]
        if not row then break end
        if i <= shown then
            row:ClearAllPoints()
            row:SetHeight(rowH)
            row:SetPoint("TOPLEFT", list, "TOPLEFT", SEARCH_PAD, -SEARCH_PAD - (i - 1) * rowH)
            row:SetPoint("TOPRIGHT", list, "TOPRIGHT", -SEARCH_PAD, -SEARCH_PAD - (i - 1) * rowH)
            local hit = (#hits > 0) and hits[off + i] or nil
            if hit then
                row.__empty = nil
                row:EnableMouse(true)
                local col = QualityColor(hit.quality)
                ns.PaintText(row.fsName, col or Ink("text"))
                row.icon:SetSize(iconPx, iconPx)
                if hit.icon ~= nil then
                    row.icon:SetTexture(hit.icon)
                    row.icon:Show()
                else
                    row.icon:Hide()
                end
                local tags = SearchTags(hit)
                row.fsTags:SetText(tags)
                local tagsW = 0
                if tags ~= "" then tagsW = (row.fsTags:GetStringWidth() or 0) + 8 end
                local nameW = listW - 2 * SEARCH_PAD - nameX - 6 - tagsW
                FitText(row.fsName, tostring(hit.name or "?"), nameW)
                row.fsName:SetWidth(nameW)
                if tonumber(pop.searchIndex) == off + i then
                    row.selBar:Show()
                    row.__selAccent = true
                else
                    row.selBar:Hide()
                    row.__selAccent = nil
                end
            else
                row.__empty = true
                row:EnableMouse(false)
                row.icon:Hide()
                row.fsTags:SetText("")
                row.selBar:Hide()
                row.__selAccent = nil
                ns.PaintText(row.fsName, Ink("textDim"))
                row.fsName:SetWidth(listW - 2 * SEARCH_PAD - 6)
                row.fsName:SetText(emptyText or "")
            end
            row:Show()
        else
            row:Hide()
        end
    end
    list:SetSize(listW, shown * rowH + 2 * SEARCH_PAD)
end

SearchClose = function()
    local pop = S.add
    if type(pop) ~= "table" then return end
    if rawget(pop, "searchSink") then pop.searchSink:ClearFocus() end
    if rawget(pop, "searchList") then pop.searchList:Hide() end
    if rawget(pop, "searchCatcher") then pop.searchCatcher:Hide() end
    pop.searchIndex = nil
end
UI.SearchClose = SearchClose

SearchOpen = function(query)
    local pop = S.add
    if type(pop) ~= "table" or pop:IsShown() ~= true then return false end
    if UI.ToonListIsOpen() then UI.ToonListClose() end     -- one list at a time
    SearchEnsureList(pop)
    pop.searchQuery = query
    pop.searchIndex = nil
    pop.searchOffset = 0
    SearchRepaint()
    pop.searchList:Show()
    pop.searchCatcher:Show()
    return true
end
UI.SearchOpen = SearchOpen

function UI.SearchIsOpen()
    local pop = S.add
    return type(pop) == "table" and rawget(pop, "searchList") ~= nil
        and pop.searchList:IsShown() == true
end

--- One row was clicked (the PLAYER path: the button's OnClick). Slot i resolves
--- through the page offset, so a scrolled row picks what its label says.
function UI.SearchPick(i)
    local pop = S.add
    if type(pop) ~= "table" then return false end
    local hits = type(pop.searchHits) == "table" and pop.searchHits or {}
    local hit = hits[(tonumber(pop.searchOffset) or 0) + (tonumber(i) or 0)]
    if type(hit) ~= "table" or not tonumber(hit.itemID) then return false end
    PickSet(pop, hit.itemID, hit.name, hit.icon)
    PickLabel(pop)
    SearchClose()
    if type(pop.boxes) == "table" and pop.boxes.qty then pop.boxes.qty:SetFocus() end
    return true
end

--- The wheel: one row per notch, clamped to the page.
function UI.SearchScroll(delta)
    local pop = S.add
    if type(pop) ~= "table" or not UI.SearchIsOpen() then return end
    local hits = type(pop.searchHits) == "table" and pop.searchHits or {}
    local maxOff = #hits - SEARCH_VIEW_ROWS
    if maxOff < 0 then maxOff = 0 end
    local off = (tonumber(pop.searchOffset) or 0) - (tonumber(delta) or 0)
    if off < 0 then off = 0 end
    if off > maxOff then off = maxOff end
    pop.searchOffset = off
    SearchRepaint()
end

--- Up/Down while the field has focus: move the highlight, page it into view.
function UI.SearchArrow(box, key)
    local pop = S.add
    if type(pop) ~= "table" or not UI.SearchIsOpen() then return false end
    local hits = type(pop.searchHits) == "table" and pop.searchHits or {}
    local n = #hits
    if n == 0 then return false end
    local off = tonumber(pop.searchOffset) or 0
    local cur = tonumber(pop.searchIndex)
    if key == "UP" then
        cur = (cur or (off + 1)) - 1
        if cur < 1 then cur = 1 end
    else
        cur = (cur or off) + 1
        if cur > n then cur = n end
    end
    pop.searchIndex = cur
    if cur < off + 1 then pop.searchOffset = cur - 1 end
    if cur > off + SEARCH_VIEW_ROWS then pop.searchOffset = cur - SEARCH_VIEW_ROWS end
    if pop.searchOffset < 0 then pop.searchOffset = 0 end
    SearchRepaint()
    return true
end

--- Enter in the item field. Highlighted row first; with NO highlight the text
--- is resolved (a unique name, an id, a link) and an ambiguous one prints the
--- index's own sentence -- never a guess. With the list closed: ADD, as before.
function UI.SearchEnter(box)
    local pop = S.add
    if type(pop) ~= "table" then return false end
    if UI.SearchIsOpen() then
        local idx = tonumber(pop.searchIndex)
        if idx then
            return UI.SearchPick(idx - (tonumber(pop.searchOffset) or 0))
        end
        local id, why = UI.ResolveItem(tostring(box and box.GetText and box:GetText() or ""))
        if id then
            local name, icon = ItemInfo(id)
            PickSet(pop, id, name, icon)
            PickLabel(pop)
            SearchClose()
            if type(pop.boxes) == "table" and pop.boxes.qty then pop.boxes.qty:SetFocus() end
            return true
        end
        ns.Print("order: " .. tostring(why))
        return false
    end
    if box and type(box.ClearFocus) == "function" then box:ClearFocus() end
    return UI.AddSubmit()
end

--- Escape in the item field: the LIST first, the popup on the next press --
--- never the window. Returns which one it closed, so the suite can say so.
function UI.SearchEscape(box)
    if UI.SearchIsOpen() then
        SearchClose()
        if box and type(box.SetFocus) == "function" then box:SetFocus() end
        return "list"
    end
    if box and type(box.ClearFocus) == "function" then box:ClearFocus() end
    UI.AddClose()
    return "popup"
end

--- Every text change of the item field. A user edit clears the pick; a pasted
--- link or a bare id resolves at once (no list); 2+ characters open the list.
function UI.SearchChanged(box, userInput)
    local pop = S.add
    if type(pop) ~= "table" or type(box) ~= "table" then return end
    if rawget(pop, "__syncing") then return end
    if userInput == false then return end        -- SetText, never the player
    if pop.itemID then PickClear(pop) end
    local text = tostring(box:GetText() or ""):match("^%s*(.-)%s*$") or ""
    local pasted = tonumber(text) or text:match("item:(%d+)")
    if pasted then
        local id = math.floor(tonumber(pasted))
        local name, icon = ItemInfo(id)
        PickSet(pop, id, name, icon)
        SearchClose()
        return
    end
    if #text < SEARCH_MIN_CHARS then
        SearchClose()
        return
    end
    SearchOpen(text)
end

--- Read the cursor and pick the item it holds. `ns.Main` is QM-018's door (this
--- file loads BEFORE UI/Main.lua, so it is read at call time): CursorItemID is
--- GetCursorInfo (type, itemID, link) with the C_Cursor fallback, and
--- ReleaseCursor is ClearCursor -- the item goes back to its own slot. The
--- cursor is ALWAYS released, whatever it held: an item must never be stuck.
function UI.ItemDrop()
    local pop = S.add
    local main = ns.Main
    local id, kind
    if type(main) == "table" and type(main.CursorItemID) == "function" then
        local ok, got, what = pcall(main.CursorItemID)
        if ok then id, kind = tonumber(got), what end
    end
    if id then
        if type(pop) == "table" then
            local name, icon = ItemInfo(id)
            PickSet(pop, id, name, icon)
            PickLabel(pop)
            SearchClose()
            if type(pop.boxes) == "table" and pop.boxes.qty then pop.boxes.qty:SetFocus() end
        end
    elseif kind ~= nil and kind ~= "none" and kind ~= "?" then
        ns.Print("drop an item from your bags")
    end
    if type(main) == "table" and type(main.ReleaseCursor) == "function" then
        pcall(main.ReleaseCursor)
    end
    return id ~= nil
end

--- A drop on the page-level `+ ORDER` button while the popup is CLOSED: open it
--- already filled, focus on QTY. Same rules as the field's drop.
function UI.AddDropOpen()
    local main = ns.Main
    local id, kind
    if type(main) == "table" and type(main.CursorItemID) == "function" then
        local ok, got, what = pcall(main.CursorItemID)
        if ok then id, kind = tonumber(got), what end
    end
    if id then
        UI.AddOpen({ itemID = id })
        local boxes = type(S.add) == "table" and S.add.boxes or nil
        if type(boxes) == "table" and boxes.qty then boxes.qty:SetFocus() end
    elseif kind ~= nil and kind ~= "none" and kind ~= "?" then
        ns.Print("drop an item from your bags")
    end
    if type(main) == "table" and type(main.ReleaseCursor) == "function" then
        pcall(main.ReleaseCursor)
    end
    return id ~= nil
end

--- QM-123 5c: while the popup is shown, a cursor that holds an item paints the
--- item field as the drop target (Skin.DropTarget: one accent outline, one faint
--- wash -- the QM-018 job). Throttled, and removed with the popup.
function UI.DropPoll(pop, elapsed)
    pop = pop or S.add
    if type(pop) ~= "table" then return end
    if pop:IsShown() ~= true then return end
    pop.__pollAcc = (tonumber(pop.__pollAcc) or 0) + (tonumber(elapsed) or 0)
    if pop.__pollAcc < DROP_POLL then return end
    pop.__pollAcc = 0
    local main = ns.Main
    local id
    if type(main) == "table" and type(main.CursorItemID) == "function" then
        local ok, got = pcall(main.CursorItemID)
        if ok then id = tonumber(got) end
    end
    local on = id ~= nil
    if pop.__dropOn == on then return end
    pop.__dropOn = on
    local box = type(pop.boxes) == "table" and pop.boxes.item or nil
    if type(box) == "table" and type(ns.Skin) == "table"
        and type(ns.Skin.DropTarget) == "function" then
        pcall(ns.Skin.DropTarget, box, on)
    end
end

--- Cancel path: the popup hid, so nothing polls and the target is restored.
function UI.DropPollStop(pop)
    pop = pop or S.add
    if type(pop) ~= "table" then return end
    if type(pop.SetScript) == "function" then pop:SetScript("OnUpdate", nil) end
    pop.__pollAcc = nil
    if pop.__dropOn then
        pop.__dropOn = nil
        local box = type(pop.boxes) == "table" and pop.boxes.item or nil
        if type(box) == "table" and type(ns.Skin) == "table"
            and type(ns.Skin.DropTarget) == "function" then
            pcall(ns.Skin.DropTarget, box, false)
        end
    end
end

-- --------------------------------------------------------- QM-082: the boxes
--- "4" / "4 crafts" / "4 items" -> count, mode ("crafts" | "items").
--- nil + the sentence the player sees. A zero-craft order is refused HERE, with
--- a message, and nothing is stored (acceptance 8): a zero-craft order is a
--- cancelled order, not a quiet no-op.
function UI.CraftsEntry(text)
    local s = tostring(text or ""):lower():match("^%s*(.-)%s*$")
    if s == "" then return nil, nil, "type a craft count" end
    local digits, rest = s:match("^(%d+)%s*(.-)$")
    if not digits then return nil, nil, "type a craft count (4, or 4 items)" end
    local mode = "crafts"
    if rest ~= "" then
        local first = rest:sub(1, 1)
        if first == "i" then
            mode = "items"
        elseif first ~= "c" then
            return nil, nil, "type a craft count (4, or 4 items)"
        end
    end
    local n = math.floor(tonumber(digits) or 0)
    if n <= 0 then return nil, mode, "a zero-craft order is a cancelled order" end
    return n, mode
end

--- The ONE path both crafts boxes take (a group's APPLY, a tracked line's
--- `+ ORDER`). A group that exists is re-derived; no group means the count is
--- the confirmation the tracked recipe was waiting for.
function UI.SubmitCrafts(recipeID, text, toon)
    local orders = ns.Orders
    if type(orders) ~= "table" or not orders.On() then return false, "orders off" end
    local count, mode, why = UI.CraftsEntry(text)
    if not count then
        ns.Print("order: " .. tostring(why))
        return false, why
    end
    toon = (type(toon) == "string" and toon ~= "") and toon
        or (ns.PlayerName and ns.PlayerName()) or ""
    local group
    if type(orders.RecipeGroups) == "function" then
        local ok, groups = pcall(orders.RecipeGroups, { toon = toon })
        for _, g in ipairs(ok and type(groups) == "table" and groups or {}) do
            if g.recipeID == tonumber(recipeID) then group = g end
        end
    end
    local ok, err
    if mode == "items" then
        ok, err = orders.AddRecipeItems(toon, recipeID, count)
    elseif group and type(orders.Crafts) == "function" then
        ok, err = orders.Crafts(toon, recipeID, count)
    else
        ok, err = orders.AddRecipe(toon, recipeID, count)
    end
    if not ok then
        ns.Print("order: " .. tostring(err))
        return false, err
    end
    local name = group and group.name
    if not name then
        local recipes = ns.Recipes
        local sch
        if type(recipes) == "table" and type(recipes.Schematic) == "function" then
            sch = recipes.Schematic(recipeID)
        end
        name = (sch and sch.name) or ("recipe " .. tostring(recipeID))
    end
    if mode == "items" then
        ns.Print(("order: %d x %s for %s"):format(count, name, toon))
    else
        ns.Print(("order: %s x%d crafts for %s"):format(name, count, toon))
    end
    UI.Draw()
    return true, count
end

function UI.BuildAdd(page)
    local pop = CreateFrame("Frame", "FacteurOrderAdd", page)
    -- QM-120: the popup is a POPOVER. Without a strata/level of its own it sits
    -- on the page's own frame level, so every row, SEND button and price in the
    -- table drew straight through it (0.29.0's screenshot). DIALOG puts it over
    -- the window; +40 over the page clears the rows and the header chips.
    pop:SetFrameStrata("DIALOG")
    pop:SetFrameLevel((page.GetFrameLevel and page:GetFrameLevel() or 1) + 40)
    pop:SetSize(400, 214)
    pop:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -HEAD_TOP - 30)
    pop:EnableMouse(true)
    pop:Hide()
    -- QM-121: when the popup goes, the roster list goes with it (pick, Escape
    -- and the catcher each close it earlier; this is the backstop).
    pop:SetScript("OnHide", function()
        UI.ToonListClose()
        -- QM-123: the result list and the cursor poll go with the popup
        -- (UI.DropPollStop also restores the field's own border).
        UI.SearchClose()
        UI.DropPollStop(pop)
    end)
    -- QM-123 5a: an item let go anywhere on the popup is a pick. OnReceiveDrag is
    -- 16001's own drop script; OnMouseUp covers the click the client sometimes
    -- delivers instead. Both go through ONE handler (an empty cursor is a no-op).
    pop:SetScript("OnReceiveDrag", function() UI.ItemDrop() end)
    pop:SetScript("OnMouseUp", function() UI.ItemDrop() end)
    local ground = Solid(pop, "BACKGROUND", -4, C.panel or C.bg, 1)
    ground:SetAllPoints(pop)
    if type(ns.Skin) == "table" and type(ns.Skin.Border) == "function" then
        ns.Skin.Border(pop, C.borderControl or C.border, 1)
    end

    local fields = {
        -- QM-123: the ITEM field is a SEARCH field. The label keeps its old text
        -- (a relabel is a layout change nobody asked for); the placeholder says
        -- what the box takes now.
        { key = "item", label = "ITEM LINK / ID", y = -56, by = -72, w = 376,
          hint = "type a name, paste a link, or drop an item here" },
        { key = "qty", label = "QTY", y = -102, by = -118, w = 90 },
        { key = "cap", label = CAP_LABEL, y = -102, by = -118, w = 150, x = 114,
          hint = "blank = no cap" },
    }
    pop.boxes = {}
    pop.labels = {}
    for _, f in ipairs(fields) do
        local lab = FS(pop, "GameFontNormalSmall", "meta", f.label)
        lab:SetPoint("TOPLEFT", pop, "TOPLEFT", (f.x or 12), f.y)
        ns.PaintText(lab, Ink("textMuted"))
        pop.labels[f.key] = lab
        -- QM-116: a REAL field (face, insets, ground, border) -- not a bare
        -- EditBox, which drew no text, no caret and nothing to click.
        local box = Field(pop, f.w, 20, f.hint)
        box:SetPoint("TOPLEFT", pop, "TOPLEFT", (f.x or 12), f.by)
        box:SetText("")
        -- QM-116: Enter submits from any field (a pasted link plus Enter is the
        -- natural gesture); Escape closes the POPUP, never the window.
        box:SetScript("OnEnterPressed", function(self)
            self:ClearFocus()
            UI.AddSubmit()
        end)
        box:SetScript("OnEscapePressed", function(self)
            self:ClearFocus()
            UI.AddClose()
        end)
        pop.boxes[f.key] = box
    end
    -- QM-217: the cap box's label is the autofill's other half (it names WHERE
    -- the number came from), so it is kept, not rebuilt.
    pop.capLabel = pop.labels.cap
    -- QM-217: the cap box answers the player's own edit by KEEPING it -- any text
    -- change not made by the autofill (`__capSyncing`) drops `capAuto`, so a
    -- later item can only refill a box this feature still owns.
    local capBox = pop.boxes.cap
    local capChanged = capBox:GetScript("OnTextChanged")
    capBox:SetScript("OnTextChanged", function(self, userInput)
        if type(capChanged) == "function" then capChanged(self, userInput) end
        if rawget(pop, "__capSyncing") then return end
        pop.capAuto = nil
        -- a number the player typed is not the fair price: the label stops
        -- naming a source for it (and the next pick may not replace it).
        CapLabel(pop, nil)
    end)

    -- QM-123: the ITEM field answers keys, a drop and a shift-click. Its icon
    -- (the left inset) is what a pick shows; the pick itself is state
    -- (S.add.itemID), never the text.
    local itemBox = pop.boxes.item
    local itemIcon = itemBox:CreateTexture(nil, "ARTWORK")
    -- QM-144: sized from the FIELD (FieldIconFit), never from the row's 16
    -- device px -- at the player's 0.64 that is 25 UI units in a 20-unit box.
    local iconSize = FieldIconFit(itemBox)
    itemIcon:SetSize(iconSize, iconSize)
    itemIcon:SetPoint("LEFT", itemBox, "LEFT", FIELD_INSET, 0)
    itemIcon:Hide()
    itemBox.itemIcon = itemIcon
    -- the placeholder's own OnTextChanged stays (it hides the hint); the search
    -- handler runs after it, and only for the PLAYER's edits.
    local hintChanged = itemBox:GetScript("OnTextChanged")
    itemBox:SetScript("OnTextChanged", function(self, userInput)
        if type(hintChanged) == "function" then hintChanged(self, userInput) end
        UI.SearchChanged(self, userInput)
    end)
    itemBox:SetScript("OnEnterPressed", function(self) UI.SearchEnter(self) end)
    itemBox:SetScript("OnEscapePressed", function(self) UI.SearchEscape(self) end)
    itemBox:SetScript("OnArrowPressed", function(self, key) UI.SearchArrow(self, key) end)
    -- 5a: a drop on the FIELD (the popup's own scripts cover the rest of it)
    itemBox:SetScript("OnReceiveDrag", function() UI.ItemDrop() end)
    itemBox:SetScript("OnMouseUp", function() UI.ItemDrop() end)

    -- QM-121: the TOON control. The label keeps the old field's spot; the
    -- button keeps the field's exact rect (TOON_LIST_W x TOON_H at 12,-28,
    -- same ground and border) so the popup does not change size, and the
    -- roster opens under it on click. The fallback field is the OLD text
    -- field through the ONE builder, hidden until "Other character..." hands
    -- it back -- still in pop.boxes, so the field audit reads one shape.
    local toonLab = FS(pop, "GameFontNormalSmall", "meta", "TOON")
    toonLab:SetPoint("TOPLEFT", pop, "TOPLEFT", 12, -12)
    ns.PaintText(toonLab, Ink("textMuted"))
    local toonBtn = CreateFrame("Button", "FacteurOrderToonBtn", pop)
    toonBtn:SetSize(TOON_LIST_W, TOON_H)
    toonBtn:SetPoint("TOPLEFT", pop, "TOPLEFT", 12, -28)
    toonBtn:EnableMouse(true)
    local toonGround = Solid(toonBtn, "BACKGROUND", -4, C.footer or C.panelAlt or C.panel, 1)
    toonGround:SetAllPoints(toonBtn)
    if type(ns.Skin) == "table" and type(ns.Skin.Border) == "function" then
        ns.Skin.Border(toonBtn, C.borderControl or C.border, 1)
    end
    local toonHl = toonBtn:CreateTexture(nil, "HIGHLIGHT")
    toonHl:SetTexture(WHITE8X8)
    toonHl:SetAllPoints(toonBtn)
    ns.PaintTex(toonHl, C.hover or C.panelAlt, 0.35)
    toonBtn.fsName = FS(toonBtn, "GameFontNormalSmall", "body")
    toonBtn.fsName:SetPoint("LEFT", toonBtn, "LEFT", 6, 0)
    toonBtn.fsName:SetWidth(TOON_LIST_W - 60)
    toonBtn.fsName:SetJustifyH("LEFT")
    ns.PaintText(toonBtn.fsName, Ink("text"))
    toonBtn.fsTags = FS(toonBtn, "GameFontNormalSmall", "meta")
    toonBtn.fsTags:SetJustifyH("RIGHT")
    ns.PaintText(toonBtn.fsTags, Ink("textDim"))
    toonBtn:SetScript("OnClick", function() UI.ToonListToggle() end)
    pop.toonBtn = toonBtn
    pop.boxes.toon = Field(pop, TOON_LIST_W, TOON_H)
    pop.boxes.toon:SetPoint("TOPLEFT", pop, "TOPLEFT", 12, -28)
    pop.boxes.toon:SetText("")
    pop.boxes.toon:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        UI.AddSubmit()
    end)
    pop.boxes.toon:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        UI.AddClose()
    end)
    pop.boxes.toon:Hide()

    S.add = pop
    S.add.item = pop.boxes.item
    S.add.toon = pop.boxes.toon
    S.add.qty = pop.boxes.qty
    S.add.cap = pop.boxes.cap
    S.add.note = nil

    local add = CreateFrame("Button", nil, pop)
    add:SetSize(84, 20)
    add:SetPoint("BOTTOMRIGHT", pop, "BOTTOMRIGHT", -12, 12)
    add.label = FS(add, "GameFontNormalSmall", "meta", "ADD")
    add.label:SetPoint("CENTER", add, "CENTER", 0, 0)
    add.label:SetJustifyH("CENTER")
    ns.PaintText(add.label, Ink("text"))
    add.ground = Solid(add, "BACKGROUND", -3, C.panelAlt or C.panel, 1)
    add.ground:SetAllPoints(add)
    add:SetScript("OnClick", function() UI.AddSubmit() end)
    S.buttons.addSubmit = add

    local close = CreateFrame("Button", nil, pop)
    close:SetSize(80, 20)
    close:SetPoint("BOTTOMRIGHT", add, "BOTTOMLEFT", -6, 0)
    close.label = FS(close, "GameFontNormalSmall", "meta", "CANCEL")
    close.label:SetPoint("CENTER", close, "CENTER", 0, 0)
    close.label:SetJustifyH("CENTER")
    ns.PaintText(close.label, Ink("textDim"))
    close:SetScript("OnClick", function() UI.AddClose() end)
    S.buttons.addClose = close
    return pop
end

-- ------------------------------------------------------------ the copy popup
-- 2026-12-05: the client REFUSES an addon's CopyToClipboard (ADDON_ACTION_FORBIDDEN, BugGrabber), so the
-- AUCTIONATOR button shows the batch string SELECTED in a box and the player presses Ctrl+C. Nothing here
-- calls the clipboard. The box is a normal field (face, ground, border) built by Field().

function UI.CopyClose()
    if S.copy then S.copy:Hide() end
    if S.copy and S.copy.box then S.copy.box:ClearFocus() end
end

--- Show `text` selected in the popup. Returns true, or false when the popup was never built.
function UI.CopyOpen(text)
    local pop = S.copy
    if not pop or type(text) ~= "string" or text == "" then return false end
    if S.add and S.add:IsShown() then UI.AddClose() end   -- both sit at the page's top right
    S.copyText = text
    pop.box:SetText(text)
    pop:Show()
    pop.box:SetFocus()
    pop.box:HighlightText()
    return true
end

function UI.BuildCopy(page)
    local pop = CreateFrame("Frame", "FacteurOrderCopy", page)
    pop:SetFrameStrata("DIALOG")                       -- a popover, like the + ORDER one (QM-120)
    pop:SetFrameLevel((page.GetFrameLevel and page:GetFrameLevel() or 1) + 40)
    pop:SetSize(400, 104)
    pop:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, -HEAD_TOP - 30)
    pop:EnableMouse(true)
    pop:Hide()
    local ground = Solid(pop, "BACKGROUND", -4, C.panel or C.bg, 1)
    ground:SetAllPoints(pop)
    if type(ns.Skin) == "table" and type(ns.Skin.Border) == "function" then
        ns.Skin.Border(pop, C.borderControl or C.border, 1)
    end

    local lab = FS(pop, "GameFontNormalSmall", "meta", "AUCTIONATOR LIST")
    lab:SetPoint("TOPLEFT", pop, "TOPLEFT", 12, -12)
    ns.PaintText(lab, Ink("textMuted"))

    local box = Field(pop, 376, 20)
    box:SetPoint("TOPLEFT", pop, "TOPLEFT", 12, -28)
    box:SetMaxLetters(0)                               -- Field caps at 120; a long list must not be cut
    -- the text is the point, never an input: anything typed puts the list back, selected
    box:SetScript("OnTextChanged", function(self, userInput)
        if userInput and S.copyText then
            self:SetText(S.copyText)
            self:HighlightText()
        end
    end)
    box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    box:SetScript("OnMouseUp", function(self) self:HighlightText() end)
    box:SetScript("OnEnterPressed", function() UI.CopyClose() end)
    box:SetScript("OnEscapePressed", function() UI.CopyClose() end)
    pop.box = box

    local hint = FS(pop, "GameFontNormalSmall", "meta",
        "Press Ctrl+C, then paste it into Auctionator's list import.")
    hint:SetPoint("TOPLEFT", pop, "TOPLEFT", 12, -56)
    hint:SetWidth(376)
    ns.PaintText(hint, Ink("textMuted"))
    pop.hint = hint

    local close = CreateFrame("Button", nil, pop)
    close:SetSize(80, 20)
    close:SetPoint("BOTTOMRIGHT", pop, "BOTTOMRIGHT", -12, 12)
    close.label = FS(close, "GameFontNormalSmall", "meta", "CLOSE")
    close.label:SetPoint("CENTER", close, "CENTER", 0, 0)
    close.label:SetJustifyH("CENTER")
    ns.PaintText(close.label, Ink("text"))
    close.ground = Solid(close, "BACKGROUND", -3, C.panelAlt or C.panel, 1)
    close.ground:SetAllPoints(close)
    close:SetScript("OnClick", function() UI.CopyClose() end)
    S.buttons.copyClose = close

    S.copy = pop
    return pop
end

-- ------------------------------------------------- QM-081: the shared list
-- The button is the face of Logic/Auctionator.lua: what the list holds, the one
-- honest sentence about names-vs-counts, and the manual copy path. The module
-- owns every decision; this file only draws it and forwards the click.

--- Refresh the button: count, the pending note, and the honest label when
--- Auctionator is not installed. QM-212: the button stays PRESSABLE without
--- Auctionator -- the press still has the batch string to give (the copy-box
--- fallback), so disabling it would be a dead end where a fallback exists.
--- Only the ink says the list itself cannot be written.
function UI.SyncAuctionator()
    local btn = S.buttons.auc
    if not btn then return nil end
    local shop = ns.ShopList
    if type(shop) ~= "table" or type(shop.Label) ~= "function" then
        btn.label:SetText("Auctionator not installed")
        if type(btn.Enable) == "function" then btn:Enable() end
        return nil
    end
    local okLabel, label = pcall(shop.Label)
    local okState, state = pcall(shop.State)
    local installed = okState and type(state) == "table" and state.installed
    btn.label:SetText(okLabel and tostring(label) or "Auctionator not installed")
    if type(btn.Enable) == "function" then btn:Enable() end
    ns.PaintText(btn.label, Ink(installed and "text" or "textMuted"))
    return btn.label:GetText()
end

--- The tooltip: the list's name, what it holds, and what a click DOES -- the
--- card's three lines. QM-212: the press makes the list; Ctrl+C is the fallback.
function UI.AuctionatorTip(owner)
    if not GameTooltip or type(owner) ~= "table" then return false end
    local shop = ns.ShopList
    local installed = type(shop) == "table" and type(shop.Installed) == "function"
        and shop.Installed()
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Facteur orders", 1, 1, 1)
    if installed then
        GameTooltip:AddLine(shop.TIP, 0.75, 0.75, 0.75, true)
        GameTooltip:AddLine("Click: write the list and open Auctionator's Shopping tab",
            0.75, 0.75, 0.75, true)
    else
        GameTooltip:AddLine("Auctionator is not installed - nothing is written.",
            0.75, 0.75, 0.75, true)
    end
    GameTooltip:Show()
    return true
end

--- QM-228: the tail of the press sentence -- what the trip did, in the player's
--- own words. "" when the module did not attempt a trip at all (nothing to buy,
--- Auctionator absent, or the write was refused and the copy box took over).
function UI.AuctionatorTrip(trip)
    if type(trip) ~= "table" or not trip.attempted then return "" end
    if trip.tab == "selected" then return " - Shopping tab open" end
    if trip.ah == "not at an auctioneer" then
        return " - not at an auctioneer, open the AH to buy"
    end
    if trip.ah ~= "open" and trip.ah ~= "opened" then
        return (" - the auction house would not open (%s), the list is ready")
            :format(tostring(trip.ah))
    end
    return (" - the Shopping tab could not be selected (%s), open it yourself")
        :format(tostring(trip.tab or "unknown"))
end

--- The player's click. QM-212: the list IS the result -- the sync creates or
--- refreshes `Facteur orders` and one chat line says which, with the count. The
--- batch-string box is the FALLBACK only, for a write that could not take
--- (Auctionator absent, shape refused, names still pending, feature off), and
--- the chat line carries the module's own reason. The clipboard call is the
--- client's to refuse and it does (see UI.CopyOpen), so it is never made.
--- QM-228: the press is the WHOLE trip. The module refreshes the list first,
--- then -- only when the list holds something and Auctionator is here -- opens
--- the AH frame where the player stands at an auctioneer, selects Auctionator's
--- Shopping tab and expands our list in it. Still ONE chat line: the count, and
--- the one thing the player may still have to do with his own hands.
function UI.AuctionatorClick()
    local shop = ns.ShopList
    if type(shop) ~= "table" or type(shop.Trip) ~= "function" then
        return false, "module missing"
    end
    local ranTrip, report = pcall(shop.Trip)
    local last = ranTrip and type(report) == "table" and report or nil

    -- the write path answered (`why` is only set by a refusal): the list is live
    if last and last.why == nil then
        local count = tonumber(last.count) or 0
        if count > 0 then
            ns.Print(('orders: Auctionator list "%s" refreshed - %d item(s) - Auctionator > Buy > %s%s')
                :format(tostring(shop.NAME), count, tostring(shop.NAME),
                    UI.AuctionatorTrip(last.trip)))
        else
            ns.Print("orders: nothing to buy - no open order, the list was removed")
        end
        UI.SyncAuctionator()
        return true, last
    end

    -- fallback: the table write could not take. Same box as before, plus the reason.
    local reason = tostring((last and last.why) or "the sync did not answer")
    local ranExp, exported, payload = pcall(shop.Export)
    local text = ranExp and exported == true and type(payload) == "string" and payload or nil
    if text and UI.CopyOpen(text) then
        ns.Print(('orders: could not write the Auctionator list (%s) - the batch string is selected, press Ctrl+C')
            :format(reason))
        UI.SyncAuctionator()
        return true, text
    end
    ns.Print(('orders: could not write the Auctionator list (%s) - nothing to copy'):format(reason))
    UI.SyncAuctionator()
    return false, reason
end

-- --------------------------------------------------------------------- readers

--- QM-233: the ONE tooltip funnel for the row's two explanations (the dot's state
--- sentence and the `?` on HAVE). It records what it was asked to say, so a suite
--- reads the sentence the player would read instead of guessing at the widget.
function UI.Tip(owner, text)
    if type(text) ~= "string" or text == "" then return false end
    S.lastTip = text
    if type(owner) == "table" then owner.__tip = text end
    if not GameTooltip then return false end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:AddLine(text, 1, 1, 1, true)
    GameTooltip:Show()
    return true
end

--- Read-only state for the suite and /fac debug: what was built, what the last
--- draw put on screen, and the frame count this page owns.
function UI.Info()
    local frames = 0
    local function walk(f)
        if type(f) ~= "table" then return end
        frames = frames + 1
        for _, child in ipairs(rawget(f, "__children") or {}) do walk(child) end
    end
    if S.frame then walk(S.frame) end
    return {
        built = S.built, draws = S.draws, rows = #S.rows, shown = S.shown,
        frames = frames, fills = S.fills, header = S.header and S.header:GetText() or nil,
        empty = S.empty and (S.empty:IsShown() and S.empty:GetText() or "") or nil,
        banner = S.banner and (S.banner:IsShown() and S.banner:GetText() or "") or nil,
        add = S.add and S.add:IsShown() or false,
        -- 2026-12-05: the copy popup (the AUCTIONATOR click shows the list selected, for Ctrl+C)
        copy = S.copy and S.copy:IsShown() or false,
        copyText = S.copy and S.copy.box and S.copy.box:GetText() or nil,
        -- QM-081: the shared list's button, as drawn
        auc = S.buttons.auc and S.buttons.auc.label:GetText() or nil,
        aucEnabled = S.buttons.auc and S.buttons.auc:IsEnabled() or false,
        page = S.frame,
        headers = S.headers, tracked = S.tracked,
        -- QM-148: the SUGGESTED block is retired -- no suggest* field is exposed.
        -- A reader that still asks for one is reading a surface that is gone.
        -- QM-140: the header's own frames and the geometry it derived, so a suite
        -- measures what the page drew instead of re-deriving the constants
        headFs = S.headFs, actionsHead = S.actionsHead, headLine = S.headLine,
        rowsTop = S.rowsTop, hdr1Top = S.hdr1Top, hdrLine = S.hdrLine,
        bannerTop = S.bannerTop,
        -- QM-233: the legend (its text is the player's key), the two numbers the
        -- ACTIONS column is built from, and the last tooltip sentence handed out.
        legend = S.legend and S.legend:GetText() or nil,
        legendFs = S.legend, legendShown = S.legend and S.legend:IsShown() or false,
        verbW = S.verbW, xW = X_W, verbProbe = S.verbProbe,
        lastTip = S.lastTip,
        -- QM-149: the ONE anchor table the header and the rows both read
        columns = COLUMNS, tableW = TABLE_W, actW = S.actW,
    }
end

--- The page frame, or nil when the flag is off / nothing built.
function UI.Frame() return S.frame end

--- QM-149: the ONE anchor table (columns in reading order: the cell key each
--- column paints, its header word, x and w). Read by the suite so an assertion
--- compares the CONSTANTS against the measured rects; the page itself never asks
--- for a copy, it reads the table it built.
function UI.Columns() return COLUMNS end
UI.TABLE_W = TABLE_W

--- The padding rule's one number, so the suite measures the same value the
--- position uses (QM-078: the inset is in the POSITION, not only the width).
UI.PAD = PAD
UI.ROW_H, UI.ROW_GAP = ROW_H, ROW_GAP
UI.AMBER = AMBER
--- QM-233: the row's own numbers -- the X's width, the verb gap, the dot -- so a
--- pin measures the group from the constants the page laid it out with.
UI.X_W, UI.ACT_GAP = X_W, ACT_GAP
UI.DOT_PX, UI.DOT_GAP = DOT_PX, DOT_GAP
UI.COL_GAP = COL_GAP

ns.OrdersUI = UI
