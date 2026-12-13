-- Logic/Posting.lua
-- QM-132: posting an auction from the AH panel, STEP ONE -- the arithmetic and
-- the gates, and NOT one call that spends money.
-- QM-153: STEP TWO -- THE PLAN. `P.PostPlan(row)` prices one auction at the
-- recorder's MEDIAN and answers every gate that has to pass first. Still not
-- one call that posts: the plan is data, and the click that sends it is QM-154's
-- card (and only after the player's own `/run` probe proved the call is legal
-- from tainted code -- Logic/Posting.lua's header in that build will say what
-- the probe answered).
--
-- This file contains NO posting call of any kind. The four names it may one day
-- carry (QM-133's card) are the ONLY place in src/ the guardrail allows them,
-- which is why the guardrail exempts this file and nothing else; today the file
-- makes none, and `tools/harness/posting.lua` pins that.
--
-- What it is:
--   * P.Duration()  which duration set this client offers (2/8/24 h or 12/24/48)
--                   resolved ONCE a session from the deposit ratio, and which
--                   rule fired; the hours come from the toon's setting.
--   * P.Quote()     the price one auction would be posted at: the row's AH price
--                   minus the undercut, never above the quote, refused below the
--                   vendor value or below deposit + the AH cut unless Shift.
--   * P.Preflight() eight gates, in ORDER, one stable sentence each. The caller
--                   prints the sentence and posts nothing.
--   * P.PostPlan()  ONE auction's whole pre-flight -- the price (the recorder's
--                   median per unit, or the quote when a caller asks for it),
--                   the vendor and deposit floors, the eight gates -- as DATA.
--                   Posts nothing.
--   * P.Probe()     the ONE chat line the Diagnostics button prints: what the
--                   client answers about the set, the deposits, the commodity
--                   status and whether the AH is ready. Posts nothing.
--
-- House rule this file must keep (spec §1): one click = at most one auction,
-- never a loop, never a timer, never an event handler, no retry. Nothing here
-- runs on its own: every function is called by a click or by a dump.
--
-- Everything read through pcall + a number/shape check: a secret value throws on
-- arithmetic, an absent API is nil, and a refusing one is fine -- the answer for
-- "the client did not say" is nil, never a made-up number.

local _, ns = ...

local P = {}

--- The per-toon settings live in ns.db.post[key], keyed by the same first-word
--- rule Gold's purse ledger uses (ns.SameToon's rule): "Brinwen" and "Brinwen
--- Stonecursed" are ONE character with ONE book, so a second spelling can never
--- read different settings (QM-060's lesson, one store along).
---
--- Read-only functions never create a table: a dump must not write.
local state = {
    resolved = nil,   -- the deposit-ratio answer, asked ONCE a session
    last = nil,       -- the last pre-flight sentence (read by /fac debug)
    pending = false,  -- QM-133's "a post is in flight"; always false in this card
    secret = nil,     -- cached issecretvalue
    -- QM-153: the last plan a caller computed, and why the last one refused.
    -- Only /fac debug reads these: a dump must never compute a plan of its own
    -- (it would ask the client a deposit question, and a dump asks nothing).
    plan = nil,
    planWhy = nil,
}

local DEFAULT_UNDERCUT = "1c"
local DEFAULT_HOURS = 24
local AH_CUT = 0.05            -- the auction house's cut, 5 percent of the sale

--- The two duration sets the client has shipped: Forever's 2/8/24 h and the
--- modern client's 12/24/48. The order is the AH's own index order.
local SET_A = { 2, 8, 24 }
local SET_B = { 12, 24, 48 }

--- The undercut ladder the settings chip cycles. ONE key holds the decision:
--- a copper amount or a percentage, as the token itself, so the saved table
--- reads like the label ("1c", "0.5%") and nothing has to guess a unit.
P.UNDERCUTS = { "0c", "1c", "2c", "5c", "10c", "25c", "50c", "1%", "2%", "3%", "5%" }

-- ------------------------------------------------------------------ small helpers

--- issecretvalue, resolved once. nil on a client without it (nothing to hide).
local function SecretFn()
    if state.secret == nil then
        local fn = rawget(_G, "issecretvalue")
        state.secret = type(fn) == "function" and fn or false
    end
    return state.secret or nil
end

--- Is this one of Forever's secret values? Checked BEFORE tonumber(): a secret
--- number throws on every arithmetic op, so a probe that throws reads as secret
--- (the fail-closed direction).
local function Secret(v)
    local fn = SecretFn()
    if not fn then return false end
    local ok, s = pcall(fn, v)
    if not ok then return true end
    return s and true or false
end

--- A number, or nil. Secret values and strings that are not numbers answer nil.
local function Num(v)
    if v == nil or Secret(v) then return nil end
    local n = tonumber(v)
    if not n or n ~= n then return nil end   -- NaN: a number the client does not mean
    return n
end

--- "1g 20s" -- Prices owns the format; the fallback only fires before it loads.
local function Money(copper)
    local prices = ns.Prices
    if type(prices) == "table" and type(prices.Money) == "function" then
        return prices.Money(copper)
    end
    return tostring(math.floor(tonumber(copper) or 0)) .. "c"
end

--- This character's book key: the FIRST word, lowercased (Gold's purse rule).
--- Read OFF THE CLIENT through pcall, never through ns.Call: /fac debug prints
--- this key, and a dump that moves the very counters it reports is a dump that
--- lies (ahpanel [8], qm020a [10], api16001 [9] all pin it). UnitName's first
--- return is the given name, which is the whole key.
local function Key()
    local fn = rawget(_G, "UnitName")
    local name
    if type(fn) == "function" then
        local ok, got = pcall(fn, "player")
        name = ok and type(got) == "string" and got or nil
    end
    if type(name) ~= "string" or name == "" then return "player" end
    local first = name:lower():match("^%s*(%S*)")
    return (first and first ~= "") and first or "player"
end

--- The saved per-toon record, or nil. NEVER creates it.
local function Rec()
    local db = ns.db
    local book = type(db) == "table" and db.post
    if type(book) ~= "table" then return nil end
    local rec = book[Key()]
    return type(rec) == "table" and rec or nil
end

--- Write ONE field of this toon's record (a click does this, nothing else does).
local function Write(field, value)
    local db = ns.db
    if type(db) ~= "table" then return false end
    if type(db.post) ~= "table" then db.post = {} end
    local key = Key()
    local rec = db.post[key]
    if type(rec) ~= "table" then rec = {}; db.post[key] = rec end
    rec[field] = value
    return true
end

-- --------------------------------------------------------------------- settings

--- The four settings with their defaults merged in: the saved table holds only
--- what the player changed, and an absent key means the default.
---   on        [false]  the master switch -- OFF means nothing about posting is
---                      visible anywhere but this settings group
---   undercut  ["1c"]   0 to 5 percent in one decimal, as a token on P.UNDERCUTS
---   duration  [24]     hours; the index is resolved against the client's set
---   minVendor [true]   refuse a price under the vendor value
function P.Settings()
    local rec = Rec()
    local undercut = rec and rec.undercut
    if type(undercut) ~= "string" or undercut == "" then undercut = DEFAULT_UNDERCUT end
    local hours = Num(rec and rec.duration) or DEFAULT_HOURS
    return {
        on = rec ~= nil and rec.on == true,
        undercut = undercut,
        duration = hours,
        minVendor = not (rec ~= nil and rec.minVendor == false),
        key = Key(),
    }
end

--- Write ONE setting the settings page owns ("undercut", "duration",
--- "minVendor"); returns the value as stored. `on` goes through SetOn.
function P.Set(field, value)
    if field == "duration" then
        local hours = Num(value) or DEFAULT_HOURS
        Write("duration", hours)
        return hours
    elseif field == "minVendor" then
        Write("minVendor", value and true or false)
        return P.Settings().minVendor
    elseif field == "undercut" then
        local token = type(value) == "string" and value or DEFAULT_UNDERCUT
        Write("undercut", token)
        return P.Settings().undercut
    end
    return nil
end

