-- Logic/Why.lua -- QM-240: `/fac why <item>`, the "why did it do that?" answer.
--
-- One sentence, in the player's language, naming the gate that decided an item
-- and quoting the numbers that gate used. The reasons already exist in the
-- dense /fac debug dump; this is the reader that says which one applies and
-- prints it as it stands.
--
-- The rule this file is built on: NEVER a second vocabulary. Every clause is a
-- string another part of the addon already produces --
--   * the price gates  -> Judge.RefusalText, fed the record Judge stored during
--                         the pass (why/net/vendor/quote), so the number quoted
--                         is the one the gate compared, not a re-quote;
--   * a floor/demand   -> CapWord's own sentence, which rides the row's reason;
--   * an order         -> Orders' own cap and priceText (ShortCoin, "no price");
--   * anything else    -> the row's verdict reason, verbatim.
-- A reader that rephrases a gate is how two answers to one question get born.
--
-- READ-ONLY. It resolves through ns.ItemIndex.Resolve (the + ORDER box's own
-- door, never a second resolver), reads the last judged pass and the order
-- store, and writes nothing of its own -- not an override, not a cap, not a
-- scan. (Resolving a typed NAME may make the item index build itself, exactly
-- as the box does; that is the index's own cached bookkeeping -- ids and names
-- in ns.db.itemNames -- not a decision this reader made.)
--
--   /fac why Mageweave Bandage
--   > vendor · AH nets 26s 4c - under 2x vendor (52s 72c)
--     (Prices.Money pads nothing -- "%ds %dc" -- so the gate prints "26s 4c", and
--      Judge.RefusalText joins net and yardstick with " - "; the why line is that
--      string character for character, not a copy of it. Card pin 1 spelled it
--      "26s 04c, under": two spellings the gate has never printed. Moving the
--      READER to the pin's spelling is the rephrasing this file forbids; moving
--      the GATE (Money's padding, RefusalText's joiner) would change every row
--      and every price string in 50 suites -- the card's out-of-scope)
--   /fac why Enchanted Water
--   > mail to Brinwen · Brinwen has 5, floor 20 - send 15; the bank alt holds 120
--   /fac why Camp Tent
--   > auction · You set this -> bank alt (your own call, cap 12s: 6s 30c ea)

local _, ns = ...

local Why = {}
ns.Why = Why

--- The words rule 3 pins: an unknown number is never a zero.
Why.NO_PRICE = "no price"
Why.NO_READING = "no reading yet"
Why.USAGE = "/fac why <item link or name> - one sentence naming the gate that decided it"

local function Trim(text)
    return (tostring(text or ""):match("^%s*(.-)%s*$"))
end

--- The item's display name for the "not in the bags" answer: the last pass has
--- none, so ask the client the way every other reader does (C_Item first).
local function ItemName(id)
    local got = ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, id)
    if type(got) == "string" and got ~= "" then return got end
    return "item " .. tostring(id)
end

--- The toon's first word, the way Judge.ShortName spells a destination.
local function ShortName(name)
    local text = tostring(name or "")
    return text:match("^(%S+)") or text
end

local function MyName()
    if type(ns.PlayerName) == "function" then
        local ok, name = pcall(ns.PlayerName)
        if ok and type(name) == "string" and name ~= "" then return name end
    end
    return ""
end

