-- Logic/Market.lua
-- QM-174: the market RECORDER is retired -- Midas owns market data now.
--
-- What this module was (QM-125..QM-170): it listened to the full auction-house
-- scan the player started, packed a history into ns.db.market.houses, and fed
-- the AH panel's trend strips and the tooltip's market lines. Midas stores
-- prices permanently, charts them and syncs scans, so the scan observer, the
-- slicing reader, the stability watch, the verify pass and the storage write
-- path are GONE (QM-174), and the stored scans are the history QM-173 hands to
-- Midas (RegisterImportSource).
--
-- QM-175: the own-auction log is retired too -- Midas keeps the ledger and
-- answers GetTradeStats (`/midas trades`), so the log's records, events and
-- API went with it, and M.PurgeRetired drops the `market.posts` rows an older
-- save still carries.
--
-- What it still is:
--   * the READ side of the stored scans -- M.Scans, M.Series, the packed
--     `agg` decoder and its QM-170 memo -- which Logic/Buy.lua and
--     Logic/Posting.lua still read as one rung of their price chain (Midas,
--     then Auctionator, are asked through ns.Prices);
--   * the one-way Midas import (QM-173).
-- It never asks the client for a scan, posts, bids or buys, and never touches
-- a protected frame. Nothing here WRITES a scan any more: the stored scans
-- stop ageing and are no longer pruned (a follow-up card removes the table once
-- Midas has acknowledged the import).
--
-- Design notes worth keeping:
--   * Every returned value is checked with issecretvalue before any
--     arithmetic: on Forever a secret number throws when you add or compare it.
--   * hooksecurefunc cannot be undone, so every entry point re-checks the flag.

local _, ns = ...

local M = {}

-- Everything tunable lives in ONE table: a module-level constant costs an
-- upvalue in every function that reads it, and the Lua 5.1 budget is per
-- function (60, we stay under 40).
local K = {
    -- QM-170: the decoded-read memo (below, at AggBuild). One sparse id index
    -- per stored scan, built on first touch and reused: 2 numbers per 8
    -- segments, measured 65 KB for the player's 380 KB / 15,000-item scan. The
    -- `{ [id] = { min, n, units, median, d5 } }` shape costs 6.4 MB for that
    -- same scan (89 MB over 14), so the cap is what keeps addon memory flat:
    -- 64 entries covers one house's history without thrashing, and 400k
    -- indexed segments is ~1.7 MB at the measured 4.3 bytes per segment.
    aggMemo = 64,
    aggItems = 400000,
    unknown = "unknown",
}

--- What is going on right now. One table, so a chunk-local read is one upvalue
--- in the function that needs it and two functions can never disagree.
local state = {
    frame = nil,        -- the event frame
    secret = nil,       -- cached issecretvalue (nil = not asked yet)
}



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

--- The saved market table, or nil when there is none yet (never created by a
--- reader: /fac debug must not write).
local function Market()
    local db = ns.db
    if type(db) ~= "table" then return nil end
    local m = db.market
    if type(m) ~= "table" then return nil end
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

-- --------------------------------------------------------------- pack / unpack
-- ONE format, one place. M.AggPack/M.LadPack are the writers (QM-174: only the
-- suites call them now) and M.Series and the log unpack with the same decoders,
-- so a decoder bug corrupts nothing silently.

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

