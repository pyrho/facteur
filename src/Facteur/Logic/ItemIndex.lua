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
-- QM-231 (player report 2026-12-12): the + ORDER search rebuilt itself in a hot
-- loop and could not see the auction house. Four rules now hold:
--
--   * Auctionator is EVENTLESS. Its price table changes while it scans and
--     prices, so counting its keys in the rebuild stamp rebuilt the snapshot on
--     every probe (Q.recheck) -- and with a query that matched nothing, that
--     rebuild WAS the CPU the player saw. The stamp is now built from counts
--     Facteur already holds (character, recipe and order rows), never from a
--     `pairs()` walk of a foreign table.
--     The Q.aucEvery clock inside Ensure (>= 60 s, probed from Search/Resolve)
--     is the ONLY refresh door in production today: no shipped file calls
--     `I.Refresh()` or `I.Stop()` -- only the fixtures do -- and the stamp
--     deliberately does not watch bag contents. So a bag swap, a loot or an
--     Auctionator scan that lands between two builds stays invisible for up to
--     Q.aucEvery seconds. `I.Refresh()` is the cheap door for whoever wires a
--     caller; until then the clock is the guarantee.
--   * A rebuild never throws work away: attempts (`S.asks`) and the names the
--     client already answered carry into the new snapshot, so no id is ever
--     re-asked from zero.
--   * Repaints are COALESCED: Notify() marks the list dirty and arms ONE paint
--     per Q.paint seconds (cancelled by the same token as the drain), so 160
--     learned names a second cost at most 4 repaints instead of 160 full scans.
--   * The drip is a CURSOR over the pool, not a bounded queue that resets. It is
--     persisted (`ns.db.itemNamesCursor`) so a /reload continues where the client
--     left off, and a 15k AH pool eventually gets named. When the cursor reaches
--     the last id the index is TERMINAL (`S.exhausted`): the box says "no match"
--     plus the names it knows and the size of the AH pool, instead of
--     "indexing names..." forever.
--
-- Names live in two bounded books. `ns.db.itemNames` (Q.namesCap) holds the
-- inventory/recipe/order names a player re-meets every session; QM-231 added
-- `ns.db.itemNamesAh` (Q.ahCap) for the AH-only ones -- the old rule refused to
-- persist them, which left the AH half cold every session -- with an LRU by the
-- build that last saw them (`ns.db.itemNamesAhSeen`). The client's own cache is
-- asked next, and an id it cannot name yet is asked through
-- `C_Item.RequestLoadItemDataByID`, at most Q.perTick per tick.
--
-- Never a guess: `I.Resolve` answers a typed name only when exactly one indexed
-- item carries it.
--
-- Build lazily: the first Search/Resolve builds; `I.Refresh()` forces one (the
-- harness calls it; nothing in production does yet -- the Q.aucEvery clock is
-- the production door).
-- Nothing runs at file scope except the event frame.

local _, ns = ...

local I = {}
ns.ItemIndex = I

local Q = {
    minChars  = 2,      -- a 1-character query answers nothing (too many rows)
    limit     = 8,      -- Search's default page
    pageMax   = 50,
    perTick   = 8,      -- RequestLoadItemDataByID calls one tick may make
    tick      = 0.05,   -- seconds between drains (160 asks/s with perTick=8)
    sync      = 400,    -- names Build resolves inline; the rest drip through the cursor
    tries     = 2,      -- asks per id per session
    namesCap  = 3000,   -- ns.db.itemNames entries (~100 KB at 30 B a row)
    ahCap     = 20000,  -- QM-231: ns.db.itemNamesAh entries (the AH-only names)
    recheck   = 2,      -- seconds between stamp probes inside Search
    paint     = 0.25,   -- QM-231: at most one repaint per this many seconds
    aucEvery  = 60,     -- QM-231: re-read Auctionator's table at most this often
}

