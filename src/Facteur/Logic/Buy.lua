-- Logic/Buy.lua
-- QM-146: the floor-shortfall BUY -- the logic layer only.
--
-- The player's request (2026-12-07): on the bank alt, one button should buy
-- what the account's floors are short of -- "A needs 3 potions, B needs 4, the
-- bank alt has 5, so buy the 2 missing". QM-132 did the same split for posting,
-- and this file copies its shape: everything that can be proven WITHOUT a
-- spend-money call ships here (the shortfall number, the live-listing quote, the
-- guarded pre-flight), and the call itself belongs to the UI card and the
-- player's own button press.
--
-- This file makes NO purchase call and takes NO auction action: no bid, no
-- commodity start/confirm, no post, no scan request. The read side is the
-- client's SEARCH result cache (C_AuctionHouse.*SearchResult*), because that is
-- the only source that carries a per-listing `auctionID`; the recorder's
-- replicate scan does not (C_AuctionHouse.GetReplicateItemInfo has no auction id
-- in its returns), so it can price an item but never identify a lot to buy.
--
-- The shortfall is NOT re-derived here: Judge.Demand already answers every
-- (toon, item) whose per-character STOCK floor is not met, with that toon's
-- holdings, i.e. the player's own arithmetic (7 wanted, 5 already held -> 2).
-- One rule, one place. QM-199: this used to be Judge.StockPass's account-wide
-- "Everyone needs" floor; that model is retired and the per-toon book is the
-- only floor left.
--
-- Feature flag: none. Nothing here spends money, so it is safe to load always;
-- the UI card decides whether a Buy control is drawn.

local _, ns = ...

local B = {}

--- The DEFAULT guardrail multiple. The value the gate uses is a SETTING
--- (ns.db.buy.mult, see B.Mult) -- this is only what an untouched save means.
B.MAX_MARKET_MULT = 3
--- A market line older than this is not a price ceiling any more: buying
--- against a month-old scan is how the gate waves a scam through.
B.LINE_MAX_AGE = 7 * 24 * 3600
--- Two Ask() calls for the same item inside this many seconds are one too many
--- (the client rate-limits search queries to 100 a minute).
B.ASK_GAP = 1

-- Session state. `last`/`lastQuote` are what /fac debug prints; the counters are
-- for the same dump and for the suite ("the pre-flight bought nothing" as a
-- number, not a promise).
local S = {
    quotes = 0,      -- Quote() answers that produced a plan
    refusals = 0,    -- Quote() answers that did not
    asked = 0,       -- search queries this session issued (Ask)
    passes = 0,      -- PreFlight() answers that said yes
    last = nil,      -- the last refusal sentence
    lastKind = nil,  -- "quote" | "preflight"
    lastQuote = nil, -- the last plan Quote()/PreFlight() produced
    asks = {},       -- itemID -> GetTime of the last Ask
    unreadable = 0,  -- listing rows whose price/quantity would not read
}

-- ------------------------------------------------------------------ small helpers

--- A number the client gave us, or nil. A secret number throws on arithmetic,
--- so it is refused here (the same fail-closed direction Logic/Market.lua uses).
local function Num(v)
    if type(v) ~= "number" then return nil end
    local fn = rawget(_G, "issecretvalue")
    if type(fn) == "function" then
        local ok, secret = pcall(fn, v)
        if ok and secret then return nil end
    end
    return v
end

--- Wall clock in seconds for ages (the recorder stamps scans with time()).
local function Epoch()
    local fn = rawget(_G, "time")
    if type(fn) ~= "function" then return 0 end
    local ok, t = pcall(fn)
    return (ok and Num(t)) or 0
end

local function InCombat()
    local fn = rawget(_G, "InCombatLockdown")
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn)
    return ok and v and true or false
end