--- Is the feature on for this toon? Read from the saved table every time.
function P.On()
    return P.Settings().on
end

--- Flip the master switch; returns the new state. Writes on a CLICK only.
function P.SetOn(on)
    Write("on", on and true or false)
    return P.On()
end

--- Undercut token -> { kind = "copper"|"percent", value = number }. Anything the
--- ladder does not know falls back to the default, never to a zero price.
function P.UndercutValue(token)
    local text = type(token) == "string" and token or DEFAULT_UNDERCUT
    local amount, unit = text:match("^%s*([%d%.]+)%s*([c%%])%s*$")
    local value = tonumber(amount)
    if not value then return { kind = "copper", value = 1 } end
    if unit == "%" then
        if value < 0 then value = 0 end
        if value > 5 then value = 5 end          -- the 5 percent cap
        return { kind = "percent", value = value }
    end
    if value < 0 then value = 0 end
    return { kind = "copper", value = math.floor(value) }
end

--- The next token on the ladder (the settings chip's click), wrapping at the end.
function P.NextUndercut(token)
    local ladder = P.UNDERCUTS
    for i = 1, #ladder do
        if ladder[i] == token then return ladder[(i % #ladder) + 1] end
    end
    return DEFAULT_UNDERCUT
end

-- --------------------------------------------------------- the row's own fields

--- The bag fields of a row, whichever SHAPE it wears, in ONE place (QM-143).
---
--- This addon has TWO row shapes and they differ by one level:
---   * the JUDGE row (`Logic/Judge.lua`'s `Judge:Verdicts`):
---       { verdict=, reason=, to=, entry=<the bag entry>, deHint=, sendCount= }
---     -- itemID / count / bag / slot / link live in `entry`;
---   * the FLAT row (the AH panel's quote input, and the legacy suites):
---       { itemID, qty|count, bag, slot, link, location } at the top level.
--- Reading the flat fields off a Judge row answers nil for every one of them --
--- that is the shipped defect: the probe printed `deposit(1)=-` and the
--- pre-flight refused every real post with "the item is no longer in the bags".
---
--- Returns itemID, qty, bag, slot, link, location, missing, name, vendor.
--- `entry` wins field by field (so a post's quantity is the row's STACK count: `entry.count`).
--- `row.sendCount` is a MAIL quantity and is never read here. `missing` names
--- the input the row did not have -- "no row" when it is not a table at all,
--- "no bag entry" when it is a row with nothing to read (a Judge row whose
--- `entry` is absent) -- so the probe can tell the two apart. Never throws;
--- every number goes through Num (a secret is not a number).
local function RowFields(row)
    if type(row) ~= "table" then return nil, nil, nil, nil, nil, nil, "no row" end
    local entry = type(row.entry) == "table" and row.entry or nil
    --- entry first, then the flat shape; `alt` is the field's other spelling.
    local function field(key, alt)
        if entry ~= nil then
            local v = entry[key]
            if v == nil and alt ~= nil then v = entry[alt] end
            if v ~= nil then return v end
        end
        local v = row[key]
        if v == nil and alt ~= nil then v = row[alt] end
        return v
    end
    local id = Num(field("itemID", "id"))
    local qty = Num(field("qty", "count"))
    local bag, slot = Num(field("bag")), Num(field("slot"))
    local link = field("link")
    if type(link) ~= "string" or link == "" then link = nil end
    local location = entry ~= nil and entry.location or nil
    if location == nil then location = row.location end
    if location == nil and bag ~= nil and slot ~= nil then
        local api = rawget(_G, "ItemLocation")
        if type(api) == "table" and type(api.CreateFromBagAndSlot) == "function" then
            local ok, loc = pcall(api.CreateFromBagAndSlot, bag, slot)
            location = ok and loc or nil
        end
    end
    local missing = nil
    if entry == nil and id == nil and location == nil then missing = "no bag entry" end
    -- The row's own display name, never derived from an id (the probe labels a
    -- fallback row with it); a secret string is not printed.
    local name = entry ~= nil and entry.name or row.name
    if type(name) ~= "string" or name == "" or Secret(name) then name = nil end
    -- QM-153: the vendor value PER UNIT, whichever shape carries it -- a bag
    -- entry's `sellPrice` (Logic/Scan.lua) or a flat row's `vendor`/`sellPrice`.
    -- The post plan's vendor floor needs it on a REAL Judge row, where a
    -- row-level read answers nil. Read `vendor` first: that is the order
    -- P.Quote's callers already wrote their rows in.
    local vendor = Num(field("vendor", "sellPrice"))
    return id, qty, bag, slot, link, location, missing, name, vendor
end

--- An ItemLocation for the row's own stack, or nil. ItemLocation is a client
--- table with a constructor field, not a plain global function: looked up, pcall'd
--- (inside RowFields). Lives ABOVE the duration answer because that answer now
--- asks the LOCATION form too (QM-137: a gear row refuses the itemID form and
--- answers this one).
local function Location(row)
    local _, _, _, _, _, loc = RowFields(row)
    return loc
end

-- --------------------------------------------------------------------- duration

--- ONE deposit question through ONE client function, at both indices: the
--- commodity form takes an itemID, the item form an ItemLocation. A refusal is
--- nil, never 0 (0 is a real deposit for a free item).
local function AskBoth(fn, arg, qty)
    local ok1, d1 = pcall(fn, arg, 1, qty)
    local ok3, d3 = pcall(fn, arg, 3, qty)
    return ok1 and Num(d1) or nil, ok3 and Num(d3) or nil
end

--- The client's duration answer, asked ONCE a session:
---   { hours = SET_A|SET_B, rule = "ratio"|"fallback", d1 = copper, d3 = copper,
---     why = nil|string }
--- `why` names the input whose absence made a deposit a dash (the probe and the
--- Dump print it): "no C_AuctionHouse", "no item or location", "no item
--- location", "no deposit call", "the client refused". It is never a stand-in
--- for a number.
--- `probe` is what to ask the client WITH ({ itemID = n, qty = n, location = ? }):
--- the deposit ratio is a property of the set, not of the item, so the first
--- row that can answer answers for the session. Nothing is a hard requirement:
--- no C_AuctionHouse, a nil return, a refusal or a secret all read "fallback".
local function Resolve(probe)
    if state.resolved then return state.resolved end
    local out = { hours = SET_A, rule = "fallback", d1 = nil, d3 = nil, why = nil }
    local ah = rawget(_G, "C_AuctionHouse")
    probe = type(probe) == "table" and probe or {}
    local asked, why = false, nil
    if type(ah) ~= "table" then
        why = "no C_AuctionHouse"
    else
        local qty = Num(probe.qty) or 1
        local id = Num(probe.itemID)
        local loc = probe.location
        local commodity = (id ~= nil and type(ah.CalculateCommodityDeposit) == "function")
            and ah.CalculateCommodityDeposit or nil
        local item = (loc ~= nil and type(ah.CalculateItemDeposit) == "function")
            and ah.CalculateItemDeposit or nil
        local d1, d3
        if commodity then
            asked = true
            d1, d3 = AskBoth(commodity, id, qty)
        end
        -- ASK THE SECOND FORM when the first did not answer: a GEAR row is not a
        -- commodity, so the itemID form refuses it and the location form is the
        -- one that knows. Asking only the itemID form is why every real auction
        -- row read `deposit(1)=-` (QM-137).
        if item and (d1 == nil or d3 == nil) then
            asked = true
            local i1, i3 = AskBoth(item, loc, qty)
            d1, d3 = d1 or i1, d3 or i3
        end
        if d1 and d3 and d1 > 0 and d3 > 0 then
            out.d1, out.d3 = d1, d3
            -- 2/8/24 h make the deposit 12x from index 1 to 3; 12/24/48 make
            -- it 4x. The minimum deposit can flatten both to the same number,
            -- which is why anything between reads as the fallback set.
            local ratio = d3 / d1
            if ratio > 8 then
                out.hours, out.rule = SET_A, "ratio"
            elseif ratio > 2.5 then
                out.hours, out.rule = SET_B, "ratio"
            end
        elseif not asked then
            why = (id == nil and loc == nil) and "no item or location" or "no deposit call"
        elseif item == nil then
            why = "no item location"
        else
            why = "the client refused"
        end
    end
    out.why = why
    -- NEVER memoise an answer the client was not asked for: a caller with no
    -- item to ask about (a dump, a price before the panel drew a row) must not
    -- freeze `fallback` for the session -- the first real probe still asks.
    -- QM-137: only a REAL PAIR is memoised. A refusal is not an answer: it can
    -- mean the wrong form was asked (no bag slot yet) or the window was shut,
    -- and freezing it for the session is how a dash becomes permanent.
    if out.d1 and out.d3 then state.resolved = out end
    return out
end

--- The duration this toon would post at, against the client's set:
---   { index = 1..3, hours = 2|8|12|24|48, set = "2/8/24"|"12/24/48",
---     rule = "ratio"|"fallback", d1 = copper|nil, d3 = copper|nil,
---     why = nil|string }
--- The client is asked once; the SETTING is read every call, so changing the
--- hours on the settings page changes the index without a second probe.
function P.Duration(probe)
    local answer = Resolve(probe)
    local hours = answer.hours
    local want = P.Settings().duration
    local index, picked = #hours, hours[#hours]
    for i = 1, #hours do
        if hours[i] >= want then index, picked = i, hours[i] break end
    end
    local text = {}
    for i = 1, #hours do text[i] = tostring(hours[i]) end
    return {
        index = index,
        hours = picked,
        set = table.concat(text, "/"),
        rule = answer.rule,
        d1 = answer.d1,
        d3 = answer.d3,
        -- QM-137: WHY a deposit is a dash rides with the answer, so the probe
        -- can print the missing input instead of a bare `-`.
        why = answer.why,
    }
end

--- The card's "asked ONCE" hatch: the stub suite needs several ratios in one
--- process. Nothing in the addon calls it.
function P.Reset()
    state.resolved = nil
    state.last = nil
    state.pending = false
    state.plan, state.planWhy = nil, nil
end

-- --------------------------------------------------------------------- deposits

--- What posting this row would cost in deposit, at `index`, for the row's units:
--- copper or nil (never 0 for "unknown"). Commodity first -- that is the call
--- that takes an itemID -- then the item form with a location.
function P.Deposit(row, index)
    local ah = rawget(_G, "C_AuctionHouse")
    if type(ah) ~= "table" or type(row) ~= "table" then return nil end
    local id, qty, _, _, _, loc = RowFields(row)
    qty = qty or 1
    local i = Num(index) or 1
    if id and type(ah.CalculateCommodityDeposit) == "function" then
        local ok, v = pcall(ah.CalculateCommodityDeposit, id, i, qty)
        v = ok and Num(v) or nil
        if v then return v end
    end
    if loc ~= nil and type(ah.CalculateItemDeposit) == "function" then
        local ok, v = pcall(ah.CalculateItemDeposit, loc, i, qty)
        v = ok and Num(v) or nil
        if v then return v end
    end
    return nil
end

-- ------------------------------------------------------------- the money floor

--- The two money floors ONE auction has to clear, in the spec's order: the
--- vendor value per unit (when the player's minVendor switch is on) and the
--- deposit + the AH cut against the revenue. ONE place for the arithmetic, so
--- a quote and a median plan can never disagree about the same row (QM-153).
---
--- Returns a table:
---   ok        true when both floors pass (or `shift` let them through)
---   reason    the refusing sentence; KEPT when shift let it through, so the
---             caller can say which floor the player overrode
---   floor     copper per unit of the governing floor (0 = none)
---   floorWhy  "vendor"|"deposit"|nil
---   cut       the AH's cut on this sale, in copper
---   revenue, cost, vendor -- the numbers the sentences were built from
local function FloorCheck(unit, qty, deposit, vendor, minVendor, shift)
    local units = Num(qty) or 1
    local depositValue = Num(deposit) or 0
    local vendorValue = Num(vendor) or 0
    local revenue = unit * units
    local cut = math.floor(revenue * AH_CUT + 0.5)
    local cost = depositValue + cut
    -- The governing floor, per unit: what one unit has to beat to be worth it.
    local perUnitDeposit = units > 0 and math.ceil(cost / units) or cost
    local out = { ok = true, reason = nil, floor = math.max(vendorValue, perUnitDeposit),
        floorWhy = nil, cut = cut, revenue = revenue, cost = cost, vendor = vendorValue }
    if minVendor ~= false and vendorValue > 0 and unit < vendorValue then
        out.ok, out.floorWhy = false, "vendor"
        out.reason = ("vendor %s > price %s"):format(Money(vendorValue), Money(unit))
        if not shift then return out end
    end
    if revenue < cost then
        out.ok = false
        out.floorWhy = out.floorWhy or "deposit"
        out.reason = ("deposit %s + cut %s > price %s"):format(
            Money(depositValue), Money(cut), Money(revenue))
        if not shift then return out end
    end
    if out.reason then out.ok = true end   -- shift let it through; the reason stays
    return out
end

-- ------------------------------------------------------------------------- quote

--- The price one auction would be posted at.
---
---   row      { itemID, ahPrice|price (copper PER UNIT), qty|count, vendor|sellPrice,
---              bag, slot, location }
---   settings P.Settings()'s shape (nil = read this toon's)
---   shift    true lets a REFUSED price through -- the player's own override.
---            It never invents a price: a row with no quote is still "no price".
---
--- Returns { ok, unit, qty, deposit, reason, floor, floorWhy, override }
---   unit      copper per unit, already undercut, never above the row's quote
---   deposit   the deposit the client quoted for these units (0 when unknown)
---   reason    nil when ok; "no price", "vendor 1g 20s > price 1g 10s",
---              "deposit 18s + cut 5s > price 20s"
---   floor     copper per unit of the money floor that governs (0 = none)
---   floorWhy  "vendor"|"deposit"|nil -- which floor fired
---   override  true when a floor really fired and Shift let it through
function P.Quote(row, settings, shift)
    local s = type(settings) == "table" and settings or P.Settings()
    local quote = Num(row and (row.ahPrice or row.ahUnit or row.price))
    local _, units, _, _, _, _, _, _, vendor = RowFields(row)
    local qty = units or 1
    local out = { ok = false, unit = nil, qty = qty, deposit = 0, reason = nil,
        floor = 0, floorWhy = nil, override = false }
    if not quote or quote <= 0 then
        out.reason = "no price"
        return out
    end

    local under = P.UndercutValue(s.undercut)
    local unit
    if under.kind == "percent" then
        -- FLOOR: a half copper is not a price, and rounding UP would post above
        -- the number the panel shows, which the rule forbids.
        unit = math.floor(quote * (100 - under.value) / 100)
    else
        unit = quote - under.value
    end
    if unit > quote then unit = quote end
    if unit < 1 then unit = 1 end
    out.unit = unit

    local deposit = P.Deposit(row, P.Duration().index) or 0
    out.deposit = deposit
    local minVendor = s.minVendor
    if minVendor == nil then minVendor = true end
    local floor = FloorCheck(unit, qty, deposit, vendor, minVendor, shift)
    out.floor, out.floorWhy = floor.floor, floor.floorWhy
    if not floor.ok then
        out.reason = floor.reason
        return out
    end

    out.ok = true
    -- Shift let a floor through: the price is the player's call, and the plan
    -- and the plan's caller say so instead of hiding it.
    out.override = floor.reason ~= nil
    out.reason = nil
    return out
end

-- ------------------------------------------------------------ the median price

--- The 24 h staleness rule the market tooltip and the trend line use
--- (UI/Auction.lua's STALE_SECS): past it a number is still a price, but the
--- plan SAYS so instead of passing a month-old median off as today's.
local STALE_SECS = 24 * 3600

--- Wall clock in seconds for ages (the recorder stamps every scan with time()).
--- 0 when the client will not say, and an age is then nil, never invented.
local function Epoch()
    local fn = rawget(_G, "time")
    if type(fn) ~= "function" then return 0 end
    local ok, t = pcall(fn)
    return (ok and Num(t)) or 0
end

--- The house keys the recorder's saved table carries. READ-ONLY: the same
--- saved table M.Series reads, peeked at for its keys because the recorder
--- exports no "list my houses" reader.
local function StoredHouses()
    local db = type(ns.db) == "table" and ns.db or nil
    local m = type(db) == "table" and db.market
    local houses = type(m) == "table" and m.houses
    return type(houses) == "table" and houses or nil
end

--- The newest series the recorder has for `id`, across the houses it actually
--- stored. QM-156's lesson, one surface along: M.Series(id) with no house reads
--- houses[state.house or "unknown"], and a fresh session on the bank alt has
--- state.house = nil -- so a scan recorded under the house the recorder had
--- resolved was invisible and the plan would refuse an item the save can price.
--- The house it HAS beats the house it wishes it had: the live house first,
--- then the newest line any house holds.
local function NewestSeries(market, id)
    local ok, series = pcall(market.Series, id)
    if ok and type(series) == "table" and #series > 0 then return series end
    local houses = StoredHouses()
    if not houses then return nil end
    local best, bt
    for key in pairs(houses) do
        local okH, s = pcall(market.Series, id, key)
        if okH and type(s) == "table" and #s > 0 then
            local t = Num(s[#s].t) or 0
            if not best or t >= (bt or -1) then best, bt = s, t end
        end
    end
    return best
end

--- The recorder's median for one item: the NEWEST scan that saw it, PER UNIT
--- (Logic/Market.lua's `median` is unit-weighted, not a stack total), plus the
--- stamp of that scan. nil + a gate sentence when the recorder cannot answer --
--- each sentence names WHICH fact is missing (QM-053's rule), and `label` is
--- what the caller calls the item in that sentence.
--- READ-ONLY: Market.Series reads the saved table and asks the client nothing.
local function MedianLine(id, label)
    local market = ns.Market
    if type(market) ~= "table" or type(market.Series) ~= "function"
        or type(market.Enabled) ~= "function" then
        return nil, nil, "median: the recorder is not loaded"
    end
    -- The recorder's own switch, read from the saved table. Off is a refusal,
    -- not a reason to price from whatever an old save happens to hold.
    local okOn, on = pcall(market.Enabled)
    if not okOn or on ~= true then return nil, nil, "median: recorder off" end
    local series = NewestSeries(market, id)
    if type(series) ~= "table" or #series == 0 then
        return nil, nil, ("median: no scan has seen %s"):format(label)
    end
    local last = series[#series]
    local unit = Num(last.median)
    if not unit or unit <= 0 then return nil, nil, "median: the newest scan has no median" end
    return unit, Num(last.t) or 0, nil
end

-- ------------------------------------------------------------------- the plan

--- QM-172: the price source's FAIR price -- Midas's market answer, now the
--- DEFAULT price a post is planned at (post AT the market, not a copper under
--- it). Midas only: with no Midas fair the recorder's median stays the default,
--- which is exactly what shipped in QM-153. nil when Midas has no answer, so
--- every refusal sentence below stays the median path's own.
local function FairLine(id)
    local prices = ns.Prices
    if type(prices) ~= "table" or type(prices.Quote) ~= "function" then return nil end
    local ok, quote = pcall(prices.Quote, id, nil, "fair")
    if not ok or type(quote) ~= "table" or quote.source ~= "Midas" then return nil end
    local unit = Num(quote.unit)
    if not unit or unit <= 0 then return nil end
    return quote
end

--- QM-181: THE price ONE auction would be posted at -- and the only place it is
--- computed. P.PostPlan takes its `unitPrice` from this answer, and the AH
--- panel's row prints the same answer, so the number the player reads on the row
--- and the number the press posts cannot disagree (QM-181's rule 1: one source of
--- truth, never a second calculation).
---
---   row      the drawn row, either shape (RowFields reads both)
---   opts     { settings = P.Settings()'s shape (nil = read this toon's),
---              shift = true  the player's own override of a money floor,
---              source = "median" (default) | "quote" (the undercut path),
---              dur = P.Duration()'s answer for this row (nil = ask it) }
---
--- Returns a table:
---   ok         true when a price exists; false when the chain refused (then
---              `why` is the gate sentence, exactly the one PostPlan refuses with)
---   unit       copper PER UNIT, the number a post would use
---   priceSource "midas:fair" | "median" | "quote" -- which source answered
---   stale      age in seconds past the 24 h rule, or nil
---   staleH     that age in whole hours, or nil (what the plan calls "stale N h")
---   deposit, floor, floorWhy, override -- the quote's own money facts
---   gates      one sentence per price gate, in PostPlan's order
--- PURE: it reads the recorder / Midas / the client's deposit call and writes
--- NOTHING (`state.plan` belongs to PostPlan).
function P.Price(row, opts)
    opts = type(opts) == "table" and opts or {}
    local s = type(opts.settings) == "table" and opts.settings or P.Settings()
    local shift = opts.shift == true
    local source = opts.source == "quote" and "quote" or "median"
    local id, units, _, _, _, loc, missing, name, vendor = RowFields(row)
    local out = { ok = false, unit = nil, priceSource = nil, stale = nil, staleH = nil,
        deposit = 0, cut = 0, floor = 0, floorWhy = nil, override = false, gates = {} }
    if id == nil then
        out.why = "post price: no item id (" .. tostring(missing or "no row") .. ")"
        return out
    end
    units = units or 0
    if units < 1 then
        out.why = "post price: the row carries no units"
        return out
    end
    local label = name or ("item " .. tostring(id))
    local dur = type(opts.dur) == "table" and opts.dur
        or P.Duration({ itemID = id, qty = units, location = loc })
    local gates = out.gates

    -- The price. "quote" is the caller ASKING for the undercut path -- the
    -- default is the market's fair price (Midas) with the recorder's median as
    -- the fallback, which is what the player asked for (QM-172).
    local unit
    if source == "quote" then
        local q = P.Quote(row, s, shift)
        if not q.ok then out.why = q.reason; return out end
        unit = q.unit
        out.priceSource = "quote"
        out.deposit, out.floor, out.floorWhy = q.deposit, q.floor, q.floorWhy
        out.override = q.override == true
        gates[#gates + 1] = ("quote %s per unit (row %s, undercut %s)"):format(
            Money(unit), Money(Num(row.ahPrice or row.ahUnit or row.price) or 0), tostring(s.undercut))
    else
        local fair = FairLine(id)
        local word, age, tail
        if fair then
            unit, out.priceSource, word = fair.unit, "midas:fair", "fair"
            age = Num(fair.ageDays) and (fair.ageDays * 86400) or nil
            tail = " (midas:fair)"
        else
            out.priceSource, word = "median", "median"
            local t, why
            unit, t, why = MedianLine(id, label)
            if not unit then out.why = why; return out end
            local now = Epoch()
            age = (now > 0 and t and t > 0) and (now - t) or nil
            tail = ""
        end
        if age and age > STALE_SECS then
            out.stale, out.staleH = age, math.floor(age / 3600)
            gates[#gates + 1] = ("%s %s per unit%s - stale %d h")
                :format(word, Money(unit), tail, out.staleH)
        else
            gates[#gates + 1] = ("%s %s per unit%s"):format(word, Money(unit), tail)
        end
        out.deposit = P.Deposit(row, dur.index) or 0
        local minVendor = s.minVendor
        if minVendor == nil then minVendor = true end
        local floor = FloorCheck(unit, units, out.deposit, vendor, minVendor, shift)
        out.cut, out.floor, out.floorWhy = floor.cut, floor.floor, floor.floorWhy
        if not floor.ok then out.why = floor.reason; return out end
        if floor.reason then
            -- Shift let a money floor through: say which one, and say it was
            -- the player's call.
            out.override = true
            gates[#gates + 1] = "shift override: " .. floor.reason
        else
            if floor.vendor > 0 then
                gates[#gates + 1] = ("vendor %s <= price %s"):format(
                    Money(floor.vendor), Money(unit))
            end
            gates[#gates + 1] = ("deposit %s + cut %s <= price %s"):format(
                Money(out.deposit), Money(out.cut), Money(floor.revenue))
        end
    end
    out.ok, out.unit = true, unit
    return out
end

--- THE plan for ONE auction: what a click would post, and every gate that has
--- to pass first -- and NOT one call that posts anything. QM-153.
---
---   row      the drawn row, either shape (RowFields reads both); its `units`
---            are the stack count and its `vendor` the per-unit vendor value
---   opts     { settings = P.Settings()'s shape (nil = read this toon's),
---              shift = true  the player's own override of a money floor,
---              source = "median" (default) | "quote" (the undercut path) }
---
--- Returns plan, nil when the auction may be posted as planned; nil, why at the
--- first gate that refuses. The plan is:
---   itemID, name, units, unitPrice (copper PER UNIT, the recorder's median),
---   source ("median"|"quote"), priceSource ("midas:fair"|"median" -- which
---   SOURCE answered that price, QM-172), stale (seconds|nil), staleH (hours|nil),
---   deposit, cut, floor, floorWhy, duration (the client's index), hours,
---   override (true when Shift let a floor through), gates (one sentence per
---   gate, in the order they were checked)
--- Every refusal is a gate sentence, never a generic "can't": the price chain
--- names the missing record, the floors keep P.Quote's own words, and the last
--- eight are P.Preflight's.
function P.PostPlan(row, opts)
    opts = type(opts) == "table" and opts or {}
    local s = type(opts.settings) == "table" and opts.settings or P.Settings()
    local shift = opts.shift == true
    local source = opts.source == "quote" and "quote" or "median"
    local id, units, _, _, _, loc, missing, name = RowFields(row)
    local function refuse(why)
        state.plan, state.planWhy = nil, why
        return nil, why
    end
    if id == nil then
        return refuse("post plan: no item id (" .. tostring(missing or "no row") .. ")")
    end
    units = units or 0
    if units < 1 then return refuse("post plan: the row carries no units") end
    local gates = {}
    local plan = { itemID = id, name = name, units = units, source = source,
        duration = nil, hours = nil, deposit = 0, cut = 0, floor = 0,
        floorWhy = nil, stale = nil, staleH = nil, override = false,
        -- QM-164: the row's own ItemLocation rides along, because a caller that
        -- posts (or fills Blizzard's sell frame) needs it and re-deriving it
        -- would read the bags a second time on a stack the player may have moved.
        location = loc,
        gates = gates }
    local dur = P.Duration({ itemID = id, qty = units, location = loc })
    plan.duration, plan.hours = dur.index, dur.hours

    -- QM-181: the price comes from P.Price -- the SAME answer the panel's row
    -- prints. Nothing is computed twice, so a disagreement is impossible.
    local price = P.Price(row, { settings = s, shift = shift, source = source, dur = dur })
    if not price.ok then return refuse(price.why) end
    for i = 1, #price.gates do gates[#gates + 1] = price.gates[i] end
    plan.deposit, plan.cut = price.deposit, price.cut
    plan.floor, plan.floorWhy = price.floor, price.floorWhy
    plan.override = price.override
    plan.stale, plan.staleH = price.stale, price.staleH
    plan.priceSource = price.priceSource
    local unit = price.unit

    -- The eight gates this addon already ships, in their own order. The plan
    -- never re-words them: a refusal is exactly the sentence the panel and the
    -- dump print for that gate.
    local pass, why = P.Preflight(P.Context(row))
    if not pass then return refuse(why) end
    gates[#gates + 1] = "pre-flight: 8 gates open"

    plan.unitPrice = unit
    state.plan, state.planWhy = plan, nil
    return plan
end

-- ---------------------------------------------------------------------- bag read

--- How many units of `itemID` the bags hold right now, or nil when the client
--- will not say. A BOUNDED scan of the four bag containers: the drawn row is a
--- snapshot and the player may have moved the stack since it was drawn.
local function BagUnits(itemID)
    local id = Num(itemID)
    if not id then return nil end
    local container = rawget(_G, "C_Container")
    local get = type(container) == "table" and container.GetContainerItemInfo or nil
    local count = type(container) == "table" and container.GetContainerNumSlots or nil
    if type(get) ~= "function" or type(count) ~= "function" then return nil end
    local total, seen = 0, false
    for bag = 0, 4 do
        local okc, slots = pcall(count, bag)
        slots = okc and Num(slots) or nil
        if slots and slots > 0 then
            for slot = 1, slots do
                local ok, item = pcall(get, bag, slot)
                local got = ok and type(item) == "table" and Num(item.itemID) or nil
                if got then
                    seen = true
                    if got == id then total = total + (Num(item.stackCount) or 1) end
                end
            end
        end
    end
    if not seen then return nil end
    return total
end

--- Is the row's own bag slot locked (a split or a mail attach in progress)?
local function SlotLocked(row)
    local _, _, bag, slot = RowFields(row)
    local container = rawget(_G, "C_Container")
    local get = type(container) == "table" and container.GetContainerItemInfo or nil
    if bag == nil or slot == nil or type(get) ~= "function" then return false end
    local ok, item = pcall(get, bag, slot)
    if not ok or type(item) ~= "table" then return false end
    return item.isLocked == true
end

-- ------------------------------------------------------------------- AH window

--- What ONE window frame says: true (shown), false (hidden), or nil when it
--- cannot answer. A frame without IsShown is "unknown", never "closed", and so
--- is one that THROWS -- a client refusing to answer is not the player closing
--- the window. Every call is a pcall for that reason.
local function FrameShown(frame)
    if type(frame) ~= "table" or type(frame.IsShown) ~= "function" then return nil end
    local ok, shown = pcall(frame.IsShown, frame)
    if not ok then return nil end
    return shown and true or false
end

--- What the RECORDER says, through its public reader (never its locals): a scan
--- cannot run outside the auction house, so a live session IS "the AH is open".
--- Everything else -- no reader, a throwing one, the idle "none" -- is no answer
--- at all, which is how "unknown" stays distinct from "closed".
local function RecorderOpen()
    local market = ns.Market
    if type(market) ~= "table" or type(market.Status) ~= "function" then return nil end
    local ok, st = pcall(market.Status)
    if not ok or type(st) ~= "table" or type(st.session) ~= "string" then return nil end
    if st.session ~= "none" then return true end
    return nil
end

--- Is the auction house's window open? TRI-STATE -- true / false / nil ("cannot
--- tell") -- from the recorder's own sources, in the recorder's order
--- (Logic/Market.lua's AHOpen, one file along):
---   1. AuctionHouseFrame -- THIS client's window. A LAZY global (nil until the
---      AH UI first loads), so it is read here, never at load time.
---   2. AuctionFrame -- the Classic-era name, a LEGACY fallback only (another
---      client, or a stub). This read is the one place in src/ that spells it;
---      `tools/harness/posting.lua` pins that.
---   3. the recorder's reader (RecorderOpen).
--- nil is the answer when no source can speak: the probe prints it `unknown` and
--- the pre-flight refuses in its OWN sentence, because "the client could not
--- tell" is not the same fact as "the player closed the window".
local function AHOpen()
    local real = FrameShown(rawget(_G, "AuctionHouseFrame"))
    if real ~= nil then return real end
    local legacy = FrameShown(rawget(_G, "AuctionFrame"))
    if legacy ~= nil then return legacy end
    return RecorderOpen()
end

--- Is a market scan in flight? Market.Status().session is "none" when idle and
--- "waiting"/"reading" while the recorder owns the replicate list. Read-only:
--- Status() asks the client nothing, so a pre-flight cannot move a counter.
local function Scanning()
    local market = ns.Market
    if type(market) ~= "table" or type(market.Status) ~= "function" then return nil end
    local ok, st = pcall(market.Status)
    if not ok or type(st) ~= "table" then return nil end
    local session = st.session
    if type(session) ~= "string" then return nil end
    return session ~= "none"
end

--- Is the AH's throttle ready? nil when this client has no such call.
local function Ready()
    local ah = rawget(_G, "C_AuctionHouse")
    if type(ah) ~= "table" or type(ah.IsThrottledMessageSystemReady) ~= "function" then
        return nil
    end
    local ok, v = pcall(ah.IsThrottledMessageSystemReady)
    if not ok then return nil end
    return v and true or false
end

--- Is the player in combat?
local function InCombat()
    local fn = rawget(_G, "InCombatLockdown")
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn)
    return ok and v and true or false
end

--- The commodity status of the row's item: true, false, or "unknown".
local function Commodity(row)
    local ah = rawget(_G, "C_AuctionHouse")
    local loc = Location(row)
    if type(ah) ~= "table" or loc == nil
        or type(ah.GetItemCommodityStatus) ~= "function" then
        return "unknown"
    end
    local ok, v = pcall(ah.GetItemCommodityStatus, loc)
    v = ok and Num(v) or nil
    if v == nil then return "unknown" end
    -- Enum.ItemCommodityStatus: Commodity = 1 (Anything = 0 is not offered here).
    local enum = rawget(_G, "Enum")
    local table_ = type(enum) == "table" and enum.ItemCommodityStatus or nil
    local commodity = type(table_) == "table" and Num(table_.Commodity) or 1
    return v == commodity
end

--- WHY `Commodity` answered `unknown`: the input the client never got. Asked
--- only when the answer IS unknown, so a paste explains itself (`commodity=
--- unknown (no row)`) instead of a bare word that reads as a bug.
local function CommodityWhy(row)
    local ah = rawget(_G, "C_AuctionHouse")
    if type(ah) ~= "table" then return "no C_AuctionHouse" end
    if Location(row) == nil then
        return type(row) == "table" and "no item location" or "no row"
    end
    if type(ah.GetItemCommodityStatus) ~= "function" then return "no commodity call" end
    return "the client refused"
end

-- ------------------------------------------------------------ QM-164: the call

--- ONE post call for ONE planned auction -- the GO half of the AH panel's row
--- press, and the only place in src/ that spells a post call (the suite's
--- guardrail pins that to this file).
---
--- It is NOT the confirm: the client answers `true` when it wants the PLAYER to
--- confirm, and its own dialog makes the ConfirmPost* call when the player
--- clicks ACCEPT. Nothing here ever calls ConfirmPostItem/ConfirmPostCommodity,
--- and nothing here posts twice.
---
--- Returns ok, res, word, why, mode:
---   ok     the call was made and the client answered
---   res    the client's own answer: true = it is asking the player,
---          false = it posted without asking
---   word   which call was made (nil when none was)
---   why    the refusal sentence when ok is false (never a generic "can't")
---   mode   "commodity" | "item"
--- A refusal is: no plan location, no units/price/duration, no C_AuctionHouse,
--- an item whose commodity status the client cannot answer, a call that THREW,
--- or an answer that is nil. The caller decides what to do next (the panel
--- fills Blizzard's sell frame); this function does not fall back by itself.
function P.PostAuction(plan)
    plan = type(plan) == "table" and plan or {}
    local id, loc = Num(plan.itemID), plan.location
    local units, duration, unit = Num(plan.units), Num(plan.duration), Num(plan.unitPrice)
    if loc == nil then return false, nil, nil, "the plan carries no item location" end
    if not units or units < 1 then return false, nil, nil, "the plan carries no units" end
    if not unit or unit < 1 then return false, nil, nil, "the plan carries no price" end
    if not duration or duration < 1 then return false, nil, nil, "the plan carries no duration" end
    local ah = rawget(_G, "C_AuctionHouse")
    if type(ah) ~= "table" then
        return false, nil, nil, "no auction house API on this client"
    end
    -- Commodity decides WHICH call, through the same answer P.Context's gates
    -- read; a client that cannot say is a refusal, never a guess.
    local commodity = Commodity({ itemID = id, location = loc })
    local word, ok, res
    if commodity == true then
        word = "C_AuctionHouse.PostCommodity"
        ok, res = ns.PCall(word, loc, duration, units, unit)
    elseif commodity == false then
        -- PostItem's buyout is the WHOLE auction, so a per-unit plan becomes
        -- unit x quantity here (the client's own GetPostDetails does the same
        -- with its price box).
        word = "C_AuctionHouse.PostItem"
        ok, res = ns.PCall(word, loc, duration, units, nil, unit * units)
    else
        return false, nil, nil,
            "the client does not know whether this item is a commodity (" ..
            CommodityWhy({ itemID = id, location = loc }) .. ")"
    end
    if not ok then
        return false, nil, word, ("the client's %s threw: %s"):format(word, tostring(res))
    end
    if res == nil then
        return false, nil, word, ("the client's %s gave no answer"):format(word)
    end
    -- The client took it and is asking the player: the pre-flight's `pending`
    -- gate is true until its answer lands (AUCTION_HOUSE_AUCTION_CREATED, its
    -- POST_ERROR, or the window closing). Released by P.Settle(), never by a
    -- timer -- a post is not retried by a clock in this addon.
    if res == true then state.pending = true end
    return true, res, word, nil, commodity and "commodity" or "item"
end

--- The client answered: nothing is pending any more. Called by the panel on
--- AUCTION_HOUSE_AUCTION_CREATED / AUCTION_HOUSE_POST_ERROR / AUCTION_HOUSE_CLOSED.
--- Idempotent: clearing a clear flag moves nothing.
function P.Settle()
    state.pending = false
end

--- Is a post the client already took still unanswered? (The panel's own
--- "already posting" guard reads this; so can a future surface.)
function P.Held()
    return state.pending == true
end

--- Everything the eight gates look at, gathered once. `row` is the drawn row
--- (it decides the units and the slot); `units` is re-read from the bags.
--- `ahOpen` is the TRI-STATE answer (true / false / nil), never a coerced boolean:
--- Preflight has a different sentence for nil.
function P.Context(row)
    local s = P.Settings()
    local id, want = RowFields(row)
    want = want or 0
    local held = row and BagUnits(id) or nil
    local enough
    if held == nil then
        enough = true            -- the client will not say: do not invent a refusal
    else
        enough = held >= want and want > 0
    end
    return {
        enabled = s.on,
        ahOpen = AHOpen(),
        combat = InCombat(),
        scanning = Scanning(),
        throttled = Ready(),
        pending = state.pending,
        units = enough,
        held = held,
        want = want,
        locked = SlotLocked(row),
    }
end

-- -------------------------------------------------------------------- pre-flight

--- THE eight gates, in the order the spec lists them, one stable sentence each.
--- Returns ok, reason. The caller prints `reason` and posts nothing: this
--- function does not act, it answers.
function P.Preflight(ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local why
    if not ctx.enabled then
        why = "posting is off"
    elseif ctx.ahOpen == nil then
        -- A client that cannot say is NOT a closed window: this sentence exists
        -- so the player can tell "the frame global never loaded" (a bug worth
        -- reporting) from "I closed the AH" (his own act). QM-137.
        why = "cannot tell whether the auction house is open"
    elseif ctx.ahOpen == false then
        why = "the auction house is not open"
    elseif ctx.combat then
        why = "in combat"
    elseif ctx.scanning then
        why = "the market scan is running"
    elseif ctx.throttled == false then
        why = "the auction house is not ready"
    elseif ctx.pending then
        why = "a post is already pending"
    elseif not ctx.units then
        why = "the item is no longer in the bags"
    elseif ctx.locked then
        why = "the bag slot is locked"
    end
    state.last = why or nil
    if why then return false, why end
    return true, nil
end

--- The sentence of the last refusal (nil after a pass or before the first call).
--- Read-only: /fac debug prints it and nothing moves.
function P.Last()
    return state.last
end

-- ------------------------------------------------------------------------ probe

--- The probe's input: the first row the panel drew with the `auction` verdict,
--- and -- when there is NONE -- the first bag item the last Judge pass scanned,
--- with `true` as the second return so the line can label it (QM-143: a bag item
--- is still askable, and the player's next paste should say which row answered).
--- The fallback reads the entry `Judge:Verdicts` already built (`ns.Scan:All`'s
--- own output); it NEVER invents an id and the probe NEVER rescans the bags --
--- a Diagnostics click reports the pass it was given, it does not run one.
local function AuctionRow()
    local judge = ns.Judge
    local last = type(judge) == "table" and judge.last
    local rows = type(last) == "table" and last.rows
    if type(rows) ~= "table" then return nil end
    for i = 1, #rows do
        local e = rows[i]
        if type(e) == "table" and e.verdict == "auction" then return e, false end
    end
    for i = 1, #rows do
        local e = rows[i]
        if type(e) == "table" and type(e.entry) == "table" then return e, true end
    end
    return nil
end

local function Yes(v, unknownText)
    if v == nil then return unknownText or "n/a" end
    return v and "yes" or "no"
end

--- true -> "yes", false -> "no", nil -> "unknown". The AH flag's OWN words:
--- nil is the client not answering, and a probe that printed `no` for it is
--- exactly the defect this card exists for.
local function AHText(v)
    if v == nil then return "unknown" end
    return v and "yes" or "no"
end

--- The row's display name for the fallback label: the entry's own name, else the
--- link's, else a plain word. NEVER derived from an id -- the probe says what it
--- was handed, and it was not handed a name table.
local function RowName(name, link)
    if type(name) == "string" and name ~= "" then return name end
    if type(link) == "string" then
        local fromLink = link:match("%[(.-)%]")
        if type(fromLink) == "string" and fromLink ~= "" then return fromLink end
    end
    return "an unnamed item"
end

--- ONE chat line, nothing posted: the client's own answers to the three
--- questions a real post needs (spec §6). Returns the line as well, so the
--- Diagnostics menu (and the suite) read exactly what was said.
function P.Probe(row)
    -- QM-143: `fallback` is true when AuctionRow had to answer with a bag item
    -- that is NOT an auction row -- the line then labels it instead of passing
    -- its numbers off as an auction row's.
    local fallback = false
    if row == nil then row, fallback = AuctionRow() end
    local id, qty, _, _, link, loc, missing, name = RowFields(row)
    local probed = { itemID = id, qty = qty, location = loc }
    local dur = P.Duration(probed)
    local commodity = Commodity(row)
    local ready = Ready()
    -- The deposit pair, and -- when it is a dash -- WHICH input was missing. The
    -- probe asks the client whatever its own open flag says: a line that skipped
    -- its own questions because it thought the window was shut would explain
    -- nothing, which is how `deposit(1)=-` went unanswered for two Dumps.
    local deposits = ("deposit(1)=%s deposit(3)=%s"):format(
        -- A dash, never "nil": the probe's answer is pasted into a report, and
        -- /fac debug has the same rule (a dump that says `nil` reads as a bug).
        dur.d1 and tostring(math.floor(dur.d1)) or "-",
        dur.d3 and tostring(math.floor(dur.d3)) or "-")
    -- QM-143: TWO missing shapes, two words. `(no bag entry)` is a row that
    -- exists but carries no bag fields (a Judge row without `entry`); the plain
    -- `(no item or location)` stays the answer when there is no row at all, so a
    -- paste still says WHICH thing the probe never had.
    local whyText = missing == "no bag entry" and missing or dur.why
    if (dur.d1 == nil or dur.d3 == nil) and whyText then
        deposits = deposits .. " (" .. whyText .. ")"
    end
    -- A bag item that is not an auction row is still askable -- and the line
    -- says so, with the item's own name, so nobody reads its numbers as an
    -- auction row's.
    if fallback then
        deposits = deposits .. " (probe item: " .. RowName(name, link)
            .. ", not an auction row)"
    end
    local commodityText = type(commodity) == "boolean" and tostring(commodity)
        or ("unknown (" .. (missing or CommodityWhy(row)) .. ")")
    local line = ("post probe: set=%s (rule=%s) %s commodity=%s ahOpen=%s ready=%s combat=%s"):format(
        dur.set, dur.rule, deposits, commodityText,
        AHText(AHOpen()), Yes(ready), InCombat() and "yes" or "no")
    -- QM-138: every Diagnostics line wears the loaded version. ONE helper
    -- (Logic/Debug.lua) owns the shape; without it the line still prints as
    -- before, so this module never depends on a sibling being loaded.
    local dl = ns.DebugLine
    if type(dl) == "function" then
        local okp, full = pcall(dl, line)
        if okp and type(full) == "string" then return full end
    end
    if type(ns.Print) == "function" then pcall(ns.Print, line) end
    return line
end

-- ----------------------------------------------------------------- posting plan
-- QM-242: the POSTING PLAN. Posting already answers "what may I post"; a LIST of
-- that tells him nothing about the ONE resource he is spending -- bag slots. The
-- plan is the same surplus, RANKED BY THE GOLD ONE BAG SLOT OF IT IS WORTH, each
-- row carrying the rule that decided it, and the total the plan is worth.
--
-- NOTHING here posts, prices a second way, or asks the auction house anything:
--   * the post/vendor call is Prices:Compare's (QM-208's rule) -- the plan never
--     restates the floor, the 2x ratio or the high-value bar;
--   * the refusal sentence is Judge.RefusalText's own words;
--   * the grouping is the window's rule (UI/Auction.lua's Panel.Collect): one
--     group per item id, first-seen bag order, `stacks` counted and `units`
--     summed -- so a plan row and a panel row are the same row.
-- The plan only ORDERS what those functions already answered.

--- Tier of a row in the plan: everything he may post first, then what the rule
--- sends to the vendor, then the rows with no price at all (the card's rule: an
--- unpriced stack is LAST and never contributes a number). The tiers exist
--- because the sort key (gold per slot) must never let a vendor row -- whose
--- value is the vendor's copper for the WHOLE stack -- outrank a post row.
local PLAN_TIER = { post = 0, vendor = 1, none = 2 }

--- Is this judged row a plan candidate, and its bag entry? Only surplus the
--- rules actually offer for sale: the `auction` and `vendor` verdicts. A bound
--- item can never leave the toon and a quest item is never sold, so neither is a
--- posting decision, whatever a stale row says.
local function PlanEntry(r)
    if type(r) ~= "table" then return nil end
    local e = type(r.entry) == "table" and r.entry or nil
    if not e or e.itemID == nil then return nil end
    if r.verdict ~= "auction" and r.verdict ~= "vendor" then return nil end
    if r.questItem or e.bound then return nil end
    return e
end

--- One group per item id, Panel.Collect's rule (see this section's header): the
--- window's own grouping, reused so the plan cannot disagree with the list it is
--- a plan OF. `order` keeps first-seen bag order for the ties.
function P.Groups(rows)
    local out, byID = {}, {}
    if type(rows) ~= "table" then return out end
    for i = 1, #rows do
        local r = rows[i]
        local e = PlanEntry(r)
        if e then
            local id = tonumber(e.itemID)
            if id then
                local count = Num(e.count) or 1
                local g = byID[id]
                if g then
                    g.stacks = g.stacks + 1
                    g.units = g.units + count
                else
                    local name = type(e.name) == "string" and e.name ~= "" and e.name
                        or ("item " .. tostring(id))
                    g = { itemID = id, entry = e, name = name, stacks = 1,
                        units = count, order = #out + 1, row = r }
                    byID[id] = g
                    out[#out + 1] = g
                end
            end
        end
    end
    return out
end

--- The numbers behind ONE group, from the ONE rule that decides it: the group's
--- entry with the GROUP's unit count, so `Prices:Compare` prices the whole group
--- exactly as it would price the panel row (vendor = per-unit x units, net after
--- the cut) and answers its own why-code. Nothing here re-words a threshold.
---
--- Returns { verb, reason, unit, net, vendor, value, tier }.
---   verb  "post" | "vendor" | "no price"   (the row's verdict, except that a
---         stack with no price is ALWAYS "no price" -- never a guess, never 0c)
---   value post -> the group's AH net, vendor -> what vendoring the group pays;
---         the sort key's numerator, whatever the tier
local function PlanRow(g)
    local e = g.entry
    local probe = { itemID = g.itemID, link = e.link, count = g.units,
        sellPrice = e.sellPrice, classID = e.classID, subclassID = e.subclassID }
    local prices = ns.Prices
    local ok, worth, net, vendor, unit, source, age, why, quote
    if type(prices) == "table" and type(prices.Compare) == "function" then
        ok, worth, net, vendor, unit, source, age, why, quote =
            pcall(prices.Compare, prices, probe)
    end
    net, vendor, unit = Num(ok and net), Num(ok and vendor) or 0, Num(ok and unit)
    -- Fail closed: no price module, a throwing Compare, or the price chain's own
    -- "no_quote" are all "the client did not price this" -- never a made-up 0.
    if not ok or why == "no_quote" or not unit then
        return { verb = "no price", reason = "no price", tier = PLAN_TIER.none, order = g.order }
    end
    local out = { unit = unit, net = net, vendor = vendor, order = g.order }
    if g.row and g.row.verdict == "auction" then
        out.verb, out.tier, out.value = "post", PLAN_TIER.post, net or 0
        -- A post the price gate warned about (a reagent is posted anyway, QM-079)
        -- carries the row's OWN sentence, so the plan never says "post" without
        -- saying what the gate said about it.
        if why ~= "ok" and type(g.row.reason) == "string" and g.row.reason ~= "" then
            out.reason = "post (" .. g.row.reason .. ")"
        else
            out.reason = "post"
        end
        return out
    end
    out.verb, out.tier, out.value = "vendor", PLAN_TIER.vendor, vendor or 0
    -- The gate's own sentence, naming the numbers it compared (QM-208's
    -- under_vendor sentence names the market net AND the vendor price).
    local judge = ns.Judge
    local sentence
    if type(judge) == "table" and type(judge.RefusalText) == "function" then
        local okS, got = pcall(judge.RefusalText, why, net, vendor, quote)
        sentence = okS and type(got) == "string" and got or nil
    end
    out.reason = sentence and ("vendor (" .. sentence .. ")") or "vendor"
    return out
end

--- "1 stack" / "4 stacks": the bag slots one group takes.
local function StacksText(n)
    return n == 1 and "1 stack" or (("%d stacks"):format(n))
end

--- Right-align (pad in front) -- the money columns, so the numbers line up.
local function PadLeft(s, w)
    s = tostring(s)
    if #s >= w then return s end
    return string.rep(" ", w - #s) .. s
end

--- Left-align (pad behind) -- the name and the verb columns.
local function PadRight(s, w)
    s = tostring(s)
    if #s >= w then return s end
    return s .. string.rep(" ", w - #s)
end

--- THE PLAN, as data and as the lines a surface prints.
---
---   rows  Judge:Verdicts()' own rows (any shape with `verdict` + `entry`)
---
--- Returns { rows = {...}, lines = {...}, slots = n, est = copper,
---           count = n, post = n, empty = bool }.
---   slots  the bag slots the whole plan spends (stacks, every tier)
---   est    the AH NET of the post rows added together (Prices:Compare's `net`,
---          i.e. after the 5% cut -- the `ea` column is the gross unit price the
---          market asks); the vendor and no-price rows add nothing, and the
---          header says so
---   lines  the header, one line per group, in rank order; ONE line when there
---          is no surplus at all (never an empty table)
---
--- Rank: tier first (post, vendor, no price), then gold per bag slot, biggest
--- first, then bag order. Gold per slot is the sort key because a slot is the
--- resource: 12s across 3 slots loses to 10s in 1 slot when the bags are full.
function P.Plan(rows)
    local groups = P.Groups(rows)
    local out, est = { rows = {}, lines = {}, slots = 0, est = 0, count = 0,
        post = 0, empty = false }, 0
    if #groups == 0 then
        out.empty = true
        out.lines[1] = "POSTING PLAN · nothing to post"
        return out
    end
    local plan = {}
    for i = 1, #groups do
        local g = groups[i]
        local r = PlanRow(g)
        r.name, r.stacks, r.units, r.itemID = g.name, g.stacks, g.units, g.itemID
        r.perSlot = math.floor((r.value or 0) / math.max(g.stacks, 1))
        out.slots = out.slots + g.stacks
        if r.verb == "post" then
            out.post = out.post + 1
            est = est + (r.net or 0)
        end
        plan[#plan + 1] = r
    end
    table.sort(plan, function(a, b)
        if a.tier ~= b.tier then return a.tier < b.tier end
        if a.perSlot ~= b.perSlot then return a.perSlot > b.perSlot end
        return a.order < b.order
    end)
    -- Column widths over the rows that are actually there: the table stays
    -- square without a fixed guess, and an unpriced row's "no price" column does
    -- not push the money columns left.
    local nameW, stackW, unitW, estW = 0, 0, 0, 0
    for i = 1, #plan do
        local r = plan[i]
        r.est = r.verb == "post" and Money(r.net) or "-"
        r.unitText = r.unit and (Money(r.unit) .. " ea") or "no price"
        nameW = math.max(nameW, #r.name)
        stackW = math.max(stackW, #StacksText(r.stacks))
        unitW = math.max(unitW, #r.unitText)
        estW = math.max(estW, #r.est)
    end
    out.count, out.est = #plan, est
    -- QM-242's header carries the three things a reader must not have to guess:
    -- the SLOT COUNT, the SORT KEY, and that `est.` is the post rows only.
    out.lines[1] = ("POSTING PLAN · %d slots · ranked by gold per bag slot "
        .. "· post first, no price last · est. %s (post rows only)")
        :format(out.slots, Money(est))
    for i = 1, #plan do
        local r = plan[i]
        out.rows[#out.rows + 1] = r
        out.lines[#out.lines + 1] = ("  %s  %s  %s   est. %s   %s"):format(
            PadRight(r.name, nameW), PadLeft(StacksText(r.stacks), stackW),
            PadLeft(r.unitText, unitW), PadLeft(r.est, estW), r.reason)
    end
    return out
end

--- The plan for the bags as they are NOW: one Judge pass (the same pass the
--- window runs), then its lines printed. Read-only in the sense that matters --
--- it prints and nothing else: the click that posts is the panel's, unchanged.
function P.PlanNow()
    local judge = ns.Judge
    local rows
    if type(judge) == "table" and type(judge.Verdicts) == "function" then
        local ok, got = pcall(judge.Verdicts, judge)
        rows = ok and type(got) == "table" and got or nil
    end
    local plan = P.Plan(rows or {})
    if type(ns.Print) == "function" then
        for i = 1, #plan.lines do pcall(ns.Print, plan.lines[i]) end
    end
    return plan
end

-- ----------------------------------------------------------------------- status

--- Everything the Dump's `posting` section prints, as data. READ-ONLY and
--- idempotent: the settings come from the saved table, the set from the memo,
--- the last sentence from module state -- no client call, no counter, no write.
function P.Status()
    local s = P.Settings()
    local dur = P.Duration()       -- memoised: the client is not asked again
    return {
        on = s.on,
        key = s.key,
        -- The tri-state window answer (true/false/nil): a surface can print it
        -- without asking the client again. (The deposit `why` is NOT carried
        -- here: this call asks with NO row, so its reason would describe the
        -- dump's own emptiness, not the probe's -- Logic/Debug.lua's line 2
        -- wants the probe's fields, not a reason without inputs.)
        ahOpen = AHOpen(),
        set = dur.set,
        rule = dur.rule,
        hours = dur.hours,
        index = dur.index,
        d1 = dur.d1,
        d3 = dur.d3,
        undercut = s.undercut,
        under = P.UndercutValue(s.undercut),
        duration = s.duration,
        minVendor = s.minVendor,
        last = state.last,
        pending = state.pending,
        cut = AH_CUT,
        -- QM-153: the last plan a CALLER computed, and why the last one
        -- refused. Never computed here: a dump asks the client nothing.
        plan = state.plan,
        planWhy = state.planWhy,
    }
end

ns.Posting = P