local S = {
    built     = false,
    ids       = {},     -- [itemID] = { bags=?, recipe=?, order=?, ah=? }
    order     = {},     -- itemIDs, in the order the pools produced them
    names     = {},     -- [itemID] = name, this snapshot's answer
    fold      = {},     -- [itemID] = folded name, computed once (QM-231)
    known     = 0,      -- how many of those names the search can match (QM-161)
    gen       = 0,      -- bumped whenever the snapshot's names change (Search cache)
    held      = {},     -- [itemID] = units | false (asked, unknown)
    info      = {},     -- [itemID] = { link, quality, icon }
    pools     = {},     -- bags / recipe / order / ah -> how many ids
    notes     = {},     -- per-pool failure sentences, for /fac debug
    asks      = {},     -- [itemID] = attempts this session (SURVIVES rebuilds)
    spent     = {},     -- [itemID] = its asks are used up and it is still nameless
    failed    = {},     -- [itemID] = the client said it cannot load it
    pending   = 0,      -- ids ahead of the cursor the pass still means to ask
    pendingSet = {},    -- [itemID] = true while it is counted in `pending`
    unnamed   = 0,      -- indexed ids with no name yet
    unnameable = 0,     -- unnamed after the WHOLE pool was asked (terminal)
    cursor    = 1,      -- index into S.order: the next id the pass considers
    exhausted = false,  -- the pass reached the end of the pool
    askedLast = nil,    -- the last id the pass asked (persisted as the cursor)
    ready     = {},     -- repaint callbacks (QM-123's open result list)
    tok       = 0,      -- cancel token: a tick or a paint armed before a Stop/
                        -- rebuild is dead on arrival
    scheduled = false,
    paintDue  = false,  -- one coalesced repaint is armed
    dirty     = false,  -- names landed since that repaint
    paints    = 0,      -- repaints actually delivered (a coalescing counter)
    builds    = 0,      -- snapshots built (a churn counter, for /fac debug)
    cache     = nil,    -- { q, gen, want, page }: Search's last answer (QM-231)
    stamp     = "-",
    checked   = nil,
    aucAt     = nil,    -- when the ah pool was last re-read (QM-231)
    lastBuildMs = 0,
    worstFrameMs = 0,
    pruned    = 0,      -- names evicted by the inventory cap
    namesSize = nil,    -- cached size of ns.db.itemNames (nil = count it once)
    ahSize    = nil,    -- cached size of ns.db.itemNamesAh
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

--- The client's timer, or nil: the harness has its own and the client always has
--- C_Timer, so a missing one disables the drip/paint rather than erroring.
local function Timers()
    local timer = rawget(_G, "C_Timer")
    local after = type(timer) == "table" and rawget(timer, "After")
    if type(after) ~= "function" then return nil end
    return after
end

-- --------------------------------------------------------------- the name books

--- One saved-variable book, shape-checked. A junk value is "no book" (or a fresh
--- one on write), never a crash: the player's SV is not ours to trust.
local function Book(key, create)
    local db = type(ns.db) == "table" and ns.db or nil
    if not db then return nil end
    local book = db[key]
    if type(book) ~= "table" then
        if not create then return nil end
        book = {}
        db[key] = book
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

--- QM-231: the AH-only book's cap. Stale rows go first (an id the current
--- snapshot no longer produces), then the oldest generation, and a prune is rare
--- (only past 20k) so the full walk is fine here and nowhere else.
local function PruneAh(book, seen)
    local n = S.ahSize or Count(book)
    local drop = n - Q.ahCap
    if drop <= 0 then return 0 end
    local cand = {}
    for id in pairs(book) do cand[#cand + 1] = id end
    table.sort(cand, function(a, b)
        local pa = S.ids[a] and 1 or 0
        local pb = S.ids[b] and 1 or 0
        if pa ~= pb then return pa < pb end
        local ga = (seen and tonumber(seen[a])) or 0
        local gb = (seen and tonumber(seen[b])) or 0
        if ga ~= gb then return ga < gb end
        return tostring(a) < tostring(b)
    end)
    local dropped = 0
    for i = 1, #cand do
        if dropped >= drop then break end
        book[cand[i]] = nil
        if seen then seen[cand[i]] = nil end
        dropped = dropped + 1
    end
    S.ahSize = Count(book)
    return dropped
end

--- Write one name into the AH book (QM-231), stamped with this build's
--- generation so PruneAh can tell the oldest rows apart.
local function WriteAhName(id, name)
    local book = Book("itemNamesAh", true)
    if not book then return false end
    local seen = Book("itemNamesAhSeen", true)
    if book[id] == name and (not seen or seen[id] == S.builds) then return false end
    if not S.ahSize then S.ahSize = Count(book) end
    if book[id] == nil then S.ahSize = S.ahSize + 1 end
    book[id] = name
    if seen then seen[id] = S.builds end
    if S.ahSize > Q.ahCap then PruneAh(book, seen) end
    return true
end

--- Write one name, only when it changed, and only for an id a pool produced.
local function WriteName(id, name)
    local rec = S.ids[id]
    if not rec then return false end
    -- QM-231: an id the AH pool ALONE produced goes to its OWN book. The 3000-row
    -- inventory budget stays for the names a player re-meets every session; the
    -- auction house's ~15k get their own cap so the next session starts warm
    -- instead of re-asking the client for all of them.
    if rec.ah and not (rec.bags or rec.recipe or rec.order) then
        return WriteAhName(id, name)
    end
    local book = Book("itemNames", true)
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

--- A saved name for one id, from either book. Junk rows are ignored.
local function SavedName(id)
    local inv = Book("itemNames", false)
    local name = inv and inv[id]
    if type(name) == "string" and name ~= "" then return name end
    local ah = Book("itemNamesAh", false)
    name = ah and ah[id]
    if type(name) == "string" and name ~= "" then return name end
    return nil
end

--- The client-side name for one id, cached: a saved book, then
--- C_Item.GetItemNameByID, then C_Item.GetItemInfo's first return. nil = cold.
local function CachedName(id)
    local saved = SavedName(id)
    if saved then return saved end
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
--- QM-231: this is the ONLY walk of the price table, and it runs once per build.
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

-- ------------------------------------------------------------- the pass's state

local Build, Ensure, Schedule, Step, Notify

--- One id leaves the "still to ask" count: it was named, asked, or spent.
local function LeavePending(id)
    if S.pendingSet[id] then
        S.pendingSet[id] = nil
        if S.pending > 0 then S.pending = S.pending - 1 end
    end
end

--- Put one name into the snapshot, keeping `S.known` (what the + ORDER search can
--- match, and the number its empty state quotes) in step with `S.names`, and the
--- folded form the search compares against (QM-231: computed ONCE per name).
local function Remember(id, name)
    local had = S.names[id]
    if had == name then return false end
    S.names[id] = name
    S.fold[id] = Fold(name)
    S.gen = S.gen + 1
    if had == nil then
        S.known = S.known + 1
        if S.unnamed > 0 then S.unnamed = S.unnamed - 1 end
        if S.exhausted and S.unnameable > 0 then S.unnameable = S.unnameable - 1 end
        LeavePending(id)
    end
    return true
end

--- Deliver one coalesced repaint. Dead on arrival when a Stop or a rebuild bumped
--- the token (the same token the drain dies on).
local function PaintFire(tok)
    if tok ~= S.tok then return end
    S.paintDue = false
    if not S.dirty then return end
    S.dirty = false
    S.paints = S.paints + 1
    local list = S.ready
    if type(list) ~= "table" or #list == 0 then return end
    for i = 1, #list do
        local fn = list[i]
        if type(fn) == "function" then
            local ok, err = pcall(fn)
            if not ok then S.err = tostring(err) end
        end
    end
end

--- QM-231: a name landed. Mark the list dirty and arm ONE repaint per Q.paint
--- seconds. At Q.perTick = 8 / Q.tick = 0.05 a per-name repaint was a full pool
--- scan ~160 times a second -- the player's high-CPU report.
Notify = function()
    S.dirty = true
    if S.paintDue then return false end
    local list = S.ready
    if type(list) ~= "table" or #list == 0 then return false end
    local after = Timers()
    if not after then return false end
    S.paintDue = true
    local tok = S.tok
    local ok = pcall(after, Q.paint, function() PaintFire(tok) end)
    if not ok then
        S.paintDue = false
        return false
    end
    return true
end

--- One drain tick: walk the cursor, at most Q.perTick load requests, then
--- reschedule while the pool has ids left. `tok` is the cancel token: a callback
--- left over from an earlier schedule (a Stop, a forced rebuild, a /reload) is
--- dead. QM-231: the cursor never resets, so a 15k pool is walked ONCE and every
--- id the client answers is remembered for good.
Step = function(tok)
    if tok ~= S.tok then return end
    S.scheduled = false
    local t0 = Ms()
    local asked, visits = 0, 0
    -- `visits` bounds a tick that is only SKIPPING ids the client already named
    -- (a warm pool after a rebuild its cursor could not resume): 256 visits a
    -- tick keeps one frame short whatever the snapshot looks like.
    while S.cursor <= #S.order and asked < Q.perTick and visits < Q.perTick * 32 do
        visits = visits + 1
        local id = S.order[S.cursor]
        local name = S.names[id]
        if name ~= nil then
            LeavePending(id)
            S.cursor = S.cursor + 1
        elseif (S.asks[id] or 0) >= Q.tries then
            -- Its asks are spent and the client never answered: counted once.
            if not S.spent[id] then
                S.spent[id] = true
                S.unnameable = S.unnameable + 1
            end
            LeavePending(id)
            S.cursor = S.cursor + 1
        else
            local got = CachedName(id)
            if got then
                Remember(id, got)
                LeavePending(id)
                S.cursor = S.cursor + 1
            else
                S.asks[id] = (S.asks[id] or 0) + 1
                ns.PCall("C_Item.RequestLoadItemDataByID", id)
                S.askedLast = id
                asked = asked + 1
                LeavePending(id)
                S.cursor = S.cursor + 1
            end
        end
    end
    local t1 = Ms()
    if t0 and t1 and (t1 - t0) > S.worstFrameMs then S.worstFrameMs = t1 - t0 end
    -- Persist WHERE the pass is (one integer per tick, not per ask), so a /reload
    -- continues instead of asking a 15k pool from the top again.
    if S.askedLast then
        local db = type(ns.db) == "table" and ns.db or nil
        if db then db.itemNamesCursor = S.askedLast end
    end
    if S.cursor > #S.order then
        -- TERMINAL: the whole pool has been asked. Whatever is still nameless is
        -- what THIS client cannot name, and the box says so instead of
        -- "indexing names..." forever (QM-231).
        S.exhausted = true
        S.pending, S.pendingSet = 0, {}
        S.unnameable = S.unnamed
        return
    end
    Schedule()
end

--- Arm the next tick. ONE scheduled callback at a time (`S.scheduled` is the
--- guard) and the token carried in: a Stop or a rebuild kills the chain.
Schedule = function()
    if S.scheduled then return true end
    local after = Timers()
    if not after then return false end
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
--- GET_ITEM_INFO_RECEIVED): a name that lands goes into the snapshot and the
--- open list is repainted (coalesced, Q.paint); anything still ahead of the
--- cursor resumes.
local function Learn(id)
    id = tonumber(id)
    if not id then return false end
    -- CachedName writes a name only for an id a pool produced (WriteName's own
    -- guard), so an event about somebody else's item costs one cache read.
    local name = CachedName(id)
    if not name then
        if S.cursor <= #S.order then Schedule() end
        return false
    end
    local learned = S.ids[id] and Remember(id, name) or false
    if learned then Notify() end
    if S.cursor <= #S.order then Schedule() end
    return true
end

-- ------------------------------------------------------------------ the build

--- What a rebuild is allowed to react to. Syndicator publishes no update stamp
--- (its API/Main.lua has none), so its character COUNT is the only part of its
--- state visible here; the recipe and order counts are Facteur's own.
---
--- QM-231: Auctionator's price table is NOT part of this stamp. Its ~15k keys
--- move while the neighbour scans and prices, and counting them here rebuilt the
--- whole snapshot every probe -- the search box's own hot loop. Its pool is
--- re-read only by the Q.aucEvery clock in Ensure (the sole production door) or
--- an explicit `I.Refresh()`, never by this probe.
local function Stamp()
    local chars, recipes, orders = 0, 0, 0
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
    return ("chars=%d recipes=%d orders=%d"):format(chars, recipes, orders)
end

--- Build the snapshot from the pools, resolving what names the cache already
--- knows and leaving the rest to the cursor. Every pool is isolated: one that is
--- absent, throws or answers a shape we do not know costs its own rows, nothing
--- else. QM-231: names, asks and the cursor SURVIVE a rebuild.
Build = function(stamp)
    local t0 = Ms()
    -- The generation the AH book's LRU keys on: a name written by THIS build is
    -- the newest, so a prune can never evict what the player is looking at.
    S.builds = S.builds + 1
    S.gen = S.gen + 1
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
    local oldNames, oldFold = S.names, S.fold
    S.ids, S.order = pool, order
    local names, fold = {}, {}
    S.names, S.fold = names, fold
    S.known, S.unnamed, S.unnameable, S.spent = 0, 0, 0, {}
    S.pending, S.pendingSet = 0, {}
    S.cache = nil

    -- Walk 1: carry over every name this snapshot still contains. A rebuild is a
    -- re-read of the POOLS, never a reason to re-ask the client for a name it
    -- already answered (QM-231).
    if type(oldNames) == "table" then
        for id, name in pairs(oldNames) do
            if pool[id] then
                names[id] = name
                fold[id] = oldFold and oldFold[id] or Fold(name)
                S.known = S.known + 1
            end
        end
    end

    -- Walk 2: resolve the head of the order inline (bags, recipes and orders come
    -- first) so the box answers on the first keystroke, and let the tail drip
    -- through the cursor -- the box answers from the partial snapshot meanwhile.
    local inline = 0
    for i = 1, #order do
        local id = order[i]
        if names[id] == nil then
            if inline >= Q.sync then break end
            inline = inline + 1
            local name = CachedName(id)
            if name then
                names[id] = name
                fold[id] = Fold(name)
                S.known = S.known + 1
            end
        end
    end

    -- Where the pass resumes: the persisted id is the last one the previous
    -- session asked, so the walk continues AFTER it and never from id #1 again.
    S.cursor, S.exhausted, S.askedLast = 1, false, nil
    local db = type(ns.db) == "table" and ns.db or nil
    local mark = db and tonumber(db.itemNamesCursor) or nil
    if mark then
        for i = 1, #order do
            if order[i] == mark then
                S.cursor = i + 1
                break
            end
        end
    end
    if S.cursor < 1 then S.cursor = 1 end
    while S.cursor <= #order and names[order[S.cursor]] ~= nil do
        S.cursor = S.cursor + 1
    end
    for i = 1, #order do
        local id = order[i]
        if names[id] == nil then
            S.unnamed = S.unnamed + 1
            if i >= S.cursor then
                if (S.asks[id] or 0) >= Q.tries then
                    S.spent[id] = true
                else
                    S.pending = S.pending + 1
                    S.pendingSet[id] = true
                end
            end
        end
    end
    if S.cursor > #order then
        S.exhausted = true
        S.pending, S.pendingSet = 0, {}
        S.unnameable = S.unnamed
    end

    S.pools, S.notes = sizes, notes
    S.stamp = stamp or Stamp()
    S.built = true
    S.aucAt = (type(ns.Now) == "function" and ns.Now()) or 0
    local t1 = Ms()
    S.lastBuildMs = (t0 and t1) and (t1 - t0) or 0
    -- A rebuild restarts the pass on a fresh token: every callback armed before it
    -- (a tick, a pending repaint) is dead on arrival.
    S.tok = S.tok + 1
    S.scheduled, S.paintDue = false, false
    if S.pending > 0 then Schedule() end
    if S.dirty then Notify() end
    return S
end

--- The lazy door: build on the first question, rebuild when a pool's stamp moved
--- (probed at most every Q.recheck seconds, never per keystroke), and re-read
--- Auctionator's table at most once per Q.aucEvery seconds (QM-231).
Ensure = function(force)
    if force or not S.built then return Build() end
    local now = type(ns.Now) == "function" and ns.Now() or 0
    if now > 0 and S.aucAt and now >= S.aucAt and (now - S.aucAt) >= Q.aucEvery then
        return Build()
    end
    if now > 0 and S.checked and (now - S.checked) < Q.recheck then return S end
    S.checked = now
    local stamp = Stamp()
    if stamp ~= S.stamp then return Build(stamp) end
    return S
end

-- ---------------------------------------------------------------------- API

--- Force a rebuild (the harness calls it; nothing in production does yet -- the
--- Q.aucEvery clock in Ensure is the production door). Restarts the pass; old
--- callbacks die on the token.
function I.Refresh()
    return Build()
end

--- Cancel the pass and the pending repaint. The fixtures call it; nothing in
--- production does, so a drain ticker can only end by reaching the last id (the
--- terminal state), by a rebuild's token bump, or by /reload.
function I.Stop()
    S.tok = S.tok + 1
    S.scheduled = false
    S.paintDue = false
    S.dirty = false
    S.pending, S.pendingSet = 0, {}
    S.cursor = #S.order + 1
    S.exhausted = true
    S.unnameable = S.unnamed
    return true
end

--- QM-123: repaint an open result list when a name lands. Returns true.
function I.OnReady(fn)
    if type(fn) ~= "function" then return false end
    S.ready[#S.ready + 1] = fn
    if S.dirty then Notify() end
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

--- The one comparison the candidate SELECTION uses (no Held call: units held are
--- resolved for the returned page only): rank, then name.
local function CompareSel(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    return tostring(a.name) < tostring(b.name)
end

--- The one comparison the returned PAGE uses: rank, then units held (bigger
--- first), then name.
local function Compare(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    local ha, hb = tonumber(a.held) or 0, tonumber(b.held) or 0
    if ha ~= hb then return ha > hb end
    return tostring(a.name) < tostring(b.name)
end

--- QM-231: the scan. A bounded top-K insert (K = want) instead of a candidate
--- array the size of the pool, with each name's folded form already cached by
--- Remember, so a no-match query walks 15k table hits and never allocates a row.
local function Scan(query, want)
    local page, n = {}, 0
    for i = 1, #S.order do
        local id = S.order[i]
        local name = S.names[id]
        if name ~= nil then
            local folded = S.fold[id]
            if folded == nil then
                folded = Fold(name)
                S.fold[id] = folded
            end
            local rank = Rank(folded, query)
            if rank then
                local item = { id = id, rank = rank, name = name }
                if n < want then
                    local at = n + 1
                    while at > 1 and CompareSel(item, page[at - 1]) do
                        page[at] = page[at - 1]
                        at = at - 1
                    end
                    page[at] = item
                    n = n + 1
                elseif CompareSel(item, page[want]) then
                    local at = want
                    while at > 1 and CompareSel(item, page[at - 1]) do
                        page[at] = page[at - 1]
                        at = at - 1
                    end
                    page[at] = item
                end
            end
        end
    end
    -- Ties by units held, then name -- resolved for the RETURNED page only.
    for i = 1, #page do page[i].held = Held(page[i].id) end
    if #page > 1 then table.sort(page, Compare) end
    return page
end

--- Search the index. `{}` for a query shorter than Q.minChars, and `{}` when
--- nothing matches -- never a guess. Sorted: exact name, name-prefix,
--- word-start, substring; ties by units held, then name.
---
--- QM-161: this is the + ORDER box's door, so the FIRST keystroke builds the
--- index (Ensure) and answers from whatever names are resolved; ids still
--- waiting for the client drain at Q.perTick per tick and the open list
--- repaints through OnReady, so a cold index is never a dead box.
---
--- QM-231: O(page), not O(pool) per call -- a cache keyed on (query, generation,
--- page size) answers a repaint from the last scan, and a changed snapshot only
--- costs one new scan per query.
function I.Search(query, limit)
    local fq = Fold(Trim(query))
    if #fq < Q.minChars then return {} end
    Ensure(false)
    local want = math.floor(tonumber(limit) or Q.limit)
    if want < 1 then want = Q.limit end
    if want > Q.pageMax then want = Q.pageMax end

    local cache = S.cache
    local page
    if cache and cache.q == fq and cache.gen == S.gen and cache.want == want then
        page = cache.page
    else
        page = Scan(fq, want)
        S.cache = { q = fq, gen = S.gen, want = want, page = page }
    end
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
        if name ~= nil then
            local folded = S.fold[item]
            if folded == nil then
                folded = Fold(name)
                S.fold[item] = folded
            end
            if folded == fq then hits[#hits + 1] = item end
        end
    end
    if #hits == 1 then return hits[1] end
    if #hits > 1 then
        return nil, ("%d items match '%s' - pick one"):format(#hits, typed)
    end
    return nil, ("no item named '%s' yet (the index knows %d items)"):format(typed, #S.order)
end

--- Everything /fac debug needs, READ-ONLY: it never builds, never asks the
--- client, never moves a counter, so two dumps in a row are identical.
--- QM-231 adds the pass's own state -- pool sizes, unnameable/exhausted, the
--- cursor, and the paint/build counters -- so the next report is one paste.
function I.Status()
    local names, ahNames = 0, 0
    local book = Book("itemNames", false)
    if type(book) == "table" then
        if not S.namesSize then S.namesSize = Count(book) end
        names = S.namesSize
    end
    local ahBook = Book("itemNamesAh", false)
    if type(ahBook) == "table" then
        if not S.ahSize then S.ahSize = Count(ahBook) end
        ahNames = S.ahSize
    end
    local function size(name) return tonumber(S.pools[name]) or 0 end
    local cursor = S.cursor or 1
    return {
        built = S.built == true,
        pools = { bags = size("bags"), recipe = size("recipe"),
                  order = size("order"), ah = size("ah") },
        names = names,
        ahNames = ahNames,
        known = S.known or 0,
        cap = Q.namesCap,
        ahCap = Q.ahCap,
        indexed = #S.order,
        pending = S.pending or 0,
        perTick = Q.perTick,
        tick = Q.tick,
        pruned = S.pruned,
        unnamed = S.unnamed or 0,
        unnameable = S.unnameable or 0,
        exhausted = S.exhausted == true,
        cursor = cursor,
        cursorId = S.order[cursor],
        cursorMark = type(ns.db) == "table" and tonumber(ns.db.itemNamesCursor) or nil,
        order = S.order,
        builds = S.builds or 0,
        paints = S.paints or 0,
        gen = S.gen or 0,
        scheduled = S.scheduled == true,
        paintDue = S.paintDue == true,
        tok = S.tok or 0,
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
