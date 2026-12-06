-- UI/Tooltip.lua
-- QM-049: the addon's block on an item tooltip -- the decision this character
-- would get for the hovered item, and why.
--
-- Client facts (16001, checked):
--   * `OnTooltipSetItem` is not a script on this client (wow_api_diff: NOT
--     AVAILABLE on every flavour), so the hook is TooltipDataProcessor's item
--     post-call (Blizzard_SharedXMLGame/Tooltip/TooltipDataHandler.lua:199-201)
--     -- the same branch the installed Disenchant Buddy takes
--     (DisenchantBuddy.lua:58-63). The HasScript branch below stays for a
--     client that does expose the old script; on this one it is never taken.
--   * The callback receives the tooltip as its one argument
--     (TooltipDataHandler.lua:295). It also fires for comparison tooltips,
--     which carry no GetItem -- hence the guard (DisenchantBuddy's own).
--   * AddLine takes the colour as arguments (and returns the FontString);
--     EllesmereUI's tooltip skin only re-fonts the lines, it never recolours
--     them (EUI_BlizzardSkin_TooltipSkin.lua, _ttFonts -> SetFontFamily), so the
--     accent on the header survives the skin.
--   * NumLines exists (Blizzard_AchievementUI/Cata/Blizzard_AchievementUI.lua:2419,
--     TooltipUtil.lua:67) and is how our own block is found again on a re-fire.
--
-- The block NEVER scans the bags: it reads the rows the last Judge pass left
-- (Judge.last.rows) and, for an item that pass never saw, evaluates that one
-- item id through Scan.Entry. Off means zero work: the setting is read first
-- and nothing else runs.

local _, ns = ...   -- luacheck: ignore

local Tooltip = {}

local MAX_SHORT = 3      -- names the floor line carries before "+N"
local MAX_LINES = 4      -- header + decision + destination + floor

-- QM-128: the market debug block. It is NOT advice -- no verdict word, no
-- recommendation -- it just says what the recorder (Logic/Market.lua) holds for
-- the hovered item, in numbers, so the data can be judged against the AH.
local MARKET_MAX_LINES = 4
local MARKET_HEADER = "market (debug)"
local MARKET_NO_SCAN = "market: recorder ON, no scan recorded yet (open the AH and scan)"
local MARKET_NO_ITEM = "market: recorder ON, no scan has seen this item"
local MARKET_UNREADABLE = "market: recorder ON, the scan data is unreadable"
local STALE_SECS = 24 * 3600

local fires = 0          -- item tooltips the hook saw while enabled
local drawn = 0          -- blocks that were actually added
local hookState = "unhooked"
local marketLines = 0    -- content lines the last market block drew (QM-128)
local marketItem = nil   -- the item id it drew them for

-- ---------------------------------------------------------------- the setting

--- Absent/nil means ON; only an explicit false disables it. A save written
--- before this feature and a fresh one therefore both start enabled.
function Tooltip.Enabled()
    local db = ns.db
    return not (type(db) == "table" and db.tooltip == false)
end

--- ON deletes the key (nil = on, the shape a fresh save has); OFF writes false.
--- Nothing is rebuilt: the next hover reads the answer, so both directions are
--- live without a reload and the value rides the save across one.
function Tooltip.Set(on)
    local db = ns.db
    if type(db) ~= "table" then return false end
    if on then db.tooltip = nil else db.tooltip = false end
    return true
end

--- QM-128: the market block's own switch (absent = OFF, so a fresh save never
--- changes a tooltip by itself). It is a SECOND flag on purpose: the recorder
--- can be filling the saved table without every hover paying for the read.
function Tooltip.MarketEnabled()
    local db = ns.db
    local flags = type(db) == "table" and db.flags
    return type(flags) == "table" and flags.markettip == true
end

--- Write ns.db.flags.markettip. Returns the new state (false when there is no
--- saved table to write).
function Tooltip.SetMarket(on)
    local db = ns.db
    if type(db) ~= "table" then return false end
    if type(db.flags) ~= "table" then db.flags = {} end
    db.flags.markettip = on and true or false
    return db.flags.markettip
