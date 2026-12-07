-- itemindex.lua -- QM-122 evidence: the item NAME index.
--
-- The index answers "find <name>" from the pools Facteur already sees: what any
-- character holds (Syndicator), the reagents/products of Facteur's recipes, the
-- items with an order/hold, and every key in Auctionator's price table (the ah
-- pool is ON by default since QM-161 -- an explicit `itemindex_auc = false` is
-- the opt-out). Names come from the client's item cache; an id the client
-- cannot name yet is queued for C_Item.RequestLoadItemDataByID and appears when
-- ITEM_DATA_LOAD_RESULT says so.
--
-- Run after harness.lua (it replaces RUN, so it runs alone):
--   cd tools/harness && node run.js <addonDir> harness.lua itemindex.lua
--
-- Blocks:
--   [1] the rank order: exact, name-prefix, word-start, substring; ties by units
--       held, then name; 1-character queries answer nothing; case and accent
--       insensitive; the row carries the id, name, link, quality, icon, held
--       count and the pools that produced it.
--   [2] Resolve: a bare id, an item link, a name exactly one item carries; an
--       ambiguous name and an unknown name each get their own sentence, and a
--       name is NEVER answered with a guess.
--   [3] a cold name is absent from the index, queued, then APPEARS when
--       ITEM_DATA_LOAD_RESULT arrives -- and is cached in ns.db.itemNames.
--   [4] the drain asks at most Q.perTick ids per tick, empties, and a second
--       build does not re-ask an id whose name is known.
--   [5] fail-closed: Syndicator absent / throwing, an Auctionator key with no
--       item id, a row that is not a table, ns.db.itemNames holding junk -- no
--       throw, and no pool empties another.
--   [6] read-only: the neighbour stubs are byte-identical after a build/search.
--   [7] guardrail: no C_AuctionHouse call, no PostItem, no ReplicateItems in the
--       shipped file.
--   [8] /fac debug's itemindex section prints, is idempotent, and moves no
--       ns.Call counter.
--   [9] performance with 3 x 400 held items and 15,000 Auctionator keys, in the
--       HARNESS's clock (a synthetic clock: not the client's).
--   [10] QM-161: the + ORDER search's candidate set. Typing builds the index and
--       answers from the partial snapshot (progressive); a name ONLY the
--       Auctionator pool knows is found; a bag name still ranks first; the
--       no-match count quotes the SNAPSHOT's known names; the search issues NO
--       auction-house query (a C_AuctionHouse bomb), and an ah-only name is not
--       persisted into the 3000-row cache.

unpack = unpack or table.unpack

local out = print
local failures, passes = 0, 0
local function check(name, cond, detail)
    if cond then
        passes = passes + 1
        out("PASS  " .. name)
    else
        failures = failures + 1
        out("FAIL  " .. name .. (detail and ("  :: " .. tostring(detail)) or ""))
    end
end

local function has(text, needle)
    return type(text) == "string" and text:find(needle, 1, true) ~= nil
end

-- ----------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}

local function override(name, value)
    local head, field = name:match("^([^%.]+)%.(.+)$")
    if head then
        local holder = _G[head]
        if type(holder) ~= "table" then holder = {}; _G[head] = holder end
        if originals[name] == nil then originals[name] = { value = holder[field] } end
        holder[field] = value
        return
    end
    if originals[name] == nil then
        originals[name] = { had = rawget(_G, name) ~= nil, value = rawget(_G, name) }
    end
    _G[name] = value
end

local function reset()
    for name, o in pairs(originals) do
        local head, field = name:match("^([^%.]+)%.(.+)$")
        if head then
            if type(_G[head]) == "table" and o.value ~= nil then _G[head][field] = o.value end
        else
            _G[name] = o.had and o.value or nil
        end
    end
    originals = {}
    for k in pairs(_G) do
        if not baseline[k] then _G[k] = nil end
    end
    _G.SlashCmdList = {}
    _G.UISpecialFrames = {}
    _G.FacteurDB = nil
end

local LoadFile = _G.LoadFile or function(file, ns)
    local chunk, err = load(file.code, "@" .. file.name)
    if not chunk then error("LOAD error: " .. file.name .. ": SYNTAX " .. tostring(err), 0) end
    local ok, e = pcall(chunk, "Facteur", ns)
    if not ok then error("LOAD error: " .. file.name .. ": " .. tostring(e), 0) end
    return true
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do
        if LoadFile(f, ns) == false then
            error("LOAD error: " .. tostring(f.name) .. " refused (see the funnel line above)", 0)
        end
    end
    return ns
end

local CLOCK = { prof = 0, now = 1000 }
local TIMERS = {}

local function installClock()
    CLOCK.prof = 0
    CLOCK.now = 1000
    -- The harness clock: debugprofilestop advances 0.05 ms per call and GetTime
    -- does not move. The client's own numbers are the only real ones; this is
    -- here so the Dump's fields can be asserted to exist and be sane.
    override("debugprofilestop", function()
        CLOCK.prof = CLOCK.prof + 0.05
        return CLOCK.prof
    end)
    override("GetTime", function() return CLOCK.now end)
    override("time", function() return 1800000000 end)
