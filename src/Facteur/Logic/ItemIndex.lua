-- Logic/ItemIndex.lua
-- QM-122: an item NAME index. "Find Linen Cloth" with no id and no link.
--
-- What this client gives Facteur: `C_Item.GetItemNameByID` / `C_Item.GetItemInfo`
-- answer a NAME for an id it has cached, and nothing answers "which ids have
-- this name". So the index is built from the pools Facteur can already see, and
-- names are filled from the client's item cache:
--
--   bags    every item id any character holds      (ns.Synd.HeldIDs, QM-125)
--   recipe  reagents + products of Facteur's recipes (ns.Recipes)
--   order   every item with an order or a hold      (ns.Orders)
--   ah      Auctionator's price keys                (flag itemindex_auc, ON)
--
-- Each pool is read in its own function, under pcall: a neighbour that is
-- absent, throwing or on a changed shape costs its OWN pool and nothing else.
-- Nothing here writes into a foreign table, and no auction-house API call exists
-- in this file (it never posts, bids or scans).
--
-- Names: the item cache first (`ns.db.itemNames`, account-wide `id -> name`,
-- written only when it changes, so the next session starts warm), then
-- `C_Item.GetItemNameByID`. An id the client cannot name yet is QUEUED and asked
-- through `C_Item.RequestLoadItemDataByID`, at most Q.perTick per tick, and the
-- answer (ITEM_DATA_LOAD_RESULT / GET_ITEM_INFO_RECEIVED) fills the name in.
-- Never a guess: `I.Resolve` answers a typed name only when exactly one indexed
-- item carries it.
--
-- Build lazily: the first Search/Resolve builds, a pool stamp that moved
-- rebuilds (probed at most every Q.recheck seconds), and `I.Refresh()` forces
-- one (QM-123 opens the search box with it). Nothing runs at file scope except
-- the event frame.

local _, ns = ...

local I = {}
ns.ItemIndex = I

local Q = {
    minChars  = 2,      -- a 1-character query answers nothing (too many rows)
    limit     = 8,      -- Search's default page
    pageMax   = 50,
    perTick   = 8,      -- RequestLoadItemDataByID calls one tick may make
    tick      = 0.05,   -- seconds between drains (160 asks/s with perTick=8)
    sync      = 400,    -- names Build resolves inline; the rest drip through the queue
    qmax      = 500,    -- ids waiting for the client's item cache
    tries     = 2,      -- asks per id per session
    namesCap  = 3000,   -- ns.db.itemNames entries (~100 KB at 30 B a row)
    recheck   = 2,      -- seconds between stamp probes inside Search
}

local S = {
    built     = false,
    ids       = {},     -- [itemID] = { bags=?, recipe=?, order=?, ah=? }
    order     = {},     -- itemIDs, in the order the pools produced them
    names     = {},     -- [itemID] = name, this snapshot's answer
    known     = 0,      -- how many of those names the search can match (QM-161)
    more      = false,  -- a refill pass left unnamed ids behind (QM-161)
    held      = {},     -- [itemID] = units | false (asked, unknown)
    info      = {},     -- [itemID] = { link, quality, icon }
    pools     = {},     -- bags / recipe / order / ah -> how many ids
    notes     = {},     -- per-pool failure sentences, for /fac debug
    queue     = {},     -- itemIDs waiting for the client
    qset      = {},     -- [itemID] = true while queued
    asks      = {},     -- [itemID] = attempts this session
    failed    = {},     -- [itemID] = the client said it cannot load it
    ready     = {},     -- repaint callbacks (QM-123's open result list)
    tok       = 0,      -- scheduler token: an old callback is dead on arrival
    scheduled = false,
    stamp     = "-",
    checked   = nil,
    lastBuildMs = 0,
    worstFrameMs = 0,
    dropped   = 0,      -- ids refused because the queue was full
    pruned    = 0,      -- names evicted by the cap
    namesSize = nil,    -- cached size of ns.db.itemNames (nil = count it once)
    err       = nil,
}

-- ------------------------------------------------------------------ small helpers

--- Milliseconds from the client's own profiler, or nil. Never assumed present:
--- the harness clock is not the client's, and the numbers are only for the Dump.
local function Ms()
    local fn = rawget(_G, "debugprofilestop")
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn)
    if ok and tonumber(v) then return tonumber(v) end
    return nil