end

--- /fac debug: the state, the hook and its counters. READ-ONLY.
function Tooltip.State()
    return ("%s hook=%s fires=%d blocks=%d markettip=%s lines=%d lastItem=%s"):format(
        Tooltip.Enabled() and "on" or "off", hookState, fires, drawn,
        Tooltip.MarketEnabled() and "on" or "off", marketLines,
        marketItem and tostring(marketItem) or "-")
end

-- ------------------------------------------------------------------- helpers

local function Accent()
    local skin = ns.Skin
    local t = type(skin) == "table" and skin.T or nil
    local col = type(t) == "table" and t.accent or nil
    if type(col) ~= "table" then col = { 0.345, 0.650, 1.000, 0.900 } end
    return ns.Shade(col)
end

--- The row the last Judge pass left for this item id, or nil. Judge.last keeps
--- every stack (post-floor rows included). A floored item has a keep row plus
--- one mail row per recipient: the tooltip answers with the ACTION (where it
--- goes), so the first row that leaves this toon wins over "you keep 20".
local function RowFor(itemID)
    local judge = ns.Judge
    local last = type(judge) == "table" and judge.last or nil
    local rows = type(last) == "table" and last.rows or nil
    if type(rows) ~= "table" then return nil end
    local first
    for _, row in ipairs(rows) do
        local e = type(row) == "table" and row.entry or nil
        if type(e) == "table" and tonumber(e.itemID) == itemID then
            if not first then first = row end
            if type(judge.DeliveryTo) == "function" then
                local ok, to = pcall(judge.DeliveryTo, row)
                if ok and type(to) == "string" and to ~= "" then return row end
            end
        end
    end
    return first
end

--- The block's decision word: the long word when the verdict has one, else the
--- chip's own tag. Both come from UI/Main.lua's single tables (QM-093: "DE -"
--- on a tooltip reads as a code; the block says "Disenchant -").
local function Word(verdict)
    local main = ns.Main
    if type(main) == "table" and type(main.VerdictWord) == "function" then
        local ok, word = pcall(main.VerdictWord, verdict)
        if ok and type(word) == "string" and word ~= "" then return word end
    end
    return tostring(verdict or "?"):upper()
end

--- "-> bank alt" / "-> Nocturne +14": who the row goes to, with the share when
--- only part of the stack leaves (a floor's sendCount). nil for a keep.
local function DeliveryLabel(row)
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.DeliveryTo) ~= "function" then return nil end
    local ok, to = pcall(judge.DeliveryTo, row)
    if not ok or type(to) ~= "string" or to == "" then return nil end
    local bank = ns.Alts and ns.Alts.Bank and ns.Alts:Bank() or nil
    local label = (type(bank) == "string" and ns.SameToon(bank, to))
        and "bank alt" or (to:match("^(%S+)") or to)
    -- QM-093: a disenchant row that leaves this toon IS a mail, and the block
    -- says so. A bare "-> Brinwen" would read like a mail row the player set.
    if row.verdict == "disenchant" then label = "Mail to " .. label end
    local e = type(row.entry) == "table" and row.entry or {}
    local units = tonumber(row.sendCount) or tonumber(row.units)
    local count = tonumber(e.count) or 1
    if units and units > 0 and units < count then
        label = label .. (" +%d"):format(units)
    end
    return label
end

--- A treasure-path reason already names its destination ("... -> bank alt");
--- the block must not say it a second time.
local function ReasonNames(reason, label)
    if type(reason) ~= "string" or type(label) ~= "string" then return false end
    return reason:find("-> " .. label, 1, true) ~= nil
end