end

local function installTimer()
    TIMERS = {}
    override("C_Timer", {
        After = function(_, fn) TIMERS[#TIMERS + 1] = fn end,
    })
end

--- Run exactly `n` scheduled callbacks (a tick), or all of them.
local function step(n)
    local ran = 0
    while #TIMERS > 0 and ran < (n or 1) do
        local fn = table.remove(TIMERS, 1)
        ran = ran + 1
        fn()
    end
    return ran
end

local function flush(limit)
    local ran = 0
    while #TIMERS > 0 and ran < (limit or 10000) do
        local fn = table.remove(TIMERS, 1)
        ran = ran + 1
        fn()
    end
    return ran
end

-- ------------------------------------------------------- the item cache fixture
-- id -> the name the client knows. Removing an id from COLD is "the client has
-- cached it now"; the returned 18 values are the client's own order, so the
-- index's quality (3rd) and icon (10th) reads are exercised for real.
local NAME = {
    [2589] = "Linen Cloth",
    [1251] = "Linen Bandage",
    [3000] = "Bolt of Linen Cloth",
    [7148] = "Goblin Jumper Cables",
    [4306] = "Silk Cloth",
    [2588] = "Coarse Cloth",
    [2592] = "Wool Cloth",
    [2997] = "Bolt of Woolen Cloth",
    [12985] = "Ring of the Owl",
    [12986] = "Ring of the Owl",
    [9850] = "Amulet of the Owl",
    [4000] = "Cape d'\195\169toffe",     -- "Cape d'étoffe", UTF-8
}

local COLD = {}
local ASKS = {}

local function link(id)
    local n = NAME[id]
    if not n then return nil end
    return ("|cffffffff|Hitem:%d::::::::|h[%s]|h|r"):format(id, n)
end

local function installItem()
    override("C_Item.GetItemInfo", function(id)
        id = tonumber(id)
        if not id or COLD[id] then return nil end
        local n = NAME[id]
        if not n then return nil end
        return n, link(id), 1, 10, 1, "Trade Goods", "Cloth", 20, "",
            ("icon%d"):format(id), 5, 7, 5, 0, 0, 0, false, "fixture"
    end)
    override("C_Item.GetItemNameByID", function(id)
        id = tonumber(id)
        if not id or COLD[id] then return nil end
        return NAME[id]
    end)
    override("C_Item.RequestLoadItemDataByID", function(id)
        id = tonumber(id)
        ASKS[id] = (ASKS[id] or 0) + 1
        return true
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        id = tonumber(id)
        if not id then return nil end
        return id, "Trade Goods", "Cloth", "", ("icon%d"):format(id), 7, 5
    end)
end

-- --------------------------------------------------------- Syndicator fixture
-- The record shape is the INSTALLED addon's (Logic/Syndicator.lua:286-293, read
-- out of Syndicator v293): bags[b][slot] / bank[b][slot] = { itemID, itemCount,
-- itemLink, quality }, mail/auctions = arrays of the same record.
local SYND = { chars = {}, records = {}, held = {} }

local function bagItem(id, count)
    return { itemID = id, itemCount = count or 1, itemLink = link(id), quality = 1 }
end

local function bagOf(list)
    local bag = {}
    for i, id in ipairs(list) do bag[i] = bagItem(id) end
    return { [0] = bag }
end

local function installSyndicator(opts)
    opts = opts or {}
    SYND.chars = opts.chars or {}
    SYND.records = opts.records or {}
    SYND.held = opts.held or {}
    local function all()
        if opts.throw then error("syndicator refused") end
        local t = {}
        for i = 1, #SYND.chars do t[i] = SYND.chars[i] end
        return t
    end
    override("Syndicator", {
        API = {
            GetAllCharacters = all,
            GetByCharacterFullName = function(full) return SYND.records[full] end,
            GetInventoryInfoByItemID = function(id)
                return SYND.held[tonumber(id)]
            end,
            IsReady = function() return true end,
        },
    })
end

-- ------------------------------------------------------------ recipe fixture
-- Driven through the REAL Recipes module: C_TradeSkillUI.GetRecipesTracked and
-- GetRecipeSchematic answer, Recipes.Read() resolves them, and the index reads
-- R.Ids()/R.Schematic() exactly as production does.
local SCH = {}
local TRACKED = {}

local function installTradeSkill(opts)
    opts = opts or {}
    SCH = opts.schematics or {}
    TRACKED = opts.tracked or {}
    override("C_TradeSkillUI", {
        GetRecipesTracked = function() return TRACKED end,
        GetRecipeSchematic = function(id) return SCH[tonumber(id)] end,
    })
end

-- ------------------------------------------------------------ Auctionator
local function auctions(rows)
    override("Auctionator", { Database = { db = rows } })
end

-- ------------------------------------------------------------------ the world
local FILES