end

local function Trim(text)
    if type(text) ~= "string" then return "" end
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Accented Latin letters a player may type without the accent (or with one).
--- Both cases are mapped, because `:lower()` does not fold a multi-byte letter.
local ACCENT = {
    ["à"]="a", ["á"]="a", ["â"]="a", ["ã"]="a", ["ä"]="a", ["å"]="a",
    ["À"]="a", ["Á"]="a", ["Â"]="a", ["Ã"]="a", ["Ä"]="a", ["Å"]="a",
    ["ç"]="c", ["Ç"]="c",
    ["è"]="e", ["é"]="e", ["ê"]="e", ["ë"]="e",
    ["È"]="e", ["É"]="e", ["Ê"]="e", ["Ë"]="e",
    ["ì"]="i", ["í"]="i", ["î"]="i", ["ï"]="i",
    ["Ì"]="i", ["Í"]="i", ["Î"]="i", ["Ï"]="i",
    ["ñ"]="n", ["Ñ"]="n",
    ["ò"]="o", ["ó"]="o", ["ô"]="o", ["õ"]="o", ["ö"]="o", ["ø"]="o",
    ["Ò"]="o", ["Ó"]="o", ["Ô"]="o", ["Õ"]="o", ["Ö"]="o", ["Ø"]="o",
    ["ù"]="u", ["ú"]="u", ["û"]="u", ["ü"]="u",
    ["Ù"]="u", ["Ú"]="u", ["Û"]="u", ["Ü"]="u",
    ["ý"]="y", ["ÿ"]="y", ["Ý"]="y",
    ["ß"]="ss",
}

--- Case- and accent-insensitive form of a name or a query: the one comparison
--- every rank uses, so Search and Resolve can never disagree.
local function Fold(text)
    local s = tostring(text or ""):lower()
    if s:find("[\194-\244][\128-\191]") then
        s = s:gsub("[\194-\244][\128-\191]", function(ch) return ACCENT[ch] or ch end)
    end
    return (s:gsub("%s+", " "))
end

--- 1 exact, 2 name-prefix, 3 word-start, 4 substring, nil no match.
local function Rank(name, query)
    if name == query then return 1 end
    if name:sub(1, #query) == query then return 2 end
    local init, seen = 1, false
    while true do
        local at = name:find(query, init, true)
        if not at then break end
        seen = true
        local before = name:sub(at - 1, at - 1)
        if not before:find("%w") then return 3 end
        init = at + 1
    end
    return seen and 4 or nil
end

-- --------------------------------------------------------------- the name cache

local function NamesTable(create)
    local db = type(ns.db) == "table" and ns.db or nil
    if not db then return nil end
    local book = db.itemNames
    if type(book) ~= "table" then
        if not create then return nil end
        book = {}
        db.itemNames = book
    end
    return book
end

local function Count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

--- Keep `ns.db.itemNames` under Q.namesCap WITHOUT ever dropping an id one of the
--- pools still produces: those are the rows a search can return, and they are
--- re-derivable only by another cache round trip. Deterministic: lowest id first.
local function Prune(book)
    local n = Count(book)
    if n <= Q.namesCap then
        S.namesSize = n
        return 0
    end
    local cand = {}
    for id in pairs(book) do
        if not S.ids[id] then cand[#cand + 1] = id end
    end
    table.sort(cand, function(a, b) return tostring(a) < tostring(b) end)
    local drop, dropped = n - Q.namesCap, 0
    for i = 1, #cand do
        if dropped >= drop then break end
        book[cand[i]] = nil
        dropped = dropped + 1
    end
    S.pruned = S.pruned + dropped
    S.namesSize = Count(book)
    return dropped
end

--- Write one name, only when it changed, and only for an id a pool produced.
local function WriteName(id, name)
    if not S.ids[id] then return false end
    -- QM-161: an id the AH pool ALONE produced is not persisted. The price table
    -- carries ~15k keys and the 3000-row budget exists for the inventory names a
    -- player re-meets every session; an auction name still answers through this
    -- snapshot and is re-derived from the client's own cache on the next build.
    local rec = S.ids[id]
    if rec and rec.ah and not (rec.bags or rec.recipe or rec.order) then return false end
    local book = NamesTable(true)
    if not book then return false end
    if book[id] == name then return false end
    -- Counting the whole cache on every write is O(n) per name: a 5000-row
    -- first build would walk it 5000 times. Track the size instead; the full
    -- walk happens only when the cap is actually reached.
    if not S.namesSize then S.namesSize = Count(book) end
    if book[id] == nil then S.namesSize = S.namesSize + 1 end
    book[id] = name
    if S.namesSize > Q.namesCap then Prune(book) end
    return true
end

--- The client-side name for one id, cached: the saved table, then
--- C_Item.GetItemNameByID, then C_Item.GetItemInfo's first return. nil = cold.
local function CachedName(id)
    local book = NamesTable(false)
    local saved = book and book[id]
    if type(saved) == "string" and saved ~= "" then return saved end
    local name = ns.Call({ "C_Item.GetItemNameByID" }, id)
    if type(name) ~= "string" or name == "" then
        name = ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, id)
    end
    if type(name) == "string" and name ~= "" then
        WriteName(id, name)
        return name
    end
    return nil
end

--- Link / quality / icon for one id, from the client's own 18 returns, cached
--- for the session. Resolved for a RETURNED page only (never the whole index).
local function Detail(id)
    local got = S.info[id]
    if got then return got end
    local _, link, quality, _, _, _, _, _, _, icon =
        ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, id)
    got = {
        link = type(link) == "string" and link ~= "" and link or nil,
        quality = tonumber(quality),
        icon = (type(icon) == "string" or type(icon) == "number") and icon or nil,
    }
    S.info[id] = got
    return got