--- "Floor 20 / toon - short: Nocturne +14, Brinwen +5": the item's per-toon
--- minimum and who is below it, read from the same Syndicator roster the row
--- hint uses. Nobody short reads "- short: none"; Syndicator absent leaves the
--- bare floor (an honest absence, never an invented shortfall).
local function FloorLine(itemID)
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.Minimum) ~= "function" then return nil end
    local okN, minimum = pcall(judge.Minimum, judge, itemID)
    local n = okN and math.floor(tonumber(minimum) or 0) or 0
    if n <= 0 then return nil end
    local line = ("Floor %d / toon"):format(n)
    local synd = ns.Synd
    if type(synd) ~= "table" or type(synd.Short) ~= "function" then return line end
    local okS, list = pcall(synd.Short, itemID, n)
    if not okS or type(list) ~= "table" then return line end
    if #list == 0 then return line .. " - short: none" end
    local names = {}
    for i = 1, math.min(#list, MAX_SHORT) do
        local entry = type(list[i]) == "table" and list[i] or {}
        local who = tostring(entry.name or "")
        if #who > 12 then who = who:match("^(%S+)") or who end
        names[#names + 1] = ("%s +%d"):format(who, math.floor(tonumber(entry.short) or 0))
    end
    line = line .. " - short: " .. table.concat(names, ", ")
    if #list > MAX_SHORT then line = line .. (" +%d"):format(#list - MAX_SHORT) end
    return line
end

--- The decision for one item: the cached row, else one item evaluated. Returns
--- row, why-not.
local function Decide(itemID, link)
    local row = RowFor(itemID)
    if row then return row end
    local scan = ns.Scan
    if type(scan) ~= "table" or type(scan.Entry) ~= "function" then
        return nil, "scan module missing"
    end
    local okE, entry = pcall(scan.Entry, scan, itemID, link, 1)
    if not okE or type(entry) ~= "table" then return nil, "item not readable" end
    -- The client's item cache is COLD right after a login/hover: without the
    -- type there is nothing to judge, and a verdict invented from nil would be
    -- a lie on a tooltip.
    if entry.classID == nil and entry.infoCached ~= true then
        return nil, "item not cached yet"
    end
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.Verdict) ~= "function" then
        return nil, "judge missing"
    end
    local okV, verdict, reason, to, hint = pcall(judge.Verdict, judge, entry)
    if not okV then return nil, "item not judged" end
    return { verdict = verdict, reason = reason, to = to, deHint = hint, entry = entry }
end

--- The block's lines as { text, r, g, b }. Four at most, header first.
local function Block(itemID, link)
    local name = ns.DisplayName
    if type(name) ~= "string" or name == "" then return nil end
    local ar, ag, ab = Accent()
    local tr, tg, tb = ns.Shade(ns.Ink("text"))
    local dr, dg, db = ns.Shade(ns.Ink("textDim"))
    local lines = { { name, ar, ag, ab } }

    local row, why = Decide(itemID, link)
    if not row then
        lines[#lines + 1] = { "no decision - " .. tostring(why or "not judged yet"), dr, dg, db }
        return lines
    end
    local reason = (type(row.reason) == "string" and row.reason ~= "") and row.reason
        or "no reason"
    lines[#lines + 1] = { ("%s - %s"):format(Word(row.verdict), reason), tr, tg, tb }
    local label = DeliveryLabel(row)
    if label and not ReasonNames(reason, label) and #lines < MAX_LINES then
        lines[#lines + 1] = { "-> " .. label, dr, dg, db }
    end
    local floor = FloorLine(itemID)
    if floor and #lines < MAX_LINES then
        lines[#lines + 1] = { floor, dr, dg, db }
    end
    return lines
end

--- Put the block on the tooltip. If an earlier fire left our header on this
--- same tooltip state, rewrite those fontstrings in place (never append a second
--- block); a client rebuild has wiped them, so the header is gone and one
--- append is correct. Returns whether it appended.
local function Place(tooltip, lines)
    local num = 0
    if type(tooltip.NumLines) == "function" then
        local okN, n = pcall(tooltip.NumLines, tooltip)
        if okN then num = tonumber(n) or 0 end
    end
    local tipName = type(tooltip.GetName) == "function" and tooltip:GetName() or nil
    local header = lines[1] and lines[1][1]
    local start
    if tipName and num > 0 then
        for i = 1, num do
            local fs = _G[tipName .. "TextLeft" .. i]
            if fs and type(fs.GetText) == "function" then
                local okT, text = pcall(fs.GetText, fs)
                if okT and text == header then start = i break end
            end
        end
    end
    if start then
        for i, line in ipairs(lines) do
            local fs = tipName and _G[tipName .. "TextLeft" .. (start + i - 1)]
            if fs then
                fs:SetText(line[1])
                if type(fs.SetTextColor) == "function" then
                    fs:SetTextColor(line[2], line[3], line[4])
                end
                if type(fs.Show) == "function" then fs:Show() end
            end
        end
        local old = math.floor(tonumber(tooltip.__qmTooltipLines) or 0)
        for i = #lines + 1, old do
            local fs = _G[tipName .. "TextLeft" .. (start + i - 1)]
            if fs then
                fs:SetText("")
                if type(fs.Hide) == "function" then fs:Hide() end
            end
        end
        tooltip.__qmTooltipLines = #lines
        return false
    end
    for _, line in ipairs(lines) do
        tooltip:AddLine(line[1], line[2], line[3], line[4], true)
    end
    tooltip.__qmTooltipLines = #lines
    return true
end

-- ------------------------------------------------------------ market (QM-128)

--- Wall clock at HOVER time: the scan age is read when the tooltip is built, so
--- hovering twice in the same second prints the same text.
local function Now()
    local fn = rawget(_G, "time")
    if type(fn) == "function" then
        local ok, t = pcall(fn)
        if ok and tonumber(t) then return math.floor(tonumber(t)) end
    end
    return 0
end

--- Copper through the addon's ONE money formatter ("1g 47s"). A missing Prices
--- module answers raw copper, which is still true -- never invented.
local function Money(copper)
    local n = tonumber(copper) or 0
    local prices = ns.Prices
    if type(prices) == "table" and type(prices.Money) == "function" then
        local ok, text = pcall(prices.Money, n)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return ("%dc"):format(math.floor(n))
end

--- At most ONE decimal, and no ".0" tail: 12, 12.4, -8.3. The trend's sign and
--- the median's hours both come through here, so neither can print two places.
local function OneDecimal(v, signed)
    local fmt = signed and "%+.1f" or "%.1f"
    local s = fmt:format(tonumber(v) or 0)
    if s:sub(-2) == ".0" then s = s:sub(1, -3) end
    return s
end

--- Seconds as a count and its unit: (2, "h"). One rule for ages and spans.
local function SplitTime(secs)
    secs = math.floor(tonumber(secs) or 0)
    if secs < 0 then secs = 0 end
    if secs < 60 then return secs, "s" end
    if secs < 3600 then return math.floor(secs / 60), "m" end
    if secs < 86400 then return math.floor(secs / 3600), "h" end
    return math.floor(secs / 86400), "d"
end

--- "2h ago" (no space: it rides inside a long line), "26 h" (a span).
local function AgeText(secs)
    local n, unit = SplitTime(secs)
    return ("%d%s ago"):format(n, unit)
end

local function SpanText(secs)
    local n, unit = SplitTime(secs)
    return ("%d %s"):format(n, unit)
end

--- QM-134: the market text builders, EXPORTED so the AH panel's strip tooltip and
--- its third line compose with the same money / age / percent rules this block
--- uses (a second formatter that disagrees with the tooltip is a bug). Export
--- only: nothing here changes what this block draws.
Tooltip.MarketText = {
    Money = Money, OneDecimal = OneDecimal, AgeText = AgeText,
    SpanText = SpanText, SplitTime = SplitTime,
}

--- Does the block run at all? Both flags are read from the saved table, never
--- from the market module, so "off" costs zero reader calls (and a hover pays
--- nothing for a feature the player did not ask for).
local function MarketGate()
    local db = ns.db
    local flags = type(db) == "table" and db.flags
    if type(flags) ~= "table" then return false end
    return flags.markettip == true and flags.recorder == true
end

--- The market content lines (no header), through the readers ONLY: Logic/
--- Market.lua owns the storage, and nothing here parses a packed string.
local function BuildMarket(itemID)
    local M = ns.Market
    if type(M) ~= "table" then return {} end   -- feature absent: draw nothing
    local house = nil
    local prices = ns.Prices
    if type(prices) == "table" and type(prices.HouseKey) == "function" then
        local okH, key = pcall(prices.HouseKey)
        if okH and type(key) == "string" then house = key end
    end
    local series = M.Series(itemID, house)
    if type(series) ~= "table" then return {} end
    local n = #series
    if n == 0 then
        local scans = M.Scans(house)
        if type(scans) == "table" and #scans > 0 then return { MARKET_NO_ITEM } end
        return { MARKET_NO_SCAN }
    end
    local out = {}
    local last = series[n]
    local age = Now() - (tonumber(last.t) or 0)
    local line = ("min %s · %d units in %d lots · median %s · 5th unit at %s · scan %s"):format(
        Money(last.min), math.floor(tonumber(last.units) or 0),
        math.floor(tonumber(last.n) or 0), Money(last.median), Money(last.d5), AgeText(age))
    if age > STALE_SECS then
        line = line .. (" (stale: %d h)"):format(math.floor(age / 3600))
    end
    out[#out + 1] = line

    -- the trend: first vs last min over the scans that SAW the item, no look-ahead
    if n >= 2 then
        local first = series[1]
        local pct = ""
        local fm = tonumber(first.min)
        if fm and fm > 0 then
            pct = ("  (%s%%)"):format(
                OneDecimal(((tonumber(last.min) or 0) - fm) / fm * 100, true))
        end
        out[#out + 1] = ("min %s -> %s over %d scans / %s%s"):format(
            Money(first.min), Money(last.min), n,
            SpanText((tonumber(last.t) or 0) - (tonumber(first.t) or 0)), pct)
    end

    -- the ladder: the lots within the recorder's 1.5x band, at the LATEST scan
    local ladder = M.Ladder(itemID, house, n)
    if type(ladder) == "table" and #ladder > 0 then
        local cap, own, sellers, unknown = 0, 0, 0, 0
        local seen = {}
        for i = 1, #ladder do
            local lot = ladder[i]
            local unit = tonumber(lot[1]) or 0
            if unit > cap then cap = unit end
            if (tonumber(lot[5]) or 0) == 1 then
                own = own + 1
            else
                local hash = tonumber(lot[3]) or 0
                if hash == 0 then
                    unknown = unknown + 1
                elseif not seen[hash] then
                    seen[hash] = true
                    sellers = sellers + 1
                end
            end
        end
        local text = ("ladder: %d lots <= %s, your own: %d · sellers: %d"):format(
            #ladder, Money(cap), own, sellers)
        if unknown > 0 then text = text .. (", %d owner unknown"):format(unknown) end
        out[#out + 1] = text
    end

    -- your own history for this item, from the own-auction log
    local st = M.Stats(itemID)
    if type(st) == "table" then
        local closed = (tonumber(st.sold) or 0) + (tonumber(st.expired) or 0)
            + (tonumber(st.cancelled) or 0) + (tonumber(st.gone) or 0)
        if closed > 0 then
            local text = ("you: %d posted · %d sold · %d expired"):format(
                math.floor(tonumber(st.posted) or 0), math.floor(tonumber(st.sold) or 0),
                math.floor(tonumber(st.expired) or 0))
            if (tonumber(st.cancelled) or 0) > 0 then
                text = text .. (" · %d cancelled"):format(math.floor(st.cancelled))
            end
            text = text .. (" · %d gone"):format(math.floor(tonumber(st.gone) or 0))
            local hours = tonumber(st.medianHoursToSell)
            if hours then text = text .. (" · median %s h to sell"):format(OneDecimal(hours)) end
            out[#out + 1] = text
        end
    end
    return out
end

--- The whole market block as { text, r, g, b } lines, header first, or nil when
--- the switch is off / the module is absent. A throw anywhere inside the readers
--- becomes ONE line -- a tooltip is never worth a Lua error on the player's
--- screen.
local function MarketLines(itemID)
    if not MarketGate() then return nil end
    local ok, content = pcall(BuildMarket, itemID)
    if not ok then content = { MARKET_UNREADABLE } end
    if type(content) ~= "table" or #content == 0 then return nil end
    local dr, dg, db = ns.Shade(ns.Ink("textDim"))
    local lines = { { MARKET_HEADER, dr, dg, db } }
    for i = 1, math.min(#content, MARKET_MAX_LINES) do
        lines[#lines + 1] = { content[i], dr, dg, db }
    end
    marketLines, marketItem = #lines - 1, itemID
    return lines
end

--- The post-call. Enabled is read FIRST: off means no verdict, no cache read and
--- no tooltip touch. `busy` is the re-entry guard: judging an item that is not
--- in the bags runs the real verdict, which can probe Disenchant Buddy -- and
--- that probe fires this same item post-call from inside our own call. Without
--- the flag an uncached hover recurses through the DE probe.
local busy = false
local function OnItemTooltip(tooltip)
    if busy then return end
    if not Tooltip.Enabled() then return end
    fires = fires + 1
    if type(tooltip) ~= "table" or type(tooltip.GetItem) ~= "function" then return end
    if type(tooltip.IsForbidden) == "function" then
        local okF, forbidden = pcall(tooltip.IsForbidden, tooltip)
        if okF and forbidden then return end
    end
    local okGet, _, link = pcall(tooltip.GetItem, tooltip)
    if not okGet or type(link) ~= "string" then return end
    local itemID = tonumber(link:match("item:(%d+)"))
    if not itemID then return end
    busy = true
    local okBlock, lines = pcall(Block, itemID, link)
    local okMarket, market = pcall(MarketLines, itemID)
    busy = false
    if not okBlock or type(lines) ~= "table" then return end
    -- QM-128: the market block rides the SAME list, so the one Place rewrites
    -- the whole run in place -- a second block would leave blank rows behind the
    -- moment the decision block shrinks (Place blanks everything past its own
    -- new end).
    if okMarket and type(market) == "table" then
        for i = 1, #market do lines[#lines + 1] = market[i] end
    end
    local okPlace, appended = pcall(Place, tooltip, lines)
    if okPlace and appended then drawn = drawn + 1 end
end
Tooltip.OnItemTooltip = OnItemTooltip

-- --------------------------------------------------------------------- hook

--- Register once. On 16001 the item post-call is the one path; the old script is
--- only tried when the client says it exists (never here, see the header).
local function Register()
    if hookState == "installed" then return true end
    local tip = rawget(_G, "GameTooltip")
    if tip and tip.HasScript then
        local okHas, has = pcall(tip.HasScript, tip, "OnTooltipSetItem")
        if okHas and has then
            pcall(tip.HookScript, tip, "OnTooltipSetItem", OnItemTooltip)
            local ref = rawget(_G, "ItemRefTooltip")
            if ref and type(ref.HookScript) == "function" then
                pcall(ref.HookScript, ref, "OnTooltipSetItem", OnItemTooltip)
            end
            hookState = "installed"
            return true
        end
    end
    local processor = rawget(_G, "TooltipDataProcessor")
    local enum = rawget(_G, "Enum")
    local datatype = type(enum) == "table" and type(enum.TooltipDataType) == "table"
        and enum.TooltipDataType.Item or nil
    if type(processor) ~= "table" or type(processor.AddTooltipPostCall) ~= "function"
        or datatype == nil then
        hookState = "no TooltipDataProcessor"
        return false
    end
    local ok = pcall(processor.AddTooltipPostCall, datatype, OnItemTooltip)
    hookState = ok and "installed" or "register failed"
    return ok
end
Tooltip.Register = Register
Register()

ns.Tooltip = Tooltip
