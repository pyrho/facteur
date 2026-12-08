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
-- What it still is:
--   * the own-auction log (QM-126/131): every auction this account posts and
--     how each one ended (M.Posts / M.Stats / M.Bands / M.PostsStatus);
--   * the READ side of the stored scans -- M.Scans, M.Series, the packed
--     `agg` decoder and its QM-170 memo -- which Logic/Buy.lua and
--     Logic/Posting.lua still read as one rung of their price chain (Midas,
--     then Auctionator, are asked through ns.Prices) and the log reads for the
--     market state at post time;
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
    -- QM-126, the own-auction log. `slack` is the hour already spent looking
    -- for proof and the clock slop between a chat line and the owned list:
    -- "18 hours left and 30 minutes gone" cannot be an expiry, and 10 minutes
    -- of it could be a slow read.
    slack = 600,
    evWindow = 3600,
    -- 2,000 records is ~0.4 MB at the measured ~200 bytes each; a sale a day
    -- for five years never reaches it.
    maxPosts = 2000,
    -- An auction cannot outlive 48 h, so an open record this old is dead data.
    openDays = 60,
    -- QM-131: evidence that named no record yet waits in a small queue; 20
    -- entries over 10 minutes is a burst of sales on one bank-alt visit, and
    -- `floor` is the clock slop before which evidence cannot be about a record.
    qmax = 20,
    qwin = 600,
    floor = 60,
}