-- ------------------------------------------- QM-170: the decoded-read memo
-- A stored scan is ONE packed `agg` string (the player's largest: 379,614
-- chars, ~15,000 items) and every reader used to walk the WHOLE string per item
-- (AggFind). The AH panel asks M.Series for six rows times EVERY stored scan on
-- every redraw -- the client's addon CPU profiler showed Facteur at 83% and 7
-- fps. Measured on a real Lua 5.1 with a 401 KB / 15,000-item string: 84 such
-- lookups over 14 scans cost 1.8 SECONDS per draw.
--
-- The string is packed in ASCENDING id order (Build sorts before it packs), so
-- ONE light walk builds a sparse id -> byte-offset index -- two numbers per
-- AGG_STRIDE segments, measured 65 KB for that scan -- and a lookup binary-
-- searches to the one block that can hold the id and parses at most AGG_STRIDE
-- segments: 1.8 ms for the same 84 lookups. One build costs 13.5 ms, so a cold
-- first draw over 14 scans pays ~190 ms ONCE per session.
--
-- The memo is SESSION-SIDE and keyed by the scan TABLE, never written on the
-- record: the saved record is serialised wholesale, so a field on it would be
-- persisted. It is bounded twice (K.aggMemo entries, K.aggItems indexed
-- segments) and it drops the index of any scan the saved lists no longer hold,
-- so a pruned or replaced scan frees its index instead of holding it to /reload.
local AGG_STRIDE = 8
local AggMemo = {}
local aggHeld, aggCounted, aggBuilds, aggWalks = 0, 0, 0, 0

--- Drop ONE index and keep the budget counters honest.
local function AggDrop(key)
    local ent = AggMemo[key]
    if not ent then return end
    AggMemo[key] = nil
    aggHeld = aggHeld - 1
    aggCounted = aggCounted - (tonumber(ent.count) or 0)
end

--- Drop the indexes of scans the saved table no longer holds: a prune, a
--- replaced record (Commit writes a NEW table into the slot) and a house
--- dropped by hand all land here. READ-ONLY over the saved table; it runs once
--- per build, never per lookup, so a draw never pays for it.
local function AggSweep()
    if aggHeld == 0 then return end
    local m = Market()
    if type(m) ~= "table" or type(m.houses) ~= "table" then return end
    local live, any = {}, false
    for _, h in pairs(m.houses) do
        local scans = type(h) == "table" and h.scans
        if type(scans) == "table" then
            any = true
            for i = 1, #scans do live[scans[i]] = true end
        end
    end
    if not any then return end
    for k in pairs(AggMemo) do
        if not live[k] then AggDrop(k) end
    end
end

--- Still over budget with 60+ live scans? Evict in hash order. The cap is a
--- bound on MEMORY, not a promise that every stored scan stays decoded.
local function AggTrim()
    while aggHeld > 0 and (aggHeld > K.aggMemo or aggCounted > K.aggItems) do
        local dropped = false
        for k in pairs(AggMemo) do AggDrop(k); dropped = true; break end
        if not dropped then return end
    end
end