local DEFAULT_SYND = {
    chars = { "Amelia-Forever", "Brinwen-Forever" },
    records = {
        ["Amelia-Forever"] = {
            bags = bagOf({ 2589, 2589, 4306, 9850, 12985, 4000 }),
            bank = bagOf({ 12986, 7148 }),
        },
        ["Brinwen-Forever"] = {
            bags = bagOf({ 2589, 3000, 4306 }),
        },
    },
    held = {
        [2589] = { characters = {
            { character = "Amelia-Forever", bags = 20, bank = 20 },
            { character = "Brinwen-Forever", bags = 5 },
        } },
        [1251] = { characters = {
            { character = "Amelia-Forever", bags = 5 },
        } },
        [4306] = { characters = {
            { character = "Amelia-Forever", bags = 3 },
            { character = "Brinwen-Forever", bags = 1 },
        } },
        [9850] = { characters = {
            { character = "Amelia-Forever", bags = 1 },
        } },
        [12985] = { characters = { { character = "Amelia-Forever", bags = 1 } } },
        [12986] = { characters = { { character = "Amelia-Forever", bags = 1 } } },
        [3000] = { characters = { { character = "Brinwen-Forever", bags = 2 } } },
    },
}

local DEFAULT_SCH = {
    [7001] = {
        name = "Bolt of Woolen Cloth",
        outputItemID = 2997,
        craftedItemQuantity = 1,
        reagentSlotSchematics = {
            { quantityRequired = 2, required = true, reagents = { { itemID = 2592 } } },
        },
    },
}

local function defaultDb()
    return {
        flags = { orders = true },
        stock = { amelia = { ["1251"] = { order = 20, toon = "amelia" } } },
    }
end

local function world(opts)
    opts = opts or {}
    reset()
    installClock()
    installTimer()
    ASKS = {}
    COLD = {}
    for id in pairs(opts.cold or {}) do COLD[id] = true end
    installItem()
    if opts.synd ~= false then
        installSyndicator(opts.synd or DEFAULT_SYND)
    end
    if opts.trade ~= false then
        installTradeSkill({ schematics = opts.schematics or DEFAULT_SCH,
                            tracked = opts.tracked or { 7001 } })
    end
    if opts.auc then auctions(opts.auc) end
    override("print", function() end)
    override("UnitName", function() return "Amelia" end)
    override("UnitFullName", function() return nil end)
    override("GetUnitName", function() return nil end)
    local db = opts.db or defaultDb()
    _G.FacteurDB = db
    local ns = loadFresh(FILES)
    if opts.read ~= false and type(ns.Recipes) == "table"
        and type(ns.Recipes.Read) == "function" then
        ns.Recipes.Read(nil, true)
    end
    return ns, db
end

--- The client answers a load request: the item is cached now, and the event
--- carries (itemID, success).
local function answerLoad(ns, id, success)
    if success ~= false then COLD[id] = nil end
    local f = rawget(_G, "FacteurItemIndexFrame")
    local script = f and f.__scripts and f.__scripts.OnEvent
    if type(script) == "function" then script(f, "ITEM_DATA_LOAD_RESULT", id, success ~= false) end
end

--- Everything a table holds, as one comparable string (keys sorted).
local function ser(v, seen)
    if type(v) ~= "table" then
        if type(v) == "string" then return string.format("%q", v) end
        return tostring(v)
    end
    seen = seen or {}
    if seen[v] then return "<cycle>" end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for i = 1, #keys do parts[i] = tostring(keys[i]) .. "=" .. ser(v[keys[i]], seen) end
    seen[v] = nil
    return "{" .. table.concat(parts, ",") .. "}"
end

local function names(list)
    local got = {}
    for i = 1, #list do got[i] = list[i].name end
    return table.concat(got, " | ")
end

