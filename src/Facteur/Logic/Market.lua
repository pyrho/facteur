-- Logic/Market.lua
-- QM-125: the auction-house scan recorder.
--
-- Facteur cannot remember a market it never saw. A full auction-house scan is
-- the only chance to read the ladder as it stood, and the client throws it away
-- as soon as the next scan replaces it. So this module only LISTENS: it never
-- asks the client for a scan (the client refuses a second full scan inside
-- 15 minutes, per account), it never posts, bids or buys, and it never touches
-- a protected frame.
--
-- When the full scan the player already starts (Auctionator's Scan button, or
-- his autoscan) delivers its results, the recorder reads them, packs a compact
-- history and appends ONE record per scan to ns.db.market.
--
-- Design notes worth keeping:
--   * ONE module. M is the whole market namespace; the analysis cards add
--     functions here. A second file would mean a second set of the three
--     wirings (toc / run.js / runall.sh) for no gain.
--   * NO table per auction. A 56,000-auction scan used to be ~280,000 tables /
--     48 MB in the addon this format is modelled on; here each item owns
--     parallel arrays of numbers and the strings are built once, at the end,
--     with table.concat.
--   * A record is written ATOMICALLY: the scan table is complete before it is
--     appended, so a /reload mid-scan leaves nothing half-written.
--   * Every returned value is checked with issecretvalue before any arithmetic:
--     on Forever a secret number throws when you add or compare it, and the
--     auction is skipped and counted instead.
--   * hooksecurefunc cannot be undone, so every entry point re-checks the flag:
--     turning the recorder off costs one table read per event and does no work.

local _, ns = ...

local M = {}

-- Everything tunable lives in ONE table: a module-level constant costs an
-- upvalue in every function that reads it, and the Lua 5.1 budget is per
-- function (60, we stay under 40).
local K = {
    -- CJ's measured lesson: the server sends a replicate list in batches, so a
    -- scan once sat at exactly 1024 with a 2 s wait. 4 s of an unchanged count
    -- is what "the scan has arrived" means here.
    stable = 4,
    -- One recorded scan per house per 10 minutes. Duplicate events and a late
    -- second scan request must not store the same market twice.
    gap = 600,
    -- Slice budget in milliseconds. CJ computes a quarter of the frame time and
    -- clamps it to 2-6 ms; 16001 has no GetFrameTime (wow_api_diff, flavor
    -- forever: NOT AVAILABLE), so there is no frame duration to take a share of
    -- and the clamp's 4 ms default IS the budget. Stated, not guessed.
    bdefault = 4,
    -- Auctions per slice when the client has no debugprofilestop.
    batch = 300,
    maxAge = 14 * 86400,
    maxScans = 60,
    -- The real cap. Measured on a realistic scan (56,000 auctions / 2,500
    -- items / a 150-item watchlist) in tools/harness/market.lua block [10]:
    -- 115 KB of strings per scan (60 KB aggregates + 55 KB ladders). 14 days at
    -- 3 scans a day = 42 scans = 4.8 MB, and 8 MB still holds a market twice
    -- that size, so the cap bounds the file without ever biting a normal week.
    bytes = 8 * 1024 * 1024,
    watchDays = 30,
    ladderMult = 1.5,
    ladderMax = 40,
    unknown = "unknown",
}

--- What is going on right now. One table, so a chunk-local read is one upvalue
--- in the function that needs it and two functions can never disagree.
local state = {
    frame = nil,        -- the event frame
    events = false,     -- the three AH events are registered (flag on)
    hook = false,       -- the post-hook on the scan request is installed
    ah = false,         -- AUCTION_HOUSE_SHOW has been seen
    session = nil,      -- the scan in progress
    seq = 0,            -- scan id counter (a cancelled run is invalidated by id)
    last = nil,         -- the last record this session committed
    err = nil,          -- why the last attempt did not store (nil when it did)
    mode = "none",      -- "replicate" once a full scan has been seen
    house = nil,        -- the house key of the last session
    watch = nil,        -- the watchlist set of the session in progress
    pending = 0,        -- scheduled callbacks that have not fired yet
    secret = nil,       -- cached issecretvalue (nil = not asked yet)
}

--- The events the recorder needs. Registered only while the flag is on; the
--- frame itself always listens for ADDON_LOADED, which is how the flag is read
--- (the saved table is bound there, never at file scope).
local EVENTS = { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "REPLICATE_ITEM_LIST_UPDATE" }

-- ------------------------------------------------------------------ small helpers