--- The index of one packed string: every AGG_STRIDE-th segment's first id and
--- byte offset, ascending, plus a `clean` flag. `clean` is the ONLY thing that
--- licenses the binary search: a string that is not cleanly ascending (a
--- duplicate id, an unparsable segment) keeps the old linear walk, so a corrupt
--- or hand-edited record answers exactly what AggFind answered.
local function AggBuild(str)
    local sp, count, last, clean = {}, 0, nil, true
    local pos = 1
    while true do
        local s = str:find(";", pos, true)
        if not s then break end
        local e = str:find(";", s + 1, true)
        if not e then break end        -- an unterminated tail: gmatch stops there too
        count = count + 1
        -- EVERY segment's id is read, not only each block head: a descent or a
        -- duplicate INSIDE a block would put an id where the binary search does
        -- not look, and that is the one way this index may not be trusted.
        local id = tonumber(str:match("^(%d+):", s + 1))
        if not id or (last and id <= last) then clean = false end
        if count % AGG_STRIDE == 1 then
            if id then
                sp[#sp + 1] = id
                sp[#sp + 1] = s + 1
            else
                clean = false
            end
        end
        if id then last = id end
        pos = e
    end
    if count == 0 or #sp == 0 then clean = false end
    return { src = str, sp = sp, count = count, clean = clean }
end

--- The memo entry for one stored scan, built on first touch and validated
--- against the string it was built from, so a record whose `agg` changed is
--- rebuilt instead of answered from a stale index.
local function AggIndex(scan)
    if type(scan) ~= "table" then return nil end
    local str = scan.agg
    if type(str) ~= "string" or str == "" then return nil end
    local ent = AggMemo[scan]
    if ent and ent.src == str then return ent end
    AggSweep()
    ent = AggMemo[scan]
    if ent and ent.src == str then return ent end      -- the sweep kept it
    local ix = AggBuild(str)
    aggBuilds = aggBuilds + 1
    if ent then
        aggCounted = aggCounted - (tonumber(ent.count) or 0)
        ent.src, ent.sp, ent.count, ent.clean = ix.src, ix.sp, ix.count, ix.clean
        aggCounted = aggCounted + ix.count
        return ent
    end
    AggMemo[scan] = ix
    aggHeld = aggHeld + 1
    aggCounted = aggCounted + ix.count
    AggTrim()
    return ix
end

--- One item out of one STORED scan, through its memo. Same answer as
--- AggFind(scan.agg, id), same hole semantics (no record -> nil).
local function AggOf(scan, id)
    if type(id) ~= "number" then return nil end
    local ent = AggIndex(scan)
    if not ent then return nil end
    local str = ent.src
    if not ent.clean then
        aggWalks = aggWalks + 1                       -- the old path: dirty records only
        return AggFind(str, id)
    end
    local sp = ent.sp
    local lo, hi = 1, #sp / 2
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if sp[mid * 2 - 1] <= id then lo = mid else hi = mid - 1 end
    end
    local pos = sp[lo * 2]
    for _ = 1, AGG_STRIDE do
        local e = str:find(";", pos, true)
        if not e then return nil end
        local got, min, n, units, median, d5 = AggFields(str:sub(pos, e - 1))
        if got == id then
            return { min = min, n = n, units = units, median = median, d5 = d5 }
        end
        pos = e + 1
    end
    return nil
end

--- QM-170 diagnostics, READ-ONLY and idempotent (no write, no counter moved):
--- how many stored strings were DECODED (one per scan per session, normally),
--- how many lookups still took the whole-string walk (a dirty record), and what
--- the memo holds right now. The market suite pins the 1-build-per-scan rule
--- through this instead of through /fac debug, whose lines are pinned exactly.
function M.AggCache()
    local entries, items = 0, 0
    for _, ent in pairs(AggMemo) do
        entries = entries + 1
        items = items + (tonumber(ent.count) or 0)
    end
    return { builds = aggBuilds, walks = aggWalks, entries = entries, items = items,
        cap = K.aggMemo, itemCap = K.aggItems }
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

--- QM-175: the own-auction log's records, dropped from a player's saved table
--- once. The log kept them at `market.posts` beside the byte counter it capped
--- them by (`market.postsBytes`); nothing reads either now, so the first load
--- after the retirement deletes them instead of carrying dead rows in every
--- save forever. Idempotent, and a no-op on a save that never had them: it only
--- ever REMOVES, so a reader still sees a market table it can trust.
local function PurgeRetired()
    local m = Market()
    if type(m) ~= "table" then return false end
    local had = m.posts ~= nil or m.postsBytes ~= nil
    m.posts, m.postsBytes = nil, nil
    return had
end

local function OnEvent(_, event, a1)
    -- QM-175: the own-auction log's events went with the log. The one event
    -- this frame still needs is ADDON_LOADED, which registers the Midas import
    -- (and catches Midas itself loading after us).
    if event ~= "ADDON_LOADED" then return end
    if a1 == "Facteur" then
        -- QM-175: db is bound by now (Core/Core.lua registers first), so the
        -- log's retired records can go before anything reads the market table.
        PurgeRetired()
        M.RegisterMidasImport()
    elseif a1 == "Midas" then
        M.RegisterMidasImport()
    end
end


-- ----------------------------------------------------------------------- public

--- Is the stored-scan median switch on? The `recorder` key predates QM-174
--- (the scan recorder); QM-175 leaves it gating Logic/Posting.lua's median
--- rung. Read from the saved table every time: no cached copy goes stale.
function M.Enabled()
    local db = ns.db
    local flags = type(db) == "table" and db.flags
    return type(flags) == "table" and flags.recorder == true
end

--- Turn the stored-scan median switch on or off. Returns the new state.
function M.SetFlag(on)
    local db = ns.db
    if type(db) ~= "table" then return false end
    if type(db.flags) ~= "table" then db.flags = {} end
    db.flags.recorder = on and true or false
    return db.flags.recorder
end

--- QM-175: drop the retired own-auction log's records from the save. Exposed so
--- a suite can prove the purge without simulating a login.
M.PurgeRetired = PurgeRetired


--- The stored scans of one house (oldest first). READ-ONLY: the list belongs to
--- the saved table and no caller may edit it.
--- QM-174: with no session there is no remembered house, so a call without one
--- reads the "unknown" house -- callers that care (Logic/Buy.lua, Posting.lua's
--- NewestSeries) name the house or walk the stored ones. Counter-free on purpose:
--- asking the client for a house key here would move /fac debug's missing-api
--- counters between two dumps.
function M.Scans(house)
    local m = Market()
    if not m or type(m.houses) ~= "table" then return {} end
    local h = m.houses[house or K.unknown]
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
        local scan = scans[i]
        -- QM-170: the memo of the stored scan, not a fresh walk of its string.
        local rec = type(scan) == "table" and AggOf(scan, id) or nil
        if rec then
            out[#out + 1] = { t = scan.t, min = rec.min, n = rec.n, units = rec.units,
                median = rec.median, d5 = rec.d5 }
        end
    end
    return out
end

-- ------------------------------------------------ QM-173: the one-way Midas import
-- The recorder is being retired (QM-174), but the scans the player already owns
-- are real history and Midas (1.3.7) is the permanent archive. Its public API
-- takes foreign history through ONE door: MidasAPI.RegisterImportSource(def),
-- the same contract as its built-in Auctionator/aux sources (Midas/Import.lua,
-- lines 14-21 + 31-97; API.lua:324 validates the five members):
--   def.name                 -- shown in Midas's import status
--   def.Available()          -- bool: is this source present?
--   def.Ready()              -- handle | nil; nil = "not yet", Midas retries
--   def.Fingerprint(handle)  -- string; an unchanged string SKIPS the re-import
--   def.Keys(handle)         -- array of keys, answered in ONE frame
--   def.Rows(handle, key) -> itemKey, { [dayNumber] = { low, qty } } | nil
-- Midas merges low = MIN / qty = MAX and its own scans win. ONE-WAY: nothing
-- here reads Midas's store back, and a successful import leaves the stored
-- scans where they are (QM-174 retired the recorder; a follow-up card removes the table).
--
-- A stored scan is `{ t, agg }`, where M.AggPack packed
-- ";id:min:n:units:median:d5;...". The day index is Midas's own: days since
-- LOCAL midnight 2020-01-01 (Core.lua: time({ year = 2020, month = 1, day = 1,
-- hour = 0 }); GetScanDay = floor((time() - SCAN_DAY_0) / 86400)). Replicating
-- that call is what puts a row on the day Midas's own charts label.
local IMPORT_NAME = "Facteur"
local IMPORT_PRUNE_DAYS = 730          -- Midas.C.PRUNE_DAYS
local ImportCache = nil                -- one decode per fingerprint
local importState = { registered = false, err = nil, ack = nil }

--- Midas's day index for an epoch stamp (nil when the clock is unusable).
local function ImportDay(t)
    local day0 = time({ year = 2020, month = 1, day = 1, hour = 0 })
    local stamp = tonumber(t)
    if type(day0) ~= "number" or day0 <= 0 or not stamp then return nil end
    return math.floor((stamp - day0) / 86400)
end

--- Every stored scan of every house, oldest first. READ-ONLY over the saved
--- table; a scan without an agg string has nothing to import.
local function ImportScans()
    local m = Market()
    if not m or type(m.houses) ~= "table" then return {} end
    local out = {}
    for _, h in pairs(m.houses) do
        local scans = type(h) == "table" and h.scans
        if type(scans) == "table" then
            for i = 1, #scans do
                local sc = scans[i]
                if type(sc) == "table" and type(sc.agg) == "string" and sc.agg ~= "" then
                    out[#out + 1] = sc
                end
            end
        end
    end
    table.sort(out, function(a, b) return (tonumber(a.t) or 0) < (tonumber(b.t) or 0) end)
    return out
end

--- The handle Midas holds: the scans plus a CHEAP fingerprint (no string walk).
--- count + newest stamp + packed bytes moves when a scan is appended, replaced
--- or pruned -- exactly when a re-import is worth doing -- and stays put
--- otherwise, so Midas's own store of `impSrc[name].fp` short-circuits it.
local function ImportView()
    local scans = ImportScans()
    if #scans == 0 then return nil end
    local newest, bytes = 0, 0
    for i = 1, #scans do
        local t = tonumber(scans[i].t) or 0
        if t > newest then newest = t end
        bytes = bytes + #scans[i].agg
    end
    return { scans = scans, fp = ("%d:%d:%d"):format(#scans, newest, bytes) }
end

--- Decode every stored scan ONCE per fingerprint into
---   { fp, keys = { "2589", ... }, rows = { ["2589"] = { [day] = { low, qty } } }, count }
--- Keys() must answer in one frame, so this is ONE walk over the packed strings
--- (~13.5 ms per 400 KB string, QM-170's measurement) paid once, never per key;
--- Rows() then answers in O(1). Several scans on one day merge with the same
--- lattice Midas applies between sources: low = MIN, qty = MAX.
local function ImportBuild(view)
    local dec = { fp = view.fp, keys = {}, rows = {}, count = 0 }
    local today = ImportDay(time())
    if not today then return dec end
    local minDay = today - IMPORT_PRUNE_DAYS
    for i = 1, #view.scans do
        local sc = view.scans[i]
        local day = ImportDay(sc.t)
        if day and day > minDay and day <= today + 1 then
            for seg in sc.agg:gmatch(";([^;]+)") do
                local idStr, rest = seg:match("^(%d+):(.+)$")
                if idStr then
                    local min, units = rest:match("^(%-?%d+):%d+:(%d+):")
                    local id, low = tonumber(idStr), tonumber(min)
                    if id and low and low > 0 and low <= 5e8 then
                        local qty = tonumber(units) or 0
                        if qty < 0 or qty > 1e5 then qty = 0 end
                        local key = tostring(id)
                        local days = dec.rows[key]
                        if not days then
                            days = {}
                            dec.rows[key] = days
                            dec.keys[#dec.keys + 1] = key
                        end
                        local rec = days[day]
                        if not rec then
                            days[day] = { low, qty }
                            dec.count = dec.count + 1
                        else
                            if low < rec[1] then rec[1] = low end
                            if qty > rec[2] then rec[2] = qty end
                        end
                    end
                end
            end
        end
    end
    table.sort(dec.keys)
    return dec
end

local function ImportCacheFor(view)
    if ImportCache and ImportCache.fp == view.fp then return ImportCache end
    ImportCache = ImportBuild(view)
    return ImportCache
end

--- Midas's contract, field for field (Midas/Import.lua:14-21). Every member is
--- total: a missing scan, an unusable clock or a wrong handle answers nil/false
--- instead of throwing inside Midas's pcall'd driver.
function M.ImportDef()
    return {
        name = IMPORT_NAME,
        Available = function()
            local ok, view = pcall(ImportView)
            return ok and view ~= nil
        end,
        Ready = function()
            local ok, view = pcall(ImportView)
            return (ok and view) or nil
        end,
        Fingerprint = function(handle)
            if type(handle) ~= "table" or type(handle.fp) ~= "string" then
                local ok, view = pcall(ImportView)
                handle = ok and view or nil
            end
            return type(handle) == "table" and handle.fp or "0:0:0"
        end,
        Keys = function(handle)
            if type(handle) ~= "table" then return {} end
            local ok, dec = pcall(ImportCacheFor, handle)
            return (ok and dec.keys) or {}
        end,
        Rows = function(handle, key)
            if type(handle) ~= "table" then return nil end
            local k = key
            if type(k) == "number" then k = tostring(k) end
            if type(k) ~= "string" then return nil end
            local ok, dec = pcall(ImportCacheFor, handle)
            local days = ok and dec.rows[k]
            if not days then return nil end
            -- fresh copy per call: Midas may keep or mutate its rows, never ours
            local out = {}
            for day, lq in pairs(days) do out[day] = { lq[1], lq[2] } end
            return k, out
        end,
    }
end

--- Register ONCE per session, and only when Midas is really there. No Midas, an
--- old MidasAPI without the door, or a throwing registration all read as "not
--- registered" -- never an error the player sees. Midas's IMPORT_COMPLETE
--- callback (API.lua:58) is its ack; we only record it.
function M.RegisterMidasImport()
    if importState.registered then return true end
    local api = rawget(_G, "MidasAPI")
    if type(api) ~= "table" or type(api.RegisterImportSource) ~= "function" then
        importState.err = "MidasAPI absent"
        return false, importState.err
    end
    local ok, res, why = pcall(api.RegisterImportSource, M.ImportDef())
    if not ok then
        importState.err = tostring(res)
        return false, importState.err
    end
    if not res then
        importState.err = tostring(why or "refused")
        return false, importState.err
    end
    importState.registered = true
    importState.err = nil
    if type(api.RegisterCallback) == "function" then
        pcall(api.RegisterCallback, "IMPORT_COMPLETE", function(_, payload)
            if type(payload) == "table" and payload.source == IMPORT_NAME then
                importState.ack = {
                    at = time(),
                    items = tonumber(payload.items) or 0,
                    rows = tonumber(payload.rows) or 0,
                }
            end
        end)
    end
    return true
end

--- What /fac debug prints: registered?, Midas present?, fingerprint, the keys
--- and day-rows OFFERED (built read-only from the saved scans), and Midas's ack
--- when its callback fired. Asks the client and Midas nothing.
function M.ImportStatus()
    local midas = type(rawget(_G, "MidasAPI")) == "table"
    local ok, view = pcall(ImportView)
    local keys, rows, fp = 0, 0, ""
    if ok and view then
        fp = view.fp
        local okb, dec = pcall(ImportCacheFor, view)
        if okb then keys, rows = #dec.keys, dec.count end
    end
    return {
        registered = importState.registered,
        err = importState.err,
        midas = midas,
        fingerprint = fp,
        keys = keys,
        rows = rows,
        ack = importState.ack,
    }
end

function M.ImportLine()
    local st = M.ImportStatus()
    local state = st.registered and "registered"
        or ("not registered (" .. tostring(st.err or "no Midas") .. ")")
    local line = ("midas import: %s  midas=%s  fp=%s  keys=%d  rows=%d"):format(
        state, st.midas and "yes" or "no", st.fingerprint ~= "" and st.fingerprint or "-",
        st.keys, st.rows)
    if type(st.ack) == "table" then
        line = line .. ("  ack=%d items/%d rows"):format(
            tonumber(st.ack.items) or 0, tonumber(st.ack.rows) or 0)
    end
    return line
end

--- What /fac debug and the pre-flights ask, as data. READ-ONLY and
--- idempotent: it asks the client nothing. QM-174: the scan session is gone,
--- so `session` is always "none" (Logic/Buy.lua and Logic/Posting.lua still
--- read it as "is a scan in flight") and the counters that described the
--- recorder (seen / pending / storage / refusals / read cost) died with it.
--- `scans` is the number of stored scans still on disk -- the legacy history
--- the Midas import offers.
function M.Status()
    local m = Market()
    local scans = 0
    if m and type(m.houses) == "table" then
        for _, h in pairs(m.houses) do
            local list = type(h) == "table" and type(h.scans) == "table" and h.scans or {}
            scans = scans + #list
        end
    end
    return { on = M.Enabled(), session = "none", scans = scans }
end


-- The frame exists from load. QM-175: only ADDON_LOADED is left -- it is how
-- the Midas import registers (the own-auction log's events went with it).
-- Named so the suites (and /fac debug's frame report) can find it.
state.frame = CreateFrame("Frame", "FacteurMarketFrame")
state.frame:RegisterEvent("ADDON_LOADED")
state.frame:SetScript("OnEvent", OnEvent)

ns.Market = M