--- Is the auction house open? TRI-STATE: true / false / nil ("cannot tell").
--- The window frame is the client's own answer (a lazy global, so read here and
--- never at load); the recorder's live session is the fallback -- a scan cannot
--- run outside the house. nil is a DIFFERENT fact from false and the refusal
--- says so. Logic/Posting.lua owns the only `AuctionFrame` read in src/; this
--- file deliberately does not spell the Classic name.
local function AHOpen()
    local frame = rawget(_G, "AuctionHouseFrame")
    if type(frame) == "table" and type(frame.IsShown) == "function" then
        local ok, shown = pcall(frame.IsShown, frame)
        if ok then return shown and true or false end
    end
    local market = ns.Market
    if type(market) == "table" and type(market.Status) == "function" then
        local ok, st = pcall(market.Status)
        if ok and type(st) == "table" and type(st.session) == "string" then
            if st.session ~= "none" then return true end
        end
    end
    return nil
end

--- copper -> "1g 20s 03c" (the addon's own money voice; a half copper is not a
--- price, so the value is rounded once, here).
local function Money(copper)
    local n = tonumber(copper)
    if not n then return "?" end
    n = math.floor(n + 0.5)
    local g = math.floor(n / 10000)
    local s = math.floor((n % 10000) / 100)
    local c = n % 100
    if g > 0 then return ("%dg %02ds"):format(g, s) end
    if s > 0 then return ("%ds %02dc"):format(s, c) end
    return ("%dc"):format(c)
end

--- The guardrail multiple. A SETTING: ns.db.buy.mult, clamped to something a
--- player could mean (1..20), default B.MAX_MARKET_MULT. Never a literal in the
--- comparison -- changing the setting changes the gate with no code change.
function B.Mult()
    local db = type(ns.db) == "table" and ns.db or nil
    local buy = type(db) == "table" and db.buy
    local v = type(buy) == "table" and Num(buy.mult) or nil
    if not v or v < 1 then return B.MAX_MARKET_MULT end
    if v > 20 then return 20 end
    return v
end

--- The house keys the recorder's saved table carries -- the keys only, no scan is
--- read or touched. nil when the recorder has no table at all.
--- READ-ONLY: this is the same saved table M.Scans reads, peeked at for its keys
--- because the recorder exports no "list my houses" reader.
local function StoredHouses()
    local db = type(ns.db) == "table" and ns.db or nil
    local m = type(db) == "table" and db.market
    local houses = type(m) == "table" and m.houses
    return type(houses) == "table" and houses or nil
end

--- The newest series the recorder has for `id`, across the houses it actually
--- stored. QM-156: M.Series(id) with no house reads houses[state.house or
--- "unknown"], and a fresh session on the bank alt has state.house = nil -- so a
--- scan recorded under the house the recorder had resolved was invisible and
--- every item refused with "the recorder has not scanned it", even though 11
--- scans (2.4 MB) were sitting in the save. The house it HAS beats the house it
--- wishes it had: the live house first, then the newest line any house holds.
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

--- QM-172: the price source's CURRENT answer as a market line -- Midas's
--- `GetCurrentPrice`, Auctionator as the fallback: what a buy costs RIGHT NOW,
--- for when the recorder has no line of its own. nil plus the caller's sentence
--- when neither source has a number (the sentences did not change).
local function SourceLine(id, why)
    local prices = ns.Prices
    if type(prices) ~= "table" or type(prices.Quote) ~= "function" then return nil, why end
    local ok, quote = pcall(prices.Quote, id, nil, "current")
    if not ok or type(quote) ~= "table" then return nil, why end
    local unit = Num(quote.unit)
    if not unit or unit <= 0 then return nil, why end
    local age = Num(quote.ageDays) and (quote.ageDays * 86400) or nil
    local kind = quote.source == "Midas" and "midas current" or "auctionator current"
    return { unit = unit, kind = kind, t = nil, age = age, source = quote.source }
end