--- Wall clock, epoch seconds. time() always exists on the client; 0 means "no
--- clock", and a record stamped 0 is never pruned by age (it cannot be dated).
local function Epoch()
    local fn = rawget(_G, "time")
    if type(fn) == "function" then
        local ok, t = pcall(fn)
        if ok and tonumber(t) then return math.floor(tonumber(t)) end
    end
    return 0
end

--- issecretvalue, resolved once. nil on a client without it (nothing to hide).
local function SecretFn()
    if state.secret == nil then
        local fn = rawget(_G, "issecretvalue")
        state.secret = type(fn) == "function" and fn or false
    end
    return state.secret or nil
end

--- Is this value one of Forever's secret values? A secret number throws on
--- arithmetic and comparison, so it is checked BEFORE tonumber(). A probe that
--- throws is treated as secret: that is the fail-closed direction.
local function Secret(v)
    local fn = SecretFn()
    if not fn then return false end
    local ok, s = pcall(fn, v)
    if not ok then return true end
    return s and true or false
end

--- The three client calls, resolved ONCE per scan: a hot loop of 56,000
--- auctions must not walk a dotted name per auction. Absent pieces answer nil,
--- which disables the FEATURE (no recording), never the module.
local function Api()
    local ah = rawget(_G, "C_AuctionHouse")
    if type(ah) ~= "table" then return nil end
    local count, info, band = ah.GetNumReplicateItems, ah.GetReplicateItemInfo,
        ah.GetReplicateItemTimeLeft
    if type(count) ~= "function" or type(info) ~= "function" then return nil end
    return { count = count, info = info, band = type(band) == "function" and band or nil }
end

--- debugprofilestop as a plain function, or nil when the client has none (the
--- fixed-batch path). Called directly in the loop: this is a native, and one
--- pcall per auction would cost more than the budget it is measuring.
local function Clock()
    local fn = rawget(_G, "debugprofilestop")
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn)
    if ok and tonumber(v) then return fn end
    return nil
end

--- Is the auction house open? AuctionHouseFrame is a lazy global (nil at
--- login), so the AUCTION_HOUSE_SHOW flag is the fallback.
local function AHOpen()
    local frame = rawget(_G, "AuctionHouseFrame")
    if type(frame) == "table" and type(frame.IsShown) == "function" then
        local ok, shown = pcall(frame.IsShown, frame)
        if ok then return shown and true or false end
    end
    return state.ah
end

--- The saved market table, or nil when there is none yet (never created by a
--- reader: /fac debug must not write).
local function Market()
    local db = ns.db
    if type(db) ~= "table" then return nil end
    local m = db.market
    if type(m) ~= "table" then return nil end
    return m
end

--- The saved market table, created lazily. Only the recorder (and the
--- diagnostics switch that turns it on) calls this.
local function MarketNew()
    local db = ns.db
    if type(db) ~= "table" then return nil end
    local m = db.market
    if type(m) ~= "table" then
        m = { v = 1, houses = {}, watch = {} }
        db.market = m
    end
    if type(m.houses) ~= "table" then m.houses = {} end
    if type(m.watch) ~= "table" then m.watch = {} end
    m.v = 1
    return m
end

--- The house key Auctionator files its own scans under, or "unknown" -- and the
--- caller says so in /fac debug rather than pretending it has a house.
local function HouseKey()
    local prices = ns.Prices
    if type(prices) == "table" and type(prices.HouseKey) == "function" then
        local ok, key = pcall(prices.HouseKey)
        if ok and type(key) == "string" and key ~= "" then return key end
    end
    return K.unknown
end

--- A 16-bit hash of an owner name: enough to tell two sellers apart on the
--- ladder without storing every name in the file. 0 means "no owner name".
local function Hash16(name)
    if type(name) ~= "string" or name == "" then return 0 end
    local h = 5381
    for i = 1, #name do h = (h * 33 + name:byte(i)) % 65536 end
    return h
end

-- --------------------------------------------------------------- pack / unpack
-- ONE format, one place. The recorder packs with these and M.Series/M.Ladder
-- unpack with the same functions, so a decoder bug corrupts nothing silently.

--- agg: ";id:min:n:units:median:d5;id:...;" -- every item the scan saw.
--- `list` = { { id, min, n, units, median, d5 }, ... }
function M.AggPack(list)
    local parts = {}
    for i = 1, #(list or {}) do
        local it = list[i]
        parts[i] = ("%d:%d:%d:%d:%d:%d"):format(it.id, it.min, it.n, it.units, it.median, it.d5)
    end
    if #parts == 0 then return "" end
    return ";" .. table.concat(parts, ";") .. ";"
