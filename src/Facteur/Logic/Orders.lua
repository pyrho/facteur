-- Logic/Orders.lua
-- QM-080: the Orders tab's model. An ORDER is what a character WANTS:
-- "Nocturne wants 500 Sharp Arrow, sourced by the bank alt, at <= 12s each".
-- It is the same shape as a minimum pointed the other way, so both live in one
-- table (notes/orders-spec.md §3):
--
--   ns.db.stock[toonKey][itemKey] = { hold, order, maxUnit, note, at,
--                                     name, cancelled, toon }
--
--   hold    units the toon should HOLD (the per-character STOCK floor). QM-199
--           retired Judge's account-wide "Everyone needs" floor
--           (ns.db.minPerToon): this book is the only floor model now, and an
--           old save's minPerToon keys are left in place, unread.
--   order   units the toon asked for (nil = no order)
--   maxUnit copper per unit the bank alt may pay (nil = no cap)
--   note    free text
--
-- The other half of the model is a READING, not an assumption:
--
--   ns.db.counts[toonKey][itemKey] = { count, at }
--
-- written by Observe() from the addon's existing scan (Main.Refresh), so "have
-- 120" is a number Facteur measured in someone's bags, never a zero invented
-- for a toon that has never logged in (the QM-067 rule). A toon with no entry
-- reads `no readings yet`.
--
-- In-transit is NOT a second tracker (spec §4, QM-066): units in the mail are
-- credits in ns.Credits (Logic/Credits.lua, `items` side), cleared by the same
-- bag reading that proves they arrived. This file keeps no `sent` field: the
-- "sent 200 of 500" line is computed from Credits on every draw, which is what
-- makes a second ledger impossible by construction.
--
-- Facteur computes; the player clicks. This file calls no transaction API:
-- no BuyItem, no PostItem, no PlaceBid, no StartAuctions, no SendMail. The only
-- mail path is ns.Mail:Fill, driven by the FILL button (tools/harness/orders.lua
-- greps the tree for exactly that).
--
-- Feature flag: ns.db.flags.orders (absent = OFF). While off, On() is false and
-- every reader here answers empty before it touches Credits, Prices or the db
-- -- and the ORDERS tab is never built (UI/Tabs.lua).

local _, ns = ...

local O = {}

--- Attachments one mail can carry (ATTACHMENTS_MAX_SEND on 16001).
O.MAX_MAIL = 12
--- A price quote older than this is still shown but never guessed into a cost.
O.PRICE_MAX_DAYS = 30

-- Everything sessiony lives in one table: chunk locals are upvalues for every
-- function here and Lua 5.1 allows 60 of them per function.
local S = {
    migrates = 0,     -- rows Migrate seeded (read-only for /fac debug)
    observes = 0,     -- scans Observe recorded
    fills = 0,        -- FILL presses that mailed something
    buys = 0,         -- BUY staging presses
    lastFill = nil,   -- what the last Fill() did
    lastBuy = nil,    -- what the last Buy() staged
    degraded = {},    -- QM-085: kind -> { err, at, n }; the FIRST failure of each call
    degradedOrder = {}, -- the kinds in the order they first failed (for O.Line)
}

local function Epoch()
    local fn = rawget(_G, "time")
    if type(fn) == "function" then
        local ok, t = pcall(fn)
        return (ok and tonumber(t)) or 0
    end
    return 0
end

local function Db() return type(ns.db) == "table" and ns.db or nil end

-- ------------------------------------------------- QM-085: a failure you can see
-- QM-080 called Credits (and Mail) inside pcall so a broken dependency could
-- never break the tab. That is right, but it made a DEGRADED tab look like a
-- working one: ns.Credits nil meant "0 in transit" forever, with nothing in
-- chat and nothing in /fac debug. Now the FIRST failure of each kind is kept
-- once (the message and when) and later ones only bump `n`, so the cost of a
-- broken dependency is one visible line, not one line per draw.

