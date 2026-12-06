-- Logic/Posting.lua
-- QM-132: posting an auction from the AH panel, STEP ONE -- the arithmetic and
-- the gates, and NOT one call that spends money.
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

-- --------------------------------------------------------------------- duration

--- The client's duration answer, asked ONCE a session:
---   { hours = SET_A|SET_B, rule = "ratio"|"fallback", d1 = copper, d3 = copper }
--- `probe` is what to ask the client WITH ({ itemID = n, qty = n, location = ? }):
--- the deposit ratio is a property of the set, not of the item, so the first
--- row that can answer answers for the session. Nothing is a hard requirement:
--- no C_AuctionHouse, a nil return, a refusal or a secret all read "fallback".
local function Resolve(probe)
    if state.resolved then return state.resolved end
    local out = { hours = SET_A, rule = "fallback", d1 = nil, d3 = nil }
    local ah = rawget(_G, "C_AuctionHouse")
    probe = type(probe) == "table" and probe or {}
    local asked = false
    if type(ah) == "table" then
        local qty = Num(probe.qty) or 1
        local id = Num(probe.itemID)
        local fn, arg
        if id and type(ah.CalculateCommodityDeposit) == "function" then
            fn, arg = ah.CalculateCommodityDeposit, id
        elseif probe.location ~= nil and type(ah.CalculateItemDeposit) == "function" then
            fn, arg = ah.CalculateItemDeposit, probe.location
        end
        if fn and arg ~= nil then
            asked = true
            local ok1, d1 = pcall(fn, arg, 1, qty)
            local ok3, d3 = pcall(fn, arg, 3, qty)
            d1, d3 = ok1 and Num(d1) or nil, ok3 and Num(d3) or nil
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
            end
        end
    end
    -- NEVER memoise an answer the client was not asked for: a caller with no
    -- item to ask about (a dump, a price before the panel drew a row) must not
    -- freeze `fallback` for the session -- the first real probe still asks.
    if asked then state.resolved = out end
    return out
end

--- The duration this toon would post at, against the client's set:
---   { index = 1..3, hours = 2|8|12|24|48, set = "2/8/24"|"12/24/48",
---     rule = "ratio"|"fallback", d1 = copper|nil, d3 = copper|nil }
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
    }
end

--- The card's "asked ONCE" hatch: the stub suite needs several ratios in one
--- process. Nothing in the addon calls it.
function P.Reset()
    state.resolved = nil
    state.last = nil
    state.pending = false
end

-- --------------------------------------------------------------------- deposits

--- An ItemLocation for the row's own stack, or nil. ItemLocation is a client
--- table with a constructor field, not a plain global function: looked up, pcall'd.
local function Location(row)
    if type(row) ~= "table" then return nil end
    if row.location ~= nil then return row.location end
    local bag, slot = Num(row.bag), Num(row.slot)
    local api = rawget(_G, "ItemLocation")
    if bag == nil or slot == nil or type(api) ~= "table"
        or type(api.CreateFromBagAndSlot) ~= "function" then
        return nil
    end
    local ok, loc = pcall(api.CreateFromBagAndSlot, bag, slot)
    return ok and loc or nil
end