end

local function AggFields(seg)
    local id, rest = seg:match("^(%d+):(.+)$")
    if not id then return nil end
    local min, n, units, median, d5 = rest:match("^(%-?%d+):(%d+):(%d+):(%-?%d+):(%-?%d+)$")
    if not min then return nil end
    return tonumber(id), tonumber(min), tonumber(n), tonumber(units), tonumber(median), tonumber(d5)
end

--- The string as a map { [itemID] = { min, n, units, median, d5 } }. A corrupt
--- or partial string decodes to what it can and never throws.
function M.AggUnpack(str)
    local out = {}
    if type(str) ~= "string" then return out end
    for seg in str:gmatch(";([^;]+)") do
        local id, min, n, units, median, d5 = AggFields(seg)
        if id then
            out[id] = { min = min, n = n, units = units, median = median, d5 = d5 }
        end
    end
    return out
end

--- One item out of one stored string, without unpacking the whole scan.
local function AggFind(str, id)
    if type(str) ~= "string" or type(id) ~= "number" then return nil end
    for seg in str:gmatch(";([^;]+)") do
        local got, min, n, units, median, d5 = AggFields(seg)
        if got == id then return { min = min, n = n, units = units, median = median, d5 = d5 } end
    end
    return nil
end

--- lad: ";id=unit:count:own:band:mine,unit:count:...;id=...;" -- the WATCHLIST
--- items only, the lots ascending by unit price.
--- `list` = { { id, lots = { {unit, count, own, band, mine}, ... } }, ... }
--- `band` is nil when the client would not say (stored as "-").
function M.LadPack(list)
    local parts = {}
    for i = 1, #(list or {}) do
        local it = list[i]
        local lots = {}
        for j = 1, #(it.lots or {}) do
            local l = it.lots[j]
            lots[j] = ("%d:%d:%d:%s:%d"):format(l[1], l[2], l[3] or 0,
                l[4] ~= nil and tostring(l[4]) or "-", l[5] or 0)
        end
        parts[i] = it.id .. "=" .. table.concat(lots, ",")
    end
    if #parts == 0 then return "" end
    return ";" .. table.concat(parts, ";") .. ";"
end