end

--- Units one id is held in, asked of Syndicator ONCE per id per session
--- (bags + bank + mail, its own definition). nil = no answer, never 0.
local function Held(id)
    local got = S.held[id]
    if got ~= nil then return got or nil end
    local synd = ns.Synd
    if type(synd) ~= "table" or type(synd.Stock) ~= "function" then return nil end
    local ok, ans = pcall(synd.Stock, id)
    if not ok or type(ans) ~= "table" then
        S.held[id] = false
        return nil
    end
    S.held[id] = tonumber(ans.onHand) or 0
    return S.held[id]
end

-- ------------------------------------------------------------------ the pools
-- Each reader answers a SET of ids, or nil (it cannot answer). pcall at the call
-- site keeps one neighbour's throw out of every other pool.

local function BagSet()
    local synd = ns.Synd
    if type(synd) ~= "table" or type(synd.HeldIDs) ~= "function" then return nil, "off" end
    -- Available() is Syndicator's own "is there data yet" answer; absent means
    -- the neighbour is not installed, and that is the pool being OFF.
    if type(synd.Available) == "function" then
        local okOn, on = pcall(synd.Available)
        if okOn and not on then return nil, "off" end
    end
    local ids = synd.HeldIDs()
    if type(ids) ~= "table" then return nil, "no answer" end
    return ids
end

local function RecipeSet()
    local R = ns.Recipes
    if type(R) ~= "table" or type(R.Ids) ~= "function"
        or type(R.Schematic) ~= "function" then return nil, "off" end
    local ids = R.Ids()
    if type(ids) ~= "table" then return nil, "no answer" end
    local set = {}
    for _, recipeID in ipairs(ids) do
        local sch = R.Schematic(tonumber(recipeID))
        if type(sch) == "table" then
            local out = tonumber(sch.outputItemID)
            if out then set[out] = true end
            for _, d in ipairs(type(sch.derived) == "table" and sch.derived or {}) do
                local id = type(d) == "table" and tonumber(d.itemID) or nil
                if id then set[id] = true end
            end
        end
    end
    return set
end

local function OrderSet()
    local O = ns.Orders
    if type(O) ~= "table" or type(O.Rows) ~= "function" then return nil, "off" end
    local rows = O.Rows()
    if type(rows) ~= "table" then return nil, "no answer" end
    local set = {}
    for _, row in ipairs(rows) do
        local id = type(row) == "table" and tonumber(row.itemID) or nil
        if id then set[id] = true end
    end
    return set
end