--- The recorder's market line for one item: the newest scan that saw it, priced
--- at its 5th unit (what a FEW units cost -- exactly this card's case) with the
--- cheapest lot as the fallback. nil + a sentence when there is no usable line.
--- QM-172: when the recorder has no line (or no usable price in it) the PRICE
--- SOURCE answers with its current price -- a shortfall BUY's ceiling is "what
--- buying costs now", and that number exists even before the recorder scanned.
--- QM-251: the LIVE source is asked FIRST and the stored series only second.
--- The recorder is retired (Logic/Market.lua): a saved scan's age is not a
--- live-market age and no rescan can refresh it, so it must never outrank the
--- price the player can see today. A stored line comes back `frozen = true`.
--- READ-ONLY: Market.Series reads the saved table and asks the client nothing.
function B.MarketLine(itemID)
    local id = tonumber(itemID)
    if not id then return nil, "no item" end
    local market = ns.Market
    if type(market) ~= "table" or type(market.Series) ~= "function" then
        return SourceLine(id, "the market recorder is not loaded")
    end
    local noLine = "no market line for it: the recorder has not scanned it"
    local live = SourceLine(id, noLine)
    if live then return live end
    local series = NewestSeries(market, id)
    if type(series) ~= "table" or #series == 0 then return nil, noLine end
    local last = series[#series]
    local d5, min = Num(last.d5), Num(last.min)
    local unit, kind = d5, "5th unit"
    if not unit or unit <= 0 then unit, kind = min, "min" end
    if not unit or unit <= 0 then return nil, "the newest scan has no usable price" end
    local t = Num(last.t) or 0
    local now = Epoch()
    local age = (now > 0 and t > 0) and (now - t) or nil
    return { unit = unit, kind = kind, t = t, age = age, frozen = true }
end

-- --------------------------------------------------------------------- the floor

--- The bank alt's name, by the same rule the rest of the addon uses
--- (ns.Alts:Bank()).
local function BankName()
    local alts = ns.Alts
    if type(alts) ~= "table" or type(alts.Bank) ~= "function" then return nil end
    local ok, name = pcall(alts.Bank, alts)
    if ok and type(name) == "string" and name ~= "" then return name end
    return nil
end

--- The quotient behind B.Shortfall: what the floors want, what the account can
--- already route, and the bank alt's holding (carried for /fac debug and for the
--- WINDOW's own sentence, never added to the answer).
---
--- QM-199: the facts behind B.Shortfall, from the ONE demand pass
--- (`Judge.Demand`, the per-toon STOCK floors, QM-196's model). Floors are per
--- CHARACTER now, so one item's row carries:
---   floor   the biggest per-toon hold asked for (what the row is drawn against)
---   demand  the sum of the holds (units the toons want in total)
---   held    the sum of what those toons already hold
---   want    the sum of each toon's own gap -- the units to BUY
---   toons   one { name, floor, held, gap } per toon that asks for it
---   A short 3 + B short 4, one of them holding 5 of its 4 -> 3 wanted.
--- nil + why when nobody wants it, or when Syndicator cannot say what SOME toon
--- holds: "unknown" is never 0, and buying against a number nobody could read is
--- how gold disappears.
local function Quotient(dem, itemID)
    local id = tonumber(itemID)
    if not id then return nil, "no item" end
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.Demand) ~= "function" then
        return nil, "the demand pass is not loaded"
    end
    if dem == nil then
        local ok, got = pcall(judge.Demand)
        if not ok or type(got) ~= "table" then return nil, "the demand pass threw" end
        dem = got
    end
    local list = type(dem.byItem) == "table" and dem.byItem[id] or nil
    if type(list) ~= "table" or #list == 0 then
        return nil, "no floor is set for it"
    end
    local floor, demand, held, want, blind = 0, 0, 0, 0, 0
    local toons = {}
    for _, d in ipairs(list) do
        local f = tonumber(d.floor) or 0
        if f > floor then floor = f end
        demand = demand + f
        if d.held == nil then
            blind = blind + 1
        else
            local h = tonumber(d.held) or 0
            held = held + h
            want = want + math.max(0, f - h)
        end
        toons[#toons + 1] = { name = d.toon, floor = f, held = d.held, gap = d.gap }
    end
    if blind > 0 then
        -- One unreadable toon makes the whole row "cannot say": the units it
        -- needs are unknown, so the number the BUY press would act on is a guess.
        return nil, "Syndicator cannot say how much a toon holds (off or still warming up)"
    end
    return { id = id, floor = floor, demand = demand, held = held,
        want = math.floor(want), low = want > 0, toons = toons }
end

--- How many units the account's per-toon floors are SHORT of `itemID` -- what
--- the buy button would need to purchase. Judge.Demand's own gaps, summed, so
--- the number the BUY rows act on and the number /fac debug prints cannot
--- disagree.
--- Returns number|nil, why. nil = "cannot say" (no floor set for it, or
--- Syndicator is off), which is never the same answer as 0.
function B.Shortfall(itemID)
    local q, why = Quotient(nil, itemID)
    if not q then return nil, why end
    return q.want
end

--- The whole quotient behind B.Shortfall, for /fac debug: the per-toon holds,
--- the demand and the gaps. nil + why when it cannot be answered. READ-ONLY:
--- every reader here is a read.
function B.Detail(itemID)
    local q, why = Quotient(nil, itemID)
    if not q then return nil, why end
    return q
end

-- ------------------------------------------------------------------- live rows
-- One shape for both markets, cheapest first by unit price:
--   { kind = "commodity"|"item", auctionID, quantity, unit, total }
-- A commodity row's `unit` is the listing's unit price and `total` is computed
-- for the quantity taken; an item row's `total` is its buyout for the WHOLE
-- stack and `unit` is that divided by the stack (so a big stack sorts honestly).

--- The commodity listings the client has cached for `id`. Returns rows (possibly
--- empty), how many the client says it has.
local function CommodityRows(id)
    local n = Num(ns.Call("C_AuctionHouse.GetNumCommoditySearchResults", id))
    if not n or n <= 0 then return {}, 0 end
    local rows = {}
    for i = 1, n do
        local row = ns.Call("C_AuctionHouse.GetCommoditySearchResultInfo", id, i)
        local unit = type(row) == "table" and Num(row.unitPrice) or nil
        local qty = type(row) == "table" and Num(row.quantity) or nil
        if unit and unit > 0 and qty and qty > 0 then
            rows[#rows + 1] = { kind = "commodity", auctionID = Num(row.auctionID),
                quantity = math.floor(qty), unit = unit }
        elseif type(row) == "table" then
            S.unreadable = S.unreadable + 1
        end
    end
    return rows, n
end

--- The item (non-commodity) auctions the client has cached for `id`. A bid-only
--- auction has no buyout and cannot be bought now, so it is skipped.
local function ItemRows(id)
    local key = ns.Call("C_AuctionHouse.MakeItemKey", id, 0, 0, 0)
    if type(key) ~= "table" then return {}, 0, nil end
    local n = Num(ns.Call("C_AuctionHouse.GetNumItemSearchResults", key))
    if not n or n <= 0 then return {}, 0, key end
    local rows = {}
    for i = 1, n do
        local row = ns.Call("C_AuctionHouse.GetItemSearchResultInfo", key, i)
        local buyout = type(row) == "table" and Num(row.buyoutAmount) or nil
        local qty = type(row) == "table" and Num(row.quantity) or nil
        if buyout and buyout > 0 and qty and qty > 0 then
            rows[#rows + 1] = { kind = "item", auctionID = Num(row.auctionID),
                quantity = math.floor(qty), total = buyout, unit = buyout / qty }
        elseif type(row) == "table" then
            S.unreadable = S.unreadable + 1
        end
    end
    return rows, n, key
end

local function SortRows(rows)
    table.sort(rows, function(a, b)
        if a.unit == b.unit then return a.quantity < b.quantity end
        return a.unit < b.unit
    end)
    return rows
end

--- Cheapest-first fill of `want` units from sorted rows. A commodity listing can
--- be bought in PART; an item auction cannot, so a whole stack that overshoots is
--- only taken when no smaller stack can cover the rest.
--- Returns the plan, or nil + a sentence naming what the market is missing.
local function Plan(id, want, rows, source)
    local plan = { itemID = id, want = want, units = 0, cost = 0, minUnit = nil,
        rows = {}, source = source, overshoot = false }
    local remaining = want
    for i = 1, #rows do
        if remaining <= 0 then break end
        local r = rows[i]
        if r.kind == "commodity" then
            local take = remaining < r.quantity and remaining or r.quantity
            plan.rows[#plan.rows + 1] = { kind = "commodity", auctionID = r.auctionID,
                quantity = take, unit = r.unit, total = take * r.unit }
            plan.cost = plan.cost + take * r.unit
            plan.units = plan.units + take
            remaining = remaining - take
        else
            -- An item auction is sold as a WHOLE stack: take it when it fits,
            -- and when it would overshoot, only if no later stack can cover the
            -- rest of the want (else the plan pays for units nobody asked for).
            local skip = false
            if r.quantity > remaining then
                for j = i + 1, #rows do
                    if rows[j].quantity <= remaining then skip = true break end
                end
            end
            if not skip then
                plan.rows[#plan.rows + 1] = { kind = "item", auctionID = r.auctionID,
                    quantity = r.quantity, total = r.total, unit = r.unit }
                plan.cost = plan.cost + r.total
                plan.units = plan.units + r.quantity
                if r.quantity > remaining then plan.overshoot = true end
                remaining = remaining - r.quantity
            end
        end
    end
    if #plan.rows == 0 then
        return nil, "the market lists none of it right now"
    end
    plan.minUnit = plan.rows[1].unit
    if plan.units < want then
        return nil, ("the market lists only %d of the %d units"):format(plan.units, want)
    end
    return plan
end

--- QM-179: the ONE spelling of "nobody has issued the search yet". Quote composes
--- it, B.Unqueried reads it; a second copy of these words anywhere in src/ is how
--- the press's ask goes silently dead on a reword.
local NO_LISTINGS = "no live listings: ask the auction house for it first"

--- One sentence for the last refusal, and the counters the Dump prints.
local function Refuse(why)
    S.refusals = S.refusals + 1
    S.last, S.lastKind = why, "quote"
    return nil, why
end

--- The cheapest live listings that cover `want` units, or nil + a sentence.
--- Reads what the client already cached: nil, "no live listings: ask the auction
--- house for it first" means nobody has issued the search yet (B.Ask does).
--- READ-ONLY: never issues a query, never touches a listing.
function B.Quote(itemID, want)
    local id = tonumber(itemID)
    local n = Num(want)
    if not id then return Refuse("no item") end
    if not n or n <= 0 then return Refuse("nothing to quote: want is 0") end
    n = math.floor(n)
    local ah = rawget(_G, "C_AuctionHouse")
    if type(ah) ~= "table" then
        return Refuse("no auction house API on this client")
    end
    local crows, ccount = CommodityRows(id)
    local plan, why
    if #crows > 0 then
        plan, why = Plan(id, n, SortRows(crows), "commodity")
    else
        local irows, icount, key = ItemRows(id)
        if #irows > 0 then
            plan, why = Plan(id, n, SortRows(irows), "item")
        elseif (ccount or 0) + (icount or 0) == 0 then
            -- The client caches nothing: did it ever answer a search at all?
            local has = type(key) == "table"
                and ns.Call("C_AuctionHouse.HasSearchResults", key)
            if has then
                why = "the market lists none of it right now"
            else
                why = NO_LISTINGS
            end
        else
            why = "the market lists none of it right now"
        end
    end
    if not plan then return Refuse(why) end
    S.quotes = S.quotes + 1
    S.lastQuote = plan
    return plan
end

--- Ask the auction house for this item's live listings (a SEARCH, not a
--- purchase). The results land in the client's cache and the client's own events
--- say when (ITEM_SEARCH_RESULTS_ADDED / COMMODITY_SEARCH_RESULTS_RECEIVED);
--- the UI card re-quotes on those. Refuses with its own sentence when the house
--- is closed, the toon is in combat, or the same item was asked a second ago.
function B.Ask(itemID)
    local id = tonumber(itemID)
    if not id then return false, "no item" end
    local ah = rawget(_G, "C_AuctionHouse")
    if type(ah) ~= "table" or type(ah.SendSearchQuery) ~= "function" then
        return false, "no auction house search API on this client"
    end
    local open = AHOpen()
    if open == nil then return false, "cannot tell whether the auction house is open" end
    if open == false then return false, "the auction house is not open" end
    if InCombat() then return false, "in combat" end
    if type(ah.IsThrottledMessageSystemReady) == "function" then
        local ok, ready = pcall(ah.IsThrottledMessageSystemReady)
        if ok and ready == false then return false, "the auction house is not ready" end
    end
    local now = ns.Now()
    local last = S.asks[id]
    if last and now > 0 and (now - last) < B.ASK_GAP then
        return false, "asked a moment ago: wait a second"
    end
    local key = ns.Call("C_AuctionHouse.MakeItemKey", id, 0, 0, 0)
    if type(key) ~= "table" then return false, "the client cannot build an item key" end
    local ok, called = ns.PCall("C_AuctionHouse.SendSearchQuery", key, {}, false)
    if not ok or not called then return false, "the client refused the search" end
    S.asks[id] = now
    S.asked = S.asked + 1
    return true
end

--- QM-179: does this refusal mean "the client was never asked"? The press reads
--- it so the sentence "ask the auction house for it first" is kept as a promise
--- instead of a full stop. Exact compare: the sentence is composed here, once.
function B.Unqueried(why)
    return type(why) == "string" and why == NO_LISTINGS
end

--- QM-179: the promise behind that sentence -- issue the ONE search the refusal
--- names. B.Ask is the ask (never a purchase) and keeps its own per-item gap, so
--- a second press inside it answers false and nothing is hammered. Returns true
--- only when the client really took the query; the caller keeps its row either
--- way and says what happened.
function B.AskUnqueried(itemID, why)
    if not B.Unqueried(why) then return false end
    return B.Ask(itemID) == true
end

-- ------------------------------------------------------------------ pre-flight

--- The price ceiling in copper per unit for `itemID`, or nil + the sentence that
--- says which input was missing. `maxUnit` (the player's own cap) wins; otherwise
--- B.Mult() x the recorder's market line, and a line that is too old is refused
--- rather than used.
local function Cap(itemID, maxUnit)
    local own = Num(maxUnit)
    if own and own > 0 then
        return own, nil, nil, "your cap"
    end
    local line, why = B.MarketLine(itemID)
    if not line then return nil, why end
    local age = line.age
    if age and age > B.LINE_MAX_AGE then
        -- QM-251: the two ages are different facts. A live line's age can be
        -- refreshed by a scan, so the advice is to rescan. The retired
        -- recorder's store stopped ageing in QM-174 and nothing writes it any
        -- more, so its age must never wear the live sentence's advice.
        local sentence = line.frozen
            and ("the saved market scan for it is %d days old and the recorder is "
                .. "retired: Facteur cannot price a buy from it")
            or ("the market line is %d days old: rescan before buying")
        return nil, sentence:format(math.floor(age / 86400)), line, "market line"
    end
    local mult = B.Mult()
    local text = mult == math.floor(mult) and ("%d"):format(mult) or ("%.1f"):format(mult)
    return line.unit * mult, nil, line, text .. "x"
end

--- THE gates, one stable sentence each, in this order: nothing to buy, combat,
--- the house, the live quote, the price ceiling. Returns ok, why, plan. It never
--- acts: no search is issued (B.Ask does that) and no purchase is made at all.
function B.PreFlight(itemID, want, maxUnit)
    local id = tonumber(itemID)
    if not id then return false, "no item" end
    local n, why = Num(want), nil
    if n == nil then
        -- No want passed: ask the floors. An UNKNOWN shortfall keeps its own
        -- sentence -- "nobody is short" and "cannot say who is short" are
        -- different facts and only one of them means "buy nothing".
        n, why = B.Shortfall(id)
    end
    n = n and math.floor(n) or 0
    if not why then
        if n <= 0 then
            why = "nothing to buy: no floor is short of it"
        elseif InCombat() then
            why = "in combat"
        else
            local open = AHOpen()
            if open == nil then
                why = "cannot tell whether the auction house is open"
            elseif open == false then
                why = "the auction house is not open"
            end
        end
    end
    local plan
    if not why then
        local q, qwhy = B.Quote(id, n)
        if not q then why = qwhy else plan = q end
    end
    if not why then
        local cap, capWhy, line, capText = Cap(id, maxUnit)
        if not cap then
            why = capWhy
        elseif plan.minUnit > cap then
            -- Two different facts: the player's own cap, or the market multiple.
            -- Naming which one fired is the QM-053 rule.
            if line then
                why = ("the cheapest unit %s is over the %s cap %s (market line %s)")
                    :format(Money(plan.minUnit), capText, Money(cap), Money(line.unit))
            else
                why = ("the cheapest unit %s is over your cap %s")
                    :format(Money(plan.minUnit), Money(cap))
            end
        end
    end
    if why then
        S.last, S.lastKind = why, "preflight"
        return false, why
    end
    S.passes = S.passes + 1
    S.lastQuote = plan
    return true, nil, plan
end

--- The sentence of the last refusal (nil before the first). Read-only.
function B.Last() return S.last end

--- EVERY item the account's per-toon floors are short of right now -- the buy
--- surface's ONE list, whatever the market can price (QM-156). One row per item
--- some toon wants, in the demand's own order:
---   { id, floor, want, demand, held, toons, line, why }
--- `want` is the summed gap (the units to buy), `toons` the per-character
--- breakdown the row can hover. `line` is the recorder's newest market line for
--- it, or nil. `why` is the gate sentence that would refuse the purchase today
--- and is nil when nothing stands in the way -- an item the market cannot price
--- is LISTED with that sentence, never dropped (QM-053's naming rule); the row's
--- BUY press is what turns the sentence into a refusal.
--- READ-ONLY and idempotent: it quotes nothing (B.Quote is the reader that moves
--- the session counters), so a Dump can print it twice byte-identically.
function B.List()
    local out = {}
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.Demand) ~= "function" then
        return out, nil
    end
    local ok, dem = pcall(judge.Demand)
    if not ok or type(dem) ~= "table" or type(dem.order) ~= "table" then
        return out, type(dem) == "table" and dem or nil
    end
    for i = 1, #dem.order do
        local q = Quotient(dem, dem.order[i])
        if q and q.want > 0 then
            local line, lineWhy = B.MarketLine(q.id)
            out[#out + 1] = {
                id = q.id, floor = q.floor, want = q.want, demand = q.demand,
                held = q.held, toons = q.toons,
                line = line and type(line) == "table" and line or nil,
                why = (not line) and lineWhy or nil,
            }
        end
    end
    return out, dem
end

--- Everything /fac debug says about the buy logic, as data. READ-ONLY and
--- idempotent: it reads module state and Judge's memoised pass, never the client.
function B.Status()
    local out = { rows = {}, quotes = S.quotes, refusals = S.refusals,
        asked = S.asked, passes = S.passes, unreadable = S.unreadable,
        last = S.last, lastKind = S.lastKind, quote = S.lastQuote,
        mult = B.Mult(), maxAge = B.LINE_MAX_AGE }
    -- QM-156: the rows ARE B.List, the same list the buy surface reads, so a
    -- `short items=N` that disagrees with what is drawn cannot be written.
    local rows, pass = B.List()
    out.rows = rows
    out.short = #rows
    if type(pass) == "table" and type(pass.unknown) == "table" and #pass.unknown > 0 then
        out.unknown = #pass.unknown
    end
    return out
end

--- The card's "asked ONCE" hatch for the suite: forget the session state.
--- Nothing in the addon calls it.
function B.Reset()
    S.quotes, S.refusals, S.asked, S.passes = 0, 0, 0, 0
    S.last, S.lastKind, S.lastQuote = nil, nil, nil
    S.asks, S.unreadable = {}, 0
end

ns.Buy = B