--- What posting this row would cost in deposit, at `index`, for the row's units:
--- copper or nil (never 0 for "unknown"). Commodity first -- that is the call
--- that takes an itemID -- then the item form with a location.
function P.Deposit(row, index)
    local ah = rawget(_G, "C_AuctionHouse")
    if type(ah) ~= "table" or type(row) ~= "table" then return nil end
    local qty = Num(row.qty or row.count) or 1
    local i = Num(index) or 1
    local id = Num(row.itemID or row.id)
    if id and type(ah.CalculateCommodityDeposit) == "function" then
        local ok, v = pcall(ah.CalculateCommodityDeposit, id, i, qty)
        v = ok and Num(v) or nil
        if v then return v end
    end
    local loc = Location(row)
    if loc ~= nil and type(ah.CalculateItemDeposit) == "function" then
        local ok, v = pcall(ah.CalculateItemDeposit, loc, i, qty)
        v = ok and Num(v) or nil
        if v then return v end
    end
    return nil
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
--- Returns { ok, unit, qty, deposit, reason, floor, floorWhy }
---   unit      copper per unit, already undercut, never above the row's quote
---   deposit   the deposit the client quoted for these units (0 when unknown)
---   reason    nil when ok; "no price", "vendor 1g 20s > price 1g 10s",
---              "deposit 18s + cut 5s > price 20s"
---   floor     copper per unit of the money floor that governs (0 = none)
---   floorWhy  "vendor"|"deposit"|nil -- which floor fired
function P.Quote(row, settings, shift)
    local s = type(settings) == "table" and settings or P.Settings()
    local quote = Num(row and (row.ahPrice or row.ahUnit or row.price))
    local qty = Num(row and (row.qty or row.count)) or 1
    local out = { ok = false, unit = nil, qty = qty, deposit = 0, reason = nil,
        floor = 0, floorWhy = nil }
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
    local revenue = unit * qty
    local cut = math.floor(revenue * AH_CUT + 0.5)
    local cost = deposit + cut

    local vendor = Num(row and (row.vendor or row.sellPrice)) or 0
    local minVendor = s.minVendor
    if minVendor == nil then minVendor = true end
    -- The governing floor, per unit: what one unit has to beat to be worth it.
    local perUnitDeposit = qty > 0 and math.ceil(cost / qty) or cost
    out.floor = math.max(vendor, perUnitDeposit)

    if minVendor and vendor > 0 and unit < vendor then
        out.floorWhy = "vendor"
        out.reason = ("vendor %s > price %s"):format(Money(vendor), Money(unit))
        if not shift then return out end
    end
    if revenue < cost then
        out.floorWhy = out.floorWhy or "deposit"
        out.reason = ("deposit %s + cut %s > price %s"):format(
            Money(deposit), Money(cut), Money(revenue))
        if not shift then return out end
    end

    out.ok = true
    out.reason = nil
    return out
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
    local bag, slot = Num(row and row.bag), Num(row and row.slot)
    local container = rawget(_G, "C_Container")
    local get = type(container) == "table" and container.GetContainerItemInfo or nil
    if bag == nil or slot == nil or type(get) ~= "function" then return false end
    local ok, item = pcall(get, bag, slot)
    if not ok or type(item) ~= "table" then return false end
    return item.isLocked == true
end

--- Is the auction house's window open? AUCTION_HOUSE_SHOW/CLOSED is what the
--- recorder tracks; the frame is the client's own truth.
local function AHOpen()
    local frame = rawget(_G, "AuctionFrame")
    if type(frame) == "table" and type(frame.IsShown) == "function" then
        local ok, shown = pcall(frame.IsShown, frame)
        if ok then return shown and true or false end
    end
    local market = ns.Market
    if type(market) == "table" and type(market.Status) == "function" then
        local ok, st = pcall(market.Status)
        if ok and type(st) == "table" and type(st.session) == "string"
            and st.session ~= "none" then
            return true
        end
    end
    return nil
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

--- Everything the eight gates look at, gathered once. `row` is the drawn row
--- (it decides the units and the slot); `units` is re-read from the bags.
function P.Context(row)
    local s = P.Settings()
    local id = Num(row and (row.itemID or row.id))
    local held = row and BagUnits(id) or nil
    local want = Num(row and (row.qty or row.count)) or 0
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
    elseif not ctx.ahOpen then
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

--- The first row the panel drew with the `auction` verdict, as the probe's input.
--- Nil when nothing is drawn: the line then says what it can and no more.
local function AuctionRow()
    local judge = ns.Judge
    local last = type(judge) == "table" and judge.last
    local rows = type(last) == "table" and last.rows
    if type(rows) ~= "table" then return nil end
    for i = 1, #rows do
        local e = rows[i]
        if type(e) == "table" and e.verdict == "auction" then return e end
    end
    return nil
end

local function Yes(v, unknownText)
    if v == nil then return unknownText or "n/a" end
    return v and "yes" or "no"
end

--- ONE chat line, nothing posted: the client's own answers to the three
--- questions a real post needs (spec §6). Returns the line as well, so the
--- Diagnostics menu (and the suite) read exactly what was said.
function P.Probe(row)
    row = row or AuctionRow()
    local probed = {
        itemID = Num(row and (row.itemID or row.id)),
        qty = Num(row and (row.qty or row.count)),
        location = Location(row),
    }
    local dur = P.Duration(probed)
    local commodity = Commodity(row)
    local ready = Ready()
    local line = ("post probe: set=%s (rule=%s) deposit(1)=%s deposit(3)=%s"
        .. " commodity=%s ahOpen=%s ready=%s combat=%s"):format(
        dur.set, dur.rule,
        -- A dash, never "nil": the probe's answer is pasted into a report, and
        -- /fac debug has the same rule (a dump that says `nil` reads as a bug).
        dur.d1 and tostring(math.floor(dur.d1)) or "-",
        dur.d3 and tostring(math.floor(dur.d3)) or "-",
        type(commodity) == "boolean" and tostring(commodity) or "unknown",
        Yes(AHOpen(), "no"), Yes(ready), InCombat() and "yes" or "no")
    if type(ns.Print) == "function" then pcall(ns.Print, line) end
    return line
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
    }
end

ns.Posting = P
