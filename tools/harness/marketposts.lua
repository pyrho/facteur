-- marketposts.lua -- QM-126 evidence: the own-auction log.
--
-- The log records every auction this account posts and how each one ended,
-- with the market state at post time from QM-125's recorder. It is a DIFF over
-- C_AuctionHouse.GetOwnedAuctions() plus the evidence the client actually
-- prints (a system chat line, a mailbox invoice) plus a stated inference when
-- there is none. It never posts, bids, cancels, takes or deletes anything.
--
-- Run after harness.lua (it replaces RUN, so it runs alone):
--   cd tools/harness && node run.js <addonDir> harness.lua marketposts.lua
--
-- Blocks:
--   [1]  a new owned id = ONE record; ctx is an independent computation from
--        the fixture's scan (ahead excludes the player's own lots); an
--        unscanned item has NIL ctx fields, never zeros.
--   [2]  the same id seen twice, and across a simulated /reload, stays ONE
--        record.
--   [3]  a post made by another character is attributed to THAT character, and
--        two characters holding the same item id do not collide.
--   [4]  the outcome table: cancel/event, sold/chat, sold/mail, expired/mail,
--        gone/inferred, expired/inferred, unknown seconds -> gone, and the
--        upgrade rule in both directions.
--   [5]  the chat pattern from an awkward format string, and one chat line
--        closing exactly one record.
--   [6]  the band calibration folds (band, seconds) pairs and nothing else.
--   [7]  M.Stats over 10 closed posts, medians included.
--   [8]  the retention caps and the bytes-per-record arithmetic.
--   [9]  fail-closed: no API, a refusing API, secret rows, malformed rows, no
--        mail API, no format globals -- no error, and the status says which
--        evidence is unavailable.
--   [10] flag off: nothing registered, nothing read, ns.db byte-identical.
--   [11] the status is read-only and idempotent; the probe prints ONE line and
--        stores nothing.
--   [13] QM-131: a record created while the item was not cached is NAMELESS,
--        learns its name on a later owned read (cache or a link), can then be
--        closed by the sale line that arrived before the name (queued and
--        replayed once), and a record that STAYS nameless is counted and named
--        by its id in the dump. The load request is one per item id and never
--        comes from drawing.
--   [14] QM-136: the owned row's own `status` (Sold) closes a record
--        sold/status at the sighting, upgrades an inferred close, survives a
--        secret value, follows the enum, and shows in the Dump.
--   [12] guardrail: no AH action, no mailbox action, no scan request.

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

local CLOCK = { epoch = 1800000000 }
local TIMERS = {}

local function installClock()
    CLOCK.epoch = CLOCK.epoch + 3600
    override("time", function() return CLOCK.epoch end)
    override("GetTime", function() return 1000 end)
end