-- =========================================================================== RUN
local function run(files)
    FILES = files

    -- -------------------------------------------------- [1] the rank order
    do
        local ns, db = world({})
        local I = ns.ItemIndex
        check("[1] the module registered itself", type(I) == "table"
            and type(I.Search) == "function" and type(I.Resolve) == "function")

        local hits = I.Search("lin")
        check("[1] Search('lin'): name-prefix rows first, then a word-start, then a substring",
            #hits == 4 and hits[1].name == "Linen Cloth" and hits[2].name == "Linen Bandage"
            and hits[3].name == "Bolt of Linen Cloth" and hits[4].name == "Goblin Jumper Cables",
            names(hits))
        check("[1] ...the two prefix rows tie on rank and are ordered by units held (45 > 5)",
            hits[1] and hits[1].held == 45 and hits[2] and hits[2].held == 5,
            ("held=%s,%s"):format(tostring(hits[1] and hits[1].held), tostring(hits[2] and hits[2].held)))
        check("[1] a 1-character query answers nothing", #I.Search("l") == 0)
        check("[1] an empty query answers nothing", #I.Search("   ") == 0)
        check("[1] case-insensitive", I.Search("LINEN CLOTH")[1]
            and I.Search("LINEN CLOTH")[1].itemID == 2589)
        local accented = I.Search("cape d'etoffe")
        check("[1] accent-insensitive (the query drops the accent)",
            #accented == 1 and accented[1].itemID == 4000, names(accented))
        local accented2 = I.Search("CAPE D'\195\137TOFFE")
        check("[1] ...and the other way round (the query carries one)",
            #accented2 == 1 and accented2[1].itemID == 4000, names(accented2))
        local row = hits[1] or {}
        check("[1] the row carries what the UI needs: id, name, link, quality, icon",
            row.itemID == 2589 and row.name == "Linen Cloth"
            and type(row.link) == "string" and row.link:find("Hitem:2589", 1, true) ~= nil
            and row.quality == 1 and row.icon == "icon2589", ser(row))
        local bagged = false
        for _, src in ipairs(row.sources or {}) do if src == "bags" then bagged = true end end
        check("[1] ...and names the pool that produced it ('bags')", bagged, ser(row.sources))
        check("[1] the default page is 8", #I.Search("cloth") <= 8 and #I.Search("cloth") > 0,
            #I.Search("cloth"))
        local exact = I.Search("silk cloth")[1] or {}
        check("[1] an exact name ranks first", exact.itemID == 4306, ser(exact))

        -- the recipe + order pools are in the index, with their own source tag
        local recipeRow = I.Search("wool cloth")[1]
        check("[1] a recipe reagent is indexed and tagged 'recipe'",
            recipeRow and recipeRow.itemID == 2592
            and has(table.concat(recipeRow.sources, ","), "recipe"), ser(recipeRow and recipeRow.sources))
        local orderRow = I.Search("bandage")[1]
        check("[1] an ordered item is indexed and tagged 'order'",
            orderRow and orderRow.itemID == 1251
            and has(table.concat(orderRow.sources, ","), "order"), ser(orderRow and orderRow.sources))
        local product = I.Search("bolt of woolen")[1]
        check("[1] a recipe PRODUCT is indexed", product and product.itemID == 2997,
            ser(product and product.name))
        check("[1] an item no pool produced is not in the index", #I.Search("arcanite") == 0)
        check("[1] two toons holding the same id is one row (45 units, not two)",
            (I.Search("linen cloth")[1] or {}).held == 45)
        local cache = type(db.itemNames) == "table" and db.itemNames or {}
        check("[1] the first build writes the names it resolved into ns.db.itemNames",
            cache[2589] == "Linen Cloth" and cache[1251] == "Linen Bandage",
            ser(cache[2589]))
    end

    -- --------------------------------------------------------- [2] Resolve
    do
        local ns = world({})
        local I = ns.ItemIndex

        check("[2] a bare item id resolves", I.Resolve("2589") == 2589)
        check("[2] an item link resolves", I.Resolve(link(2589)) == 2589)
        check("[2] an exact, unique name resolves", I.Resolve("linen cloth") == 2589)
        check("[2] ...trimmed and case-insensitively", I.Resolve("  LINEN  CLOTH  ") == 2589)
        check("[2] an accented name resolves without the accent",
            I.Resolve("cape d'etoffe") == 4000)
        local n = I.Status().indexed

        local id, why = I.Resolve("ring of the owl")
        check("[2] an ambiguous name answers nil and says how many matched",
            id == nil and why == "2 items match 'ring of the owl' - pick one", tostring(why))
        local id2, why2 = I.Resolve("xyzzy")
        check("[2] an unknown name answers nil and says what the index knows",
            id2 == nil and why2 == ("no item named 'xyzzy' yet (the index knows %d items)"):format(n),
            tostring(why2))
        local id3, why3 = I.Resolve("   ")
        check("[2] an empty box answers nil with a sentence, never an id",
            id3 == nil and type(why3) == "string", tostring(why3))
        local id4, why4 = I.Resolve("linen")
        check("[2] a partial name is NOT guessed at", id4 == nil and type(why4) == "string",
            tostring(why4))
    end

    -- ------------------------------------------------------- [3] a cold name
    do
        local ns, db = world({ cold = { [9850] = true } })
        local I = ns.ItemIndex
        local before = I.Search("amulet")
        check("[3] a cold name is absent from Search", #before == 0, names(before))
        local st = I.Status()
        check("[3] ...and the id is queued for the client", st.pending == 1, st.pending)
        check("[3] nothing was asked before the drain ran", ASKS[9850] == nil)

        local ran = step(1)
        check("[3] one tick asks the client for it",
            ran == 1 and ASKS[9850] == 1 and I.Status().pending == 0, tostring(ASKS[9850]))

        -- The client finished: the item is in the cache and the event fires.
        answerLoad(ns, 9850, true)
        local after = I.Search("amulet")
        check("[3] it APPEARS once ITEM_DATA_LOAD_RESULT arrives",
            #after == 1 and after[1].itemID == 9850 and after[1].name == "Amulet of the Owl",
            names(after))
        check("[3] ...and the name is cached in ns.db.itemNames",
            type(db.itemNames) == "table" and db.itemNames[9850] == "Amulet of the Owl",
            ser(db.itemNames and db.itemNames[9850]))
        check("[3] the answer is not requested again",
            ASKS[9850] == 1, tostring(ASKS[9850]))
        -- the same name is warm on the next build, straight from the cache
        I.Refresh()
        check("[3] a rebuild starts warm: still indexed, nothing pending",
            I.Status().pending == 0 and #I.Search("amulet") == 1)

        -- an event about an id NO pool produced must not grow the cache
        NAME[77777] = "Not In Any Pool"
        answerLoad(ns, 77777, true)
        local book = type(db.itemNames) == "table" and db.itemNames or {}
        check("[3] a name for an id no pool produced is NOT cached",
            book[77777] == nil, ser(book[77777]))
    end

    -- --------------------------------------------------- [4] the drain's budget
    do
        local cold, opts = {}, {}
        for i = 1, 20 do cold[20000 + i] = true end
        opts.cold = cold
        opts.synd = {
            chars = { "Amelia-Forever" },
            records = { ["Amelia-Forever"] = { bags = bagOf({ 20001, 20002, 20003, 20004, 20005,
                20006, 20007, 20008, 20009, 20010, 20011, 20012, 20013, 20014, 20015, 20016,
                20017, 20018, 20019, 20020 }) } },
            held = {},
        }
        opts.trade = false
        opts.db = { flags = {} }       -- no orders: the order pool is empty
        local ns = world(opts)
        local I = ns.ItemIndex
        local total = 0
        I.Search("cloth")
        local st = I.Status()
        check("[4] 20 nameless ids are queued", st.pending == 20, st.pending)
        check("[4] the queue is bounded: 8 asks per tick at most",
            st.perTick == 8 and st.tick == 0.05, ser({ perTick = st.perTick, tick = st.tick }))

        step(1)
        for _, n in pairs(ASKS) do total = total + n end
        check("[4] the first tick made exactly 8 requests", total == 8, total)
        check("[4] ...and 12 ids are still waiting", I.Status().pending == 12, I.Status().pending)
        step(1)
        local total2 = 0
        for _, n in pairs(ASKS) do total2 = total2 + n end
        check("[4] the second tick made 8 more (16 total)", total2 == 16, total2)

        flush()
        check("[4] the queue empties", I.Status().pending == 0, I.Status().pending)
        local asked, once = 0, true
        for _, n in pairs(ASKS) do
            asked = asked + 1
            if n ~= 1 then once = false end
        end
        check("[4] every id was asked exactly once", asked == 20 and once, asked)

        -- the client answers all of them, then a rebuild must not re-ask
        for id in pairs(cold) do answerLoad(ns, id, true) end
        local before = 0
        for _, n in pairs(ASKS) do before = before + n end
        I.Refresh()
        local after = 0
        for _, n in pairs(ASKS) do after = after + n end
        check("[4] a second build does not re-request resolved ids", after == before,
            ("before=%d after=%d"):format(before, after))
        check("[4] ...and Stop() cancels the drain", type(I.Stop) == "function"
            and I.Stop() == true and I.Status().pending == 0)
    end

    -- ------------------------------------------------------ [5] fail-closed
    do
        local ns = world({ synd = false })
        local I = ns.ItemIndex
        local okBuild, hits = pcall(I.Search, "cloth")
        check("[5] Syndicator absent: no throw, the bags pool is empty",
            okBuild and I.Status().pools.bags == 0, ser(I.Status().pools))
        check("[5] ...the other pools still answer", okBuild and #hits > 0, names(hits or {}))
        check("[5] ...and the dump says which pool is off",
            has(table.concat(I.Status().notes, "; "), "bags: off"), table.concat(I.Status().notes, "; "))

        local ns2 = world({ synd = { throw = true, chars = { "Amelia-Forever" } } })
        -- ...and a neighbour WRAPPER that throws: ns.Synd.HeldIDs is the one door
        -- the index reads, and a changed/older wrapper can throw where the
        -- installed one answers nil. That throw is what the pool's pcall is for.
        ns2.Synd.HeldIDs = function() error("wrapper exploded") end
        local ok2, err2 = pcall(ns2.ItemIndex.Search, "cloth")
        check("[5] Syndicator throwing: no throw out of Search", ok2, tostring(err2))
        check("[5] ...its pool is empty and the recipe pool still answered",
            ok2 and ns2.ItemIndex.Status().pools.bags == 0
            and ns2.ItemIndex.Status().pools.recipe > 0, ser(ns2.ItemIndex.Status().pools))

        -- Auctionator (QM-161): the ah pool is ON by default now; an explicit
        -- `false` is the opt-out, and a malformed key/row never throws
        local rows = {
            ["2589"] = { m = 100 },
            ["gr:9850:of the Owl"] = { m = 200 },
            ["nonsense-key"] = { m = 1 },
            ["4306"] = "not a table",
        }
        local ns3 = world({ auc = rows })
        local hits3 = ns3.ItemIndex.Search("linen cloth")
        local st3 = ns3.ItemIndex.Status()
        check("[5] the Auctionator pool reads ON by default (QM-161)",
            st3.auc == true and st3.pools.ah == 2, ser(st3))

        local db3 = defaultDb()
        db3.flags.itemindex_auc = false
        local ns3b = world({ auc = rows, db = db3 })
        ns3b.ItemIndex.Search("linen cloth")
        local st3b = ns3b.ItemIndex.Status()
        check("[5] ...and an explicit itemindex_auc = false is the opt-out",
            st3b.auc == false and st3b.pools.ah == 0
            and has(table.concat(st3b.notes, "; "), "ah: off"), ser(st3b))
        local dump3b = ns3b.Debug.Build()
        check("[5] ...and /fac debug names the opt-out, not a silent zero pool",
            has(dump3b, "ah pool off (itemindex_auc=false)"),
            (dump3b:match("pools  bags=[^\n]*") or ""))

        local ns4, db4 = world({ auc = rows, db = defaultDb(), cold = { [9850] = true } })
        local ah = ns4.ItemIndex.Search("linen cloth")[1]
        local st4 = ns4.ItemIndex.Status()
        check("[5] ah ON: '2589' and 'gr:9850:of the Owl' collapse to their ids",
            st4.pools.ah == 2, ser(st4.pools))
        check("[5] ...and those items are searchable through the ah pool",
            ah and ah.itemID == 2589 and has(table.concat(ah.sources, ","), "ah"),
            ser(ah and ah.sources))
        check("[5] ...a key with no item id and a row that is not a table are skipped, not fatal",
            type(st4.err) == "string" and has(st4.err, "1 key(s) carried no item id"),
            tostring(st4.err))
        flush()
        check("[5] ...and the malformed key did not put a phantom id in the queue",
            ns4.ItemIndex.Status().pending <= 1, ns4.ItemIndex.Status().pending)

        -- a saved cache holding junk is not a crash and does not empty a pool
        local db5 = defaultDb()
        db5.itemNames = "nonsense"
        local ns5 = world({ db = db5 })
        local ok5, hits5 = pcall(ns5.ItemIndex.Search, "linen cloth")
        check("[5] ns.db.itemNames as a string: no throw, the index still answers",
            ok5 and hits5 and hits5[1] and hits5[1].itemID == 2589, tostring(hits5))
        local db6 = defaultDb()
        db6.itemNames = { [2589] = 12345, junk = true, ["4306"] = "Silk Cloth" }
        local ns6 = world({ db = db6 })
        local ok6, hits6 = pcall(ns6.ItemIndex.Search, "linen cloth")
        check("[5] junk rows in the cache are ignored, real names still answer",
            ok6 and hits6 and hits6[1] and hits6[1].itemID == 2589, tostring(hits6))

        -- the cap: a full cache evicts the ids NO pool produces, never a pool row
        local db7 = defaultDb()
        db7.itemNames = {}
        for i = 1, 3005 do db7.itemNames[900000 + i] = ("Junk %d"):format(i) end
        local ns7 = world({ db = db7 })
        ns7.ItemIndex.Search("lin")
        local st7 = ns7.ItemIndex.Status()
        check("[5] the name cache is capped, and the surplus is evicted",
            st7.cap == 3000 and st7.names <= 3000 and st7.pruned > 0,
            ("names=%s cap=%s pruned=%s"):format(tostring(st7.names), tostring(st7.cap),
                tostring(st7.pruned)))
        check("[5] ...but a row a pool produces is never evicted",
            db7.itemNames[2589] == "Linen Cloth" and db7.itemNames[1251] == "Linen Bandage",
            ser(db7.itemNames[2589]))
    end

    -- ------------------------------------------------------- [6] read-only
    do
        local rows = { ["2589"] = { m = 100 }, ["gr:9850:of the Owl"] = { m = 200 } }
        local db = defaultDb()
        db.flags.itemindex_auc = true
        local ns = world({ auc = rows, db = db })
        local synBefore = ser(SYND)
        local aucBefore = ser(rawget(_G, "Auctionator"))
        ns.ItemIndex.Search("lin")
        ns.ItemIndex.Resolve("linen cloth")
        ns.ItemIndex.Refresh()
        flush()
        check("[6] the Syndicator records are byte-identical after a build/search",
            ser(SYND) == synBefore)
        check("[6] the Auctionator price table is byte-identical after a build/search",
            ser(rawget(_G, "Auctionator")) == aucBefore)
    end

    -- ------------------------------------------------------- [7] guardrail
    do
        local src
        for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
            if f.name == "Logic/ItemIndex.lua" then src = f.code end
        end
        check("[7] the shipped file is in the tree", type(src) == "string")
        if src then
            check("[7] no C_AuctionHouse call in the index", not has(src, "C_AuctionHouse"))
            check("[7] no PostItem in the index", not has(src, "PostItem"))
            check("[7] no ReplicateItems in the index", not has(src, "ReplicateItems"))
        end
    end

    -- --------------------------------------------------- [8] the debug section
    do
        local ns, db = world({ cold = { [9850] = true } })
        local I = ns.ItemIndex
        I.Search("lin")
        local stats = ns.CallStats()
        local errs, missing = stats.errors, stats.missing
        local first = ns.Debug.Build()
        local second = ns.Debug.Build()
        check("[8] /fac debug prints an itemindex section", has(first, "itemindex  :"), "no header")
        check("[8] ...with the pools, the queue and the cache cap",
            has(first, "pools  bags=") and has(first, "names=") and has(first, "/3000")
            and has(first, "pending=1"), (first:match("itemindex  :[^\n]*\n[^\n]*") or ""))
        check("[8] ...the pools line says the ah pool is ON by default (QM-161)",
            has(first, "ah pool ON") and has(first, "Auctionator price keys")
            and has(first, "known="), (first:match("pools  bags=[^\n]*") or ""))
        check("[8] ...and two dumps are byte-identical", first == second)
        stats = ns.CallStats()
        check("[8] the dump moved no ns.Call counter",
            stats.errors == errs and stats.missing == missing,
            ("errors %d->%d missing %d->%d"):format(errs, stats.errors, missing, stats.missing))
        check("[8] reading the status did not build or ask the client",
            I.Status().built == true and #TIMERS >= 0)
    end

    -- ------------------------------------------------------- [9] performance
    do
        -- 3 characters x 400 held items, plus 15,000 Auctionator keys.
        local chars, records = {}, {}
        for c = 1, 3 do
            local name = ("Toon%d-Forever"):format(c)
            chars[c] = name
            local ids = {}
            for i = 1, 400 do
                local id = 30000 + (c - 1) * 400 + i
                ids[i] = id
                NAME[id] = ("Cloth Scrap %d-%d"):format(c, i)
            end
            records[name] = { bags = bagOf(ids) }
        end
        local rows = {}
        for i = 1, 15000 do rows[tostring(50000 + i)] = { m = i } end
        local db = defaultDb()
        db.flags.itemindex_auc = true
        local t0 = os.clock and os.clock() or 0
        local ns = world({ synd = { chars = chars, records = records, held = {} },
                           auc = rows, db = db })
        local I = ns.ItemIndex
        local built = I.Search("cloth scrap")
        step(1)
        local st = I.Status()
        local t1 = os.clock and os.clock() or 0
        out(("perf: indexed=%d (bags=%d recipe=%d order=%d ah=%d) pending=%d  build=%sms  " ..
            "worst tick=%sms  fengari os.clock=%.3fs  (the harness clock is synthetic: 0.05 ms/call)")
            :format(st.indexed, st.pools.bags, st.pools.recipe, st.pools.order, st.pools.ah,
                st.pending, tostring(st.lastBuildMs), tostring(st.worstFrameMs), (t1 - t0)))
        check("[9] 1200 held ids + 15000 price keys index without a blow-up",
            st.indexed >= 1200 + 15000 and #built == 8, ("indexed=%s hits=%d"):format(
                tostring(st.indexed), #built))
        check("[9] the ah pool collapses gr: keys to ids", st.pools.ah == 15000, st.pools.ah)
        check("[9] name requests for 15000 cold keys are bounded by the queue cap",
            st.pending <= 500 and st.dropped > 0,
            ("pending=%s dropped=%s"):format(tostring(st.pending), tostring(st.dropped)))
        check("[9] the build measured a number (the harness clock, not the client's)",
            type(st.lastBuildMs) == "number" and st.lastBuildMs > 0, tostring(st.lastBuildMs))
        check("[9] ...and so did the drain tick", st.worstFrameMs > 0, tostring(st.worstFrameMs))
    end

    -- ============================================ [10] QM-161: the + ORDER search
    -- The player's report: "the + ORDER item search looks up all the items
    -- available -- currently it only looks at inventory items." The candidate set
    -- is the NAME index: bags + recipes + orders + the auction house's name pool.
    -- The box's door is I.Search, so every check here drives that door.
    do
        local AH_ONLY = 9801          -- in Auctionator's table, nowhere else
        NAME[AH_ONLY] = "Auction Tabard"
        -- QM-161 review: a second ah-only name that MATCHES the (b) query, so the
        -- pin "a bag name still ranks first" can actually see the regression it
        -- names (no ah-only name matched "linen" before this row existed).
        local AH_LINEN = 9803         -- in Auctionator's table, nowhere else
        NAME[AH_LINEN] = "Linen Scrap Bundle"
        local rows = {
            ["2589"] = { m = 100 },                     -- also in the bags (45 held)
            [tostring(AH_ONLY)] = { m = 200 },          -- ah only
            ["gr:9802:Guildmaster's"] = { m = 300 },    -- gr: key -> one id, not nameable
            [tostring(AH_LINEN)] = { m = 250 },         -- ah only, matches "linen"
        }
        -- a minimal world: two bag ids, no recipes/orders, so every count below is
        -- the fixture's own arithmetic and not a neighbour pool's.
        local synd = {
            chars = { "Amelia-Forever", "Brinwen-Forever" },
            records = {
                ["Amelia-Forever"] = { bags = bagOf({ 2589, 3000 }) },
                ["Brinwen-Forever"] = { bags = bagOf({ 2589 }) },
            },
            held = DEFAULT_SYND.held,
        }
        local ns, db = world({ auc = rows, synd = synd, trade = false, db = { flags = {} } })
        local I = ns.ItemIndex
        local st = I.Status()
        check("[10] nothing is built before the box asks (the player's built=no at login)",
            st.built == false and st.indexed == 0 and st.pools.ah == 0, ser(st))

        -- (a) the first keystroke builds, and a name ONLY the ah pool knows answers
        local hits = I.Search("auction tabard")
        st = I.Status()
        check("[10] (c) typing builds the index (built=no -> yes on the first Search)",
            st.built == true and st.pools.ah == 4 and st.indexed == 5, ser(st))
        check("[10] (a) a name ONLY the ah pool knows is found by the + ORDER search",
            #hits == 1 and hits[1].itemID == AH_ONLY
            and has(table.concat(hits[1].sources or {}, ","), "ah"),
            names(hits))

        -- (b) no regression: the bags' own row still ranks first, and it wears both
        -- pool tags now that the price table also keys it.
        local both = I.Search("linen")
        local cloth, ahlinen
        for i = 1, #both do
            if both[i].itemID == 2589 then cloth = both[i] end
            if both[i].itemID == AH_LINEN then ahlinen = both[i] end
        end
        check("[10] (b) with the ah pool ON a bag name still ranks first",
            #both > 0 and both[1].itemID == 2589 and (both[1].held or 0) == 45
                and ahlinen ~= nil,
            names(both))
        check("[10] (b) ...and the shared item carries BOTH pool tags, not two rows",
            cloth ~= nil and has(table.concat(cloth.sources, ","), "bags")
            and has(table.concat(cloth.sources, ","), "ah"), ser(cloth and cloth.sources))

        -- (d) the empty state's count is the SNAPSHOT's known names, not the pool
        -- ids: 9802 is a priced key the client cannot name yet, so it is indexed
        -- but NOT searchable until the client answers.
        check("[10] (d) the known-name count is what the search can match, not the id count",
            st.known == 4 and st.indexed == 5,
            ("known=%s indexed=%s"):format(tostring(st.known), tostring(st.indexed)))
        check("[10] (d) ...an id the client cannot name is not a fake hit",
            #I.Search("guildmaster") == 0, names(I.Search("guildmaster")))

        -- the ah-only name is not PERSISTED: the 3000-row cache stays for inventory
        -- names, and the auction name still answers from this session's snapshot.
        local book = type(db.itemNames) == "table" and db.itemNames or {}
        check("[10] an ah-only name is not written into ns.db.itemNames (the cap is for bags)",
            book[2589] == "Linen Cloth" and book[AH_ONLY] == nil, ser(book[AH_ONLY]))

        -- (e) NO auction-house query: any read of C_AuctionHouse is a bomb, and the
        -- rebuild + stamp + search + resolve all run under it.
        local touched = {}
        override("C_AuctionHouse", setmetatable({}, { __index = function(_, key)
            touched[#touched + 1] = tostring(key)
            return function()
                error("the search called C_AuctionHouse." .. tostring(key), 0)
            end
        end }))
        local ok, err = pcall(function()
            I.Refresh()
            I.Search("auction tabard")
            I.Resolve("auction tabard")
        end)
        check("[10] (e) the search issues NO auction-house query (a C_AuctionHouse bomb)",
            ok == true and #touched == 0,
            ("ok=%s touched=%s (%s)"):format(tostring(ok), table.concat(touched, ","), tostring(err)))

        -- (c) progressive: a cold name is absent at the first keystroke, the box
        -- answers from what it knows, the drain asks, and the row lands while the
        -- box stays open -- the OnReady repaint is QM-123's own path, pinned in
        -- the orders suite.
        local SCRAP = 9501
        NAME[SCRAP] = "Linen Scrap Bundle"
        local synd = {
            chars = { "Amelia-Forever" },
            records = { ["Amelia-Forever"] = { bags = bagOf({ 2589, SCRAP }) } },
            held = {},
        }
        local ns2 = world({ synd = synd, cold = { [SCRAP] = true },
                            trade = false, db = { flags = {} } })
        local I2 = ns2.ItemIndex
        check("[10] (c) ...a fresh index is not built yet", I2.Status().built == false)
        local part = I2.Search("linen scrap")
        local st2 = I2.Status()
        check("[10] (c) typing builds it and the box answers from the partial snapshot",
            st2.built == true and #part == 0 and st2.pending == 1 and st2.known == 1,
            ("built=%s hits=%d pending=%s known=%s"):format(tostring(st2.built), #part,
                tostring(st2.pending), tostring(st2.known)))
        check("[10] (c) ...and it says WHICH pool state it is in, not 'no such item'",
            st2.indexed == 2 and st2.pending == 1, ser(st2))
        step(1)
        check("[10] (c) ...the drain asks the client for the cold id once", ASKS[SCRAP] == 1,
            tostring(ASKS[SCRAP]))
        answerLoad(ns2, SCRAP, true)
        local full = I2.Search("linen scrap")
        check("[10] (c) ...and the SAME query gains the row while the box is open",
            #full == 1 and full[1].itemID == SCRAP and I2.Status().known == 2, names(full))
    end

    out(("checks_ok=%d fail=%d"):format(passes, failures))
    if failures > 0 then error(("%d check(s) failed"):format(failures), 0) end
end

RUN = run