--- Every judged row for one item id, from the LAST pass (Judge.last -- the
--- table /fac debug already reads; this never rescans and never touches a bag).
--- The row that ANSWERS is the one carrying a destination (a mail/auction row,
--- or the demand row's `parts`): when a stack is split, "mail to Brinwen" is the
--- decision worth naming, and a leftover `look`/`keep` sibling is not.
local function RowsFor(id)
    local judge = ns.Judge
    local last = type(judge) == "table" and judge.last or nil
    local rows = type(last) == "table" and last.rows or nil
    if type(rows) ~= "table" then return nil end
    local hits, first, answer = {}, nil, nil
    for _, row in ipairs(rows) do
        local e = type(row) == "table" and row.entry or nil
        if type(e) == "table" and tonumber(e.itemID) == id then
            hits[#hits + 1] = row
            first = first or row
            if not answer and (row.to ~= nil or type(row.parts) == "table") then answer = row end
        end
    end
    return hits, answer or first
end

--- How many units of `id` the toon playing holds in this pass's rows -- the
--- SENDER's count in a demand sentence ("the bank alt holds 120"). The pass
--- judges every filled slot, so the sum is the bags, read the way Judge reads
--- them (never a second inventory walk).
local function SenderHeld(hits)
    local units = 0
    for _, row in ipairs(type(hits) == "table" and hits or {}) do
        local e = type(row) == "table" and row.entry or nil
        local n = type(row) == "table" and tonumber(row.units) or nil
        units = units + (n or (type(e) == "table" and tonumber(e.count)) or 1)
    end
    return units
end

--- The open order that carries this item, read through the ORDERS page's own
--- reader (flag-gated exactly like the page: orders off -> no order clause).
local function OrderFor(id)
    local orders = ns.Orders
    if type(orders) ~= "table" then return nil end
    local deficits = type(orders.Deficits) == "function" and orders.Deficits or nil
    if not deficits then return nil end
    local ok, list = pcall(deficits, nil, { itemID = id })
    if not ok or type(list) ~= "table" then return nil end
    for _, row in ipairs(list) do
        if type(row) == "table" and tonumber(row.itemID) == id then return row end
    end
    return nil
end

--- The clause for an order's cap: Orders' own fields -- the cap in ShortCoin,
--- the market in the row's priceText ("11s ea", or "20s ea > 12s cap" when the
--- quote is over it, whose own word is `capNote` = "over cap"). No cap -> nil,
--- the clause is absent. No quote -> O's own "no price", never `0c`.
local function CapClause(order)
    local cap = tonumber(order.maxUnit)
    if not cap or cap <= 0 then return nil end
    local coin = type(ns.Orders.ShortCoin) == "function" and ns.Orders.ShortCoin or tostring
    local market = order.priceText
    if order.fit == "none" or type(market) ~= "string" or market == "" or market == "-" then
        return ("your own call, cap %s: %s"):format(coin(cap), Why.NO_PRICE)
    end
    if order.fit == "over" then
        -- priceText already names both numbers ("20s ea > 12s cap"); capNote is
        -- the order page's own word for the state.
        return ("your own call, %s: %s"):format(tostring(order.capNote or "over cap"), market)
    end
    return ("your own call, cap %s: %s"):format(coin(cap), market)
end

--- The floor/demand clause: the row's own sentence (CapWord, composed by the
--- bank-alt demand pass) with the SENDER's held count appended when it exists.
--- "Brinwen has 5, floor 20 - send 15; the bank alt holds 120" -- floor and
--- both held counts, none of them re-derived here.
local function MailClause(row, hits)
    local clause = type(row.reason) == "string" and row.reason or ""
    if type(row.parts) ~= "table" then return clause end
    local held = SenderHeld(hits)
    local me = MyName()
    local alts = ns.Alts
    local bank = type(alts) == "table" and type(alts.Bank) == "function" and alts:Bank() or nil
    local who = (type(bank) == "string" and bank ~= "" and ns.SameToon(bank, me))
        and "the bank alt" or ShortName(me)
    if who == "" then who = "this toon" end
    return ("%s; %s holds %d"):format(clause, who, held)
end

--- One sentence for one item: `verdict · clause`, or nil plus the sentence that
--- explains why there is no answer (the index's own, or "no reading yet").
--- `text` is exactly what the player typed after `/fac why`.
function Why.Explain(text)
    local typed = Trim(text)
    if typed == "" then return nil, Why.USAGE end
    local index = ns.ItemIndex
    if type(index) ~= "table" or type(index.Resolve) ~= "function" then
        return nil, "why: the item index is not loaded (Logic/ItemIndex.lua)"
    end
    local ok, id, noAnswer = pcall(index.Resolve, typed)
    if not ok then return nil, "why: could not read the item (" .. tostring(id) .. ")" end
    if not id then
        -- the index's own sentence, verbatim: an ambiguous or unknown name is
        -- never answered with a guess, and never re-worded here either.
        return nil, noAnswer
    end
    id = math.floor(tonumber(id) or 0)
    if id <= 0 then return nil, noAnswer or Why.USAGE end

    local hits, row = RowsFor(id)
    if not hits then
        return nil, ("%s: %s - open /fac or press Rescan"):format(ItemName(id), Why.NO_READING)
    end
    if not row then
        return nil, ("%s: %s - Facteur has no row for it (open /fac or press Rescan)")
            :format(ItemName(id), Why.NO_READING)
    end

    local kind = tostring(row.verdict or "look")
    local verdict = kind
    local clause = type(row.reason) == "string" and row.reason or ""
    -- A mail row names its own destination: "mail to Brinwen · ...".
    if kind == "mail" and type(row.to) == "string" and row.to ~= "" then
        verdict = "mail to " .. ShortName(row.to)
    end
    -- A vendor row was refused by a PRICE gate: quote that gate's sentence with
    -- the numbers the pass recorded, not the row's parenthetical re-read.
    if kind == "vendor" and type(ns.Judge.priceInfo) == "table"
        and type(ns.Judge.RefusalText) == "function" then
        local info = ns.Judge.priceInfo[id]
        if type(info) == "table" and type(info.why) == "string" then
            local okGate, gate = pcall(ns.Judge.RefusalText, info.why, info.net,
                info.vendor, info.quote)
            if okGate and type(gate) == "string" and gate ~= "" then clause = gate end
        end
    end
    if kind == "mail" then clause = MailClause(row, hits) end
    local order = OrderFor(id)
    local cap = order and CapClause(order) or nil
    if cap then clause = clause .. " (" .. cap .. ")" end
    if clause == "" then clause = "(no reason recorded)" end
    return ("%s · %s"):format(verdict, clause)
end

return Why