local function installTimer()
    TIMERS = {}
    override("C_Timer", {
        After = function(_, fn) TIMERS[#TIMERS + 1] = fn end,
    })
end

local function flush(limit)
    local ran = 0
    while #TIMERS > 0 and ran < (limit or 1000) do
        local fn = table.remove(TIMERS, 1)
        ran = ran + 1
        fn()
    end
    return ran
end

local SECRET = 77777
-- QM-136: a secret the client hands over as an owned-row FIELD. fengari cannot
-- port the client's secret NUMBER, so this is a table whose arithmetic and
-- comparison throw -- which is the contract that matters: reading the field
-- without the issecretvalue guard must blow up, and the guarded code returns
-- "unknown".
local SECRET_T = setmetatable({}, {
    __add = function() error("secret arithmetic") end,
    __sub = function() error("secret arithmetic") end,
    __lt = function() error("secret compare") end,
    __le = function() error("secret compare") end,
    __concat = function() error("secret concat") end,
})

-- The owned list the client answers with. ONE table, so a test changes what the
-- NEXT read sees the way the server does.
local OWN = { list = {} }

local function installAH()
    override("C_AuctionHouse", {
        GetOwnedAuctions = function() return OWN.list end,
        GetNumOwnedAuctions = function() return #OWN.list end,
    })
end

--- One OwnedAuctionInfo row, in the client's own shape.
local function row(id, item, qty, buyout, band, secs, status, name)
    return {
        auctionID = id,
        itemKey = { itemID = item },
        itemLink = name and ("|cffffffff|Hitem:" .. tostring(item) .. "::::::::|h[" .. name .. "]|h|r")
            or nil,
        status = status or 0,
        quantity = qty,
        buyoutAmount = buyout,
        timeLeft = band,
        timeLeftSeconds = secs,
    }
end

local function setOwned(list)
    OWN.list = list
end

local function addOwned(r)
    OWN.list[#OWN.list + 1] = r
end

local function dropOwned(id)
    local keep = {}
    for i = 1, #OWN.list do
        if OWN.list[i].auctionID ~= id then keep[#keep + 1] = OWN.list[i] end
    end
    OWN.list = keep
end

local MAIL = { items = {} }

local function installMail(items)
    MAIL.items = items
    override("GetInboxNumItems", function() return #MAIL.items end)
    override("GetInboxHeaderInfo", function(i)
        local m = MAIL.items[i]
        if not m then return nil end
        return nil, nil, m.sender or "Auction House", m.subject, m.money or 0, 0, 3,
            m.hasItem and 1 or 0
    end)
    override("GetInboxText", function(i)
        local m = MAIL.items[i]
        if not m then return nil end
        return m.body or "", nil, nil, m.takeable, m.invoice, nil
    end)
    override("GetInboxInvoiceInfo", function(i)
        local m = MAIL.items[i]
        if not m or not m.invoice then return nil end
        return m.invoiceType or "seller", m.itemName, m.buyer, 0, m.money or 0, 0, 0
    end)
end

local SOLD_FMT = "Your auction of %s has sold."
local EXP_FMT = "Your auction of %s has expired."

local FILES
local fire

--- One world: stubs, the saved table, the addon. `opts.on` false leaves the
--- recorder switched off; `opts.apply` false never fires ADDON_LOADED.
local function world(opts)
    opts = opts or {}
    reset()
    installClock()
    installTimer()
    OWN = { list = {} }
    MAIL = { items = {} }
    if opts.ah == "absent" then
        _G.C_AuctionHouse = nil
    elseif opts.ah == "throw" then
        override("C_AuctionHouse", { GetOwnedAuctions = function() error("refused") end })
    else
        installAH()
    end
    if opts.mail then installMail(opts.mail) end
    if opts.soldFmt ~= false then override("ERR_AUCTION_SOLD_S", opts.soldFmt or SOLD_FMT) end
    if opts.expFmt ~= false then override("ERR_AUCTION_EXPIRED_S", opts.expFmt or EXP_FMT) end
    override("issecretvalue", function(v) return v == SECRET or v == SECRET_T end)
    override("print", function() end)
    override("UnitName", function() return opts.char or "Amelia" end)
    override("GetUnitName", function() return nil end)
    -- The house key Prices.HouseKey() builds, so the fixture's scan files under
    -- the same house the log will ask for.
    override("UnitFactionGroup", function() return "Alliance" end)
    override("C_GameRules", { GetCurrentGameModeRecordID = function() return 1000 end })
    local db = opts.db or { flags = { recorder = opts.on ~= false } }
    _G.FacteurDB = db
    local ns = loadFresh(FILES)
    if opts.on ~= false and opts.apply ~= false then fire("ADDON_LOADED", "Facteur") end
    return ns, db
end

fire = function(event, ...)
    local f = rawget(_G, "FacteurMarketFrame")
    local script = f and f.__scripts and f.__scripts.OnEvent
    if type(script) == "function" then script(f, event, ...) end
end

--- The player opens the auction house: the first read adopts what is there.
local function openAH()
    fire("AUCTION_HOUSE_SHOW")
    flush()
end

--- The client says the owned list moved.
local function ownedUpdate()
    fire("OWNED_AUCTIONS_UPDATED")
    flush()
end

local function recOf(ns, id)
    for _, r in ipairs(ns.Market.Posts()) do
        if r.id == id then return r end
    end
    return nil
end

--- Establish the baseline (a seed auction that predates the log) and post one
--- new auction with the given fields. Returns the record.
local function postOne(ns, id, item, qty, buyout, band, secs)
    addOwned(row(id, item, qty, buyout, band, secs, 0, "Item " .. tostring(item)))
    ownedUpdate()
    return recOf(ns, id)
end

--- Everything ns.db holds, as one comparable string (keys sorted).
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

-- =========================================================================== RUN
local function run(files)
    FILES = files

    -- ------------------------------------------------------- [1] a new post + ctx
    do
        local ns, db = world({})
        local house = ns.Prices.HouseKey()
        -- The recorder's store, written in its own format: two lots below the
        -- posted price, one of them the player's OWN (which must not count as
        -- competition ahead of it), and one lot above the posted price.
        local lots = {
            { 10000, 1, 11, 1, 0 },   -- unit, count, ownerHash, band, mine
            { 12000, 2, 12, 1, 0 },
            { 13000, 5, 13, 1, 1 },   -- the player's own lot: NOT ahead
            { 30000, 4, 14, 1, 0 },   -- above the posted price: NOT ahead
        }
        db.market = {
            houses = {
                [house] = {
                    scans = { {
                        t = CLOCK.epoch - 600, auctions = 40, items = 1, watch = 1,
                        agg = ns.Market.AggPack({ { id = 2589, min = 10000, n = 4, units = 12, median = 13000, d5 = 13000 } }),
                        lad = ns.Market.LadPack({ { id = 2589, lots = lots } }),
                    } },
                },
            },
            watch = {},
        }
        -- The seed auction establishes the baseline without being recorded.
        addOwned(row(900, 2592, 1, 5000, 3, 200000, 0, "Linen Cloth"))
        openAH()
        check("[1] the first read adopts what it finds instead of inventing posts",
            #ns.Market.Posts() == 0, "records=" .. #ns.Market.Posts())

        local rec = postOne(ns, 1001, 2589, 2, 30000, 1, 14000)
        check("[1] a new owned id becomes ONE record", rec ~= nil, "records=" .. #ns.Market.Posts())
        if rec then
            -- The independent computation over the fixture's own lots.
            local ahead, min = 0, nil
            for i = 1, #lots do
                if lots[i][5] == 0 then
                    if not min or lots[i][1] < min then min = lots[i][1] end
                    if lots[i][1] < 15000 then ahead = ahead + lots[i][2] end
                end
            end
            check("[1] ctx.ahead counts the units strictly cheaper, excluding the player's own",
                rec.ctx and rec.ctx.ahead == ahead, "got=" .. tostring(rec.ctx and rec.ctx.ahead) .. " want=" .. ahead)
            check("[1] ctx.min is the scan's cheapest lot", rec.ctx and rec.ctx.min == min,
                "got=" .. tostring(rec.ctx and rec.ctx.min) .. " want=" .. tostring(min))
            check("[1] ctx.d5 is the scan's depth-5 price", rec.ctx and rec.ctx.d5 == 13000,
                tostring(rec.ctx and rec.ctx.d5))
            check("[1] ctx.scanT is the scan's own stamp", rec.ctx and rec.ctx.scanT == CLOCK.epoch - 600,
                tostring(rec.ctx and rec.ctx.scanT))
            check("[1] unit is buyout/qty in whole copper", rec.unit == 15000 and rec.buyout == 30000,
                "unit=" .. tostring(rec.unit) .. " buyout=" .. tostring(rec.buyout))
            check("[1] the record names the character and the item", rec.char == "amelia" and rec.item == 2589,
                tostring(rec.char) .. "/" .. tostring(rec.item))
            check("[1] band and seconds are stored from the first sighting",
                rec.band0 == 1 and rec.secs0 == 14000, tostring(rec.band0) .. "/" .. tostring(rec.secs0))
        end

        -- An item no scan ever saw: nil ctx fields, never zeros.
        local thin = postOne(ns, 1002, 4444, 1, 900, 2, nil)
        check("[1] an unscanned item keeps NIL ctx fields (never 0)",
            thin and thin.ctx and thin.ctx.min == nil and thin.ctx.ahead == nil and thin.ctx.scanT == nil,
            thin and ("min=" .. tostring(thin.ctx.min) .. " ahead=" .. tostring(thin.ctx.ahead)) or "no record")
    end

    -- ------------------------------------------------- [2] idempotence / reload
    do
        local ns, db = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns, 2001, 2589, 1, 5000, 1, 40000)
        ownedUpdate()
        ownedUpdate()
        check("[2] reading the same id three times keeps ONE record",
            #ns.Market.Posts() == 1, "records=" .. #ns.Market.Posts())

        -- A /reload: same saved table, a fresh addon.
        local ns2 = world({ db = db })
        setOwned({ row(900, 2592, 1, 5000, 2, 100000), row(2001, 2589, 1, 5000, 1, 40000) })
        openAH()
        check("[2] a /reload re-reads the snapshot and records nothing twice",
            #ns2.Market.Posts() == 1, "records=" .. #ns2.Market.Posts())
        -- The snapshot was persisted, so the id is still known.
        check("[2] the per-character snapshot survived the reload",
            type(db.market.owned) == "table" and type(db.market.owned.amelia) == "table"
                and type(db.market.owned.amelia.ids[2001]) == "table",
            "no snapshot for amelia")
        -- The CREATE event names an auction id, but the RECORD is the owned
        -- list: an id the list never showed must not become a post.
        fire("AUCTION_HOUSE_AUCTION_CREATED", 7777)
        flush()
        check("[2] AUCTION_HOUSE_AUCTION_CREATED alone records NOTHING",
            recOf(ns2, 7777) == nil and #ns2.Market.Posts() == 1,
            "records=" .. #ns2.Market.Posts())
    end

    -- ------------------------------------------------- [3] two characters, one id
    do
        local ns, db = world({ char = "Amelia" })
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns, 3001, 2589, 1, 5000, 1, 40000)
        local mine = recOf(ns, 3001)

        -- Same auction-id space, different character, same item.
        local ns2 = world({ db = db, char = "Demetrius" })
        setOwned({ row(900, 2592, 1, 5000, 2, 100000) })
        openAH()
        postOne(ns2, 3002, 2589, 3, 9000, 1, 40000)
        local other = recOf(ns2, 3002)
        check("[3] a post from another character is attributed to THAT character",
            mine and other and mine.char == "amelia" and other.char == "demetrius",
            tostring(mine and mine.char) .. "/" .. tostring(other and other.char))
        check("[3] two characters holding the same item id do not collide",
            #ns2.Market.Posts() == 2 and mine.item == other.item,
            "records=" .. #ns2.Market.Posts())
        local st = ns2.Market.Stats(2589)
        check("[3] Stats counts both characters' posts of one item",
            st.posted == 2 and st.sold == 0, "posted=" .. tostring(st.posted))
    end

    -- ----------------------------------------------------------- [4] outcomes
    do
        -- (a) cancel: the client names the auction.
        local ns = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns, 4001, 2589, 1, 5000, 1, 40000)
        fire("AUCTION_CANCELED", 4001)
        dropOwned(4001)
        ownedUpdate()
        local rec = recOf(ns, 4001)
        check("[4] AUCTION_CANCELED for the id -> cancelled/event",
            rec and rec.outcome == "cancelled" and rec.outSrc == "event",
            rec and (tostring(rec.outcome) .. "/" .. tostring(rec.outSrc)) or "no record")

        -- (b) sold chat line while it is still listed.
        local ns2 = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns2, 4002, 2589, 1, 5000, 1, 40000)
        fire("CHAT_MSG_SYSTEM", SOLD_FMT:format("Item 2589"))
        dropOwned(4002)
        ownedUpdate()
        local r2 = recOf(ns2, 4002)
        check("[4] the client's sold chat line -> sold/chat",
            r2 and r2.outcome == "sold" and r2.outSrc == "chat",
            r2 and (tostring(r2.outcome) .. "/" .. tostring(r2.outSrc)) or "no record")

        -- (c) gone first (18 h left, 30 min gone), then the proof arrives: the
        -- chat line UPGRADES the inference.
        local ns3 = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns3, 4003, 2589, 1, 5000, 1, 18 * 3600)
        CLOCK.epoch = CLOCK.epoch + 1800
        dropOwned(4003)
        ownedUpdate()
        local r3 = recOf(ns3, 4003)
        check("[4] vanished with 18 h left and 30 min gone -> gone/inferred (cannot be expired)",
            r3 and r3.outcome == "gone" and r3.outSrc == "inferred",
            r3 and (tostring(r3.outcome) .. "/" .. tostring(r3.outSrc)) or "no record")
        CLOCK.epoch = CLOCK.epoch + 60
        fire("CHAT_MSG_SYSTEM", SOLD_FMT:format("Item 2589"))
        check("[4] a later chat line upgrades gone/inferred to sold/chat",
            r3 and r3.outcome == "sold" and r3.outSrc == "chat",
            r3 and (tostring(r3.outcome) .. "/" .. tostring(r3.outSrc)))

        -- (d) a sale by invoice (the route this client actually has), then an
        -- expiry by the subject global, and an inferred expiry that must NOT be
        -- downgraded by anything weaker.
        local ns4 = world({
            mail = {
                { invoice = true, invoiceType = "seller", itemName = "Item 2589", money = 5000, sender = "Auction House" },
            },
        })
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns4, 4004, 2589, 1, 5000, 1, 40000)
        fire("MAIL_SHOW")
        dropOwned(4004)
        ownedUpdate()
        local r4 = recOf(ns4, 4004)
        check("[4] a seller invoice in the mailbox -> sold/mail",
            r4 and r4.outcome == "sold" and r4.outSrc == "mail",
            r4 and (tostring(r4.outcome) .. "/" .. tostring(r4.outSrc)) or "no record")

        local ns5 = world({
            mail = {
                { subject = EXP_FMT:format("Item 2589"), hasItem = true, money = 0 },
            },
        })
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns5, 4005, 2589, 1, 5000, 1, 40000)
        fire("MAIL_INBOX_UPDATE")
        dropOwned(4005)
        ownedUpdate()
        local r5 = recOf(ns5, 4005)
        check("[4] an expiry subject in the mailbox -> expired/mail",
            r5 and r5.outcome == "expired" and r5.outSrc == "mail",
            r5 and (tostring(r5.outcome) .. "/" .. tostring(r5.outSrc)) or "no record")

        local ns6 = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns6, 4006, 2589, 1, 5000, 1, 2 * 60)
        CLOCK.epoch = CLOCK.epoch + 1800
        dropOwned(4006)
        ownedUpdate()
        local r6 = recOf(ns6, 4006)
        check("[4] vanished with 2 min left and 30 min gone -> expired/inferred",
            r6 and r6.outcome == "expired" and r6.outSrc == "inferred",
            r6 and (tostring(r6.outcome) .. "/" .. tostring(r6.outSrc)) or "no record")
        fire("CHAT_MSG_SYSTEM", SOLD_FMT:format("Item 2589"))
        check("[4] an inferred expiry is never downgraded by a later sale line",
            r6 and r6.outcome == "expired" and r6.outSrc == "inferred",
            r6 and (tostring(r6.outcome) .. "/" .. tostring(r6.outSrc)))

        local ns7 = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns7, 4007, 2589, 1, 5000, 1, nil)
        dropOwned(4007)
        ownedUpdate()
        local r7 = recOf(ns7, 4007)
        check("[4] no timeLeftSeconds at all -> gone/inferred",
            r7 and r7.outcome == "gone" and r7.outSrc == "inferred",
            r7 and (tostring(r7.outcome) .. "/" .. tostring(r7.outSrc)) or "no record")

        -- An empty owned list is ambiguous and must close NOTHING.
        local ns8 = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns8, 4008, 2589, 1, 5000, 1, 18 * 3600)
        setOwned({})
        ownedUpdate()
        local r8 = recOf(ns8, 4008)
        check("[4] an EMPTY owned list closes nothing (it is read as 'no data yet')",
            r8 ~= nil and r8.outcome == nil,
            r8 and tostring(r8.outcome) or "the record is gone")
    end

    -- ------------------------------------------------------ [5] the chat pattern
    do
        local ns = world({ apply = false })
        local pat = ns.Market.ChatPattern("Your auction of %s has sold (finally).")
        check("[5] the pattern escapes an awkward format string",
            pat == "^Your auction of (.+) has sold %(finally%)%.$", tostring(pat))
        local name = pat and ("Your auction of Plans: Silk has sold (finally)."):match(pat)
        check("[5] it captures the item name out of the real sentence",
            name == "Plans: Silk", tostring(name))
        check("[5] and it does not match a different sentence",
            pat ~= nil and ("Your auction of Silk has sold (eventually)."):match(pat) == nil)
        -- A literal %% in the format is a literal % in the sentence.
        local pct = ns.Market.ChatPattern("Sold %s for 100%%.")
        check("[5] a literal %% in the format stays a literal % in the pattern",
            pct == "^Sold (.+) for 100%%%.$" and ("Sold Silk for 100%."):match(pct) == "Silk",
            tostring(pct))

        -- One chat line, two open records of the same item: exactly one closes.
        local ns2 = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        addOwned(row(5001, 2589, 1, 5000, 1, 40000, 0, "Silk Cloth"))
        addOwned(row(5002, 2589, 1, 5000, 1, 40000, 0, "Silk Cloth"))
        ownedUpdate()
        fire("CHAT_MSG_SYSTEM", SOLD_FMT:format("Silk Cloth"))
        local sold = ns2.Market.Posts({ outcome = "sold" })
        local open = ns2.Market.Posts({ open = true })
        check("[5] ONE chat line closes ONE record, not both of the same item",
            #sold == 1 and #open == 1, "sold=" .. #sold .. " open=" .. #open)
        check("[5] the oldest open record is the one it closes",
            sold[1] and sold[1].id == 5001, sold[1] and tostring(sold[1].id))
    end

    -- ------------------------------------------------------------- [6] the bands
    do
        local ns, db = world({})
        addOwned(row(900, 2592, 1, 5000, 3, 100000))     -- band 3: the seed's own row
        openAH()
        addOwned(row(6001, 100, 1, 100, 1, 15000))       -- band 1
        addOwned(row(6002, 101, 1, 100, 1, 16000))       -- band 1, wider
        addOwned(row(6003, 102, 1, 100, 0, 600))         -- band 0
        addOwned(row(6004, 103, 1, 100, 2, nil))         -- band 2, seconds unknown
        ownedUpdate()
        local b = ns.Market.Bands()
        check("[6] (band, seconds) pairs fold into min/max/n",
            b[1] and b[1].min == 15000 and b[1].max == 16000 and b[1].n == 2,
            b[1] and ("%s/%s/%s"):format(b[1].min, b[1].max, b[1].n) or "no band 1")
        check("[6] a band seen once has min == max == its seconds",
            b[0] and b[0].min == 600 and b[0].max == 600 and b[0].n == 1,
            b[0] and ("%s/%s/%s"):format(b[0].min, b[0].max, b[0].n) or "no band 0")
        check("[6] a nil timeLeftSeconds adds NOTHING to the band table",
            b[2] == nil, "band 2 = " .. tostring(b[2]))
    end

    -- ------------------------------------------------------------- [7] M.Stats
    do
        -- Ten closed posts of one item, written straight into the store: the
        -- API is what is under test, not the diff.
        local posts = {}
        local hoursToSell = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }
        local unitsSold = {}
        for i = 1, 10 do
            local outcome = (i <= 6) and "sold" or ((i == 7) and "expired" or ((i == 8) and "cancelled" or "gone"))
            posts[i] = {
                id = 7000 + i, char = "amelia", item = 2589, qty = 1,
                unit = 1000 + i * 100, buyout = 1000 + i * 100,
                t = 1000, seenT = 1000,
                outcome = outcome, outSrc = (outcome == "gone") and "inferred" or "chat",
                outT = 1000 + hoursToSell[i] * 3600,
            }
            if outcome == "sold" then unitsSold[#unitsSold + 1] = 1000 + i * 100 end
        end
        -- One open record: it must not move a single number.
        posts[11] = { id = 7011, char = "amelia", item = 2589, unit = 9999, t = 1000, seenT = 1000 }
        local db = { flags = { recorder = true }, market = { posts = posts } }
        local ns = world({ db = db, apply = false })
        local st = ns.Market.Stats(2589)
        check("[7] posted counts every record of the item, open ones included",
            st.posted == 11, "posted=" .. tostring(st.posted))
        check("[7] the four outcomes are counted separately",
            st.sold == 6 and st.expired == 1 and st.cancelled == 1 and st.gone == 2,
            ("sold=%s expired=%s cancelled=%s gone=%s"):format(st.sold, st.expired, st.cancelled, st.gone))
        -- Hand computation: hours for sold/expired/cancelled = 1..8 -> median 4.5
        check("[7] medianHoursToSell excludes open and `gone` records (median 4.5)",
            st.medianHoursToSell == 4.5, "got=" .. tostring(st.medianHoursToSell))
        -- Hand computation: sold units 1100..1600, median of six = (1300+1400)/2
        check("[7] medianSoldUnit is the median of the SOLD unit prices (1350)",
            st.medianSoldUnit == 1350, "got=" .. tostring(st.medianSoldUnit))
        check("[7] Stats on an item with no history answers zeros, not nil",
            ns.Market.Stats(424242).posted == 0)
    end

    -- -------------------------------------------------------- [8] retention caps
    do
        local posts = {}
        for i = 1, 2005 do
            posts[i] = { id = 8000 + i, char = "amelia", item = 2589, qty = 1, unit = 100, buyout = 100,
                t = 100, seenT = 100, outcome = "sold", outSrc = "chat", outT = 200 }
        end
        -- An open record older than 60 days cannot still be an auction.
        posts[2006] = { id = 555555, char = "amelia", item = 2589, t = 100, seenT = 100 }
        local db = { flags = { recorder = true }, market = { posts = posts } }
        local ns = world({ db = db })
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        local st = ns.Market.PostsStatus()
        check("[8] the cap trims the log to 2000 records",
            st.records == 2000, "records=" .. tostring(st.records))
        check("[8] the oldest CLOSED record is the one dropped",
            recOf(ns, 8001) == nil and recOf(ns, 8006) ~= nil,
            recOf(ns, 8001) == nil and "8001 still there" or "8006 is gone")
        check("[8] an open record older than 60 days is dropped",
            recOf(ns, 555555) == nil, "555555 survived")
        -- Bytes: the documented model, applied to the records that came out.
        local want = 0
        local function size(v)
            local t = type(v)
            if t == "string" then return 17 + #v end
            if t == "number" then return 9 end
            if t == "table" then
                local n = 40
                for k, x in pairs(v) do n = n + size(k) + size(x) end
                return n
            end
            return 4
        end
        for _, r in ipairs(ns.Market.Posts()) do want = want + size(r) end
        check("[8] the reported bytes equal the model applied to the stored records",
            st.bytes == want, ("got=%s want=%s"):format(st.bytes, want))
        local per = st.records > 0 and (st.bytes / st.records) or 0
        check("[8] a record costs a few hundred bytes, so the cap stays under a megabyte",
            per > 300 and per < 700, ("%.1f bytes/record"):format(per))
    end

    -- --------------------------------------------------------- [9] fail-closed
    do
        local ns = world({ ah = "absent" })
        fire("AUCTION_HOUSE_SHOW")
        flush()
        fire("OWNED_AUCTIONS_UPDATED")
        flush()
        local st = ns.Market.PostsStatus()
        check("[9] no owned-list api: the read says so and nothing throws",
            has(st.err, "no owned-auction list"), tostring(st.err))

        local ns2 = world({ ah = "throw" })
        fire("AUCTION_HOUSE_SHOW")
        flush()
        check("[9] a refusing owned list is caught, never raised",
            has(ns2.Market.PostsStatus().err, "refused"), tostring(ns2.Market.PostsStatus().err))

        -- Secret / malformed rows: skipped and counted, never thrown.
        local ns3 = world({})
        setOwned({
            { auctionID = SECRET, itemKey = { itemID = 2589 }, quantity = 1, buyoutAmount = 100 },
            { auctionID = 9100, quantity = 1, buyoutAmount = 100 },              -- no itemKey
            { auctionID = 9101, itemKey = { itemID = 2589 }, quantity = 1, buyoutAmount = SECRET },
            { auctionID = 9104, itemKey = { itemID = SECRET }, quantity = 1, buyoutAmount = 100 },
            "not a row at all",
            row(900, 2592, 1, 5000, 2, 100000),
        })
        openAH()
        addOwned(row(9102, 2589, 1, 5000, 1, 40000))
        ownedUpdate()
        check("[9] secret, itemless and non-table rows are skipped without a record",
            #ns3.Market.Posts() == 1 and recOf(ns3, 9100) == nil and recOf(ns3, 9101) == nil
                and recOf(ns3, 9104) == nil,
            "records=" .. #ns3.Market.Posts())
        check("[9] a secret buyout leaves unit/buyout nil instead of a number",
            recOf(ns3, 9101) == nil or recOf(ns3, 9101).unit == nil)

        -- No mail API at all: the mailbox event does nothing.
        local ns4 = world({ soldFmt = false, expFmt = false })
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns4, 9103, 2589, 1, 5000, 1, 40000)
        fire("MAIL_SHOW")
        fire("MAIL_INBOX_UPDATE")
        dropOwned(9103)
        ownedUpdate()
        local r4 = recOf(ns4, 9103)
        check("[9] with no mail API and no format globals, the outcome is the honest inference",
            r4 and r4.outcome == "gone" and r4.outSrc == "inferred",
            r4 and (tostring(r4.outcome) .. "/" .. tostring(r4.outSrc)) or "no record")
        local st4 = ns4.Market.PostsStatus()
        check("[9] the status names the evidence that is missing",
            st4.chatPattern == false and st4.expirePattern == false,
            "chat=" .. tostring(st4.chatPattern) .. " exp=" .. tostring(st4.expirePattern))
    end

    -- ------------------------------------------------------------- [10] flag off
    do
        local ns, db = world({ on = false, apply = false })
        local registered = {}
        local frame = _G.FacteurMarketFrame
        frame.RegisterEvent = function(_, event) registered[#registered + 1] = event end
        local before = ser(db)
        fire("ADDON_LOADED", "Facteur")
        check("[10] flag off: no event at all is registered", #registered == 0,
            table.concat(registered, ","))
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        fire("AUCTION_HOUSE_SHOW")
        fire("OWNED_AUCTIONS_UPDATED")
        fire("AUCTION_HOUSE_AUCTION_CREATED", 900)
        fire("AUCTION_CANCELED", 900)
        fire("CHAT_MSG_SYSTEM", SOLD_FMT:format("Item"))
        fire("MAIL_SHOW")
        flush()
        check("[10] flag off: no read, no record", #ns.Market.Posts() == 0,
            "records=" .. #ns.Market.Posts())
        check("[10] flag off: ns.db is byte-identical", ser(db) == before,
            "the saved table moved")
    end

    -- ------------------------------------------- [11] read-only status, one-line probe
    do
        local ns, db = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        postOne(ns, 11001, 2589, 1, 5000, 1, 40000)
        local a = ser(ns.Market.PostsStatus())
        local b = ser(ns.Market.PostsStatus())
        check("[11] the status is idempotent", a == b, "two dumps differ")
        local before = ser(db)
        ns.Market.PostsStatus()
        check("[11] the status writes nothing", ser(db) == before, "the saved table moved")

        local printed = {}
        local realPrint = ns.Print
        ns.Print = function(text) printed[#printed + 1] = text end
        local line = ns.Market.PostsProbe()
        ns.Print = realPrint
        check("[11] the probe answers ONE line", type(line) == "string" and not has(line, "\n"),
            tostring(line))
        -- QM-138: the line the player pastes starts with the loaded version.
        check("[11] ...and it wears the loaded version prefix",
            line:sub(1, #("Facteur " .. ns.version .. " | ")) == "Facteur " .. ns.version .. " | ", line)
        check("[11] the probe reports the live status values and the seconds field",
            has(line, "status=0:") and has(line, "secs=2/2") and has(line, "invoice="),
            tostring(line))
        check("[11] the probe prints through ns.Print exactly once", #printed == 1, #printed)
        check("[11] the probe stores nothing", ser(db) == before, "the saved table moved")
        -- The `posts` SECTION, as the player reads it: present, and a second dump
        -- of the same second says exactly the same thing. `ns.db.market` is the
        -- table this card owns -- the dump as a whole has other sections that
        -- warm their own caches, which is why the comparison is scoped to it.
        local beforeM = ser(db.market)
        local okA, one = pcall(ns.Debug.Build)
        local okB, two = pcall(ns.Debug.Build)
        check("[11] the dump carries the `posts` section and is idempotent",
            okA and okB and type(one) == "string" and one == two and has(one, "posts      :"),
            okA and okB and tostring(one):sub(1, 80) or "the dump itself failed")
        check("[11] building the dump twice writes nothing to the market store",
            ser(db.market) == beforeM, "ns.db.market moved")
    end

    -- -------------------------------- [13] a name learned AFTER the record exists
    do
        -- The client's item cache, as this client has it: C_Item.GetItemInfo
        -- answers nil for an id it has never loaded, and RequestLoadItemDataByID
        -- asks for the load. `asks` is what proves "one request per item id".
        local CACHE = { names = {}, unknown = {}, asks = 0 }
        local function installItemCache()
            CACHE.names, CACHE.unknown, CACHE.asks = {}, {}, 0
            local real = rawget(_G.C_Item, "GetItemInfo")
            override("C_Item.GetItemInfo", function(id, ...)
                local n = tonumber(id)
                if CACHE.names[n] ~= nil then return CACHE.names[n] end
                if CACHE.unknown[n] then return nil end
                if type(real) == "function" then return real(id, ...) end
                return nil
            end)
            override("C_Item.RequestLoadItemDataByID", function(id)
                CACHE.asks = CACHE.asks + 1
                return true
            end)
        end

        -- (a) no link on the row + an uncached item -> a RECORD with no name,
        -- which the next read names once the cache answers.
        local ns = world({})
        installItemCache()
        CACHE.unknown[2589] = true
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        addOwned(row(5201, 2589, 1, 5000, 1, 40000, 0, nil))
        ownedUpdate()
        local rec = recOf(ns, 5201)
        check("[13] a row with no link and an uncached item is recorded NAMELESS",
            rec ~= nil and rec.name == nil and rec.item == 2589,
            rec and ("name=" .. tostring(rec.name)) or "no record")
        check("[13] the nameless record still carries its own numbers",
            rec and rec.qty == 1 and rec.unit == 5000,
            rec and ("qty=" .. tostring(rec.qty) .. " unit=" .. tostring(rec.unit)))
        check("[13] (g) an uncached item is asked for ONCE, from the read",
            CACHE.asks == 1, "asks=" .. tostring(CACHE.asks))
        check("[13] (f) the nameless record is COUNTED, not hidden",
            ns.Market.PostsStatus().unnamed == 1,
            "unnamed=" .. tostring(ns.Market.PostsStatus().unnamed))
        CACHE.names[2589] = "Linen Cloth"
        ownedUpdate()
        check("[13] (a) the next owned read fills the name in",
            rec.name == "Linen Cloth", tostring(rec.name))
        check("[13] (f) unnamed drops back to 0 once the name lands",
            ns.Market.PostsStatus().unnamed == 0,
            "unnamed=" .. tostring(ns.Market.PostsStatus().unnamed))

        -- (b) the sale line arrives while the record is still nameless: queued,
        -- then replayed against it once the name lands.
        local ns2 = world({})
        installItemCache()
        CACHE.unknown[2589] = true
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        addOwned(row(5202, 2589, 1, 5000, 1, 40000, 0, nil))
        ownedUpdate()
        local r2 = recOf(ns2, 5202)
        local soldAt = CLOCK.epoch
        fire("CHAT_MSG_SYSTEM", SOLD_FMT:format("Linen Cloth"))
        check("[13] (b) evidence for a name no record carries is QUEUED, not lost",
            r2.name == nil and r2.outcome == nil and ns2.Market.PostsStatus().queued == 1,
            "queued=" .. tostring(ns2.Market.PostsStatus().queued))
        CACHE.names[2589] = "Linen Cloth"
        ownedUpdate()
        check("[13] (b) the queued sale closes the record once its name lands",
            r2.outcome == "sold" and r2.outSrc == "chat" and r2.outT == soldAt,
            tostring(r2.outcome) .. "/" .. tostring(r2.outSrc) .. " t=" .. tostring(r2.outT)
                .. " want " .. tostring(soldAt))
        check("[13] (b) the queue is empty after the replay",
            ns2.Market.PostsStatus().queued == 0,
            "queued=" .. tostring(ns2.Market.PostsStatus().queued))

        -- (c) evidence that PREDATES the record (by more than the 60 s slop) is
        -- about an earlier listing: dropped, never applied.
        local ns3 = world({})
        installItemCache()
        CACHE.unknown[2589] = true
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        fire("CHAT_MSG_SYSTEM", SOLD_FMT:format("Linen Cloth"))
        CLOCK.epoch = CLOCK.epoch + 120
        addOwned(row(5203, 2589, 1, 5000, 1, 40000, 0, nil))
        ownedUpdate()
        local r3 = recOf(ns3, 5203)
        CACHE.names[2589] = "Linen Cloth"
        ownedUpdate()
        check("[13] (c) evidence older than the record's creation minus 60 s is DROPPED",
            r3.name == "Linen Cloth" and r3.outcome == nil
                and ns3.Market.PostsStatus().queued == 0,
            "name=" .. tostring(r3.name) .. " outcome=" .. tostring(r3.outcome)
                .. " queued=" .. tostring(ns3.Market.PostsStatus().queued))

        -- (d) both bounds: 20 entries, 10 minutes.
        local ns4 = world({})
        installItemCache()
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        for i = 1, 25 do fire("CHAT_MSG_SYSTEM", SOLD_FMT:format("Ghost " .. i)) end
        check("[13] (d) the queue is capped at 20 entries",
            ns4.Market.PostsStatus().queued == 20,
            "queued=" .. tostring(ns4.Market.PostsStatus().queued))
        CLOCK.epoch = CLOCK.epoch + 700
        fire("CHAT_MSG_SYSTEM", SOLD_FMT:format("Ghost fresh"))
        check("[13] (d) entries older than 10 minutes are dropped",
            ns4.Market.PostsStatus().queued == 1,
            "queued=" .. tostring(ns4.Market.PostsStatus().queued))

        -- (e) two open records of ONE item: one sale line closes exactly one,
        -- the oldest, and is then gone.
        local ns5 = world({})
        installItemCache()
        CACHE.unknown[2589] = true
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        addOwned(row(5205, 2589, 1, 4000, 1, 40000, 0, nil))
        ownedUpdate()
        addOwned(row(5206, 2589, 1, 4000, 1, 40000, 0, nil))
        ownedUpdate()
        fire("CHAT_MSG_SYSTEM", SOLD_FMT:format("Linen Cloth"))
        CACHE.names[2589] = "Linen Cloth"
        ownedUpdate()
        local a5, a6 = recOf(ns5, 5205), recOf(ns5, 5206)
        local closed = 0
        if a5 and a5.outcome ~= nil then closed = closed + 1 end
        if a6 and a6.outcome ~= nil then closed = closed + 1 end
        check("[13] (e) two open records of one item: ONE sale line closes exactly one",
            closed == 1 and a5 and a5.outcome == "sold",
            "closed=" .. closed .. " (a=" .. tostring(a5 and a5.outcome)
                .. " b=" .. tostring(a6 and a6.outcome) .. ")")
        check("[13] (e) ... and the evidence is gone from the queue",
            ns5.Market.PostsStatus().queued == 0,
            "queued=" .. tostring(ns5.Market.PostsStatus().queued))

        -- (f) a record that STAYS nameless: unnamed=1, and the dump names the
        -- item id instead of printing "?".
        local ns6 = world({})
        installItemCache()
        CACHE.unknown[2589] = true
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        addOwned(row(5207, 2589, 1, 4000, 1, 40000, 0, nil))
        ownedUpdate()
        ownedUpdate()
        check("[13] (f) a record that stays nameless is reported as unnamed=1",
            ns6.Market.PostsStatus().unnamed == 1,
            "unnamed=" .. tostring(ns6.Market.PostsStatus().unnamed))
        local ok6, dump6 = pcall(ns6.Debug.Build)
        check("[13] (f) its `last` line names the ITEM ID, never `?`",
            ok6 and has(dump6, "last  #5207 amelia item 2589 x1"),
            ok6 and (tostring(dump6):match("last  #[^\r\n]*") or "no last line")
                or ("Build failed: " .. tostring(dump6)))

        -- (g) one load request per item id, never from drawing; and the event
        -- alone names the record (no owned read needed).
        local ns7 = world({})
        installItemCache()
        CACHE.unknown[2589] = true
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        addOwned(row(5208, 2589, 1, 4000, 1, 40000, 0, nil))
        ownedUpdate()
        local firstAsks = CACHE.asks
        ownedUpdate()
        ownedUpdate()
        check("[13] (g) RequestLoadItemDataByID is asked ONCE per item id",
            firstAsks == 1 and CACHE.asks == 1,
            "after the first read=" .. tostring(firstAsks) .. " now=" .. tostring(CACHE.asks))
        local beforeAsks = CACHE.asks
        ns7.Market.PostsStatus()
        pcall(ns7.Debug.Build)
        check("[13] (g) ... and never by drawing the Dump",
            CACHE.asks == beforeAsks,
            "asks moved " .. tostring(beforeAsks) .. " -> " .. tostring(CACHE.asks))
        CACHE.names[2589] = "Linen Cloth"
        fire("ITEM_DATA_LOAD_RESULT", 2589, true)
        local n7 = recOf(ns7, 5208)
        check("[13] (g) ITEM_DATA_LOAD_RESULT names the record without an owned read",
            n7 ~= nil and n7.name == "Linen Cloth",
            n7 and tostring(n7.name) or "no record")

        -- (h) the retry changes no VERDICT rule: a nameless record still closes
        -- by the clock when it leaves the owned list.
        local ns8 = world({})
        installItemCache()
        CACHE.unknown[2589] = true
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        addOwned(row(5209, 2589, 1, 4000, 1, 120, 0, nil))
        ownedUpdate()
        CLOCK.epoch = CLOCK.epoch + 1800
        dropOwned(5209)
        ownedUpdate()
        local r9 = recOf(ns8, 5209)
        check("[13] (h) a nameless record still closes by the clock (expired/inferred)",
            r9 and r9.outcome == "expired" and r9.outSrc == "inferred",
            r9 and (tostring(r9.outcome) .. "/" .. tostring(r9.outSrc)) or "no record")

        -- A link the client hands over on a LATER sighting names the record on
        -- that same read (no cache request needed).
        local ns9 = world({})
        installItemCache()
        CACHE.unknown[2589] = true
        addOwned(row(900, 2592, 1, 5000, 2, 100000))
        openAH()
        addOwned(row(5210, 2589, 1, 4000, 1, 40000, 0, nil))
        ownedUpdate()
        setOwned({ row(900, 2592, 1, 5000, 2, 100000),
            row(5210, 2589, 1, 4000, 1, 39000, 0, "Linen Cloth") })
        ownedUpdate()
        local n9 = recOf(ns9, 5210)
        check("[13] a link handed over later names the record on the same read",
            n9 ~= nil and n9.name == "Linen Cloth",
            n9 and tostring(n9.name) or "no record")

        -- Leave no stub behind: a dotted override of a field the client does
        -- not have cannot be undone by this suite's reset() bookkeeping.
        if type(_G.C_Item) == "table" then _G.C_Item.RequestLoadItemDataByID = nil end
    end

    -- ---------------------------------- [14] QM-136: the owned row's own status
    do
        -- (a) the same auction, Active then Sold, still LISTED: the client's
        -- own status closes it at the sighting -- no wait for the id to leave,
        -- which the client does not do until the auction is collected.
        local ns = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000, 0))
        openAH()
        local rec = postOne(ns, 14001, 2589, 1, 5000, 1, 40000)
        check("[14] (a) an auction seen Active is OPEN, with its status kept",
            rec ~= nil and rec.outcome == nil and rec.status == 0,
            rec and ("outcome=" .. tostring(rec.outcome) .. " status=" .. tostring(rec.status))
                or "no record")
        local soldAt = CLOCK.epoch
        setOwned({ row(900, 2592, 1, 5000, 2, 100000, 0),
            row(14001, 2589, 1, 5000, 1, 39000, 1, "Item 2589") })
        ownedUpdate()
        check("[14] (a) a Sold sighting closes it sold/status at that second",
            rec.outcome == "sold" and rec.outSrc == "status" and rec.outT == soldAt,
            tostring(rec.outcome) .. "/" .. tostring(rec.outSrc) .. " t=" .. tostring(rec.outT)
                .. " want " .. tostring(soldAt))
        local st = ns.Market.PostsStatus()
        check("[14] (a) the counters read one sold and one status source",
            st.sold == 1 and st.status == 1 and st.expired == 0 and st.open == 0,
            ("sold=%s status=%s expired=%s open=%s"):format(st.sold, st.status, st.expired, st.open))
        ownedUpdate()
        local st2 = ns.Market.PostsStatus()
        check("[14] (a) a second Sold sighting writes nothing twice",
            st2.sold == 1 and st2.status == 1 and rec.outT == soldAt,
            ("sold=%s status=%s t=%s"):format(st2.sold, st2.status, tostring(rec.outT)))

        -- (c) sold then ABSENT from the list: stays sold, never downgraded by
        -- the clock inference.
        dropOwned(14001)
        ownedUpdate()
        check("[14] (c) a record seen Sold then ABSENT stays sold/status",
            rec.outcome == "sold" and rec.outSrc == "status",
            tostring(rec.outcome) .. "/" .. tostring(rec.outSrc))
        local st3 = ns.Market.PostsStatus()
        check("[14] (c) ... and no inference was added (inferred=0, gone=0)",
            st3.inferred == 0 and st3.gone == 0,
            ("inferred=%s gone=%s"):format(st3.inferred, st3.gone))

        -- (b) an auction that predates the log and is ALREADY Sold: adopted at
        -- the baseline read, never stamped as a new post; a later auction that
        -- turns Sold does close.
        local nsb = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000, 1))
        openAH()
        check("[14] (b) an auction already Sold at the baseline read is ADOPTED, not recorded",
            #nsb.Market.Posts() == 0 and recOf(nsb, 900) == nil,
            "records=" .. #nsb.Market.Posts())
        local rb = postOne(nsb, 14002, 2589, 1, 5000, 1, 40000)
        check("[14] (b) a post made after the baseline is a record (status Active)",
            rb ~= nil and rb.outcome == nil and rb.status == 0,
            rb and ("outcome=" .. tostring(rb.outcome) .. " status=" .. tostring(rb.status))
                or "no record")
        setOwned({ row(900, 2592, 1, 5000, 2, 100000, 1),
            row(14002, 2589, 1, 5000, 1, 39000, 1, "Item 2589") })
        ownedUpdate()
        check("[14] (b) ... and a later auction that turns Sold closes",
            rb.outcome == "sold" and rb.outSrc == "status",
            tostring(rb.outcome) .. "/" .. tostring(rb.outSrc))

        -- (d) Active then absent with no evidence: the clock decides, exactly
        -- as it did before this card.
        local nsd = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000, 0))
        openAH()
        local rd = postOne(nsd, 14003, 2589, 1, 5000, 1, 120)
        CLOCK.epoch = CLOCK.epoch + 1800
        dropOwned(14003)
        ownedUpdate()
        check("[14] (d) Active then absent still ends expired/inferred by the clock",
            rd.outcome == "expired" and rd.outSrc == "inferred",
            tostring(rd.outcome) .. "/" .. tostring(rd.outSrc))

        -- (e) a Sold sighting UPGRADES an inferred close, and never touches a
        -- proven one.
        local nse = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000, 0))
        openAH()
        local re = postOne(nse, 14004, 2589, 1, 5000, 1, 120)
        CLOCK.epoch = CLOCK.epoch + 1800
        dropOwned(14004)
        ownedUpdate()
        check("[14] (e) it is inferred EXPIRED first (the premise of the upgrade)",
            re.outcome == "expired" and re.outSrc == "inferred",
            tostring(re.outcome) .. "/" .. tostring(re.outSrc))
        addOwned(row(14004, 2589, 1, 5000, 1, 0, 1, "Item 2589"))
        ownedUpdate()
        check("[14] (e) a Sold sighting UPGRADES the inferred expiry to sold/status",
            re.outcome == "sold" and re.outSrc == "status",
            tostring(re.outcome) .. "/" .. tostring(re.outSrc))

        local nsf = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000, 0))
        openAH()
        local rf = postOne(nsf, 14005, 2589, 1, 5000, 1, 40000)
        fire("CHAT_MSG_SYSTEM", SOLD_FMT:format("Item 2589"))
        local provenAt = rf.outT
        check("[14] (e) a chat line closes it sold/chat (the premise)",
            rf.outcome == "sold" and rf.outSrc == "chat",
            tostring(rf.outcome) .. "/" .. tostring(rf.outSrc))
        setOwned({ row(900, 2592, 1, 5000, 2, 100000, 0),
            row(14005, 2589, 1, 5000, 1, 39000, 1, "Item 2589") })
        ownedUpdate()
        check("[14] (e) a Sold sighting never overwrites a proven chat outcome",
            rf.outcome == "sold" and rf.outSrc == "chat" and rf.outT == provenAt,
            tostring(rf.outcome) .. "/" .. tostring(rf.outSrc) .. " t=" .. tostring(rf.outT))
        check("[14] (e) ... so the status source stays 0 in the counters",
            nsf.Market.PostsStatus().status == 0,
            "status=" .. tostring(nsf.Market.PostsStatus().status))

        -- (f) a secret or non-number status is UNKNOWN: never a throw, never a
        -- guess. SECRET_T's arithmetic throws the way the client's does.
        local nsg = world({})
        addOwned(row(900, 2592, 1, 5000, 2, 100000, 0))
        openAH()
        local rg = postOne(nsg, 14006, 2589, 1, 5000, 1, 40000)
        setOwned({ row(900, 2592, 1, 5000, 2, 100000, 0),
            row(14006, 2589, 1, 5000, 1, 39000, SECRET_T, "Item 2589") })
        local okg = pcall(ownedUpdate)
        check("[14] (f) a SECRET status is unknown -- the read survives it",
            okg and rg.outcome == nil and rg.status == nil,
            "ok=" .. tostring(okg) .. " outcome=" .. tostring(rg.outcome)
                .. " status=" .. tostring(rg.status))
        setOwned({ row(900, 2592, 1, 5000, 2, 100000, 0),
            row(14006, 2589, 1, 5000, 1, 39000, "Sold?", "Item 2589") })
        ownedUpdate()
        check("[14] (f) a non-number status ('Sold?') is not read as Sold",
            rg.outcome == nil and rg.status == nil,
            "outcome=" .. tostring(rg.outcome) .. " status=" .. tostring(rg.status))
        local bare = row(14006, 2589, 1, 5000, 1, 39000, 0, "Item 2589")
        bare.status = nil
        setOwned({ row(900, 2592, 1, 5000, 2, 100000, 0), bare })
        ownedUpdate()
        check("[14] (f) a row with no status at all is unknown, not Active",
            rg.outcome == nil and rg.status == nil,
            "outcome=" .. tostring(rg.outcome) .. " status=" .. tostring(rg.status))

        -- (g) the enum is read when the client has one; the literal 1 is the
        -- fallback ONLY when it is absent (the shape measured in game).
        local nsg2 = world({})
        override("Enum", { AuctionStatus = { Active = 0, Sold = 5 } })
        addOwned(row(900, 2592, 1, 5000, 2, 100000, 0))
        openAH()
        local rg2 = postOne(nsg2, 14007, 2589, 1, 5000, 1, 40000)
        local rg3 = postOne(nsg2, 14008, 2589, 1, 5000, 1, 40000)
        setOwned({ row(900, 2592, 1, 5000, 2, 100000, 0),
            row(14007, 2589, 1, 5000, 1, 39000, 5, "Item 2589"),
            row(14008, 2589, 1, 5000, 1, 39000, 1, "Item 2589") })
        ownedUpdate()
        check("[14] (g) the client's Enum.AuctionStatus.Sold is what closes a record",
            rg2.outcome == "sold" and rg2.outSrc == "status",
            tostring(rg2.outcome) .. "/" .. tostring(rg2.outSrc))
        check("[14] (g) ... and a status the enum does not call Sold closes nothing",
            rg3.outcome == nil,
            "outcome=" .. tostring(rg3.outcome) .. " status=" .. tostring(rg3.status))

        -- (h) the Dump: the `ended` line counts the source, `last` names it.
        local okh, dumph = pcall(ns.Debug.Build)
        check("[14] (h) the dump's `ended` line counts status in the proven list",
            okh and has(dumph, "status=1"),
            okh and (tostring(dumph):match("ended[^\r\n]*") or "no ended line") or tostring(dumph))
        check("[14] (h) the `last` line shows the sold/status record",
            okh and has(dumph, "-> sold/status"),
            okh and (tostring(dumph):match("last  #[^\r\n]*") or "no last line") or "Build failed")
        local okh2, dumph2 = pcall(ns.Debug.Build)
        check("[14] (h) two dumps of the same second are identical (counters idempotent)",
            okh and okh2 and dumph == dumph2, "the dump moved between two builds")
    end

    -- ------------------------------------------------------------ [12] guardrail
    do
        local banned = {
            "PostItem", "CancelAuction", "PlaceBid", "StartCommoditiesPurchase",
            "TakeInbox", "DeleteInbox", "ReturnInbox", "AutoLootMailItem",
        }
        -- QM-132: the posting API may be a CALL in Logic/Posting.lua only (the
        -- one file a click on a Facteur button may spend money from, QM-133).
        -- Here it stays banned as well: the recorder and the log are read-only.
        local POSTING_FILES = { ["Logic/Posting.lua"] = true }
        local hits = {}
        for _, f in ipairs(FILES) do
            local posting = POSTING_FILES[f.name] == true
            for i = 1, #banned do
                -- A CALL, not a mention: Orders.lua's own comment says "no
                -- PostItem", and a guardrail that fails on prose is a guardrail
                -- nobody can keep green.
                if f.code:find(banned[i] .. "[%s]*%(") then
                    if not (posting and banned[i] == "PostItem") then
                        hits[#hits + 1] = banned[i] .. "( in " .. f.name
                    end
                end
            end
            if f.code:find("ReplicateItems(", 1, true) then
                hits[#hits + 1] = "ReplicateItems( in " .. f.name
            end
        end
        check("[12] no auction action, no mailbox action, no scan request in src",
            #hits == 0, table.concat(hits, ", "))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("marketposts: " .. failures .. " failure(s)", 0) end
end

RUN = run