--- Is the Auctionator pool switched on? QM-161: ON by default -- the trial the
--- QM-122 handoff asked for is what put the auction house's item names into the
--- + ORDER search. An explicit `false` is the opt-out:
---   /run FacteurDB.flags.itemindex_auc = false
function I.AucOn()
    local db = type(ns.db) == "table" and ns.db or nil
    local flags = db and db.flags
    if type(flags) ~= "table" then return true end
    return flags.itemindex_auc ~= false
end

--- Auctionator's own price table, read-only and shape-checked. Its keys are
--- `tostring(itemID)` or `gr:<itemID>:<suffixLabel>` (Source/Database/Mixin.lua;
--- QM-107's link rule is the same split), so the id is the part this pool keeps.
local function AucSet()
    if not I.AucOn() then return nil, "off" end
    local auc = rawget(_G, "Auctionator")
    if type(auc) ~= "table" then return nil, "absent" end
    local okDb, db = pcall(function() return auc.Database end)
    if not okDb or type(db) ~= "table" then return nil, "no database" end
    local book = rawget(db, "db")
    if type(book) ~= "table" then return nil, "no rows" end
    local set, bad = {}, 0
    for key, row in pairs(book) do
        local id
        if type(key) == "number" then
            id = key
        elseif type(key) == "string" then
            id = tonumber(key:match("^%s*(%d+)%s*$"))
            if not id then id = tonumber(key:match("^gr:(%d+):") or "") end
        end
        -- A row that is not a table is a shape this build does not know: skip
        -- it and count it, never invent an id and never error the pool.
        if id and id > 0 and type(row) == "table" then
            set[id] = true
        elseif id == nil and type(key) == "string" then
            bad = bad + 1
        end
    end
    if bad > 0 then S.err = ("auctionator: %d key(s) carried no item id"):format(bad) end
    return set
end

--- Merge one pool's set into the snapshot: [id] = { bags=true, ... }.
local function Merge(pool, order, set, src)
    local n = 0
    for raw in pairs(type(set) == "table" and set or {}) do
        local id = tonumber(raw)
        if id and id > 0 then
            id = math.floor(id)
            local rec = pool[id]
            if not rec then
                rec = {}
                pool[id] = rec
                order[#order + 1] = id
            end
            if not rec[src] then
                rec[src] = true
                n = n + 1
            end
        end
    end
    return n
end

-- ------------------------------------------------------------------ the queue

--- Put one id in the load queue. The queue is BOUNDED (Q.qmax): past it the id
--- is counted and dropped, and the NEXT build asks again, so a huge pool makes
--- progress across builds instead of growing a table without a ceiling.
local function Queue(id)
    if S.names[id] or S.qset[id] then return false end
    if S.asks[id] and S.asks[id] >= Q.tries then return false end
    if #S.queue >= Q.qmax then
        S.dropped = S.dropped + 1
        return false
    end
    S.queue[#S.queue + 1] = id
    S.qset[id] = true
    return true
end

--- Wake the repaint callbacks an open result list installed. Each is pcall'd: a
--- UI that throws must not take the drain (or Blizzard's dispatch) with it.
local function Notify()
    local list = S.ready
    if type(list) ~= "table" or #list == 0 then return 0 end
    local ran = 0
    for i = 1, #list do
        local fn = list[i]
        if type(fn) == "function" then
            local ok, err = pcall(fn)
            if ok then ran = ran + 1 else S.err = tostring(err) end
        end
    end
    return ran
end

local Build, Ensure, Schedule, Step

--- Put one name into the snapshot, keeping `S.known` (what the + ORDER search can
--- match, and the number its empty state quotes) in step with `S.names`.
local function Remember(id, name)
    if S.names[id] == name then return false end
    if S.names[id] == nil then S.known = S.known + 1 end
    S.names[id] = name
    return true
end

--- QM-161: the queue is capped (Q.qmax), so a 15k-name AH pool leaves ids
--- REFUSED after one build. Refill the queue from what the pools produced and
--- the client has not answered yet, once the drain empties: each id still gets
--- at most Q.tries asks, so a pool the client cannot name costs one scan.
local function Refill()
    S.dropped = 0
    local queued = 0
    for i = 1, #S.order do
        if queued >= Q.qmax then break end
        local id = S.order[i]
        if not S.names[id] and not S.qset[id] and (S.asks[id] or 0) < Q.tries then
            S.queue[#S.queue + 1] = id
            S.qset[id] = true
            queued = queued + 1
        end
    end
    -- A pass that filled the queue may have work left; a pass that queued
    -- nothing ends the drip (every id is named, or out of Q.tries asks).
    S.more = (queued >= Q.qmax)
    return queued
end

--- One drain tick: at most Q.perTick load requests, then reschedule while the
--- queue still holds anything. `tok` is the cancel token: a callback left over
--- from an earlier schedule (a Stop, a forced rebuild, a /reload) is dead.
Step = function(tok)
    if tok ~= S.tok then return end
    S.scheduled = false
    local t0 = Ms()
    local n, learned = 0, 0
    while #S.queue > 0 and n < Q.perTick do
        local id = table.remove(S.queue, 1)
        S.qset[id] = nil
        local name = CachedName(id)
        if name then
            if Remember(id, name) then learned = learned + 1 end
        elseif not S.failed[id] and (S.asks[id] or 0) < Q.tries then
            S.asks[id] = (S.asks[id] or 0) + 1
            ns.PCall("C_Item.RequestLoadItemDataByID", id)
        end
        n = n + 1
    end
    local t1 = Ms()
    if t0 and t1 and (t1 - t0) > S.worstFrameMs then S.worstFrameMs = t1 - t0 end
    if learned > 0 then Notify() end
    if #S.queue == 0 and (S.dropped > 0 or S.more) then Refill() end
    if #S.queue > 0 then Schedule() end
end

--- Arm the next tick. ONE scheduled callback at a time (`S.scheduled` is the
--- guard), so a second build can never stack a second chain.
Schedule = function()
    if S.scheduled then return true end
    local timer = rawget(_G, "C_Timer")
    local after = type(timer) == "table" and rawget(timer, "After")
    if type(after) ~= "function" then return false end
    S.tok = S.tok + 1
    local tok = S.tok
    S.scheduled = true
    local ok = pcall(after, Q.tick, function() Step(tok) end)
    if not ok then
        S.scheduled = false
        return false
    end
    return true
end

--- The client finished caching an item (ITEM_DATA_LOAD_RESULT or
--- GET_ITEM_INFO_RECEIVED): a name that lands goes into the snapshot and wakes
--- the open list; anything still queued resumes.
local function Learn(id)
    id = tonumber(id)
    if not id then return false end
    -- CachedName writes a name only for an id a pool produced (WriteName's own
    -- guard), so an event about somebody else's item costs one cache read.
    local name = CachedName(id)
    if not name then
        if #S.queue > 0 then Schedule() end
        return false
    end
    if S.ids[id] and S.names[id] == nil then S.known = S.known + 1 end
    if S.ids[id] and S.names[id] ~= name then S.names[id] = name end
    Notify()
    if #S.queue > 0 then Schedule() end
    return true
end

-- ------------------------------------------------------------------ the build

--- What a rebuild is allowed to react to. Syndicator publishes no update stamp
--- (its API/Main.lua has none), so its character COUNT is the only part of its
--- state visible here; the recipe and order counts are Facteur's own. The exact
--- trigger is `I.Refresh()` (QM-123 calls it when the search box opens).
local function Stamp()
    local chars, recipes, orders, keys = 0, 0, 0, 0
    local synd = ns.Synd
    if type(synd) == "table" and type(synd.Names) == "function" then
        local ok, list = pcall(synd.Names)
        if ok and type(list) == "table" then chars = #list end
    end
    local R = ns.Recipes
    if type(R) == "table" and type(R.Ids) == "function" then
        local ok, ids = pcall(R.Ids)
        if ok and type(ids) == "table" then recipes = #ids end
    end
    local O = ns.Orders
    if type(O) == "table" and type(O.Rows) == "function" then
        local ok, rows = pcall(O.Rows)
        if ok and type(rows) == "table" then orders = #rows end
    end
    if I.AucOn() then
        local auc = rawget(_G, "Auctionator")
        local okDb, db = pcall(function() return type(auc) == "table" and auc.Database or nil end)
        local book = okDb and type(db) == "table" and rawget(db, "db") or nil
        if type(book) == "table" then
            for _ in pairs(book) do keys = keys + 1 end
        end
    end
    return ("chars=%d recipes=%d orders=%d ah=%d"):format(chars, recipes, orders, keys)
end

--- Build the snapshot from the pools, resolving what names the cache already
--- knows and queueing the rest. Every pool is isolated: one that is absent,
--- throws or answers a shape we do not know costs its own rows, nothing else.
Build = function(stamp)
    local t0 = Ms()
    local pool, order = {}, {}
    local sizes, notes = {}, {}
    local function read(name, reader)
        local ok, set, why = pcall(reader)
        if ok and type(set) == "table" then
            sizes[name] = Merge(pool, order, set, name)
        else
            sizes[name] = 0
            notes[#notes + 1] = name .. ": " .. tostring(ok and (why or "no data") or set)
        end
    end
    read("bags", BagSet)
    read("recipe", RecipeSet)
    read("order", OrderSet)
    read("ah", AucSet)

    -- The snapshot EXISTS before the names are resolved: CachedName writes
    -- `ns.db.itemNames` through WriteName, which refuses an id no pool produced,
    -- and Prune evicts against the pool. Resolving first would leave the cache
    -- cold for a whole session on the first build (QM-122's suite caught it).
    S.ids, S.order = pool, order
    local names, pending = {}, 0
    S.names = names
    S.known = 0
    -- QM-161: the ah pool can be 15k ids, and this Build runs on the + ORDER
    -- box's FIRST keystroke. Resolve the head of the order inline (bags, recipes
    -- and orders come first) and let the rest drip through the worker's 8/tick
    -- queue -- the box answers from the partial snapshot meanwhile.
    local inline = 0
    for i = 1, #order do
        local id = order[i]
        local name
        if inline < Q.sync then
            inline = inline + 1
            name = CachedName(id)
        end
        if name then
            names[id] = name
            S.known = S.known + 1
        else
            Queue(id)
            pending = pending + 1
        end
    end

    S.pools, S.notes = sizes, notes
    S.stamp = stamp or Stamp()
    S.built = true
    local t1 = Ms()
    S.lastBuildMs = (t0 and t1) and (t1 - t0) or 0
    if pending > 0 then Schedule() end
    return S
end

--- The lazy door: build on the first question, rebuild when a pool's stamp
--- moved -- probed at most every Q.recheck seconds, never per keystroke.
Ensure = function(force)
    if force or not S.built then return Build() end
    local now = type(ns.Now) == "function" and ns.Now() or 0
    if now > 0 and S.checked and (now - S.checked) < Q.recheck then return S end
    S.checked = now
    local stamp = Stamp()
    if stamp ~= S.stamp then return Build(stamp) end
    return S
end

-- ---------------------------------------------------------------------- API

--- Force a rebuild (the search box opening, a bag change just seen) and restart
--- the drain. Old callbacks die on the token.
function I.Refresh()
    return Build()
end

--- Cancel the drain and forget the queue. Called on the flag going off and by
--- the fixtures; nothing else can stack a ticker after it.
function I.Stop()
    S.tok = S.tok + 1
    S.scheduled = false
    S.queue = {}
    S.qset = {}
    return true
end

--- QM-123: repaint an open result list when a name lands. Returns true.
function I.OnReady(fn)
    if type(fn) ~= "function" then return false end
    S.ready[#S.ready + 1] = fn
    return true
end

function I.OffReady(fn)
    for i = #S.ready, 1, -1 do
        if S.ready[i] == fn then table.remove(S.ready, i) end
    end
    return true
end

local SOURCES = { "bags", "recipe", "order", "ah" }

--- One Search row. `held` and the link/quality/icon come from the client and
--- from Syndicator, so they are resolved for a RETURNED page only, once per id
--- per session -- never for every indexed item.
local function Row(id, name)
    local rec = S.ids[id] or {}
    local sources = {}
    for i = 1, #SOURCES do
        if rec[SOURCES[i]] then sources[#sources + 1] = SOURCES[i] end
    end
    local det = Detail(id)
    return {
        itemID = id, name = name, link = det.link, quality = det.quality,
        icon = det.icon, held = Held(id), sources = sources,
    }
end

--- The one comparison both the candidate sort and the returned page use:
--- rank, then units held (bigger first), then name.
local function Compare(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    local ha, hb = tonumber(a.held) or 0, tonumber(b.held) or 0
    if ha ~= hb then return ha > hb end
    return tostring(a.name) < tostring(b.name)
end

--- Search the index. `{}` for a query shorter than Q.minChars, and `{}` when
--- nothing matches -- never a guess. Sorted: exact name, name-prefix,
--- word-start, substring; ties by units held, then name.
---
--- QM-161: this is the + ORDER box's door, so the FIRST keystroke builds the
--- index (Ensure) and answers from whatever names are resolved; ids still
--- waiting for the client drain in at most Q.perTick per tick and the open list
--- repaints through OnReady, so a cold index is never a dead box.
function I.Search(query, limit)
    local fq = Fold(Trim(query))
    if #fq < Q.minChars then return {} end
    Ensure(false)
    local want = math.floor(tonumber(limit) or Q.limit)
    if want < 1 then want = Q.limit end
    if want > Q.pageMax then want = Q.pageMax end

    local cands = {}
    for i = 1, #S.order do
        local id = S.order[i]
        local name = S.names[id]
        if name then
            local rank = Rank(Fold(name), fq)
            if rank then cands[#cands + 1] = { id = id, rank = rank, name = name } end
        end
    end
    if #cands == 0 then return {} end
    table.sort(cands, Compare)

    local page = {}
    for i = 1, math.min(want, #cands) do page[i] = cands[i] end
    for i = 1, #page do page[i].held = Held(page[i].id) end
    if #page > 1 then table.sort(page, Compare) end
    local out = {}
    for i = 1, #page do out[i] = Row(page[i].id, page[i].name) end
    return out
end

--- What the player typed -> an item id. (a) a numeric id, (b) an item link,
--- (c) a name exactly ONE indexed item carries. Anything else is nil plus the
--- sentence saying what to do -- a typed name is NEVER answered with a guess.
function I.Resolve(text)
    local typed = Trim(text)
    if typed == "" then return nil, "type an item id, an item link or a name" end
    local id = tonumber(typed)
    if id and id > 0 then return math.floor(id) end
    local fromLink = typed:match("item:(%d+)")
    if fromLink then return tonumber(fromLink) end

    Ensure(false)
    local fq = Fold(typed)
    local hits = {}
    for i = 1, #S.order do
        local item = S.order[i]
        local name = S.names[item]
        if name and Fold(name) == fq then hits[#hits + 1] = item end
    end
    if #hits == 1 then return hits[1] end
    if #hits > 1 then
        return nil, ("%d items match '%s' - pick one"):format(#hits, typed)
    end
    return nil, ("no item named '%s' yet (the index knows %d items)"):format(typed, #S.order)
end

--- Everything /fac debug needs, READ-ONLY: it never builds, never asks the
--- client, never moves a counter, so two dumps in a row are identical.
function I.Status()
    local names = 0
    local book = NamesTable(false)
    if type(book) == "table" then names = Count(book) end
    local function size(name) return tonumber(S.pools[name]) or 0 end
    return {
        built = S.built == true,
        pools = { bags = size("bags"), recipe = size("recipe"),
                  order = size("order"), ah = size("ah") },
        names = names,
        known = S.known or 0,
        cap = Q.namesCap,
        indexed = #S.order,
        pending = #S.queue,
        perTick = Q.perTick,
        tick = Q.tick,
        dropped = S.dropped,
        pruned = S.pruned,
        lastBuildMs = S.lastBuildMs,
        worstFrameMs = S.worstFrameMs,
        stamp = S.stamp,
        auc = I.AucOn(),
        notes = S.notes,
        err = S.err,
    }
end

-- ------------------------------------------------------------------- the events

local frame = CreateFrame("Frame", "FacteurItemIndexFrame")
frame:RegisterEvent("ITEM_DATA_LOAD_RESULT")
frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
frame:SetScript("OnEvent", function(_, event, id, success)
    local n = tonumber(id)
    if not n then return end
    if event == "ITEM_DATA_LOAD_RESULT" and success == false then
        S.failed[n] = true
    end
    -- pcall: a throw inside an event handler lands in Blizzard's dispatch with
    -- nobody to catch it. A broken callback is a missing repaint, not an error.
    local ok, err = pcall(Learn, n)
    if not ok then S.err = tostring(err) end
end)