--- The string as a map { [itemID] = { {unit, count, own, band, mine}, ... } }.
function M.LadUnpack(str)
    local out = {}
    if type(str) ~= "string" then return out end
    for seg in str:gmatch(";([^;]+)") do
        local id, rest = seg:match("^(%d+)=(.+)$")
        id = tonumber(id)
        if id then
            local lots = {}
            for lot in rest:gmatch("[^,]+") do
                local u, c, o, b, m = lot:match("^(%d+):(%d+):(%d+):([^:]+):([01])$")
                if u then
                    lots[#lots + 1] = { tonumber(u), tonumber(c), tonumber(o), tonumber(b), tonumber(m) }
                end
            end
            out[id] = lots
        end
    end
    return out
end

local function LadFind(str, id)
    if type(str) ~= "string" or type(id) ~= "number" then return nil end
    for seg in str:gmatch(";([^;]+)") do
        local got, rest = seg:match("^(%d+)=(.+)$")
        if tonumber(got) == id then
            local lots = {}
            for lot in rest:gmatch("[^,]+") do
                local u, c, o, b, m = lot:match("^(%d+):(%d+):(%d+):([^:]+):([01])$")
                if u then
                    lots[#lots + 1] = { tonumber(u), tonumber(c), tonumber(o), tonumber(b), tonumber(m) }
                end
            end
            return lots
        end
    end
    return nil
end

-- ------------------------------------------------------------------- aggregates

--- Lot indices sorted by unit price (ties keep their read order). One closure per
--- item, and it captures only the unit array.
local function LotSort(u)
    local order = {}
    for i = 1, #u do order[i] = i end
    table.sort(order, function(a, b)
        if u[a] == u[b] then return a < b end
        return u[a] < u[b]
    end)
    return order
end

--- min, listings, units, the UNIT-WEIGHTED median and the depth-5 price, read
--- off the sorted lots. `median` is the unit price where the cumulative units
--- first reach half the units listed; `d5` is where they first reach 5 (the
--- last price when the item lists fewer than 5 units).
local function Aggregate(u, c, order)
    local n = #order
    if n == 0 then return nil end
    local units = 0
    for i = 1, n do units = units + c[i] end
    local min = u[order[1]]
    local cum, median, d5 = 0, nil, nil
    for i = 1, n do
        local k = order[i]
        cum = cum + c[k]
        if not median and cum * 2 >= units then median = u[k] end
        if not d5 and cum >= 5 then d5 = u[k] end
    end
    local last = u[order[n]]
    return min, n, units, median or last, d5 or last
end

--- The watchlist ladder: the lots within 1.5x the cheapest (or the 40 cheapest,
--- whichever comes first), ascending. `own` is the owner hash, `mine` 1 when the
--- owner is one of the player's own characters.
local function Ladder(u, c, o, b, mine, order, min)
    local lots, cap = {}, K.ladderMult * min
    for i = 1, #order do
        local k = order[i]
        if u[k] > cap or #lots >= K.ladderMax then break end
        lots[#lots + 1] = { u[k], c[k], o[k] or 0, b[k], mine[k] or 0 }
    end
    return lots
end

--- The record for the scan that just finished. Pure: it reads `run` and returns
--- a complete table (or nil), so nothing is half-written if this throws.
local function Build(run)
    local ids, count = {}, 0
    for id in pairs(run.u) do
        count = count + 1
        ids[count] = id
    end
    if count == 0 then return nil end
    table.sort(ids)
    local agg, lad, watched = {}, {}, 0
    for i = 1, count do
        local id = ids[i]
        local u, c = run.u[id], run.c[id]
        local order = LotSort(u)
        local min, n, units, median, d5 = Aggregate(u, c, order)
        agg[i] = { id = id, min = min, n = n, units = units, median = median, d5 = d5 }
        if run.o[id] then
            watched = watched + 1
            lad[#lad + 1] = { id = id, lots = Ladder(u, c, run.o[id], run.b[id], run.m[id], order, min) }
        end
    end
    return {
        t = run.epoch,
        auctions = run.read,
        items = count,
        watch = watched,
        ms = math.floor(run.ms + 0.5),
        wf = math.floor((run.worst or 0) * 10 + 0.5) / 10,
        secret = run.secret,
        skipped = run.skipped,
        agg = M.AggPack(agg),
        lad = M.LadPack(lad),
    }
end

-- -------------------------------------------------------------------- retention

local function ScanBytes(scan)
    return #(scan.agg or "") + #(scan.lad or "")
end

--- Age, count and bytes. Oldest first, every time. Runs after each commit so the
--- saved variable can never grow past K.bytes.
local function Prune(m, now)
    local all = {}
    for _, h in pairs(m.houses) do
        local scans = type(h) == "table" and h.scans
        if type(scans) ~= "table" then scans = {} end
        local keep = {}
        for i = 1, #scans do
            local sc = scans[i]
            local t = tonumber(sc.t) or 0
            if now <= 0 or t <= 0 or (now - t) <= K.maxAge then keep[#keep + 1] = sc end
        end
        if #keep > K.maxScans then
            local cut, trimmed = #keep - K.maxScans, {}
            for i = cut + 1, #keep do trimmed[#trimmed + 1] = keep[i] end
            keep = trimmed
        end
        h.scans = keep
        for i = 1, #keep do all[#all + 1] = { sc = keep[i], t = tonumber(keep[i].t) or 0 } end
    end
    local total = 0
    for i = 1, #all do total = total + ScanBytes(all[i].sc) end
    if total <= K.bytes then return total end
    table.sort(all, function(a, b) return a.t < b.t end)
    local dropped = {}
    for i = 1, #all do
        if total <= K.bytes then break end
        total = total - ScanBytes(all[i].sc)
        dropped[all[i].sc] = true
    end
    for _, h in pairs(m.houses) do
        local scans = h.scans
        if type(scans) == "table" then
            local keep = {}
            for i = 1, #scans do
                if not dropped[scans[i]] then keep[#keep + 1] = scans[i] end
            end
            h.scans = keep
        end
    end
    return total
end

--- Append the finished record. One assignment, after the table is complete.
local function Commit(rec)
    if not M.Enabled() then return false, "the recorder was turned off" end
    local m = MarketNew()
    if not m then return false, "no saved variables" end
    local key = state.house or K.unknown
    local house = m.houses[key]
    if type(house) ~= "table" then
        house = { scans = {} }
        m.houses[key] = house
    end
    if type(house.scans) ~= "table" then house.scans = {} end
    local scans = house.scans
    local last = scans[#scans]
    if type(last) == "table" and rec.t > 0 then
        local t = tonumber(last.t)
        if t and (rec.t - t) < K.gap then
            return false, "inside 10 minutes of the previous scan"
        end
    end
    scans[#scans + 1] = rec
    Prune(m, rec.t)
    state.last = rec
    return true
end

-- ------------------------------------------------------------------- watchlist

--- Item ids in the playing character's bags -- the fallback when Syndicator is
--- not there. One walk at session start, never per auction.
local function BagIDs()
    local ids = {}
    local c = rawget(_G, "C_Container")
    if type(c) ~= "table" or type(c.GetContainerNumSlots) ~= "function"
        or type(c.GetContainerItemInfo) ~= "function" then
        return ids
    end
    for bag = 0, 4 do
        local ok, slots = pcall(c.GetContainerNumSlots, bag)
        if ok and tonumber(slots) then
            for slot = 1, tonumber(slots) do
                local oki, info = pcall(c.GetContainerItemInfo, bag, slot)
                local id = oki and type(info) == "table" and tonumber(info.itemID)
                if id then ids[id] = true end
            end
        end
    end
    return ids
end

--- The player's own names (the roster plus the playing character), for `mine`.
local function OwnNames()
    local names = {}
    local synd = ns.Synd
    if type(synd) == "table" and type(synd.Names) == "function" then
        local ok, list = pcall(synd.Names)
        if ok and type(list) == "table" then
            for i = 1, #list do names[#names + 1] = list[i] end
        end
    end
    if type(ns.PlayerName) == "function" then
        local ok, me = pcall(ns.PlayerName)
        if ok and type(me) == "string" and me ~= "" then names[#names + 1] = me end
    end
    return names
end

--- The watchlist set for a session: everything any character holds, everything
--- with an order or a hold, plus everything already watched (sticky for 30 days
--- after it last qualified). Built ONCE at session start.
local function WatchSet(now)
    local set = {}
    local m = MarketNew()
    if not m then return set end
    local held = nil
    local synd = ns.Synd
    if type(synd) == "table" and type(synd.HeldIDs) == "function" then
        local ok, ids = pcall(synd.HeldIDs)
        if ok then held = ids end
    end
    if type(held) == "table" then
        for id in pairs(held) do
            local n = tonumber(id)
            if n then set[n] = true end
        end
    else
        for id in pairs(BagIDs()) do set[id] = true end
    end
    local orders = ns.Orders
    if type(orders) == "table" and type(orders.Rows) == "function" then
        local ok, rows = pcall(orders.Rows, orders)
        if ok and type(rows) == "table" then
            for i = 1, #rows do
                local id = tonumber(type(rows[i]) == "table" and rows[i].itemID)
                if id then set[id] = true end
            end
        end
    end
    for id in pairs(set) do m.watch[id] = now end
    for id, at in pairs(m.watch) do
        local n = tonumber(id)
        at = tonumber(at) or 0
        if not n then
            m.watch[id] = nil
        elseif now > 0 and at > 0 and (now - at) > K.watchDays * 86400 then
            m.watch[id] = nil
        else
            set[n] = true
        end
    end
    return set
end

--- Is this house's last recorded scan inside the 10-minute gap?
local function TooSoon(now)
    local m = Market()
    if not m or type(m.houses) ~= "table" then return false end
    local house = m.houses[state.house or K.unknown]
    local scans
    if type(house) == "table" then scans = house.scans end
    local last
    if type(scans) == "table" then last = scans[#scans] end
    local t
    if type(last) == "table" then t = tonumber(last.t) end
    return t ~= nil and now > 0 and (now - t) < K.gap
end

-- ---------------------------------------------------------------------- session

--- A scan session. nil while the recorder is off -- that is the ONE place the
--- flag is obeyed, so a hook that cannot be removed can never do work.
local function Begin(why)
    if not M.Enabled() then return nil end
    local now = Epoch()
    if TooSoon(now) then
        state.err = "inside 10 minutes of the previous scan"
        return nil
    end
    state.seq = state.seq + 1
    local s = { id = state.seq, why = why, started = now, epoch = now, state = "waiting", count = 0 }
    state.session = s
    state.house = HouseKey()
    state.watch = WatchSet(now)
    state.err = nil
    return s
end

local function Abort(s, why)
    if not s then return end
    if state.session == s then state.session = nil end
    s.state = "cancelled"
    state.err = why
end

--- The frame budget for one slice: 4 ms (see K.bdefault -- 16001 has no
--- GetFrameTime to take a share of).
local function Budget()
    return K.bdefault
end

local Finish, Slice, Schedule, Pump, Check, Arm, Install

--- Read ONE auction (index is the client's 0-based index) into the run's flat
--- arrays. Skipped and secret auctions are counted, never thrown.
local function ReadOne(api, run, i)
    local ok, _name, _tex, count, _q, _use, _lvl, _lt, _minBid, _minInc,
        buyout, _bid, _hb, _bidder, owner, _ownerFull, _sale, itemID = pcall(api.info, i)
    if not ok then
        run.skipped = run.skipped + 1
        return
    end
    run.read = run.read + 1
    if Secret(count) or Secret(buyout) or Secret(itemID) or Secret(owner) then
        run.secret = run.secret + 1
        return
    end
    local c, b, id = tonumber(count), tonumber(buyout), tonumber(itemID)
    if not c or not b or not id or c <= 0 or b <= 0 or id <= 0 then
        run.skipped = run.skipped + 1
        return
    end
    local unit = math.floor(b / c)
    if unit <= 0 then
        run.skipped = run.skipped + 1
        return
    end
    local u = run.u[id]
    if not u then
        u = {}
        run.u[id] = u
        run.c[id] = {}
    end
    local k = #u + 1
    u[k] = unit
    run.c[id][k] = c
    if run.watch[id] then
        local o = run.o[id]
        if not o then
            o = {}
            run.o[id] = o
            run.b[id] = {}
            run.m[id] = {}
        end
        o[k] = Hash16(owner)
        local band
        if api.band then
            local okb, v = pcall(api.band, i)
            if okb and not Secret(v) and tonumber(v) then band = math.floor(tonumber(v)) end
        end
        run.b[id][k] = band
        local mine = 0
        if type(owner) == "string" and owner ~= "" then
            for n = 1, #run.names do
                if ns.SameToon(owner, run.names[n]) then mine = 1 break end
            end
        end
        run.m[id][k] = mine
    end
end

--- The finished run becomes ONE record, or nothing at all.
Finish = function(s, run)
    if state.session ~= s then return end
    state.session = nil
    s.state = "done"
    local rec = Build(run)
    if not rec then
        state.err = "nothing to store"
        return
    end
    local ok, why = Commit(rec)
    state.err = ok and nil or why
end

--- Schedule the next slice. The token is the session itself: a cancelled
--- session's callback fires, sees state.session ~= s and does nothing, so no
--- chain can outlive the scan it belonged to.
Schedule = function(s, run)
    local timer = rawget(_G, "C_Timer")
    if type(timer) ~= "table" or type(timer.After) ~= "function" then return false end
    state.pending = state.pending + 1
    local ok = pcall(timer.After, 0, function()
        state.pending = state.pending - 1
        Pump(s, run)
    end)
    if not ok then
        state.pending = state.pending - 1
        return false
    end
    return true
end

--- One budgeted slice. Returns true when more auctions remain.
Slice = function(s, run)
    if state.session ~= s or run.id ~= s.id or s.state ~= "reading" then return false end
    local clock = Clock()
    local t0 = clock and clock() or nil
    local ok, err = pcall(function()
        local budget = Budget()
        local batch = 0
        while run.i < run.total do
            local i = run.i
            run.i = i + 1
            ReadOne(run.api, run, i)
            batch = batch + 1
            if run.i >= run.total then break end
            if clock then
                local now = clock()
                if now and (now - t0) >= budget then break end
            elseif batch >= K.batch then
                break
            end
        end
    end)
    local spent = 0
    if clock then
        local now = clock()
        if now and t0 then spent = now - t0 end
    end
    run.ms = run.ms + spent
    if spent > run.worst then run.worst = spent end
    if not ok then
        Abort(s, "a slice failed: " .. tostring(err))
        return false
    end
    if run.i >= run.total then
        Finish(s, run)
        return false
    end
    return true
end

Pump = function(s, run)
    while state.session == s and s.state == "reading" do
        local more = Slice(s, run)
        if not more then return end
        if Schedule(s, run) then return end
        -- No C_Timer on this client: keep reading in this frame rather than
        -- leaving a half-read scan behind. (The client always has C_Timer.)
    end
end

local function StartReading(s, total)
    s.state = "reading"
    local run = {
        id = s.id, total = total, i = 0, read = 0, secret = 0, skipped = 0,
        u = {}, c = {}, o = {}, b = {}, m = {},
        api = Api(), names = OwnNames(), watch = state.watch or {},
        epoch = Epoch(), ms = 0, worst = 0,
    }
    if not run.api then
        Abort(s, "no auction house api")
        return
    end
    Pump(s, run)
end

--- The count has not moved for 4 s: the scan has arrived. One re-arm is allowed
--- per change, so a scan that is still growing simply waits again.
Check = function(s)
    local api = Api()
    if not api then
        Abort(s, "no auction house api")
        return
    end
    local ok, count = pcall(api.count)
    if not ok or type(count) ~= "number" or Secret(count) then return end
    if count <= 0 then return end
    if count ~= s.count then
        s.count = count
        Arm(s)
        return
    end
    StartReading(s, count)
end

--- Re-arm the stability timer.
Arm = function(s)
    local timer = rawget(_G, "C_Timer")
    if type(timer) ~= "table" or type(timer.After) ~= "function" then return false end
    state.pending = state.pending + 1
    local ok = pcall(timer.After, K.stable, function()
        state.pending = state.pending - 1
        if state.session ~= s or s.state ~= "waiting" then return end
        Check(s)
    end)
    if not ok then
        state.pending = state.pending - 1
        return false
    end
    return true
end

-- -------------------------------------------------------------------- listening

--- A replicate list update: the scan is arriving. Open a session if the request
--- happened before the hook was in, and re-arm the stability timer.
local function Update()
    if not M.Enabled() then return end
    local api = Api()
    if not api then return end
    local ok, count = pcall(api.count)
    if not ok or type(count) ~= "number" or Secret(count) then return end
    state.mode = "replicate"
    local s = state.session
    if not s then
        if not AHOpen() then return end
        s = Begin("event")
        if not s then return end
    end
    if s.state ~= "waiting" then return end
    s.count = count
    Arm(s)
end

--- The post-hook on the scan request: the player (or Auctionator's autoscan)
--- asked for a full scan. We never make this call ourselves.
local function OnRequested()
    if not M.Enabled() then return end
    state.mode = "replicate"
    state.ah = true
    local s = state.session
    if s then Abort(s, "a newer scan was requested") end
    Begin("requested")
end

--- Register the three AH events (idempotent) and install the post-hook. The hook
--- is installed once per session; hooksecurefunc has no reverse.
Install = function()
    if not state.frame then return false end
    if not state.events then
        for i = 1, #EVENTS do
            pcall(state.frame.RegisterEvent, state.frame, EVENTS[i])
        end
        state.events = true
    end
    if state.hook then return true end
    local ah = rawget(_G, "C_AuctionHouse")
    local hook = rawget(_G, "hooksecurefunc")
    if type(ah) ~= "table" or type(hook) ~= "function" then return false end
    local ok = pcall(hook, ah, "ReplicateItems", OnRequested)
    state.hook = ok and true or false
    return state.hook
end

--- Unregister the events and cancel the scan in flight. The hook stays (it
--- cannot be removed) and does nothing: Begin and Update check the flag first.
local function Uninstall()
    Abort(state.session, "the recorder was turned off")
    if state.events and state.frame then
        for i = 1, #EVENTS do
            pcall(state.frame.UnregisterEvent, state.frame, EVENTS[i])
        end
        state.events = false
    end
end

local function OnEvent(_, event, addon)
    if event == "ADDON_LOADED" then
        if addon == "Facteur" then M.Apply() end
    elseif event == "AUCTION_HOUSE_SHOW" then
        state.ah = true
        if M.Enabled() then Install() end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        state.ah = false
        Abort(state.session, "the auction house closed")
    elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
        Update()
    end
end

-- ----------------------------------------------------------------------- public

--- Is the recorder on? The flag is read from the saved table every time: there
--- is no cached copy that can go stale behind a /reload.
function M.Enabled()
    local db = ns.db
    local flags = type(db) == "table" and db.flags
    return type(flags) == "table" and flags.recorder == true
end

--- Turn the recorder on or off and apply it at once. Returns the new state.
function M.SetFlag(on)
    local db = ns.db
    if type(db) ~= "table" then return false end
    if type(db.flags) ~= "table" then db.flags = {} end
    db.flags.recorder = on and true or false
    M.Apply()
    return db.flags.recorder
end

function M.Apply()
    if M.Enabled() then return Install() end
    Uninstall()
    return false
end

--- The stored scans of one house (oldest first). READ-ONLY: the list belongs to
--- the saved table and no caller may edit it.
function M.Scans(house)
    local m = Market()
    if not m or type(m.houses) ~= "table" then return {} end
    local h = m.houses[house or state.house or K.unknown]
    local scans = type(h) == "table" and h.scans
    if type(scans) ~= "table" then return {} end
    return scans
end

--- One item's aggregate history for a house, oldest first:
--- { { t, min, n, units, median, d5 }, ... }
function M.Series(itemID, house)
    local id = tonumber(itemID)
    local out = {}
    if not id then return out end
    local scans = M.Scans(house)
    for i = 1, #scans do
        local rec = AggFind(scans[i].agg, id)
        if rec then
            out[#out + 1] = { t = scans[i].t, min = rec.min, n = rec.n, units = rec.units,
                median = rec.median, d5 = rec.d5 }
        end
    end
    return out
end

--- Scan `i`'s ladder for a watchlist item: { {unit, count, own, band, mine}, ... }
--- ascending by unit price, or nil when the item was not on the watchlist then.
function M.Ladder(itemID, house, i)
    local id = tonumber(itemID)
    if not id then return nil end
    local scans = M.Scans(house)
    local scan = scans[tonumber(i) or 0]
    if type(scan) ~= "table" then return nil end
    return LadFind(scan.lad, id)
end

--- Everything /fac debug prints, as data. READ-ONLY and idempotent: it asks the
--- client nothing, so two dumps of the same second are byte-identical and no
--- ns.Call counter moves.
function M.Status()
    local m = Market()
    local scans, bytes, watch = 0, 0, 0
    if m and type(m.houses) == "table" then
        for _, h in pairs(m.houses) do
            local list = type(h) == "table" and type(h.scans) == "table" and h.scans or {}
            for i = 1, #list do
                scans = scans + 1
                bytes = bytes + ScanBytes(list[i])
            end
        end
    end
    if m and type(m.watch) == "table" then
        for _ in pairs(m.watch) do watch = watch + 1 end
    end
    local last = state.last
    local age
    if type(last) == "table" then
        local now, t = Epoch(), tonumber(last.t)
        if now > 0 and t and t > 0 then age = now - t end
    end
    local s = state.session
    return {
        on = M.Enabled(),
        hook = state.hook and true or false,
        house = state.house,
        mode = state.mode,
        session = s and s.state or "none",
        seen = s and s.count or 0,
        pending = state.pending,
        scans = scans,
        bytes = bytes,
        cap = K.bytes,
        watch = watch,
        last = last,
        age = age,
        err = state.err,
    }
end

--- Read auction 0 of the CURRENT replicate list and say what the client put
--- there. ONE line through ns.Print, no storage: this is how the player answers
--- "is owner filled in on this client" without typing a slash command.
function M.Probe()
    local ah = rawget(_G, "C_AuctionHouse")
    local line
    if type(ah) ~= "table" or type(ah.GetNumReplicateItems) ~= "function" then
        line = "scan probe: this client has no C_AuctionHouse"
    else
        local ok, total = pcall(ah.GetNumReplicateItems)
        total = ok and tonumber(total) or nil
        if not total or total <= 0 then
            line = "scan probe: the replicate list is empty (no full scan this session)"
        elseif type(ah.GetReplicateItemInfo) ~= "function" then
            line = "scan probe: no GetReplicateItemInfo on this client"
        else
            local oki, _name, _tex, count, _q, _use, _lvl, _lt, _minBid, _minInc,
                buyout, _bid, _hb, _bidder, owner, ownerFull, _sale, itemID, allInfo =
                pcall(ah.GetReplicateItemInfo, 0)
            local band = "-"
            if type(ah.GetReplicateItemTimeLeft) == "function" then
                local okb, v = pcall(ah.GetReplicateItemTimeLeft, 0)
                if okb and tonumber(v) then band = tostring(math.floor(tonumber(v))) end
            end
            local secret = (Secret(count) or Secret(buyout) or Secret(itemID) or Secret(owner))
                and "YES" or "no"
            if not oki then
                line = "scan probe: GetReplicateItemInfo(0) refused"
            else
                line = ("scan probe: n=%s count=%s buyout=%s owner=%s ownerFull=%s hasAllInfo=%s band=%s secret=%s item=%s"):format(
                    tostring(total), tostring(count), tostring(buyout),
                    owner == nil and "nil" or tostring(owner),
                    ownerFull == nil and "nil" or tostring(ownerFull),
                    tostring(allInfo), band, secret, tostring(itemID))
            end
        end
    end
    if type(ns.Print) == "function" then pcall(ns.Print, line) end
    return line
end

-- The frame exists from load: ADDON_LOADED is how the saved table (and the
-- flag in it) is read. The AH events are registered only while the flag is on.
-- Named so the suites (and /fac debug's frame report) can find it.
state.frame = CreateFrame("Frame", "FacteurMarketFrame")
state.frame:RegisterEvent("ADDON_LOADED")
state.frame:SetScript("OnEvent", OnEvent)

ns.Market = M