--- What is going on right now. One table, so a chunk-local read is one upvalue
--- in the function that needs it and two functions can never disagree.
local state = {
    frame = nil,        -- the event frame
    secret = nil,       -- cached issecretvalue (nil = not asked yet)
    -- QM-126: the own-auction log's own state.
    posts = false,      -- the owned-list/mail/chat events are registered
    oread = false,      -- an owned-list read is scheduled
    ogen = 0,           -- debounce generation (a stale callback cannot run)
    oerr = nil,         -- why the last owned-list read did nothing
    oreads = 0,         -- owned-list reads that produced a usable list
    olast = nil,        -- epoch of the last usable read
    cancelled = {},     -- [auctionID] = epoch, from AUCTION_CANCELED
    mailSeen = {},      -- [mail signature] = how many were already attached
    -- QM-131: a record can be real while its NAME is unknown (no link on the
    -- owned row and the item not yet in the client's cache). These two hold the
    -- repair: the ids already asked for, and the evidence that arrived early.
    loaded = {},        -- [itemID] = true once RequestLoadItemDataByID was asked
    qev = {},           -- [{ name, kind, src, t }] unmatched evidence, oldest first
}

--- QM-126: the events the own-auction log listens to. The owned list is the
--- record; AUCTION_HOUSE_AUCTION_CREATED only says "read it now", and the
--- cancel/chat/mail events are EVIDENCE about how a record ended.
--- QM-174: AUCTION_HOUSE_SHOW rides along -- the first read after the window
--- opens is what closes the auctions that ended since the last visit.
local POSTS_EVENTS = {
    "AUCTION_HOUSE_SHOW",
    "OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_CANCELED",
    "CHAT_MSG_SYSTEM", "MAIL_SHOW", "MAIL_INBOX_UPDATE",
    -- QM-131: the client finished caching an item we asked about -- the moment
    -- a nameless record can learn its name.
    "ITEM_DATA_LOAD_RESULT",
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

--- The saved market table, created lazily. Only the own-auction log calls this.
local function MarketNew()
    local db = ns.db
    if type(db) ~= "table" then return nil end
    local m = db.market
    if type(m) ~= "table" then
        m = { v = 1, houses = {} }
        db.market = m
    end
    if type(m.houses) ~= "table" then m.houses = {} end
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

-- ---------------------------------------------------- the own-auction log (QM-126)
-- Every auction this account posts, and how each one ended. The client never
-- says "your auction sold" as data: it drops the id from the owned list and
-- prints (or mails) the evidence separately. So the log is a DIFF over
-- C_AuctionHouse.GetOwnedAuctions() -- which catches a post made from ANY user
-- interface (Auctionator's selling tab, Blizzard's, Crafter's Journal's)
-- without hooking one -- plus the evidence the client does print, plus a
-- STATED inference when there is none. It posts, bids, cancels, takes and
-- deletes nothing: it reads.
--
-- Each record keeps the market state AT POST TIME from the recorder above
-- (ctx): the newest scan that saw the item, its age, min, d5 and the units
-- already listed strictly below the posted unit price. That is the calibration
-- set the price model is fitted on, so a field the client would not give is
-- nil -- never a zero, which would read as a real market.

local ReadOwned

--- The playing character's first name, lowercased -- the key Gold and Credits
--- already use, so one toon has one spelling.
local function Toon()
    local name = ""
    if type(ns.PlayerName) == "function" then
        local ok, v = pcall(ns.PlayerName)
        if ok and type(v) == "string" then name = v end
    end
    local first = name:match("^%s*(%S+)")
    return first and first:lower() or ""
end

--- The stored post list, or nil when there is none (a reader never creates it).
local function Posts(m)
    if type(m) ~= "table" then return nil end
    local list = m.posts
    if type(list) ~= "table" then return nil end
    return list
end

--- The stored post list, created lazily. Only the diff (and the prune) calls
--- this: /fac debug must not write.
local function PostsNew(m)
    if type(m) ~= "table" then return nil end
    if type(m.posts) ~= "table" then m.posts = {} end
    return m.posts
end

--- A record's size, MODELLED (string = 17 + len, number = 9, table = 40):
--- the cap is stated in bytes, so the status has to be able to add them up, and
--- the suite pins the per-record figure the handoff quotes.
local function RecBytes(v)
    local t = type(v)
    if t == "string" then return 17 + #v end
    if t == "number" then return 9 end
    if t == "table" then
        local n = 40
        for k, x in pairs(v) do n = n + RecBytes(k) + RecBytes(x) end
        return n
    end
    return 4
end

--- Drop the open records the client can no longer own (an auction cannot live
--- past 48 h, so 60 days is generous), then trim the oldest CLOSED records to
--- the cap. Answers the byte total it left behind.
local function PrunePosts(m, now)
    local list = Posts(m)
    if not list then return 0 end
    local keep, bytes = {}, 0
    for i = 1, #list do
        local rec = list[i]
        if type(rec) == "table" then
            local t, open = tonumber(rec.t) or 0, rec.outcome == nil
            local stale = open and now > 0 and t > 0 and (now - t) > K.openDays * 86400
            if not stale then
                keep[#keep + 1] = rec
                bytes = bytes + RecBytes(rec)
            end
        end
    end
    while #keep > K.maxPosts do
        local at
        for i = 1, #keep do
            if keep[i].outcome ~= nil then at = i break end
        end
        at = at or 1
        bytes = bytes - RecBytes(keep[at])
        table.remove(keep, at)
    end
    for i = #list, 1, -1 do list[i] = nil end
    for i = 1, #keep do list[i] = keep[i] end
    m.postsBytes = bytes
    return bytes
end

--- The client's format string as a Lua pattern: %s becomes a capture, %d a
--- number capture, and every other magic character is escaped. Pure, so the
--- suite drives the same function the event path uses.
---   "Your auction of %s has sold." -> "^Your auction of (.+) has sold%.$"
function M.ChatPattern(fmt)
    if type(fmt) ~= "string" or fmt == "" then return nil end
    local out, i = {}, 1
    while i <= #fmt do
        local c = fmt:sub(i, i)
        if c == "%" then
            local d = fmt:sub(i + 1, i + 1)
            if d == "s" then
                out[#out + 1] = "(.+)"
            elseif d == "d" then
                out[#out + 1] = "(%d+)"
            elseif d ~= "" then
                out[#out + 1] = "%" .. d
            end
            i = i + 2
        elseif c:match("%w") or c == " " then
            out[#out + 1] = c
            i = i + 1
        else
            out[#out + 1] = "%" .. c
            i = i + 1
        end
    end
    if #out == 0 then return nil end
    return "^" .. table.concat(out) .. "$"
end

--- The pattern for one client global, or nil when this client does not name it
--- (the evidence is then simply unavailable -- never guessed).
local function Pattern(global)
    local fmt = rawget(_G, global)
    if type(fmt) ~= "string" then return nil end
    return M.ChatPattern(fmt)
end

--- QM-136: the value the client's owned row uses for "this one is gone". Read
--- from the enum every time (SoldStatus is called once per read and once per
--- close), so a client that renames the numbers is followed instead of a
--- literal going stale; the literal 1 is the fallback ONLY when the enum is
--- absent, which is the shape this was measured on.
local function SoldStatus()
    local e = rawget(_G, "Enum")
    local a = type(e) == "table" and rawget(e, "AuctionStatus")
    local v = type(a) == "table" and rawget(a, "Sold")
    if tonumber(v) and not Secret(v) then return math.floor(tonumber(v)) end
    return 1
end

--- QM-136: one owned row's `status` as a small integer, or nil when it is
--- missing, secret or not a number. Secret is checked BEFORE tonumber (a
--- secret value throws on arithmetic), and unknown is an answer: never a
--- throw, never a zero that would read as Active.
local function StatusOf(a)
    local v = rawget(a, "status")
    if Secret(v) then return nil end
    local n = tonumber(v)
    if not n then return nil end
    return math.floor(n)
end

--- ONE pure decision: what ended this auction, or nil when nothing can be said.
--- `ev` is { kind = "sold"|"expired"|"cancelled", src = "chat"|"mail"|"event",
--- t = epoch } or nil. An evidence stamp only counts INSIDE the auction's own
--- life ([seenT, now + 1 h]): a chat line that predates the last sighting is
--- about some other listing of the same item and is ignored.
function M.Classify(rec, ev, now)
    if type(rec) ~= "table" then return nil end
    now = tonumber(now) or 0
    local seenT = tonumber(rec.seenT) or 0
    if type(ev) == "table" then
        local kind = ev.kind
        local et = tonumber(ev.t) or 0
        if (kind == "sold" or kind == "expired" or kind == "cancelled") and et > 0
            and (seenT <= 0 or et >= seenT)
            and (now <= 0 or et <= now + K.evWindow) then
            return kind, (ev.src or "chat"), et
        end
    end
    -- No usable evidence: infer from the clock the auction itself carried.
    local secs = tonumber(rec.lastSecs)
    local elapsed = 0
    if now > 0 and seenT > 0 and now > seenT then elapsed = now - seenT end
    if not secs then return "gone", "inferred", now end
    if secs > K.slack and (secs - K.slack) > elapsed then return "gone", "inferred", now end
    return "expired", "inferred", now
end

--- Write the decision onto the record. Only `gone` -- the bucket that names no
--- ending at all -- is upgraded by real evidence; an inferred `expired` already
--- names one and is NOT re-decided by a later chat line, which is as likely to
--- be about another stack of the same item. QM-136: the owned list's `status`
--- is the exception -- it is the client's own answer about THIS auction, so it
--- upgrades an inferred `gone` AND an inferred `expired`. Nothing ever
--- overwrites a proven outcome: the direction is inference -> proof, never the
--- reverse.
local function Apply(rec, ev, now)
    if type(rec) ~= "table" then return false end
    local outcome, src, outT = M.Classify(rec, ev, now)
    if not outcome then return false end
    if rec.outcome == nil then
        rec.outcome, rec.outSrc, rec.outT = outcome, src, outT
        return true
    end
    if rec.outcome == "gone" and rec.outSrc == "inferred" and src ~= "inferred" then
        rec.outcome, rec.outSrc, rec.outT = outcome, src, outT
        return true
    end
    if src == "status" and rec.outSrc == "inferred" then
        rec.outcome, rec.outSrc, rec.outT = outcome, src, outT
        return true
    end
    return false
end

--- Item name from the link the client handed us (nil when it did not), then
--- from the item cache. The name is what the chat line and the mail invoice
--- carry -- an auctionID never appears in either.
local function LinkName(link)
    if type(link) == "string" then
        local n = link:match("%[(.-)%]")
        if n and n ~= "" then return n end
    end
    return nil
end

local function NameOf(link, itemID)
    local n = LinkName(link)
    if n then return n end
    if type(itemID) == "number" and type(ns.Call) == "function" then
        local ok, name = pcall(ns.Call, { "C_Item.GetItemInfo" }, itemID)
        if ok and type(name) == "string" and name ~= "" and not Secret(name) then return name end
    end
    return nil
end

--- QM-131: ask the client to load one item's data, ONCE per id per session.
--- C_Item.GetItemInfo answers nil for an id it has never cached, and the cache
--- fills asynchronously (ITEM_DATA_LOAD_RESULT); asking again on every owned
--- read would be hundreds of identical requests on a busy auction house.
local function AskLoad(itemID)
    local id = tonumber(itemID)
    if not id or state.loaded[id] then return false end
    state.loaded[id] = true
    local item = rawget(_G, "C_Item")
    local fn = type(item) == "table" and rawget(item, "RequestLoadItemDataByID")
    if type(fn) ~= "function" then return false end
    pcall(fn, id)
    return true
end

--- QM-131: evidence that named no record YET. The sale/expiry line for an
--- auction whose name the client had not cached arrives anyway, and it must not
--- be thrown away: the queue holds it until the name is learned, bounded both
--- by count and by age so it can never grow into a second log.
local function Queue(name, kind, src, t)
    local now = tonumber(t) or 0
    local q, keep = state.qev, {}
    for i = 1, #(type(q) == "table" and q or {}) do
        local ev = q[i]
        local et = type(ev) == "table" and tonumber(ev.t) or 0
        if et and et > 0 and now > 0 and (now - et) <= K.qwin then keep[#keep + 1] = ev end
    end
    keep[#keep + 1] = { name = name, kind = kind, src = src, t = t }
    while #keep > K.qmax do table.remove(keep, 1) end
    state.qev = keep
end

--- Stamp the newest open record with this item name. ONE piece of evidence
--- closes ONE record (two stacks of the same item sold is two chat lines), and
--- a record already proven is left alone.
local function Attach(name, kind, src, t)
    if not M.Enabled() then return false end
    if type(name) ~= "string" then return false end
    local want = name:lower():match("^%s*(.-)%s*$")
    if want == "" then return false end
    local list = Posts(Market())
    if not list then return false end
    local ev = { kind = kind, src = src, t = t }
    local any = false
    for i = 1, #list do
        local rec = list[i]
        if type(rec) == "table" and type(rec.name) == "string" and rec.name:lower() == want then
            any = true
            if (rec.outcome == nil or rec.outSrc == "inferred") and Apply(rec, ev, t) then
                return true
            end
        end
    end
    -- QM-131: no record carries this name AT ALL (yet) -- the item was posted
    -- before the client could name it, so keep the evidence for when the name
    -- lands. A line that named a record already settled is not early evidence.
    if not any then Queue(name, kind, src, t) end
    return false
end

--- QM-131: give queued evidence its chance the moment records have names. ONE
--- entry closes ONE record and is then GONE. An entry older than the record's
--- own creation minus a minute of slop is about an earlier listing of the same
--- item, not this one, and is dropped rather than applied.
local function Replay()
    local q = state.qev
    if type(q) ~= "table" or #q == 0 then return 0 end
    local list = Posts(Market())
    if not list then return 0 end
    local used, left, applied = {}, {}, 0
    for i = 1, #q do
        local ev = q[i]
        local hit = false
        if type(ev) == "table" and type(ev.name) == "string" then
            local want = ev.name:lower():match("^%s*(.-)%s*$")
            local et = tonumber(ev.t) or 0
            for j = 1, #list do
                local rec = list[j]
                if not used[j] and type(rec) == "table" and rec.outcome == nil
                    and type(rec.name) == "string" and rec.name:lower() == want then
                    -- This entry WAS for this record, whatever it turns out to
                    -- say: it is consumed either way, so an entry that predates
                    -- the post (by more than the slop) is DROPPED, not retried
                    -- against a later record of the same item.
                    hit = true
                    if et >= (tonumber(rec.t) or 0) - K.floor then
                        used[j] = true
                        if Apply(rec, { kind = ev.kind, src = ev.src, t = ev.t }, et) then
                            applied = applied + 1
                        end
                    end
                    break
                end
            end
        end
        if not hit then left[#left + 1] = ev end
    end
    state.qev = left
    return applied
end

--- QM-131: retry the name of every OPEN record that still lacks one, ask the
--- client to load the item where it cannot answer, and replay the evidence the
--- new names unlock. Driven by an owned-list read and by ITEM_DATA_LOAD_RESULT
--- -- never by drawing the Dump, which only reports.
local function RetryNames()
    if not M.Enabled() then return 0 end
    local list = Posts(Market())
    if not list then return 0 end
    local learned = 0
    for i = 1, #list do
        local rec = list[i]
        if type(rec) == "table" and rec.outcome == nil and type(rec.name) ~= "string" then
            local name = NameOf(rec.link, rec.item)
            if name then
                rec.name = name
                learned = learned + 1
            else
                AskLoad(rec.item)
            end
        end
    end
    if learned > 0 then Replay() end
    return learned
end

--- The market state at post time, from the recorder: the NEWEST scan that saw
--- this item. A field the scan did not hold stays nil -- "this item was not on
--- the watchlist then" is an answer; 0 would be a lie about the market.
local function Ctx(m, itemID, unit)
    local ctx = {}
    if type(m) ~= "table" or type(m.houses) ~= "table" or type(itemID) ~= "number" then
        return ctx
    end
    local house = m.houses[HouseKey()]
    local scans = type(house) == "table" and house.scans
    if type(scans) ~= "table" then return ctx end
    for i = #scans, 1, -1 do
        local sc = scans[i]
        -- QM-170: through the scan's memo, the same lookup M.Series makes.
        local rec = type(sc) == "table" and AggOf(sc, itemID) or nil
        if rec then
            ctx.scanT = tonumber(sc.t) or 0
            ctx.min = rec.min
            ctx.d5 = rec.d5
            local lots = LadFind(sc.lad, itemID)
            if lots and unit then
                local ahead = 0
                for j = 1, #lots do
                    local l = lots[j]
                    if (l[5] or 0) == 0 and l[1] < unit then ahead = ahead + (l[2] or 0) end
                end
                ctx.ahead = ahead
            end
            return ctx
        end
    end
    return ctx
end

--- One record for one auction the owned list just showed us for the first time.
local function NewPost(m, char, a, id, band, secs, now)
    local key = rawget(a, "itemKey")
    local item
    if type(key) == "table" then
        local rawID = rawget(key, "itemID")
        -- A secret field is "unknown", never a throw and never a zero.
        if not Secret(rawID) then item = tonumber(rawID) end
    end
    if not item then return nil end
    local link = rawget(a, "itemLink")
    if type(link) ~= "string" or link == "" or Secret(link) then link = nil end
    local qty = rawget(a, "quantity")
    local buyout = rawget(a, "buyoutAmount")
    if Secret(qty) then qty = nil end
    if Secret(buyout) then buyout = nil end
    qty, buyout = tonumber(qty), tonumber(buyout)
    local unit
    if qty and buyout and qty > 0 and buyout > 0 then unit = math.floor(buyout / qty) end
    return {
        id = id,
        char = char,
        item = item,
        link = link,
        name = NameOf(link, item),
        qty = qty,
        unit = unit,
        buyout = buyout,
        t = now,
        -- `hours` stays nil: the nominal duration would have to come from the
        -- band, and the bands' edges are exactly what M.Bands() is measuring.
        band0 = band,
        secs0 = secs,
        ctx = Ctx(m, item, unit),
        seenT = now,
        lastBand = band,
        lastSecs = secs,
    }
end

--- The id left the owned list: classify it. A cancel id the client named is the
--- strongest evidence there is; then whatever was attached while it was still
--- listed; then a `status` the client showed us on the last sighting; otherwise
--- the clock.
local function CloseOne(rec, id, now)
    if rec.outcome ~= nil and rec.outSrc ~= "inferred" then return end
    local ev
    local t = state.cancelled[id]
    if t then ev = { kind = "cancelled", src = "event", t = t } end
    if not ev then ev = rec.ev end
    -- QM-136: the last sighting's status is below a cancel (which names the id)
    -- and below a chat line/invoice (which name the ending), above the clock.
    -- A record that left the list after showing Sold has already been closed
    -- by ReadOwned; this covers one carried over from an older build.
    if not ev and rec.status and rec.status == SoldStatus() then
        ev = { kind = "sold", src = "status", t = now }
    end
    Apply(rec, ev, now)
    rec.ev = nil
end

--- Read the owned list ONCE (every caller goes through the debounce below) and
--- diff it against this character's snapshot.
ReadOwned = function()
    if not M.Enabled() then return end
    local ah = rawget(_G, "C_AuctionHouse")
    if type(ah) ~= "table" or type(ah.GetOwnedAuctions) ~= "function" then
        state.oerr = "this client has no owned-auction list"
        return
    end
    local ok, list = pcall(ah.GetOwnedAuctions)
    if not ok or type(list) ~= "table" or #list == 0 then
        -- An EMPTY answer is ambiguous: the AH has not been sent the list yet
        -- (the first read after the window opens) or the player really owns
        -- nothing. Reading it would end every open record at window open, so
        -- it is not read: classify less, never wrongly.
        state.oerr = ok and "the owned list is empty (not read)" or "GetOwnedAuctions refused"
        return
    end
    local m = MarketNew()
    if not m then state.oerr = "no saved variables"; return end
    local now = Epoch()
    local char = Toon()
    if type(m.owned) ~= "table" then m.owned = {} end
    if type(m.bands) ~= "table" then m.bands = {} end
    local snap = m.owned[char]
    local first = type(snap) ~= "table"
    if first then snap = { t = now, ids = {} }; m.owned[char] = snap end
    if type(snap.ids) ~= "table" then snap.ids = {} end
    local posts = PostsNew(m)
    local byId = {}
    for i = 1, #posts do
        local rec = posts[i]
        if type(rec) == "table" and rec.id then byId[rec.id] = rec end
    end
    local seen, usable, added = {}, 0, 0
    for i = 1, #list do
        local a = list[i]
        if type(a) == "table" then
            local raw = rawget(a, "auctionID")
            local id = tonumber(raw)
            if id and not Secret(raw) then
                usable = usable + 1
                seen[id] = true
                local band, secs
                local rb, rs = rawget(a, "timeLeft"), rawget(a, "timeLeftSeconds")
                if tonumber(rb) and not Secret(rb) then band = math.floor(tonumber(rb)) end
                if tonumber(rs) and not Secret(rs) then secs = math.floor(tonumber(rs)) end
                -- QM-136: the one signal this client gives for free. Secret or
                -- non-number answers "unknown" (nil), never a throw.
                local status = StatusOf(a)
                -- The band table is folded from every sighting: the pair
                -- (band, seconds) is the client's own answer to "how long is
                -- that band", and it is unpublished anywhere else.
                if band and secs then
                    local b = m.bands[band]
                    if type(b) ~= "table" then
                        b = { min = secs, max = secs, n = 0 }
                        m.bands[band] = b
                    end
                    if secs < (tonumber(b.min) or secs) then b.min = secs end
                    if secs > (tonumber(b.max) or secs) then b.max = secs end
                    b.n = (tonumber(b.n) or 0) + 1
                end
                local s = snap.ids[id]
                -- An id the snapshot has never held is a POST -- whichever UI
                -- made it. The first read of a character adopts what it finds
                -- instead: those auctions were posted before the log existed,
                -- and stamping them "now" would poison every hours-to-sell.
                if not first and type(s) ~= "table" and not byId[id] then
                    local rec = NewPost(m, char, a, id, band, secs, now)
                    if rec then
                        added = added + 1
                        byId[id] = rec
                        posts[#posts + 1] = rec
                    end
                elseif type(byId[id]) == "table" and byId[id].link == nil then
                    -- QM-131: a record made while the row carried no link takes
                    -- one the client hands over later. Never a name yet -- the
                    -- retry below is what turns a link into one.
                    local l = rawget(a, "itemLink")
                    if type(l) == "string" and l ~= "" and not Secret(l) then byId[id].link = l end
                end
                -- QM-136: store the LAST status this record was seen with, and
                -- close a Sold right here. The client keeps a sold auction in
                -- the owned list until it is collected, so waiting for the id
                -- to leave is exactly the bug: the log said "open" (then
                -- "expired, inferred") about an auction the client had already
                -- marked sold on every read.
                local trec = byId[id]
                if type(trec) == "table" then
                    trec.status = status
                    if status and status == SoldStatus() then
                        Apply(trec, { kind = "sold", src = "status", t = now }, now)
                    end
                end
                if type(s) ~= "table" then s = {}; snap.ids[id] = s end
                s.b, s.s, s.t = band, secs, now
            end
        end
    end
    if usable == 0 then state.oerr = "no usable row in the owned list"; return end
    local kept = {}
    for id, s in pairs(snap.ids) do
        if seen[id] then
            kept[id] = s
        elseif not first then
            local rec = byId[id]
            if rec then CloseOne(rec, id, now) end
        end
    end
    snap.ids, snap.t = kept, now
    state.oreads = (state.oreads or 0) + 1
    state.olast = now
    state.oerr = nil
    -- QM-131: every read is a chance to name an older record and to replay the
    -- evidence its new name unlocks.
    RetryNames()
    PrunePosts(m, now)
end

--- One scheduled read per burst: a post fires several updates, and the owned
--- list is only worth reading once they have all landed. The token is a
--- generation number, so uninstall (or a newer read) leaves no stale callback
--- able to run the diff.
local function ScheduleRead()
    if not M.Enabled() then return end
    if state.oread then return end
    local timer = rawget(_G, "C_Timer")
    if type(timer) ~= "table" or type(timer.After) ~= "function" then
        ReadOwned()
        return
    end
    state.oread = true
    state.ogen = state.ogen + 1
    local gen = state.ogen
    local ok = pcall(timer.After, 0, function()
        if gen ~= state.ogen then return end
        state.oread = false
        ReadOwned()
    end)
    if not ok then
        state.oread = false
        ReadOwned()
    end
end

--- A cancel: the client names the auction, so no inference is needed.
local function OnCanceled(id)
    if not M.Enabled() then return end
    local raw = id
    local n = tonumber(raw)
    if not n or Secret(raw) then return end
    local now = Epoch()
    state.cancelled[n] = now
    for k, t in pairs(state.cancelled) do
        if type(t) ~= "number" or (now > 0 and t > 0 and (now - t) > K.evWindow) then
            state.cancelled[k] = nil
        end
    end
end

--- A system chat line: the client prints the sold/expired sentence when an
--- auction ends. The format comes from the client's own global, so a client
--- that does not name it simply has no chat evidence.
local function OnChat(text)
    if not M.Enabled() then return end
    if type(text) ~= "string" or text == "" or Secret(text) then return end
    local sold, expired = Pattern("ERR_AUCTION_SOLD_S"), Pattern("ERR_AUCTION_EXPIRED_S")
    local name = sold and text:match(sold)
    if name then
        Attach(name, "sold", "chat", Epoch())
        return
    end
    name = expired and text:match(expired)
    if name then Attach(name, "expired", "chat", Epoch()) end
end

--- The mailbox, headers only (nothing is taken, read-marked or deleted). Two
--- sources, in order:
---   * the sold/expired subject strings, when this client names them;
---   * the client's own invoice: GetInboxText's 5th return says "invoice" and
---     GetInboxInvoiceInfo says who you were in it -- a "seller" invoice is a
---     sale, with the item name in its second return (Blizzard_MailFrame/
---     MailFrame.lua:573-578, :781). On this client the subject globals do not
---     exist (wow_api_diff: NOT AVAILABLE on every flavor), so this is the
---     route that answers.
--- Each mail is attached ONCE per session: the signature is counted, so a
--- mailbox re-scanned on every inbox update cannot stamp the same sale twice.
local function OnMail()
    if not M.Enabled() then return end
    local okc, count = pcall(ns.Call, { "GetInboxNumItems" })
    count = okc and tonumber(count) or nil
    if not count or count <= 0 then
        -- An empty mailbox has nothing to de-duplicate against: forget the
        -- signatures, so a mail that arrives later with a familiar shape (same
        -- item, same money) can still be attached once.
        state.mailSeen = {}
        return
    end
    local now = Epoch()
    local sold, expired = Pattern("ERR_AUCTION_SOLD_S"), Pattern("ERR_AUCTION_EXPIRED_S")
    local seen = {}
    for i = 1, count do
        local okH, _pkg, _stat, sender, subject, money = pcall(ns.Call, { "GetInboxHeaderInfo" }, i)
        if okH then
            local kind, name
            if type(subject) == "string" and not Secret(subject) then
                name = sold and subject:match(sold)
                if not name then
                    local n2 = expired and subject:match(expired)
                    if n2 then kind, name = "expired", n2 end
                else
                    kind = "sold"
                end
            end
            if not kind then
                local okT, _body, _s1, _s2, _take, isInvoice = pcall(ns.Call, { "GetInboxText" }, i)
                if okT and isInvoice then
                    local okI, invoiceType, itemName = pcall(ns.Call, { "GetInboxInvoiceInfo" }, i)
                    if okI and invoiceType == "seller" and type(itemName) == "string" then
                        kind, name = "sold", itemName
                    end
                end
            end
            if kind and type(name) == "string" and name ~= "" then
                local key = kind .. "|" .. tostring(sender) .. "|" .. tostring(money) .. "|" .. name
                seen[key] = (seen[key] or 0) + 1
                if seen[key] > (state.mailSeen[key] or 0) then
                    Attach(name, kind, "mail", now)
                end
            end
        end
    end
    state.mailSeen = seen
end

--- Install the own-auction log's listeners. Idempotent.
local function Install()
    if not state.frame then return false end
    if not state.posts then
        for i = 1, #POSTS_EVENTS do
            pcall(state.frame.RegisterEvent, state.frame, POSTS_EVENTS[i])
        end
        state.posts = true
    end
    return true
end

--- The recorder switch is off: drop the log's listeners.
local function Uninstall()
    if state.posts and state.frame then
        for i = 1, #POSTS_EVENTS do
            pcall(state.frame.UnregisterEvent, state.frame, POSTS_EVENTS[i])
        end
        state.posts = false
    end
    -- The scheduled read's generation moves on, so a callback that is already
    -- in C_Timer's queue can never run the diff after the switch went off.
    state.oread = false
    state.ogen = state.ogen + 1
end

local function OnEvent(_, event, a1)
    if event == "ADDON_LOADED" then
        if a1 == "Facteur" then
            M.Apply()
            -- QM-173: the toc lists Midas in OptionalDeps, so its API exists by
            -- the time this fires; the "Midas" branch below covers a client
            -- that loads it late. No Midas -> no register, no error.
            M.RegisterMidasImport()
        elseif a1 == "Midas" then M.RegisterMidasImport() end
    elseif event == "AUCTION_HOUSE_SHOW" then
        if M.Enabled() then ScheduleRead() end
    elseif event == "OWNED_AUCTIONS_UPDATED" or event == "AUCTION_HOUSE_AUCTION_CREATED" then
        -- QM-126: the CREATE payload (the auction id) is NOT the record -- the
        -- owned list is, and it is what carries quantity, buyout and the band.
        -- The event only says "read it now".
        ScheduleRead()
    elseif event == "AUCTION_CANCELED" then
        OnCanceled(a1)
        ScheduleRead()
    elseif event == "CHAT_MSG_SYSTEM" then
        OnChat(a1)
    elseif event == "MAIL_SHOW" or event == "MAIL_INBOX_UPDATE" then
        OnMail()
    elseif event == "ITEM_DATA_LOAD_RESULT" then
        -- QM-131: the payload is (itemID, success) and names no auction -- it
        -- only says "the cache moved", so the retry asks the records again. The
        -- id filter keeps an unrelated item load from walking the whole log.
        local id = tonumber(a1)
        if id and state.loaded[id] then RetryNames() end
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

-- ------------------------------------------------------- the log's public API

--- The middle of a list of numbers (the mean of the two middles when the count
--- is even), or nil for an empty list. `round` turns copper back into an
--- integer, because a half-copper price is not a price.
local function Median(list, round)
    local n = #list
    if n == 0 then return nil end
    table.sort(list)
    local v
    if n % 2 == 1 then
        v = list[(n + 1) / 2]
    else
        v = (list[n / 2] + list[n / 2 + 1]) / 2
    end
    if round then v = math.floor(v + 0.5) end
    return v
end

local function Matches(rec, filter)
    if type(filter) ~= "table" then return true end
    if filter.item ~= nil and rec.item ~= tonumber(filter.item) then return false end
    if filter.char ~= nil and not ns.SameToon(rec.char, filter.char) then return false end
    if filter.outcome ~= nil and rec.outcome ~= filter.outcome then return false end
    if filter.open == true and rec.outcome ~= nil then return false end
    if filter.open == false and rec.outcome == nil then return false end
    if filter.since ~= nil and (tonumber(rec.t) or 0) < (tonumber(filter.since) or 0) then
        return false
    end
    return true
end

--- The stored posts, oldest first, filtered by { item=id, char=name,
--- outcome="sold", open=true, since=epoch }. READ-ONLY: the records belong to
--- the saved table, so no caller may edit them.
function M.Posts(filter)
    local out = {}
    local list = Posts(Market())
    if not list then return out end
    for i = 1, #list do
        local rec = list[i]
        if type(rec) == "table" and Matches(rec, filter) then out[#out + 1] = rec end
    end
    return out
end

--- One item's outcomes and prices, over the records that have one. `gone` is a
--- CLOSED record with no proven ending, so it counts as closed but contributes
--- no hours -- it could have been a sale or a cancel. `medianSoldUnit` is
--- copper per unit.
function M.Stats(itemID)
    local id = tonumber(itemID)
    local st = { item = id, posted = 0, sold = 0, expired = 0, cancelled = 0, gone = 0,
        medianHoursToSell = nil, medianSoldUnit = nil }
    if not id then return st end
    local hours, units = {}, {}
    local list = Posts(Market())
    if not list then return st end
    for i = 1, #list do
        local rec = list[i]
        if type(rec) == "table" and rec.item == id then
            st.posted = st.posted + 1
            local o = rec.outcome
            if o == "sold" or o == "expired" or o == "cancelled" or o == "gone" then
                st[o] = st[o] + 1
            end
            local t, outT = tonumber(rec.t) or 0, tonumber(rec.outT) or 0
            if o and o ~= "gone" and t > 0 and outT >= t then
                hours[#hours + 1] = (outT - t) / 3600
            end
            if o == "sold" and tonumber(rec.unit) then units[#units + 1] = rec.unit end
        end
    end
    st.medianHoursToSell = Median(hours)
    st.medianSoldUnit = Median(units, true)
    return st
end

--- What the four time-left bands mean in seconds, measured from the player's
--- own auctions: { [band] = { min, max, n } }. The edges are nowhere in the
--- client's data, so they are MEASURED here and never hard-coded.
function M.Bands()
    local m = Market()
    if not m or type(m.bands) ~= "table" then return {} end
    return m.bands
end

--- Everything /fac debug says about the log, as data. READ-ONLY and
--- idempotent: it reads ns.db and module state and asks the client nothing, so
--- two dumps of the same second are byte-identical.
function M.PostsStatus()
    local m = Market()
    local list = Posts(m) or {}
    local open, closed, bytes, unnamed = 0, 0, 0, 0
    local out = { sold = 0, expired = 0, cancelled = 0, gone = 0 }
    local src = { inferred = 0, chat = 0, mail = 0, event = 0, status = 0 }
    for i = 1, #list do
        local rec = list[i]
        if type(rec) == "table" then
            bytes = bytes + RecBytes(rec)
            if rec.outcome == nil then
                open = open + 1
                -- QM-131: an open record with no name is CLOSEABLE by the clock
                -- only until the cache answers; count it so the player can see it.
                if type(rec.name) ~= "string" or rec.name == "" then unnamed = unnamed + 1 end
            else
                closed = closed + 1
                if out[rec.outcome] then out[rec.outcome] = out[rec.outcome] + 1 end
                if src[rec.outSrc] then src[rec.outSrc] = src[rec.outSrc] + 1 end
            end
        end
    end
    -- The evidence queue, counted live: an entry ages out of the window, and the
    -- dump must not prune it (a read that changes what it prints is not a read).
    local queued, q, now = 0, state.qev, Epoch()
    if type(q) == "table" then
        for i = 1, #q do
            local ev = q[i]
            local et = type(ev) == "table" and tonumber(ev.t) or 0
            if et and et > 0 and (now <= 0 or (now - et) <= K.qwin) then queued = queued + 1 end
        end
    end
    local bands, owned = 0, 0
    if type(m) == "table" then
        if type(m.bands) == "table" then for _ in pairs(m.bands) do bands = bands + 1 end end
        if type(m.owned) == "table" then
            for _, snap in pairs(m.owned) do
                if type(snap) == "table" and type(snap.ids) == "table" then
                    for _ in pairs(snap.ids) do owned = owned + 1 end
                end
            end
        end
    end
    return {
        on = M.Enabled(),
        records = open + closed, open = open, closed = closed,
        bytes = bytes, cap = K.maxPosts,
        sold = out.sold, expired = out.expired, cancelled = out.cancelled, gone = out.gone,
        inferred = src.inferred, chat = src.chat, mail = src.mail, event = src.event,
        status = src.status,
        bands = bands, owned = owned, last = list[#list],
        unnamed = unnamed, queued = queued,
        reads = state.oreads, lastRead = state.olast, err = state.oerr,
        pending = state.oread,
        chatPattern = Pattern("ERR_AUCTION_SOLD_S") ~= nil,
        expirePattern = Pattern("ERR_AUCTION_EXPIRED_S") ~= nil,
        invoice = type(rawget(_G, "GetInboxInvoiceInfo")) == "function",
        inbox = type(rawget(_G, "GetInboxNumItems")) == "function",
    }
end

--- ONE line from the live client: which `status` values the owned list carries,
--- whether timeLeftSeconds is filled, what the two mail-subject globals say and
--- whether the invoice route exists. Stores nothing, so the dump taken after it
--- is byte-identical to the one before.
function M.PostsProbe()
    local line
    local ah = rawget(_G, "C_AuctionHouse")
    if type(ah) ~= "table" or type(ah.GetOwnedAuctions) ~= "function" then
        line = "posts probe: this client has no C_AuctionHouse.GetOwnedAuctions"
    else
        local ok, list = pcall(ah.GetOwnedAuctions)
        if not ok or type(list) ~= "table" then
            line = "posts probe: GetOwnedAuctions refused"
        else
            local total, secs, banded = 0, 0, 0
            local st, keys = {}, {}
            for i = 1, #list do
                local a = list[i]
                if type(a) == "table" then
                    total = total + 1
                    local v = rawget(a, "status")
                    local k = "?"
                    if tonumber(v) and not Secret(v) then k = tostring(math.floor(tonumber(v))) end
                    if not st[k] then
                        st[k] = 0
                        keys[#keys + 1] = k
                    end
                    st[k] = st[k] + 1
                    local s, b = rawget(a, "timeLeftSeconds"), rawget(a, "timeLeft")
                    if tonumber(s) and not Secret(s) then secs = secs + 1 end
                    if tonumber(b) and not Secret(b) then banded = banded + 1 end
                end
            end
            table.sort(keys)
            local parts = {}
            for i = 1, #keys do parts[i] = keys[i] .. ":" .. st[keys[i]] end
            local sold, expired = rawget(_G, "ERR_AUCTION_SOLD_S"), rawget(_G, "ERR_AUCTION_EXPIRED_S")
            if type(sold) ~= "string" then sold = "-" end
            if type(expired) ~= "string" then expired = "-" end
            line = ("posts probe: owned=%d status=%s secs=%d/%d band=%d soldFmt=%q expFmt=%q invoice=%s"):format(
                total, #parts > 0 and table.concat(parts, ",") or "-", secs, total, banded,
                sold, expired, type(rawget(_G, "GetInboxInvoiceInfo")) == "function" and "yes" or "no")
        end
    end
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


-- The frame exists from load: ADDON_LOADED is how the saved table (and the
-- flag in it) is read. The own-auction log's events are registered only while
-- the flag is on. Named so the suites (and /fac debug's frame report) can find it.
state.frame = CreateFrame("Frame", "FacteurMarketFrame")
state.frame:RegisterEvent("ADDON_LOADED")
state.frame:SetScript("OnEvent", OnEvent)

ns.Market = M