--- Record the first failure of `kind`. Never throws, never grows past one record.
local function Note(kind, err)
    local rec = S.degraded[kind]
    if type(rec) == "table" then
        rec.n = (tonumber(rec.n) or 1) + 1
        return
    end
    S.degraded[kind] = {
        err = tostring(err or "?"), at = Epoch(), n = 1,
    }
    S.degradedOrder[#S.degradedOrder + 1] = kind
end

--- pcall with a name: (true, result) on success, (false, nil) on a throw or a
--- missing function -- and either failure is noted once. `fn` is passed as a
--- value: every module function here is a plain function, not a method.
local function Try(kind, fn, ...)
    if type(fn) ~= "function" then
        Note(kind, "missing (" .. type(fn) .. ")")
        return false, nil
    end
    local ok, res = pcall(fn, ...)
    if not ok then Note(kind, res) end
    return ok, ok and res or nil
end

--- `mod[name]` without indexing a non-table (ns.Credits can be nil on a client
--- where the module never loaded).
local function Member(mod, name)
    if type(mod) ~= "table" then return nil end
    return mod[name]
end

--- The accumulator key for a character name: the first word, lowercased, the
--- same rule Logic/Credits.lua and ns.SameToon use, so "Nocturne",
--- "Nocturne Shadowglide" and "Nocturne-Forever" are one toon.
function O.Key(name)
    if type(name) ~= "string" then return nil end
    local first = name:match("^%s*([^%s%-]+)")
    if not first or first == "" then return nil end
    return first:lower()
end

local function ItemKey(itemID)
    local id = tonumber(itemID)
    if not id then return nil end
    return tostring(math.floor(id))
end

-- ------------------------------------------------------------------ the flag

--- Is the Orders tab switched on? Absent or false = OFF, on every fresh
--- install and after the migration.
function O.On()
    local db = Db()
    local flags = db and db.flags
    return type(flags) == "table" and flags.orders == true
end

--- Flip the flag. The switch (UI/Settings.lua) and `/fac feature orders on|off`
--- both come here; one place, account-wide, survives a /reload.
function O.SetFlag(on)
    local db = Db()
    if not db then return false end
    if type(db.flags) ~= "table" then db.flags = {} end
    if on then
        db.flags.orders = true
        O.Migrate()
    else
        db.flags.orders = nil
    end
    return O.On()
end

-- ------------------------------------------------------------------- storage

local function Store(create)
    local db = Db()
    if not db then return nil end
    local stock = db.stock
    if type(stock) ~= "table" then
        if not create then return nil end
        stock = {}
        db.stock = stock
    end
    return stock
end

--- The book for one toon ("*" is the account-wide floor row).
local function ToonStore(toon, create)
    local key = O.Key(toon) or "*"
    local stock = Store(create)
    if not stock then return nil, key end
    local book = stock[key]
    if type(book) ~= "table" then
        if not create then return nil, key end
        book = {}
        stock[key] = book
    end
    return book, key
end

--- The raw saved row for (toon, item), or nil.
function O.Row(toon, itemID)
    local ik = ItemKey(itemID)
    if not ik then return nil end
    local book = ToonStore(toon, false)
    return book and book[ik] or nil
end

--- Every saved row, flat: { toonKey, toon, itemID, itemKey, row }.
function O.Rows()
    local out = {}
    local stock = Store(false)
    if not stock then return out end
    for toonKey, book in pairs(stock) do
        if type(book) == "table" then
            for ik, row in pairs(book) do
                if type(row) == "table" and (row.order or row.hold) then
                    out[#out + 1] = {
                        toonKey = toonKey, toon = row.toon or toonKey,
                        itemID = tonumber(ik), itemKey = ik, row = row,
                    }
                end
            end
        end
    end
    return out
end

-- ----------------------------------------------------------- the migration
--- QM-199: this used to copy Judge's account-wide floors
--- (`ns.db.minPerToon`, QM-020a's "every character should hold at least X") onto
--- the account row "*" as `hold`. That model is RETIRED: the seed would move a
--- rule the player can no longer see or edit into the book the STOCK page draws,
--- and every "*" hold it wrote would keep answering as a floor.
---
--- So it seeds NOTHING now. Existing "*" rows are left exactly as they are (a
--- row the player edited stays theirs; deleting saved data is never a reset),
--- and an old save's `minPerToon` keys are left in place, unread -- a rollback
--- to the previous build still finds them. The version stamp stays so the
--- on-disk shape is unchanged. Where a real backfill would go, if he ever asks
--- for one: here, gated on `db.stockVersion < 2`, reading `db.minPerToon` into
--- `stock["*"][ik].hold` -- deliberately NOT written by this card.
function O.Migrate()
    local db = Db()
    if not db then return 0 end
    if type(Store(true)) ~= "table" then return 0 end
    db.stockVersion = 1
    S.migrates = 0
    return 0
end

--- The floor one toon must hold of an item: the toon's own row, then the
--- account row. Read-only. QM-199: it used to fall back to Judge's account-wide
--- floor (Judge:Minimum) -- that model is retired, so the book is the answer and
--- a row nobody set answers nil.
function O.Hold(toon, itemID)
    local ik = ItemKey(itemID)
    if not ik then return nil end
    local book = ToonStore(toon, false)
    local row = book and book[ik]
    if type(row) == "table" and tonumber(row.hold) then return math.floor(tonumber(row.hold)) end
    local star = ToonStore("*", false)
    local srow = star and star[ik]
    if type(srow) == "table" and tonumber(srow.hold) then return math.floor(tonumber(srow.hold)) end
    return nil
end

-- --------------------------------------------------------------- item facts

--- Name / link / stack size for one item id, cached for the session. A cold
--- cache answers nil and the caller says "item <id>" instead of inventing a name.
local info = {}
local function Item(itemID)
    local id = tonumber(itemID)
    if not id then return {} end
    local cached = info[id]
    if cached then return cached end
    local name, link, _, _, _, _, _, stack =
        ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, id)
    cached = {
        name = type(name) == "string" and name ~= "" and name or nil,
        link = type(link) == "string" and link or nil,
        stack = math.max(1, math.floor(tonumber(stack) or 1)),
    }
    info[id] = cached
    return cached
end

function O.Name(itemID)
    local it = Item(itemID)
    return it.name or ("item " .. tostring(math.floor(tonumber(itemID) or 0)))
end

function O.StackSize(itemID)
    return Item(itemID).stack or 1
end

-- ------------------------------------------------------------- stack maths

--- How `qty` units of an item split into stacks: 500 arrows at a 200 cap is
--- 2 x 200 + 100. Returns { plan = {200, 200, 100}, count = 3, stack = 200,
--- text = "2 x 200 + 100" } -- one entry per attachment, never a repeated
--- average. qty <= 0 is an empty plan.
function O.Stacks(itemID, qty)
    local stack = O.StackSize(itemID)
    local left = math.max(0, math.floor(tonumber(qty) or 0))
    local plan, parts, i = {}, {}, 1
    while left > 0 do
        local n = math.min(stack, left)
        plan[#plan + 1] = n
        left = left - n
    end
    -- the text groups equal sizes in order: "2 x 200 + 100"
    i = 1
    while i <= #plan do
        local n, run = plan[i], 1
        while plan[i + run] == n do run = run + 1 end
        parts[#parts + 1] = run > 1 and ("%d x %d"):format(run, n) or tostring(n)
        i = i + run
    end
    return { plan = plan, count = #plan, stack = stack, text = table.concat(parts, " + ") }
end

--- The mail split: attachments per mail are capped at O.MAX_MAIL, so an order
--- that does not fit in one letter says so up front. Returns
--- { mails = { {units, stacks}, ... }, mailCount, attachments }.
function O.MailPlan(itemID, qty)
    local stacks = O.Stacks(itemID, qty)
    local mails, cur = {}, { units = 0, stacks = 0 }
    for _, n in ipairs(stacks.plan) do
        if cur.stacks >= O.MAX_MAIL then
            mails[#mails + 1] = cur
            cur = { units = 0, stacks = 0 }
        end
        cur.stacks = cur.stacks + 1
        cur.units = cur.units + n
    end
    if cur.stacks > 0 then mails[#mails + 1] = cur end
    return { mails = mails, mailCount = #mails, attachments = stacks.count, stacks = stacks }
end

-- ------------------------------------------------------------------- readings

--- What `toon`'s bags held of `itemID` at its last scan, or nil when there has
--- never been a reading (never zero: QM-067).
function O.Count(toon, itemID)
    local db = Db()
    local ik = ItemKey(itemID)
    local key = O.Key(toon)
    if not db or not ik or not key then return nil end
    local book = type(db.counts) == "table" and db.counts[key] or nil
    local entry = type(book) == "table" and book[ik] or nil
    if type(entry) ~= "table" or tonumber(entry.count) == nil then return nil end
    return math.floor(tonumber(entry.count)), tonumber(entry.at)
end

--- Record a bag reading for the character being played. Called from
--- Main.Refresh with the judged rows of the EXISTING scan -- one pass, no second
--- scan. rows are { {entry = {itemID, count}, ...} } as Judge:Verdicts emits.
--- Only items this tab cares about (an order or a hold) are recorded: the table
--- stays small and a save never grows a row per bag item.
function O.Observe(rows, toon, now)
    if not O.On() then return 0 end
    local db = Db()
    if not db then return 0 end
    toon = toon or (ns.PlayerName and ns.PlayerName()) or ns.Call({ "UnitName" }, "player")
    local key = O.Key(toon)
    if not key or type(rows) ~= "table" then return 0 end
    local wanted = {}
    for _, r in ipairs(O.Rows()) do wanted[r.itemID] = true end
    local counts = {}
    for _, row in ipairs(rows) do
        local entry = type(row) == "table" and row.entry or nil
        local id = entry and tonumber(entry.itemID)
        if id and wanted[id] then
            counts[id] = (counts[id] or 0) + math.max(1, math.floor(tonumber(entry.count) or 1))
        end
    end
    if type(db.counts) ~= "table" then db.counts = {} end
    local book = db.counts[key]
    if type(book) ~= "table" then book = {}; db.counts[key] = book end
    local at = tonumber(now) or Epoch()
    local n = 0
    for id, count in pairs(counts) do
        book[tostring(id)] = { count = count, at = at }
        n = n + 1
    end
    for _, r in ipairs(O.Rows()) do
        local ik = r.itemKey
        if counts[r.itemID] == nil and book[ik] ~= nil then
            -- still a reading, just zero: the item left the bags this pass
            book[ik] = { count = 0, at = at }
        end
    end
    S.observes = S.observes + 1
    -- the same reading is what settles item credits: units that arrived are no
    -- longer "in the mail"
    local credits = ns.Credits
    Try("Credits.SettleItems", Member(credits, "SettleItems"),
        function(name, id) return O.Count(name, id) end, at)
    return n
end

-- ------------------------------------------------------------------- the price

--- The unit price for one item and its provenance, or nil when nothing on this
--- client knows. Never a guess, never a default.
function O.Quote(itemID)
    local prices = ns.Prices
    if type(prices) ~= "table" or type(prices.Unit) ~= "function" then return nil end
    local ok, unit = pcall(prices.Unit, tonumber(itemID))
    unit = ok and tonumber(unit) or nil
    if not unit or unit <= 0 then return nil end
    local quote = { unit = math.floor(unit) }
    if type(prices.Provenance) == "function" then
        local okP, source = pcall(prices.Provenance, tonumber(itemID))
        quote.source = okP and source or nil
    end
    return quote
end

local function Money(copper)
    local prices = ns.Prices
    if type(prices) == "table" and type(prices.Money) == "function" then
        local ok, text = pcall(prices.Money, math.floor(tonumber(copper) or 0))
        if ok and type(text) == "string" then return text end
    end
    return tostring(math.floor(tonumber(copper) or 0)) .. "c"
end
O.Money = Money

--- A short coin clause for the price/cap sentence: "14s", "5g 20s", "80c" --
--- zero parts dropped, because "14s 0c ea > 12s 0c cap" is not what the spec
--- (or the player) wrote. The est. total keeps Prices.Money's own format.
local function Short(copper)
    copper = math.floor(tonumber(copper) or 0)
    local gold = math.floor(copper / 10000)
    local silver = math.floor(copper / 100) % 100
    local cop = copper % 100
    local parts = {}
    if gold > 0 then parts[#parts + 1] = gold .. "g" end
    if silver > 0 then parts[#parts + 1] = silver .. "s" end
    if cop > 0 or #parts == 0 then parts[#parts + 1] = cop .. "c" end
    return table.concat(parts, " ")
end
O.ShortCoin = Short

-- ------------------------------------------------------------------- the states

--- What the SOURCE is: the bank alt when one is set, else this character. An
--- order whose toon IS the source is a shopping list, never a mail (spec §7).
function O.Source()
    local alts = ns.Alts
    if type(alts) == "table" and type(alts.Bank) == "function" then
        local ok, name = pcall(alts.Bank, alts)
        if ok and type(name) == "string" and name ~= "" then return name end
    end
    return (ns.PlayerName and ns.PlayerName()) or ns.Call({ "UnitName" }, "player") or ""
end

--- Units of an order that are in the MAIL (the credit book's answer), read
--- from the ONE ledger (QM-066/080). While the flag is off nothing is read.
function O.Mailed(toon, itemID)
    if not O.On() then return 0 end
    local ok, qty = Try("Credits.ItemsFor", Member(ns.Credits, "ItemsFor"),
        toon, tonumber(itemID))
    qty = ok and tonumber(qty) or 0
    return math.max(0, math.floor(qty))
end

--- One order row, fully computed. `now` only feeds the age text.
---
---   requested      units asked for
---   held           what the SOURCE's bags held (nil = no reading yet)
---   intransit      units in the mail (ns.Credits, not a field here)
---   buy            requested - (held + intransit), floored at 0
---   state          requested | ready | in_transit | filled | cancelled
function O.Row_(r, now)
    local row = r.row
    local toon, itemID = r.toon, r.itemID
    local requested = math.floor(tonumber(row.order) or 0)
    local source = O.Source()
    local sourceKey = O.Key(source)
    local held = O.Count(source, itemID)
    local intransit = O.Mailed(toon, itemID)
    local destBags = O.Count(toon, itemID)
    local have = (held or 0) + intransit
    local buy = math.max(0, requested - have)
    local fits = O.Quote(itemID)

    local missing = (held == nil)
    local haveText
    if missing then
        haveText = "-"
    elseif intransit > 0 then
        haveText = ("%d + %d in the mail"):format(held, intransit)
    else
        haveText = tostring(held)
    end

    local cost, fit, priceText, capNote
    if not fits then
        fit = "none"
        priceText = "-"
        capNote = "no price"
    elseif row.maxUnit and fits.unit > tonumber(row.maxUnit) then
        fit = "over"
        priceText = ("%s ea > %s cap"):format(Short(fits.unit), Short(row.maxUnit))
        capNote = "over cap"
    else
        fit = "ok"
        priceText = Short(fits.unit) .. " ea"
        cost = buy * fits.unit
    end

    local state
    if row.cancelled then
        state = "cancelled"
    elseif destBags and requested > 0 and destBags >= requested then
        state = "filled"
    elseif intransit > 0 then
        state = "in_transit"
    elseif held ~= nil and (buy == 0 or held > 0) then
        state = "ready"
    else
        state = "requested"
    end

    local stacks = O.Stacks(itemID, buy)
    local plan = O.MailPlan(itemID, buy)
    -- What the row says about where the order IS, in the words the player uses.
    -- Partial fill is the normal case, so an in-transit order states the split.
    local stateText
    if state == "cancelled" then
        stateText = "cancelled"
    elseif state == "filled" then
        stateText = "filled"
    elseif state == "in_transit" then
        stateText = ("sent %d of %d"):format(intransit, requested)
    elseif state == "ready" then
        local can = math.min(held or 0, buy)
        stateText = can > 0 and ("ready - mail %d"):format(can) or "ready"
    elseif missing then
        stateText = "no readings yet"
    else
        stateText = "need to buy"
    end
    -- QM-082: a recipe-sourced row says which recipe governs it, so the page
    -- can group the reagents under one header. `recipe` is the source string;
    -- the row's `source` field stays what QM-080 means by it (the bank alt).
    local recipe = type(row.source) == "string" and row.source:match("^recipe:%d+$") and row.source or nil
    return {
        toonKey = r.toonKey, toon = toon, itemID = itemID, itemKey = r.itemKey,
        name = row.name or O.Name(itemID),
        recipe = recipe, crafts = tonumber(row.crafts),
        detached = row.detached == true, orText = row.orText,
        recipeName = row.recipeName, itemsTarget = tonumber(row.itemsTarget),
        requested = requested, hold = O.Hold(toon, itemID), note = row.note,
        maxUnit = tonumber(row.maxUnit), at = tonumber(row.at),
        source = source, sourceKey = sourceKey, sameSource = sourceKey == r.toonKey,
        held = held, intransit = intransit, have = have, haveText = haveText,
        missing = missing, buy = buy,
        stackText = stacks.text, stacks = stacks, mailPlan = plan,
        price = fits and fits.unit or nil, priceSource = fits and fits.source or nil,
        priceText = priceText, fit = fit, capNote = capNote, cost = cost,
        state = state, stateText = stateText,
        filled = destBags and requested > 0 and destBags >= requested or false,
        destBags = destBags,
    }
end

local ORDER_STATE = { requested = 1, ready = 2, in_transit = 3, filled = 4, cancelled = 5 }

--- Every saved order, computed. `filter` is optional:
---   { state = "open" (default) | "all" | one state name, toon = name, itemID = n }
--- "open" is requested + ready + in_transit: what the tab draws.
function O.Deficits(now, filter)
    local out = {}
    if not O.On() then return out end
    -- the first read after the flag goes on seeds `hold` from today's minimums
    local db = Db()
    if db and db.stockVersion == nil then O.Migrate() end
    filter = type(filter) == "table" and filter or {}
    local want = filter.state or "open"
    for _, r in ipairs(O.Rows()) do
        local row = O.Row_(r, now)
        local keep = false
        if filter.itemID and row.itemID ~= tonumber(filter.itemID) then keep = false
        elseif filter.toon and row.toonKey ~= O.Key(filter.toon) then keep = false
        elseif want == "all" then keep = true
        elseif want == "open" then
            -- QM-180: an ORDERS list lists rows that ARE orders. A keep floor
            -- (`hold` with no `order`) is a MINIMUM, not an order: QM-168 found
            -- the player's page drawing three migrated floors as `ready` orders
            -- with NEED 0 / BUY 0 -- "orders: on, 3 open, 0 units" -- that no X
            -- could ever clear, because there was nothing to cancel. The floor
            -- stays in the save (and in `state = "all"`); it is not an open
            -- order and it is not drawn by this page.
            keep = (tonumber(row.requested) or 0) > 0
                and row.state ~= "filled" and row.state ~= "cancelled"
        else
            keep = row.state == want
        end
        if keep then out[#out + 1] = row end
    end
    table.sort(out, function(a, b)
        local sa, sb = ORDER_STATE[a.state] or 9, ORDER_STATE[b.state] or 9
        if sa ~= sb then return sa < sb end
        if a.name ~= b.name then return a.name < b.name end
        return tostring(a.toon) < tostring(b.toon)
    end)
    return out
end

--- The saved orders, computed (the card's Orders.List). Same shape as
--- Deficits -- `filter` is identical -- and empty while the flag is off.
function O.List(filter)
    return O.Deficits(nil, filter)
end

--- The header's numbers, from the rows the tab is drawing:
--- { open, units, cost, priced, unpriced, overCap, text }.
function O.Total(rows)
    local t = { open = 0, units = 0, cost = 0, priced = 0, unpriced = 0, overCap = 0 }
    for _, r in ipairs(type(rows) == "table" and rows or {}) do
        t.open = t.open + 1
        t.units = t.units + (r.buy or 0)
        if r.fit == "none" then t.unpriced = t.unpriced + 1
        elseif r.fit == "over" then t.overCap = t.overCap + 1
        else
            t.priced = t.priced + 1
            t.cost = t.cost + (r.cost or 0)
        end
    end
    local text = ("ORDERS \194\183 %d open \194\183 %d units \194\183 est. %s")
        :format(t.open, t.units, Money(t.cost))
    if t.unpriced > 0 then
        text = text .. (" \194\183 %d item%s unpriced"):format(t.unpriced, t.unpriced == 1 and "" or "s")
    end
    if t.overCap > 0 then
        text = text .. (" \194\183 %d item%s over cap"):format(t.overCap, t.overCap == 1 and "" or "s")
    end
    t.text = text
    return t
end

-- QM-148: the SUGGESTED-row model is RETIRED with its block (QM-130 -> QM-147).
-- `O.Suggest`, its `ShortName`/`QuietName` helpers and the `/fac debug` suffix
-- went together: one surface, one owner. The floor/shortfall QUERIES are
-- untouched -- `Judge.StockPass()` is what the AH panel (QM-146/147) reads.

--- QM-121: the + ORDER popup's character roster. The playing toon first (me),
--- then the bank alt (bank), then everyone else alphabetically (case
--- insensitive). The source is ONE roster -- Syndicator's KnownNames() through
--- its export (Synd.Names), then any toon that already holds an open order, so
--- a character the roster has never seen but the player ordered for still
--- appears -- never a second list derived here. Deduped with ns.SameToon's
--- first-word rule (O.Key is the same rule), which is what keeps
--- "Brinwen-Realm" and "Brinwen Stonecursed" to one row. `orders` counts the
--- toon's OPEN orders off O.List() -- the computed model the tab draws -- and
--- is never re-derived from the raw store. Missing Syndicator, no ns.db.known
--- and no bank alt still answer the playing toon; with no name at all the list
--- is empty and the popup's Other character... row is the only way forward.
function O.Toons()
    local me = (ns.PlayerName and ns.PlayerName()) or ""
    local bank = type(ns.Alts) == "table" and type(ns.Alts.Bank) == "function"
        and ns.Alts:Bank() or nil
    local open = O.List()
    local counts = {}
    for _, r in ipairs(open) do
        local k = O.Key(r.toon)
        if k then counts[k] = (counts[k] or 0) + 1 end
    end
    local seen, out = {}, {}
    local function add(raw)
        if type(raw) ~= "string" or raw == "" then return end
        local key = O.Key(raw)
        if not key or seen[key] then return end
        seen[key] = true
        out[#out + 1] = {
            name = raw:match("^%s*([^%s%-]+)") or raw,
            me = ns.SameToon(raw, me),
            bank = bank ~= nil and ns.SameToon(raw, bank) or false,
            orders = counts[key] or 0,
        }
    end
    add(me)
    add(bank)
    if type(ns.Synd) == "table" and type(ns.Synd.Names) == "function" then
        local ok, list = pcall(ns.Synd.Names)
        if ok and type(list) == "table" then
            for _, n in ipairs(list) do add(n) end
        end
    end
    for _, r in ipairs(open) do add(r.toon) end
    table.sort(out, function(a, b)
        if a.me ~= b.me then return a.me end
        if a.bank ~= b.bank then return a.bank end
        return a.name:lower() < b.name:lower()
    end)
    return out
end

-- -------------------------------------------------------------------- the edits

--- QM-241: the ONE cap rule. A cap is a positive per-unit ceiling; nil, 0 and
--- negatives are NO cap (the + ORDER box has always refused them). One
--- definition, three readers: Add, Edit and the AH panel's CAP WATCH -- so a
--- save can never carry a "cap" the box would refuse and the watch would list.
function O.Cap(maxUnit)
    local cap = tonumber(maxUnit)
    if not cap or cap <= 0 then return nil end
    return math.floor(cap)
end

--- Add (or replace) an order: "toon wants qty of itemID, at <= maxUnit each".
--- Refuses a guess: a non-numeric toon/item or a qty <= 0 writes nothing and
--- says why. Restores a cancelled row (the order was asked for again).
function O.Add(toon, itemID, qty, maxUnit, note)
    local id = tonumber(itemID)
    local n = math.floor(tonumber(qty) or 0)
    if type(toon) ~= "string" or toon == "" then return false, "no toon" end
    if not id then return false, "no item" end
    if n <= 0 then return false, "no quantity" end
    local cap = O.Cap(maxUnit)
    local book, key = ToonStore(toon, true)
    if not book then return false, "no save" end
    local ik = ItemKey(id)
    local row = book[ik]
    if type(row) ~= "table" then row = { at = Epoch() }; book[ik] = row end
    row.toon = tostring(toon)
    row.order = n
    row.maxUnit = cap
    row.note = (type(note) == "string" and note ~= "") and note or nil
    row.name = O.Name(id)
    row.at = Epoch()
    row.cancelled = nil
    -- QM-082: re-ordering an item the recipe already governs is a MANUAL fix:
    -- it detaches, so the craft count can never quietly overwrite it.
    if type(row.source) == "string" and row.source:match("^recipe:%d+$") then
        row.detached = true
    end
    return true, key
end

--- Change an order's quantity / ceiling / note without touching `hold`.
function O.Edit(toon, itemID, qty, maxUnit, note)
    local row = O.Row(toon, itemID)
    if type(row) ~= "table" or not row.order then return false, "no order" end
    if qty ~= nil then
        local n = math.floor(tonumber(qty) or 0)
        if n <= 0 then return O.Cancel(toon, itemID) end
        row.order = n
        -- QM-082: the player changed a reagent by hand -> detached. The craft
        -- count re-derives the others and never touches this one again until
        -- the player presses re-apply. This is the worst bug the feature could
        -- have, so it is decided HERE, at the one write every edit funnels into.
        if type(row.source) == "string" and row.source:match("^recipe:%d+$") then
            row.detached = true
        end
    end
    if maxUnit ~= nil then
        row.maxUnit = O.Cap(maxUnit)
    end
    if note ~= nil then
        note = tostring(note):match("^%s*(.-)%s*$")
        row.note = note ~= "" and note or nil
    end
    return true
end

--- Cancel an order. The row STAYS (a decision is not garbage) and reads
--- `cancelled`; only the player can delete it.
---
--- QM-168: identity is the TOON KEY + the numeric itemID (`O.Row`), never the
--- display name -- a row whose item name never resolved ("item 1710", QM-169)
--- cancels exactly like a named one. And every press answers in ONE chat line,
--- whichever of the three shapes it lands on:
---   an order      -> cancelled, `orders: cancelled <name> x<n> for <toon>`
---   a KEEP floor  -> refused; a floor is not an order, and the X must not
---                    pretend it cleared one (`row.hold` is the tell)
---   nothing there -> refused; the save has no order on that item
function O.Cancel(toon, itemID)
    local row = O.Row(toon, itemID)
    local label = (type(row) == "table" and row.name) or O.Name(itemID)
    if type(row) ~= "table" then
        -- QM-150: a press that changes nothing says why (a cancelled order can
        -- already be gone; silence reads as a dead button).
        ns.Print(("orders: no order to cancel for %s - the save has nothing on that row (reopen the page)")
            :format(tostring(label)))
        return false, "no order"
    end
    if not row.order then
        -- QM-168: a KEEP floor row is DRAWN on this page (the QM-150/169 page
        -- draws every saved row with a hold), but it is not an order: X cannot
        -- clear it and must say so instead of sending the player to reopen a
        -- page that will look identical. Where the number lives is the STOCK
        -- page's per-toon floor, not this tab.
        local floor = math.floor(tonumber(row.hold) or 0)
        if floor > 0 then
            ns.Print(("orders: %s is a keep floor (%d), not an order - nothing to cancel here")
                :format(tostring(label), floor))
        else
            ns.Print(("orders: %s has no order on it - nothing to cancel"):format(tostring(label)))
        end
        return false, "no order"
    end
    row.cancelled = true
    row.cancelledAt = Epoch()
    ns.Print(("orders: cancelled %s x%d for %s"):format(tostring(label),
        math.floor(tonumber(row.order) or 0), tostring(row.toon or toon)))
    return true
end

--- QM-177: write ONE toon's KEEP floor (`hold`) for one item -- the
--- per-character rule the stock page edits. It is the same row `O.Hold` reads,
--- so nothing new is modelled: `stock[toonKey][itemKey].hold`. `count` <= 0 (or
--- nil) CLEARS the per-toon rule, which puts the toon back on the account row
--- ("*", read by O.Hold). QM-199: the account-wide "Everyone needs" floor this
--- used to fall back to is retired, so the book is the whole answer.
--- The row is kept when it still carries an order or a recipe link -- a floor is
--- one field, not the row's owner. Refuses a non-toon or a non-item write.
function O.SetHold(toon, itemID, count)
    if type(toon) ~= "string" or toon == "" then return false, "no toon" end
    local id = tonumber(itemID)
    local ik = ItemKey(id)
    if not id or not ik then return false, "no item" end
    local book, key = ToonStore(toon, true)
    if not book then return false, "no save" end
    -- The account row is the shared default, never an edit target from here: a
    -- per-toon write must not land on "*" and change every character's floor.
    if key == "*" then return false, "the account row is not a per-toon floor" end
    local n = math.floor(tonumber(count) or 0)
    local row = book[ik]
    if n <= 0 then
        if type(row) == "table" then
            row.hold = nil
            if not (row.order or row.source or row.detached or row.recipe) then
                book[ik] = nil
            end
        end
        return true, key
    end
    if type(row) ~= "table" then row = { at = Epoch() }; book[ik] = row end
    row.toon = tostring(toon)
    row.hold = n
    row.name = O.Name(id)
    row.at = Epoch()
    return true, key
end

-- ------------------------------------------------------------------ the actions

--- BUY: STAGING ONLY. Open the auction house is the player's window; this says
--- what to buy in one chat line (stacks counted) and, best effort, asks
--- Auctionator to show its shopping page. It never purchases -- there is no
--- BuyItem in this file and orders.lua's guardrail greps for one.
function O.Buy(row)
    if not O.On() then
        ns.Print("orders: orders are off - nothing staged")
        return false, "orders off"
    end
    if type(row) ~= "table" then
        ns.Print("orders: no row to stage - reopen the page")
        return false, "no row"
    end
    local units = row.buy
    if not units or units <= 0 then
        ns.Print(("orders: nothing to buy for %s - nothing left to stage")
            :format(tostring(row.name or O.Name(row.itemID))))
        return false, "nothing to buy"
    end
    local plan = O.Stacks(row.itemID, units)
    local line = ("buy %d x %s (%s)"):format(units, row.name or O.Name(row.itemID),
        plan.count == 1 and (tostring(plan.plan[1]) .. " in one stack")
        or ((plan.text) .. " = " .. tostring(plan.count) .. " stacks"))
    -- best effort, no failure: Auctionator's shopping tab has no public command,
    -- so this is a pcall at the window frame and nothing else.
    local served = false
    local auc = rawget(_G, "Auctionator")
    if type(auc) == "table" then
        local ok = pcall(function()
            local shopping = rawget(_G, "AuctionatorShoppingFrame")
            if type(shopping) == "table" and type(shopping.Show) == "function" then
                shopping:Show()
                served = true
            end
        end)
        served = ok and served
    end
    S.buys = S.buys + 1
    S.lastBuy = { itemID = row.itemID, units = units, at = Epoch(), line = line, auc = served }
    -- QM-150: the line NAMES the path taken. The tab either opened or it did
    -- not, and the second case is the player's own next step, not silence.
    local tail = served and " - Auctionator shopping tab opened"
        or " - open the auction house and buy the stacks yourself"
    ns.Print("Facteur: " .. line .. tail)
    return true, line
end

--- FILL: mail everything that is ready, one click per order, through the
--- existing click-driven mail path (ns.Mail:Fill). Units that leave the bags
--- become a credit in ns.Credits (QM-066's book, items side) and the source's
--- reading is decremented, so `have` never counts them twice.
---
--- QM-150: `only` is an OPTIONAL row -- the row SEND button passes ITS row (the
--- model row the table drew). Without it the page-wide behaviour is unchanged
--- (the header's ORDERS \194\183 FILL). Every skip and every refusal prints ONE
--- chat line naming its gate: the aggregate `orders: mailed ...` line stays for
--- what was sent, and /fac debug's `lastFill` book is untouched.
function O.Fill(now, only)
    if not O.On() then
        ns.Print("orders: orders are off - nothing mailed")
        return false, "orders off"
    end
    now = tonumber(now) or Epoch()
    local sent, skipped, refused = {}, {}, {}
    local said = 0                 -- per-gate chat lines already printed
    local function say(msg)
        said = said + 1
        ns.Print(msg)
    end
    --- One refusal line: the gate's OWN words (Mail.CanFill's reason, the state
    --- text, the skip's sentence) -- never a second vocabulary for a gate that
    --- already has one (QM-053's rule, the same shape as Judge.RefusalText).
    local function gate(row, why)
        say(("orders: %s not mailed - %s"):format(tostring(row.name), tostring(why)))
    end
    -- The filter is the Deficits one, so a row SEND resolves through the same
    -- book the table drew from: `toon` + `itemID` names one order. A press that
    -- cannot NAME its order must never fall back to the page-wide walk -- that is
    -- the defect shape (one row's button mailing the whole queue) wearing a
    -- different hat.
    local filter = { state = "ready" }
    if only ~= nil then
        if type(only) ~= "table" or only.toon == nil or only.itemID == nil then
            say("orders: that row is stale - reopen the page")
            return 0, sent
        end
        filter.toon, filter.itemID = only.toon, only.itemID
    end
    local list = O.Deficits(now, filter)
    for _, row in ipairs(list) do
        if row.sameSource then
            skipped[#skipped + 1] = { row = row, why = "this toon is the bank alt" }
            gate(row, "this toon is the bank alt")
        elseif not row.held then
            -- QM-150: ONE sentence for this gate. The row's own state text is
            -- `no readings yet` (O.Row_), and a second spelling here would make
            -- the same fact read two ways depending on which branch answered.
            skipped[#skipped + 1] = { row = row, why = "no readings yet" }
            gate(row, "no readings yet")
        elseif row.held <= 0 then
            skipped[#skipped + 1] = { row = row, why = "nothing held" }
            gate(row, "nothing held - the bags are empty")
        else
            local qty = math.min(row.held, row.buy)
            local mail = ns.Mail
            -- the shortfall is written in the BODY: a partial order never reads
            -- as a complete one, and the crafter knows what is still to come.
            local short = math.max(0, row.requested - (row.intransit + qty))
            local body = ("Facteur order\nsent %d of %d%s"):format(
                row.intransit + qty, row.requested,
                short > 0 and (" - %d still on the shopping list"):format(short) or " (complete)")
            local delivery = {
                to = row.toon,
                subject = ("ORDER: %s x%d"):format(row.name, row.requested),
                body = body,
                items = { { itemID = row.itemID, link = Item(row.itemID).link, count = qty } },
            }
            local ok, why = true, nil
            if type(mail) ~= "table" or type(mail.Fill) ~= "function" then
                ok, why = false, "mail module missing"
            else
                -- QM-150: Fill answers (true) when the page was filled or
                -- (false, why) when it refused, and a throw is a refusal too.
                -- Read all THREE returns: Try's two-value form turned the
                -- refusal's `false` into nil, so no gate ever reached the chat
                -- or `lastFill`.
                local ran, filled, reason = pcall(Member(mail, "Fill"), mail, delivery)
                if not ran then Note("Mail.Fill", filled) end
                ok = ran and filled == true
                why = ran and (reason or "the mail page did not confirm the fill") or filled
            end
            if not ok then
                refused[#refused + 1] = { row = row, why = why }
                gate(row, why)          -- QM-150: the refusal, in the gate's words
            else
                local credits = ns.Credits
                Try("Credits.CreditItems", Member(credits, "CreditItems"),
                    row.toon, row.itemID, qty, "order", now,
                    row.destBags, row.name)
                -- the units left the source's bags: move the reading, do not add
                local db = Db()
                local key = O.Key(row.source)
                local ik = ItemKey(row.itemID)
                if db and key and ik and type(db.counts) == "table"
                    and type(db.counts[key]) == "table" and db.counts[key][ik] then
                    local entry = db.counts[key][ik]
                    entry.count = math.max(0, math.floor(tonumber(entry.count) or 0) - qty)
                    entry.at = now
                end
                sent[#sent + 1] = { row = row, qty = qty }
                S.fills = S.fills + 1
            end
        end
    end
    -- QM-150: a SEND on a row that is NOT ready still answers. The row is on
    -- the table, so name the state it is in (cancelled / sent 3 of 5 /
    -- no readings yet / filled) instead of "nothing ready to mail".
    if filter.itemID ~= nil and #list == 0 then
        local all = O.Deficits(now, { state = "all", toon = filter.toon, itemID = filter.itemID })
        local row = all[1]
        if row then
            gate(row, row.stateText or row.state)
        else
            say("orders: no order matches that row - reopen the page")
        end
    end
    S.lastFill = { at = now, sent = sent, skipped = skipped, refused = refused }
    if #sent > 0 then
        local parts = {}
        for _, s in ipairs(sent) do
            parts[#parts + 1] = ("%d x %s -> %s"):format(s.qty, s.row.name, s.row.toon)
        end
        ns.Print("orders: mailed " .. table.concat(parts, ", "))
    elseif said == 0 then
        -- only when nothing else was said: "nothing ready" over a refusal line
        -- is the lie this card exists to end.
        ns.Print("orders: nothing ready to mail")
    end
    return #sent, sent
end

--- ORDER: <name> x<n> -- what SEND TO CRAFTER writes in the subject, read back
--- on the other character's client off the inbox (MAIL_INBOX_UPDATE), so nobody
--- has to remember why the mats arrived.
function O.ParseSubject(subject)
    if type(subject) ~= "string" then return nil end
    local name, n = subject:match("^ORDER:%s*(.-)%s*[xX\195\151]%s*(%d+)%s*$")
    if not name or name == "" then return nil end
    return { name = name, count = tonumber(n) }
end

--- Incoming orders: every inbox mail whose subject parses as ORDER:. Read-only
--- (GetInboxHeaderInfo), one entry per mail: { index, from, subject, name, count }.
function O.Incoming()
    local out = {}
    if not O.On() then return out end
    local n = tonumber(ns.Call("GetInboxNumItems")) or 0
    for i = 1, math.min(n, 50) do
        local subject, _, sender = ns.Call("GetInboxHeaderInfo", i)
        local parsed = O.ParseSubject(subject)
        if parsed then
            out[#out + 1] = { index = i, from = sender, subject = subject,
                name = parsed.name, count = parsed.count }
        end
    end
    return out
end

-- -------------------------------------------------- QM-082: recipe orders
-- A recipe order is a GROUP of the plain stock rows above, one per required
-- reagent, plus four additive keys on each row:
--
--   source            "recipe:<recipeID>" -- which group the row belongs to
--   crafts            the craft count that multiplied every reagent
--   detached          true once the player edited THIS reagent by hand
--   appliedSignature  "<sorted ids:qty>" the group was derived from
--   recipeName / orText / itemsTarget   what the group header and the
--                                       alternatives line need to keep saying
--                                       after the schematic stops answering
--
-- The multiplier is applied per required slot (quantityRequired * crafts), the
-- yield comes from the schematic (never assumed to be 1), and `crafts = 0` is
-- refused here as well as in the UI: a zero-craft order is a cancelled order.
-- Reading a group NEVER writes: a schematic that changed is flagged, and the
-- player decides. The client side lives in Logic/Recipes.lua.

--- "recipe:12345" for a recipe id, or nil.
local function RecipeSource(recipeID)
    local id = tonumber(recipeID)
    if not id then return nil end
    return "recipe:" .. tostring(math.floor(id))
end

--- The saved rows of one recipe group, sorted by item id: the group's crafts
--- count and applied signature are read off a deterministic first row.
local function RecipeRows(toon, recipeID)
    local source = RecipeSource(recipeID)
    local key = O.Key(toon)
    local list = {}
    if not source or not key then return list, source end
    for _, r in ipairs(O.Rows()) do
        if r.toonKey == key and r.row.source == source then
            list[#list + 1] = r
        end
    end
    table.sort(list, function(a, b) return a.itemID < b.itemID end)
    return list, source
end

--- Write one recipe's derived reagent set. `opts.keepDetached` leaves a reagent
--- the player fixed by hand alone (the craft count re-derives the others);
--- `opts.items` records that the player entered a target QUANTITY of the
--- crafted item, so the header can say "2 crafts for 4 items".
--  Returns written, seen (itemKey -> true), source.
local function WriteRecipe(book, toon, sch, crafts, opts)
    opts = type(opts) == "table" and opts or {}
    local source = RecipeSource(sch.recipeID)
    local applied = opts.appliedSignature or sch.signature
    local at = Epoch()
    local seen, written = {}, 0
    for _, d in ipairs(ns.Recipes.Derive(sch, crafts)) do
        local ik = ItemKey(d.itemID)
        if ik then
            seen[ik] = true
            local row = book[ik]
            if type(row) ~= "table" then row = {}; book[ik] = row end
            row.toon = tostring(toon)
            row.name = row.name or O.Name(d.itemID)
            row.source = source
            row.crafts = crafts
            row.recipeName = sch.name
            row.appliedSignature = applied
            row.orText = d.orText
            row.itemsTarget = (opts.items and opts.items > 0) and math.floor(opts.items) or nil
            row.at = at
            row.cancelled = nil
            -- the multiplier NEVER overwrites a reagent the player edited
            if not (opts.keepDetached and row.detached) then
                row.detached = nil
                row.order = math.floor(d.qty)
            end
            written = written + 1
        end
    end
    return written, seen, source
end

--- A saved row this group no longer derives (the recipe dropped a reagent): it
--- is not dropped either -- it stays, as a manual row, and reads as detached.
local function OrphanPass(rows, seen)
    local n = 0
    for _, r in ipairs(rows) do
        local ik = ItemKey(r.itemID)
        if ik and not seen[ik] and not r.row.detached then
            r.row.detached = true
            n = n + 1
        end
    end
    return n
end

--- Every recipe id that already has an order (the ids whose schematic the next
--- client read must resolve, tracked or not).
function O.RecipeIDs()
    local out, seen = {}, {}
    for _, r in ipairs(O.Rows()) do
        local id = type(r.row.source) == "string" and tonumber(r.row.source:match("^recipe:(%d+)$"))
        if id and not seen[id] then
            seen[id] = true
            out[#out + 1] = math.floor(id)
        end
    end
    table.sort(out)
    return out
end

--- Add (or take over) a recipe order: `crafts` of it -> every required reagent
--- gets quantityRequired * crafts. `opts.items` is the target quantity of the
--- CRAFTED item the player typed instead of a craft count.
function O.AddRecipe(toon, recipeID, crafts, opts)
    if not O.On() then return false, "orders off" end
    if type(toon) ~= "string" or toon == "" then return false, "no toon" end
    local n = math.floor(tonumber(crafts) or 0)
    if n <= 0 then return false, "a zero-craft order is a cancelled order" end
    local recipes = ns.Recipes
    if type(recipes) ~= "table" or type(recipes.Schematic) ~= "function" then
        return false, "recipes module missing"
    end
    local sch, why = recipes.Schematic(recipeID, true)
    if not sch then
        return false, "recipe unresolved" .. (why and (": " .. tostring(why)) or "")
    end
    local before = RecipeRows(toon, recipeID)
    local book = ToonStore(toon, true)
    if not book then return false, "no save" end
    local written, seen = WriteRecipe(book, toon, sch, n,
        { items = opts and tonumber(opts.items) or nil })
    if written == 0 then return false, "no required reagents" end
    OrphanPass(before, seen)
    return true, RecipeSource(sch.recipeID)
end

--- "N of the crafted item" -> crafts = ceil(N / yield), then AddRecipe. The
--- yield is the schematic's low end, so the player is never short.
function O.AddRecipeItems(toon, recipeID, items)
    if not O.On() then return false, "orders off" end
    local n = math.floor(tonumber(items) or 0)
    if n <= 0 then return false, "a zero-item order is a cancelled order" end
    local recipes = ns.Recipes
    if type(recipes) ~= "table" or type(recipes.CraftsFor) ~= "function" then
        return false, "recipes module missing"
    end
    local sch, why = recipes.Schematic(recipeID, true)
    if not sch then
        return false, "recipe unresolved" .. (why and (": " .. tostring(why)) or "")
    end
    local crafts = recipes.CraftsFor(sch, n)
    if not crafts or crafts <= 0 then return false, "yield unreadable" end
    return O.AddRecipe(toon, recipeID, crafts, { items = n })
end

--- Change the craft count: every NON-DETACHED reagent is re-derived from the
--- schematic. That is the whole point of the multiplier, and a detached row is
--- the one thing it may not touch.
function O.Crafts(toon, recipeID, crafts)
    if not O.On() then return false, "orders off" end
    local n = math.floor(tonumber(crafts) or 0)
    if n <= 0 then return false, "a zero-craft order is a cancelled order" end
    local rows = RecipeRows(toon, recipeID)
    if #rows == 0 then return false, "no order" end
    local recipes = ns.Recipes
    if type(recipes) ~= "table" or type(recipes.Schematic) ~= "function" then
        return false, "recipes module missing"
    end
    local sch = recipes.Schematic(recipeID)
    if not sch then return false, "recipe unresolved" end
    local book = ToonStore(toon, true)
    if not book then return false, "no save" end
    local written, seen = WriteRecipe(book, toon, sch, n, { keepDetached = true })
    OrphanPass(rows, seen)
    return true, n
end

--- Re-apply: re-derive the WHOLE group from the schematic now (a `recipe
--- changed` flag or a detached reagent is the player answering), clear the
--- detached marks, and keep the group's craft count.
function O.Reapply(toon, recipeID)
    if not O.On() then return false, "orders off" end
    local rows = RecipeRows(toon, recipeID)
    if #rows == 0 then return false, "no order" end
    local recipes = ns.Recipes
    if type(recipes) ~= "table" or type(recipes.Schematic) ~= "function" then
        return false, "recipes module missing"
    end
    -- the player is acting on `recipe changed`: ask the client again, not the cache
    local sch = recipes.Schematic(recipeID, true)
    if not sch then return false, "recipe unresolved" end
    local crafts = math.floor(tonumber(rows[1].row.crafts) or 0)
    if crafts <= 0 then crafts = 1 end
    local book = ToonStore(toon, true)
    if not book then return false, "no save" end
    local written, seen = WriteRecipe(book, toon, sch, crafts, {})
    OrphanPass(rows, seen)
    return true, written
end

--- Cancel the whole group (the spec's "the entire group can be cancelled
--- together"). The rows stay: a decision is not garbage.
---
--- QM-180: a press on a group that is ALREADY decided cancels nothing and says
--- so (`false, "no open order"`) instead of re-stamping the same rows and
--- printing a fake "cancelled 3" every time. The band it was pressed on leaves
--- the page with the rows (O.Page draws no band for a group with no live row).
function O.CancelGroup(toon, recipeID)
    if not O.On() then return false, "orders off" end
    local rows = RecipeRows(toon, recipeID)
    if #rows == 0 then return false, "no order" end
    local at = Epoch()
    local n = 0
    for _, r in ipairs(rows) do
        if not r.row.cancelled then
            r.row.cancelled = true
            r.row.cancelledAt = at
            n = n + 1
        end
    end
    if n == 0 then return false, "no open order" end
    return true, n
end

--- One group, fully computed. Reads the schematic (cached) but never writes.
local function FinishGroup(g)
    local recipes = ns.Recipes
    local sch, why
    if type(recipes) == "table" and type(recipes.Schematic) == "function" then
        sch, why = recipes.Schematic(g.recipeID)
    end
    local first = (g.rows[1] and g.rows[1].row) or {}
    g.crafts = math.floor(tonumber(first.crafts) or 0)
    g.itemsTarget = tonumber(first.itemsTarget)
    g.name = (sch and sch.name) or first.recipeName or ("recipe " .. tostring(g.recipeID))
    g.total = #g.rows
    g.detached = 0
    for _, r in ipairs(g.rows) do
        if r.row.detached then g.detached = g.detached + 1 end
    end
    g.yieldMin = sch and sch.yieldMin or nil
    g.yieldMax = sch and sch.yieldMax or nil
    g.yieldText = nil
    if g.yieldMax then
        g.yieldText = (g.yieldMin and g.yieldMin ~= g.yieldMax)
            and ("yields %d-%d per craft"):format(g.yieldMin, g.yieldMax)
            or ("yields %d per craft"):format(g.yieldMax)
    end
    g.signature = sch and sch.signature or nil
    g.appliedSignature = first.appliedSignature
    -- NOT `cond and recipes.Tracked(id) or nil`: false is a real answer here
    -- ("the client says this recipe is not tracked") and the and/or idiom
    -- would throw it away.
    local tracked
    if type(recipes) == "table" and type(recipes.Tracked) == "function" then
        tracked = recipes.Tracked(g.recipeID)
    end
    g.tracked = tracked
    -- state precedence: an unreadable schematic outranks a change (there is
    -- nothing to compare), then a change, then an untracked recipe.
    if not sch then
        g.state, g.stateText = "unresolved", "recipe unresolved"
    elseif g.appliedSignature and g.signature ~= g.appliedSignature then
        g.state, g.stateText = "changed", "recipe changed"
    elseif tracked == false then
        g.state, g.stateText = "untracked", "no longer tracked"
    else
        g.state, g.stateText = "ok", "ok"
    end
    g.unresolvedWhy = (not sch) and why or nil
    -- the header the player reads: `Name · 4 crafts · 2 reagents`
    local parts = { g.name }
    if g.itemsTarget and g.itemsTarget > 0 then
        parts[#parts + 1] = ("%d crafts for %d items"):format(g.crafts, g.itemsTarget)
    else
        parts[#parts + 1] = ("%d crafts"):format(g.crafts)
    end
    parts[#parts + 1] = ("%d reagent%s"):format(g.total, g.total == 1 and "" or "s")
    if g.detached > 0 then
        parts[#parts + 1] = ("%d of %d reagent%s detached"):format(
            g.detached, g.total, g.total == 1 and "" or "s")
    end
    if g.state ~= "ok" then parts[#parts + 1] = g.stateText end
    g.header = table.concat(parts, " \194\183 ")
    -- the rows as the page draws them, and the slots it greys out
    local byID = {}
    for _, d in ipairs(sch and recipes.Derive(sch, g.crafts) or {}) do byID[d.itemID] = d end
    g.rowsView = {}
    for _, r in ipairs(g.rows) do
        local d = byID[r.itemID]
        g.rowsView[#g.rowsView + 1] = {
            itemID = r.itemID, itemKey = r.itemKey,
            name = r.row.name or O.Name(r.itemID),
            order = math.floor(tonumber(r.row.order) or 0),
            derived = d and d.qty or nil,
            detached = r.row.detached == true,
            inRecipe = d ~= nil,
            orText = (d and d.orText) or r.row.orText,
        }
    end
    g.optionalView = {}
    for _, slot in ipairs(sch and sch.optional or {}) do
        g.optionalView[#g.optionalView + 1] = {
            itemID = slot.itemID,
            name = slot.itemID and O.Name(slot.itemID) or "currency",
            qty = slot.qty, why = slot.why or "optional", orText = slot.orText,
        }
    end
    return g
end

--- Every recipe group in the save, computed. Reads the schematic; never writes.
function O.RecipeGroups(filter)
    local out = {}
    if not O.On() then return out end
    filter = type(filter) == "table" and filter or {}
    local wantToon = filter.toon and O.Key(filter.toon) or nil
    local groups, order = {}, {}
    for _, r in ipairs(O.Rows()) do
        local id = type(r.row.source) == "string" and tonumber(r.row.source:match("^recipe:(%d+)$"))
        -- QM-180: a CANCELLED row is a decision, not a member of a live group
        -- (QM-147): a group whose rows are all cancelled stops existing here, so
        -- its band stops being drawn and its tracked recipe offers + ORDER again
        -- (O.TrackedRecipes' hasGroup). The saved rows stay untouched.
        if id and not r.row.cancelled and (not wantToon or r.toonKey == wantToon) then
            local gk = r.toonKey .. "|" .. tostring(math.floor(id))
            local g = groups[gk]
            if not g then
                g = { source = r.row.source, recipeID = math.floor(id),
                      toonKey = r.toonKey, toon = r.row.toon or r.toon, rows = {} }
                groups[gk] = g
                order[#order + 1] = g
            end
            g.rows[#g.rows + 1] = r
        end
    end
    for _, g in ipairs(order) do
        table.sort(g.rows, function(a, b) return a.itemID < b.itemID end)
        out[#out + 1] = FinishGroup(g)
    end
    table.sort(out, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.toonKey < b.toonKey
    end)
    return out
end

--- The tracked recipes the client answers, joined with the groups that exist.
--- `hasGroup` false = tracking is the intent and ordering is still missing, so
--- the page offers `+ ORDER` and a crafts box. NOTHING is auto-created here:
--- the player sets the count (acceptance 9's sibling rule).
function O.TrackedRecipes()
    local out = {}
    if not O.On() then return out end
    local recipes = ns.Recipes
    if type(recipes) ~= "table" or type(recipes.Ids) ~= "function" then return out end
    if type(recipes.Read) == "function" then
        local ok = pcall(recipes.Read, O.RecipeIDs())
        if not ok then return out end
    end
    local groups = {}
    for _, g in ipairs(O.RecipeGroups()) do groups[g.recipeID] = g end
    for _, id in ipairs(recipes.Ids()) do
        local sch = recipes.Schematic(id)
        out[#out + 1] = {
            recipeID = id,
            name = (sch and sch.name) or ("recipe " .. tostring(id)),
            yieldMin = sch and sch.yieldMin or nil,
            yieldMax = sch and sch.yieldMax or nil,
            readable = sch ~= nil,
            group = groups[id],
            hasGroup = groups[id] ~= nil,
        }
    end
    return out
end

--- The page, in drawing order: each recipe group's header immediately above its
--- reagent rows, then every manual order. `rows` is the flat list the row pool
--- indexes into, so a pooled button still knows which order it acts on.
function O.Page(now, filter)
    local page = { entries = {}, rows = {}, total = nil }
    if not O.On() then
        page.total = O.Total(page.rows)
        return page
    end
    local rows = O.Deficits(now, filter)
    page.rows = rows
    local index, used = {}, {}
    for i, r in ipairs(rows) do index[r] = i end
    for _, g in ipairs(O.RecipeGroups(filter)) do
        -- QM-180: a band is drawn only over rows the page actually draws. A
        -- group with no live row left is a DECIDED order: drawing its header
        -- would leave an X with nothing under it -- "the X clears nothing" the
        -- player reported, pressed again and again.
        local mine = {}
        for _, r in ipairs(rows) do
            if r.toonKey == g.toonKey and r.recipe == g.source then mine[#mine + 1] = r end
        end
        if #mine > 0 then
            page.entries[#page.entries + 1] = { kind = "group", group = g, index = 0 }
            for _, r in ipairs(mine) do
                page.entries[#page.entries + 1] = { kind = "row", row = r, index = index[r] }
                used[r] = true
            end
        end
    end
    for _, r in ipairs(rows) do
        if not used[r] then
            page.entries[#page.entries + 1] = { kind = "row", row = r, index = index[r] }
        end
    end
    page.total = O.Total(rows)
    return page
end

--- Pick one of a slot's alternatives (rule 2): the reagent the player chose
--- joins the group as a DETACHED row (a choice, not a derivation) and the
--- reagent that stood in for the slot stops being ordered -- cancelled, kept,
--- never deleted. A re-apply puts the schematic's own reagent back (that is
--- what "re-derive the lot" means) and leaves the choice visible as detached,
--- so neither side of the swap can disappear silently.
function O.Pick(toon, recipeID, itemID)
    if not O.On() then return false, "orders off" end
    local id = tonumber(itemID)
    local rows = RecipeRows(toon, recipeID)
    if not id or #rows == 0 then return false, "no order" end
    local recipes = ns.Recipes
    local sch
    if type(recipes) == "table" and type(recipes.Schematic) == "function" then
        sch = recipes.Schematic(recipeID)
    end
    if not sch then return false, "recipe unresolved" end
    local slot
    for _, s in ipairs(sch.required) do
        if s.itemID == id then slot = s break end
        for _, alt in ipairs(s.alts or {}) do
            if alt.itemID == id then slot = s break end
        end
        if slot then break end
    end
    if not slot then return false, "not a reagent of this recipe" end
    local crafts = math.floor(tonumber(rows[1].row.crafts) or 0)
    if crafts <= 0 then crafts = 1 end
    local book = ToonStore(toon, true)
    local ik = ItemKey(id)
    if not book or not ik then return false, "no save" end
    local at = Epoch()
    local row = book[ik]
    if type(row) ~= "table" then row = {}; book[ik] = row end
    row.toon = tostring(toon)
    row.name = row.name or O.Name(id)
    row.source = RecipeSource(recipeID)
    row.crafts = crafts
    row.recipeName = sch.name
    row.appliedSignature = sch.signature
    row.order = math.floor((slot.qty or 0) * crafts)
    row.detached = true
    row.itemsTarget = nil
    row.orText = slot.orText
    row.at = at
    row.cancelled = nil
    for _, r in ipairs(rows) do
        if r.itemID == slot.itemID and slot.itemID ~= id then
            r.row.cancelled = true
            r.row.cancelledAt = at
        end
    end
    return true, row.order
end

-- ------------------------------------------------------------------- /fac debug

--- One line: `orders: off` while the flag is off (a "where is the tab" report is
--- answered by the paste), otherwise the open count and the bill.
function O.Line(now)
    if not O.On() then return "orders: off" end
    local rows = O.Deficits(now)
    local total = O.Total(rows)
    local says = ("orders: on, %d open, %d units, est. %s"):format(
        total.open, total.units, Money(total.cost))
    if total.unpriced > 0 or total.overCap > 0 then
        says = says .. (" (unpriced %d, over cap %d)"):format(total.unpriced, total.overCap)
    end
    if S.lastFill and #S.lastFill.sent > 0 then
        says = says .. (", mailed %d"):format(#S.lastFill.sent)
    end
    -- QM-085: a pcall'd dependency that failed is NAMED here, once, so a tab
    -- that lost its in-transit numbers says so instead of drawing a clean zero.
    if #S.degradedOrder > 0 then
        local parts = {}
        for i = 1, math.min(#S.degradedOrder, 3) do
            local kind = S.degradedOrder[i]
            local rec = S.degraded[kind] or {}
            parts[#parts + 1] = ("%s: %s"):format(tostring(kind), tostring(rec.err or "?"))
        end
        says = says .. (", degraded - %s%s"):format(table.concat(parts, "; "),
            #S.degradedOrder > 3 and (", +%d more"):format(#S.degradedOrder - 3) or "")
    end
    -- QM-148: the `suggested=N low=N skipped=N` suffix is GONE with the block it
    -- counted (the AH panel owns that flow now). A retired surface gets no
    -- counter -- a number nothing draws is a lie waiting for a reader.
    return says
end

--- Read-only session counters (the suite and /fac debug read them).
function O.Info()
    return {
        on = O.On(), migrates = S.migrates, observes = S.observes,
        fills = S.fills, buys = S.buys, lastFill = S.lastFill, lastBuy = S.lastBuy,
        stockVersion = Db() and Db().stockVersion or nil,
        degraded = S.degraded,
    }
end

-- ------------------------------------------------------- the Auctionator list
-- QM-081: every order change refreshes the one Auctionator shopping list this
-- addon owns (`Facteur orders`, Logic/Auctionator.lua). This block is that
-- hook's ONE place: Add/Edit/Cancel/Fill/Observe are wrapped here instead of
-- carrying a line each, so a later card editing one of those bodies cannot drop
-- the wiring (and QM-082 is in Add/Edit right now). `Observe` belongs in the
-- list because a bag reading is what flips an order to `filled`: that is an
-- order change the player never clicked. The wrapper keeps the original
-- returns; the flag guard lives inside the module, so with
-- ns.db.flags.orders off nothing runs and nothing is written.
do
    local function SyncList()
        local shop = ns.ShopList
        if type(shop) ~= "table" or type(shop.Sync) ~= "function" then return end
        pcall(shop.Sync)
    end
    for _, name in ipairs({ "Add", "Edit", "Cancel", "Fill", "Observe" }) do
        local original = O[name]
        if type(original) == "function" then
            O[name] = function(...)
                local a, b, c = original(...)
                SyncList()
                return a, b, c
            end
        end
    end
end

ns.Orders = O
