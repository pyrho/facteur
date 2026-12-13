-- Logic/Credits.lua
-- QM-066: money you mailed to another of your OWN characters is credited to the
-- destination the moment the send is witnessed -- optimistically.
--
-- The player's rule (0.26.6):
--   "I still want money sent between toons to not look like a dip ... Facteur
--    will optimistically think that the money was received (even though
--    Syndicator data indicates otherwise)"
--
-- So the account total is the sum of the purses PLUS a per-character credit.
-- QM-067: the "purses" are Facteur's own ledger (Logic/Gold.lua, ns.db.purses)
-- -- the addon reads every purse itself now, so a credit is settled against a
-- reading Facteur took, never against a number another addon reported.
--
--   account total = sum(known purses) + sum(open credits)
--
-- A credit is ONE ACCUMULATOR PER TOON, not a list of transfers (the per-mail
-- ledger of QM-060 was the "overcomplicating" the player objected to). Its
-- shape in ns.db.credits is
--
--   [toonKey] = { to = "Amelia Bankerson", copper = 145000, at = <epoch>,
--                 base = <the purse that toon last read, or nil> }
--
-- `toonKey` is the first word of the name, lowercased: SameToon's rule, so
-- "Amelia" and "Amelia Bankerson" are one accumulator and two sends stack.
--
-- A credit lives until the first PURSE READ that can already contain the gold:
--   * the destination's record value moved away from what it was when the mail
--     left (`base`) -- whatever way it moved, the real number supersedes the
--     guess; or
--   * the destination is the character being played right now: that purse is a
--     live GetMoney() read, so it is the truth by definition.
-- It also expires 30 days after the mail would have died (returned mail), with
-- one chat line, so an optimistic number can never inflate the account forever.
--
-- Capture: MAIL_SEND_SUCCESS carries no payload on 16001 (wow_api_event_search,
-- flavor forever) and Blizzard_MailFrame/MailFrame.lua:144 calls
-- SendMailFrame_Reset() on it, which zeroes the money input frame. So the amount
-- cannot be read inside the handler -- it is stashed first: on
-- MAIL_SEND_INFO_UPDATE, on the Send button's own click (Arm), and the handler
-- tries the live field once more before falling back to the stash. The recipient
-- comes from SendMailNameEditBox, which survives the mailbox closing, so the
-- send page's own state is the witness.
--
-- QM-176: the events used to ride UI/GoldGraph.lua's boot frame; that file
-- retired with the GOLD tab, so THIS module owns its boot frame now. The
-- sent-item ledger (Mail:RecordSent) is part of the items/orders flow and must
-- keep its witness; only the money half of a credit retired.

local _, ns = ...

local C = {}

-- QM-085: the module registers itself FIRST, before anything else in this file
-- runs. A file-scope throw used to take `ns.Credits` down with it: every reader
-- (Logic/Orders.lua, UI/Orders.lua, Logic/Debug.lua) then degraded silently and
-- the suite reported `type=nil` three hundred lines later. A missing optional
-- dependency must cost a FEATURE, never the module -- the public functions below
-- guard their own dependencies (Coin, Book, ItemValid) -- so the table exists
-- from here on. The trailing `ns.Credits = C` stays as the release invariant the
-- suite greps for, and the harness now prints `LOAD error: <file>: <why>` and
-- fails the run when any file throws at load.
ns.Credits = C

--- Mail dies after 30 days (mailboxes expire): a credit untouched for this long
--- is dropped with one chat line, because the money either came back or was lost.
C.MAX_AGE = 30 * 86400
--- How long a stashed money amount is trusted. The stash is consumed by the
--- send that uses it, so this only bounds a forgotten mailbox left open.
C.STASH_TTL = 600

-- What this module did this session, read-only for /fac debug. Never a number
-- that decides anything.
C.info = {
    seen = 0, self = 0, zero = 0, unknown = 0,
    stashed = 0, credited = 0, cleared = 0, clearedToday = 0, expired = 0,
    day = nil, lastUnknown = nil, lastSkip = nil,
}

-- --------------------------------------------------------------- small helpers

local function Epoch()
    local fn = rawget(_G, "time")
    if type(fn) ~= "function" then return 0 end
    local ok, t = pcall(fn)
    return (ok and tonumber(t)) or 0
end

local function Same(a, b)
    if type(ns.SameToon) == "function" then return ns.SameToon(a, b) end
    return type(a) == "string" and type(b) == "string" and a:lower() == b:lower()
end

--- Money as the rest of the addon writes it ("14g 50s"), with a plain fallback
--- so the debug line still prints if Gold.lua were ever absent.
local function Coin(copper)
    copper = math.floor(tonumber(copper) or 0)
    local gold = ns.Gold
    if type(gold) == "table" and type(gold.Coin) == "function" then
        local ok, text = pcall(gold.Coin, copper)
        if ok and type(text) == "string" then return text end
    end
    return tostring(copper) .. "c"
end

C.Coin = Coin

--- "34s" / "5m" / "2.1h" / "31.4d" from seconds.
function C.Age(seconds)
    seconds = tonumber(seconds)
    if not seconds or seconds < 0 then return "?" end
    if seconds < 90 then return ("%ds"):format(math.floor(seconds)) end
    if seconds < 5400 then return ("%dm"):format(math.floor(seconds / 60)) end
    if seconds < 172800 then return ("%.1fh"):format(seconds / 3600) end
    return ("%.1fd"):format(seconds / 86400)
end

--- The accumulator key for a character name: the first word, lowercased. Two
--- spellings of one toon ("Amelia", "Amelia Bankerson", "Amelia-Forever") are
--- one accumulator, exactly as SameToon reads them.
function C.Key(name)
    if type(name) ~= "string" then return nil end
    local first = name:match("^%s*(%S+)")
    if not first then return nil end
    return first:lower()
end

--- The saved book of credits, created on first write. nil without a db (never
--- in game).
local function Book(create)
    local db = type(ns.db) == "table" and ns.db or nil
    if not db then return nil end
    local book = db.credits
    if type(book) ~= "table" then
        if not create then return nil end
        book = {}
        db.credits = book
    end
    return book
end

--- An entry this file can use: a real credit, not a half-written row.
local function Valid(e)
    if type(e) ~= "table" then return false end
    if type(e.to) ~= "string" or e.to == "" then return false end
    if tonumber(e.copper) == nil or tonumber(e.copper) <= 0 then return false end
    if tonumber(e.at) == nil then return false end
    return true
end

--- QM-080: does this accumulator hold UNITS in the mail? An order's in-transit
--- amount lives in this same book (one ledger, never a second tracker): the
--- entry grows an `items` map next to the copper, and the money readers above
--- are untouched -- an items-only entry answers Valid() == false and is skipped
--- by Open()/Total()/Count() exactly as before.
local function ItemValid(e)
    if type(e) ~= "table" or type(e.items) ~= "table" then return false end
    for _, it in pairs(e.items) do
        if type(it) == "table" and (tonumber(it.qty) or 0) > 0 then return true end
    end
    return false
end
C.ItemValid = ItemValid

-- ------------------------------------------------------------------- the book

--- Every open credit, oldest first. Tables are the saved ones (callers may read
--- them, nothing may mutate them).
function C.Open()
    local out = {}
    local book = Book(false)
    if not book then return out end
    for _, e in pairs(book) do
        if Valid(e) then out[#out + 1] = e end
    end
    table.sort(out, function(a, b)
        local at, bt = tonumber(a.at) or 0, tonumber(b.at) or 0
        if at == bt then return tostring(a.to) < tostring(b.to) end
        return at < bt
    end)
    return out
end

--- Copper credited to the account on top of the purses, plus the per-character
--- map { [to] = copper } the details rows and the chart's header read. The two
--- answers are the same number: the sum is exactly the map's sum.
function C.Total()
    local total, per = 0, {}
    for _, e in ipairs(C.Open()) do
        local copper = math.floor(tonumber(e.copper) or 0)
        total = total + copper
        per[e.to] = (per[e.to] or 0) + copper
    end
    return total, per
end

--- How many accumulators are open (for /fac debug and the suite).
function C.Count()
    return #C.Open()
end

--- Record one transfer as a credit to `to`. Two sends to the same toon before
--- any purse read ACCUMULATE into the one accumulator (the player asked for
--- 29g, not two entries), and the accumulator keeps its own start epoch -- the
--- expiry is "untouched for 30 days", measured from the first send.
--- `base` is the destination's purse at the moment of the send (nil when it had
--- no reading at all); it is what tells a later REAL reading apart from the
--- stale one the send was made against.
--- Returns the entry, or nil when there is nothing to record.
function C.Add(from, to, copper, at, base)
    local book = Book(true)
    if not book then return nil end
    copper = math.floor(tonumber(copper) or 0)
    if copper <= 0 then return nil end
    if type(to) ~= "string" or to == "" then return nil end
    local key = C.Key(to)
    if not key then return nil end
    local entry = book[key]
    if Valid(entry) then
        entry.copper = math.floor(tonumber(entry.copper) or 0) + copper
        entry.to = tostring(to)
    else
        entry = {
            to = tostring(to), copper = copper,
            at = tonumber(at) or Epoch(),
            base = tonumber(base),
        }
        book[key] = entry
    end
    C.info.credited = C.info.credited + 1
    return entry
end

--- The purse `to` was last read at, from a snapshot's `per` map. Returns
--- (found, copper): `found` is true when the account can see that character at
--- all, even at 0 copper/h.
local function ReadOf(per, to)
    if type(per) ~= "table" then return false, nil end
    for name, copper in pairs(per) do
        if type(name) == "string" and name ~= "" and Same(to, name) then
            return true, math.floor(tonumber(copper) or 0)
        end
    end
    return false, nil
end

local function BumpToday(count, now)
    local day = math.floor((tonumber(now) or 0) / 86400)
    local info = C.info
    if info.day ~= day then
        info.day = day
        info.clearedToday = 0
    end
    info.clearedToday = info.clearedToday + count
end

--- A purse was just read: `per` is Gold.Snapshot's { [name] = copper } map and
--- `me` is the character being played right now (nil when its purse could not be
--- read). Clears the credits that the reading supersedes, expires the ones whose
--- mail would have died, and returns cleared, expired.
---
--- The destination's own purse is the ONLY evidence: the sender's purse is
--- already down the moment the mail leaves, so it can never testify about a mail
--- it sent (the QM-060 bug this card keeps out).
function C.Settle(per, me, now)
    now = tonumber(now) or Epoch()
    local book = Book(false)
    if not book then return 0, 0 end
    local cleared, expired = 0, 0
    for key, entry in pairs(book) do
        if not Valid(entry) and not ItemValid(entry) then
            -- a half-written row was never counted, so there is nothing to
            -- explain: it goes away silently
            book[key] = nil
        elseif Valid(entry) and (now - (tonumber(entry.at) or 0)) > C.MAX_AGE then
            -- QM-080: the copper expires, the units in that same accumulator do
            -- not: dropping the whole entry would lose an order's in-transit
            -- count to a mail sent 30 days ago.
            if ItemValid(entry) then
                entry.copper = 0
            else
                book[key] = nil
            end
            expired = expired + 1
            C.info.expired = C.info.expired + 1
            ns.Print((("credit to %s expired - was it returned?"):format(tostring(entry.to))))
        elseif Valid(entry) then
            local read, value, liveRead
            if type(me) == "string" and me ~= "" and Same(entry.to, me) then
                -- the toon being played: a live GetMoney() read, whatever it says
                read, value = ReadOf(per, me)
                liveRead = read
            else
                read, value = ReadOf(per, entry.to)
            end
            if read and (liveRead or entry.base == nil or value ~= tonumber(entry.base)) then
                book[key] = nil
                cleared = cleared + 1
            end
        end
    end
    if cleared > 0 then
        C.info.cleared = C.info.cleared + cleared
        BumpToday(cleared, now)
    end
    return cleared, expired
end

-- ------------------------------------------- QM-080: units in the mail

--- Credit `qty` units of `itemID` to `to`: the same accumulator the copper uses,
--- with the units on an `items` map. `reason` says why they travel (an order
--- carries "order"), `base` is what the destination's bags held when the mail
--- left (so a later reading can tell ARRIVED from merely-different) and `name`
--- is the item name, cached for the debug line. Accumulates like the copper.
function C.CreditItems(to, itemID, qty, reason, at, base, name)
    local book = Book(true)
    if not book then return nil end
    qty = math.floor(tonumber(qty) or 0)
    itemID = tonumber(itemID)
    if qty <= 0 or not itemID then return nil end
    if type(to) ~= "string" or to == "" then return nil end
    local key = C.Key(to)
    if not key then return nil end
    local entry = book[key]
    if type(entry) ~= "table" then entry = { to = tostring(to) }; book[key] = entry end
    entry.to = tostring(to)
    if type(entry.items) ~= "table" then entry.items = {} end
    local ik = tostring(math.floor(itemID))
    local it = entry.items[ik]
    if type(it) == "table" then
        it.qty = math.floor((tonumber(it.qty) or 0) + qty)
        it.base = tonumber(it.base) or tonumber(base)
        it.name = it.name or name
    else
        it = {
            qty = qty, at = tonumber(at) or Epoch(),
            reason = type(reason) == "string" and reason or nil,
            base = tonumber(base), name = type(name) == "string" and name or nil,
        }
        entry.items[ik] = it
    end
    C.info.creditedItems = (C.info.creditedItems or 0) + 1
    return it
end

--- Units of `itemID` currently credited to `to` -- the ONE answer to "how much
--- of this is in the mail".
function C.ItemsFor(to, itemID)
    local total = 0
    local ik = itemID and tostring(math.floor(tonumber(itemID) or -1))
    local book = Book(false)
    if not book or not ik or type(to) ~= "string" then return 0 end
    for _, entry in pairs(book) do
        if type(entry) == "table" and type(entry.items) == "table"
            and type(entry.to) == "string" and Same(entry.to, to) then
            local it = entry.items[ik]
            if type(it) == "table" then
                total = total + math.floor(tonumber(it.qty) or 0)
            end
        end
    end
    return math.max(0, total)
end

--- Every in-transit unit, oldest first: { {to, itemID, qty, reason, at}, ... }.
--- Read-only, for /fac debug and the suite.
function C.ItemOpen()
    local out = {}
    local book = Book(false)
    if not book then return out end
    for _, entry in pairs(book) do
        if type(entry) == "table" and type(entry.items) == "table" then
            for ik, it in pairs(entry.items) do
                if type(it) == "table" and (tonumber(it.qty) or 0) > 0 then
                    out[#out + 1] = {
                        to = entry.to, itemID = tonumber(ik),
                        qty = math.floor(tonumber(it.qty)), reason = it.reason,
                        at = tonumber(it.at) or 0,
                    }
                end
            end
        end
    end
    table.sort(out, function(a, b)
        if a.at == b.at then return tostring(a.to) < tostring(b.to) end
        return a.at < b.at
    end)
    return out
end

--- Settle the units against a reading. `read(toon, itemID)` answers the
--- destination's OWN bag count (nil = nobody has read it yet, which settles
--- nothing). A credit is cleared when those bags hold at least
--- `base + qty` -- the units actually arrived -- or when the mail would have
--- died (MAX_AGE). Returns how many were cleared.
function C.SettleItems(read, now)
    now = tonumber(now) or Epoch()
    local book = Book(false)
    if not book or type(read) ~= "function" then return 0 end
    local cleared = 0
    for key, entry in pairs(book) do
        if type(entry) == "table" and type(entry.items) == "table" then
            local empty = true
            for ik, it in pairs(entry.items) do
                local qty = math.floor(tonumber(it.qty) or 0)
                local at = tonumber(it.at) or 0
                if qty <= 0 or (now - at) > C.MAX_AGE then
                    entry.items[ik] = nil
                    if qty > 0 then cleared = cleared + 1 end
                else
                    local ok, count = pcall(read, entry.to, tonumber(ik))
                    count = ok and tonumber(count) or nil
                    if count and count >= (tonumber(it.base) or 0) + qty then
                        entry.items[ik] = nil
                        cleared = cleared + 1
                    else
                        empty = false
                    end
                end
            end
            if empty and not Valid(entry) then book[key] = nil end
        end
    end
    if cleared > 0 then
        C.info.clearedItems = (C.info.clearedItems or 0) + cleared
    end
    return cleared
end

-- ---------------------------------------------------------------- the capture

--- A character name this addon can account for: you, a toon it has been told
--- about, or one it has read a purse for. A name outside that set is somebody
--- else's mail (a gift to a friend) and is never credited.
--- QM-067: the purse ledger replaced the Syndicator lookup here. Every toon
--- played with this build is in it (db.purses, one live read at login), and the
--- addon cannot disagree with the purses it is crediting.
function C.Me()
    local name = type(ns.PlayerName) == "function" and ns.PlayerName() or ""
    return type(name) == "string" and name or ""
end

function C.Tracked(name)
    if type(name) ~= "string" then return false end
    name = name:match("^%s*(.-)%s*$") or ""
    if name == "" then return false end
    local me = C.Me()
    if me ~= "" and Same(name, me) then return true end
    local known = type(ns.db) == "table" and ns.db.known or nil
    if type(known) == "table" then
        for other in pairs(known) do
            if Same(name, tostring(other)) then return true end
        end
    end
    -- QM-067: a toon Facteur has read a purse for is one of yours by definition.
    local gold = ns.Gold
    if type(gold) == "table" and type(gold.Purse) == "function" then
        local ok, entry = pcall(gold.Purse, name)
        if ok and type(entry) == "table" then return true end
    end
    return false
end

--- The copper the send-money field holds RIGHT NOW, or nil when nothing on this
--- client can answer. MoneyInputFrame_GetCopper is what Blizzard's own Send
--- reads (MailFrame.lua:1258), so it is the authority; GetSendMailMoney() is the
--- named global the same value comes from and is tried first.
function C.ReadMoneyField()
    local getter = rawget(_G, "GetSendMailMoney")
    if type(getter) == "function" then
        local ok, value = pcall(getter)
        local copper = ok and tonumber(value) or nil
        if copper then return math.floor(copper) end
    end
    local frame, read = rawget(_G, "SendMailMoney"), rawget(_G, "MoneyInputFrame_GetCopper")
    if type(read) == "function" and type(frame) == "table" then
        local ok, value = pcall(read, frame)
        local copper = ok and tonumber(value) or nil
        if copper then return math.floor(copper) end
    end
    local gold = rawget(_G, "SendMailMoneyGold")
    local silver = rawget(_G, "SendMailMoneySilver")
    local bronze = rawget(_G, "SendMailMoneyCopper")
    if type(gold) == "table" and type(silver) == "table" and type(bronze) == "table" then
        local ok, value = pcall(function()
            return (tonumber(gold:GetText()) or 0) * 10000
                + (tonumber(silver:GetText()) or 0) * 100
                + (tonumber(bronze:GetText()) or 0)
        end)
        if ok and tonumber(value) then return math.floor(tonumber(value)) end
    end
    return nil
end

--- Remember the letter on the send page before the client resets it: the money,
--- and (QM-100) who it is for and what it carries. A zero CLEARS the money stash:
--- an item-only letter must not inherit the last amount.
--- QM-100: SendMailFrame_Reset() runs on MAIL_SEND_SUCCESS before this module's
--- handler does (Blizzard_MailFrame/MailFrame.lua:144-151), so by then the name
--- box and the attachment slots are empty. The recipient is kept here (a box that
--- answers nothing leaves the last name standing -- every send passes through a
--- Stash that reads its own, and Capture spends it) and the items go to
--- Mail:StashSent, which owns the ledger of what was sent.
function C.Stash()
    local who = C.Recipient()
    if who then C.stashTo = who end
    local mail = ns.Mail
    if type(mail) == "table" and type(mail.StashSent) == "function" then
        pcall(mail.StashSent, mail)
    end
    local copper = C.ReadMoneyField()
    if copper and copper > 0 then
        C.stash = { copper = copper, at = Epoch() }
        C.info.stashed = C.info.stashed + 1
        return copper
    end
    if copper == 0 then C.stash = nil end
    return nil
end

--- What this send carries: the live field if it still holds anything, else the
--- stashed amount (the client zeroes the field on success, so the stash is the
--- only witness left).
function C.Amount(now)
    now = tonumber(now) or Epoch()
    local live = C.ReadMoneyField()
    if live and live > 0 then return live end
    local stash = C.stash
    if type(stash) ~= "table" then return nil end
    local copper = tonumber(stash.copper)
    local at = tonumber(stash.at) or 0
    if not copper or copper <= 0 then return nil end
    if (now - at) > C.STASH_TTL then return nil end
    return math.floor(copper)
end

--- Hook the Send button once per mailbox, if this client lets us: Blizzard's
--- OnClick reads the money field and rewrites SetSendMailMoney(copper) just
--- before SendMail(), which is the last moment the amount is readable for a
--- hand-typed send. Best effort -- MAIL_SEND_INFO_UPDATE is the primary witness.
function C.Arm()
    local button = rawget(_G, "SendMailMailButton")
    if type(button) ~= "table" or type(button.HookScript) ~= "function" then return false end
    if C.armed == button then return false end
    local ok = pcall(button.HookScript, button, "OnClick", function() C.Stash() end)
    if ok then C.armed = button end
    return ok
end

--- The send-page name box, trimmed ("Amelia Bankerson"), or nil.
function C.Recipient()
    local box = rawget(_G, "SendMailNameEditBox")
    if type(box) ~= "table" or type(box.GetText) ~= "function" then return nil end
    local ok, text = pcall(box.GetText, box)
    if not ok or type(text) ~= "string" then return nil end
    text = text:match("^%s*(.-)%s*$")
    if text == "" then return nil end
    return text
end

--- The destination's purse as the account currently reads it, for the `base`
--- that later tells a real reading apart from this stale one. nil when the
--- account has no reading for that character (never logged in with this build,
--- and not the toon you are on).
function C.Base(to)
    local gold = ns.Gold
    if type(gold) ~= "table" or type(gold.Snapshot) ~= "function" then return nil end
    local ok, snap = pcall(gold.Snapshot)
    if not ok or type(snap) ~= "table" then return nil end
    local found, copper = ReadOf(snap.per, to)
    if not found then return nil end
    return copper
end

--- MAIL_SEND_SUCCESS: the mail is gone, so the money left the purse. Credit it
--- to the destination when that is another of your own characters; say why not
--- otherwise. Returns the entry, or nil and a short reason.
function C.Capture(now)
    now = tonumber(now) or Epoch()
    local info = C.info
    info.seen = info.seen + 1
    -- QM-100: in game the live box is already empty here (the client reset the
    -- page first), so the recipient comes from the stash Stash() wrote.
    local to = C.Recipient() or C.stashTo
    -- The amount is read BEFORE anything can clear it, and the stash is spent
    -- by this send whatever happens next (a skipped send still resets the page).
    local copper = C.Amount(now)
    C.stash = nil
    C.stashTo = nil
    local from = C.Me()
    -- QM-100: the sent-item ledger. BEFORE the copper checks: an item-only letter
    -- has no amount and must still be recorded. RecordSent refuses a missing
    -- recipient and a send to yourself, and spends the item stash either way.
    local mail = ns.Mail
    if type(mail) == "table" and type(mail.RecordSent) == "function" then
        pcall(mail.RecordSent, mail, to, from, now)
    end
    -- QM-176: the optimistic MONEY credit retired with the GOLD tab (it was the
    -- GOLD total's other half); the sent-ITEM ledger above is untouched. Without
    -- a purse ledger there is nothing to settle a credit against, so none is
    -- opened.
    if type(ns.Gold) ~= "table" or type(ns.Gold.Snapshot) ~= "function" then
        return nil, "gold retired"
    end
    if not to then
        info.unknown = info.unknown + 1
        info.lastSkip = "no recipient in the name box"
        return nil, "no recipient"
    end
    if from ~= "" and Same(to, from) then
        -- mail to yourself: your own purse is read live every snapshot, so an
        -- optimistic credit would be withdrawn on the very next read. There is
        -- nothing to guess about a mailbox you are standing at.
        info.self = info.self + 1
        info.lastSkip = "sent to yourself"
        return nil, "self"
    end
    if not copper then
        info.zero = info.zero + 1
        info.lastSkip = "no money on that send"
        return nil, "no amount"
    end
    if not C.Tracked(to) then
        info.unknown = info.unknown + 1
        info.lastUnknown = to
        info.lastSkip = ("%s is not one of your characters"):format(to)
        return nil, "unknown recipient"
    end
    return C.Add(from, to, copper, now, C.Base(to))
end

-- ------------------------------------------- QM-239: the inbound mail ledger
-- The session digest's sold/returned half is the ONLY honest source this client
-- has: there is no combat log (COMBAT_LOG_EVENT_UNFILTERED is restricted on
-- Forever), so a sale is proven by the auction mail that carried its gold -- no
-- mail, no "sold". Facteur WITNESSES THE INBOX (the client only fills it while a
-- mailbox is open) and records each unseen mail once, keyed by a content
-- fingerprint so reopening the mailbox cannot double-count.
--
--   ns.db.inbox = {
--     seen = { [signature] = at },               -- dedupe, bounded
--     log  = { { at, kind, sender, subject, copper, ask, items = {
--                  { id, name, count }, ... } }, ... },   -- oldest first, bounded
--   }
--
-- `kind` is "sold" (the auction paid: gold, no return), "returned" (the auction
-- expired: the stack came back with no gold) or "other" (every mail the client
-- does NOT mark as an auction invoice -- a player-sent package, a gift, a C.O.D.
-- note; logged for the dedupe, never printed). The invoice is the evidence:
-- `GetInboxText`'s 5th return is isInvoice and `GetInboxInvoiceInfo` answers
-- "seller"/"buyer" on this client (notes/thinking/QM-126.md:9, from the shipped
-- Blizzard_MailFrame/MailFrame.lua:573-578, :781). It survives localization and
-- is the only thing that proves a mail is an AUCTION mail; a sender string does
-- not (the player's own Mail fill main -> bank alt lands in the other character's
-- inbox and would read as "returned ... no buyer").
-- `ask` is the price the auction failed to fetch. The MAIL cannot carry it, so
-- the witness leaves it nil and the digest says "no buyer" without inventing a
-- number; only a caller that genuinely knows the ask (a fixture, or a future
-- posting ledger) may set it.
C.INBOX_MAX_AGE = 60 * 86400     -- older than this a witnessed mail is forgotten
C.INBOX_LOG_CAP = 300           -- rows kept in the log (oldest out)
C.INBOX_SEEN_CAP = 800          -- fingerprints kept for dedupe (oldest out)

--- The saved ledger, created on first write. nil without a db (never in game).
local function InboxBook(create)
    local db = type(ns.db) == "table" and ns.db or nil
    if not db then return nil end
    local book = db.inbox
    if type(book) ~= "table" then
        if not create then return nil end
        book = {}
        db.inbox = book
    end
    if type(book.seen) ~= "table" then book.seen = {} end
    if type(book.log) ~= "table" then book.log = {} end
    return book
end

--- A mail's identity for dedupe: sender + subject + the attached copper + every
--- attached id:count, order-independent. Two identical auction mails in ONE open
--- share a signature (the second is skipped); that undercounts a duplicate by one
--- rather than double-counting it on every mailbox open, the honest direction.
local function InboxSig(sender, subject, money, items)
    local parts = {}
    for _, it in ipairs(items or {}) do
        parts[#parts + 1] = tostring(it.id) .. ":" .. tostring(it.count)
    end
    table.sort(parts)
    return tostring(sender or "") .. "|" .. tostring(subject or "") .. "|"
        .. tostring(math.floor(tonumber(money) or 0)) .. "|" .. table.concat(parts, ",")
end

--- One inbox mail's header, read in the CLIENT's own order (Blizzard_MailFrame/
--- MailFrame.lua:340 on this build, logged in notes/thinking/QM-126.md): 
--- packageIcon, stationeryIcon, sender, subject, money, CODAmount, daysLeft,
--- itemCount, wasRead, x, y, canReply, isGM, firstItemQuantity, firstItemLink.
--- `money` IS the copper attached to the letter; the 6th return is C.O.D.,
--- which is NOT gold received and is never summed as a sale. There is no
--- "returned" flag in this header: positions 10/11 are the frame's x/y, so the
--- only returned-mail evidence is the AUCTION invoice below.
local function InboxHeader(i)
    local get = rawget(_G, "GetInboxHeaderInfo")
    if type(get) ~= "function" then return nil end
    local ok, _pkg, _stat, sender, subject, money, cod = pcall(get, i)
    if not ok then return nil end
    return {
        sender = type(sender) == "string" and sender or "",
        subject = type(subject) == "string" and subject or "",
        money = math.floor(tonumber(money) or 0),
        cod = math.floor(tonumber(cod) or 0),
    }
end

--- Every attachment on one inbox mail: { { id, name, count }, ... }. GetInboxItem
--- answers name, itemID, texture, count, quality, canUse; a missing slot answers
--- a nil name and stops the walk.
local function InboxItems(i)
    local get = rawget(_G, "GetInboxItem")
    local out = {}
    if type(get) ~= "function" then return out end
    local max = tonumber(rawget(_G, "ATTACHMENTS_MAX_SEND")) or 12
    for a = 1, max do
        local ok, name, itemID, _tex, count = pcall(get, i, a)
        if not ok or type(name) ~= "string" or name == "" then break end
        out[#out + 1] = {
            id = math.floor(tonumber(itemID) or 0),
            name = name,
            count = math.max(1, math.floor(tonumber(count) or 1)),
        }
    end
    return out
end

--- Drop expired log rows and keep both book tables under their caps.
local function InboxPrune(book, now)
    local log, seen = book.log, book.seen
    local kept = {}
    for _, rec in ipairs(log) do
        local at = type(rec) == "table" and tonumber(rec.at) or nil
        if at and (now - at) <= C.INBOX_MAX_AGE then kept[#kept + 1] = rec end
    end
    local over = #kept - C.INBOX_LOG_CAP
    if over > 0 then
        local trimmed = {}
        for i = over + 1, #kept do trimmed[#trimmed + 1] = kept[i] end
        kept = trimmed
    end
    book.log = kept
    local n, oldest, oldestAt = 0, nil, nil
    for sig, at in pairs(seen) do
        n = n + 1
        at = tonumber(at) or 0
        if not oldestAt or at < oldestAt then oldest, oldestAt = sig, at end
    end
    if n > C.INBOX_SEEN_CAP and oldest then seen[oldest] = nil end
end

--- The invoice this mail carries, as the client names it: "seller" (the player
--- sold), "buyer" (the player bought) or nil (no invoice: not an auction mail,
--- OR a client that cannot answer -- both read as "cannot prove", and the
--- witness then prints nothing rather than a wrong claim).
local function InboxInvoice(i)
    local text = rawget(_G, "GetInboxText")
    if type(text) ~= "function" then return nil end
    local ok, _body, _tex, _stat, _money, isInvoice = pcall(text, i)
    if not ok or not isInvoice then return nil end
    local info = rawget(_G, "GetInboxInvoiceInfo")
    if type(info) ~= "function" then return nil end
    local ok2, invType = pcall(info, i)
    if not ok2 or (invType ~= "seller" and invType ~= "buyer") then return nil end
    return invType
end

--- What one witnessed mail may be called, or nil when the client cannot prove
--- it. ONLY an auction invoice may print:
---   nil                  -> not recorded at all: the invoice is unreadable, so
---                           the mail may be an auction mail the client has not
---                           answered yet. It is NOT fingerprinted, so a later
---                           open can still classify it -- the skip costs a
---                           pcall, never a sale.
---   "other" (buyer)      -> a purchase: money spent, not a sale. Logged for the
---                           dedupe, never printed.
---   "sold" (seller+gold) -> the sale paid
---   "returned" (seller+items only) -> the auction expired, the stack is back
--- A package from another character carries no invoice and is never recorded as
--- one (Facteur's own Mail fill main -> bank alt lands in the other inbox).
local function InboxKind(head, items, invoice)
    if invoice == nil then return nil end
    if invoice ~= "seller" then return "other" end
    if head.money > 0 then return "sold" end
    if #items > 0 then return "returned" end
    return "other"
end

--- WITNESS the open inbox once: every mail whose fingerprint is new is appended
--- to the ledger. Returns how many were new. Never throws, never writes without
--- a saved table, and a closed mailbox (GetInboxNumItems 0) is a no-op.
function C.ObserveInbox(now)
    now = tonumber(now) or Epoch()
    local n = tonumber(ns.Call("GetInboxNumItems")) or 0
    if n <= 0 then return 0 end
    local book = InboxBook(true)
    if not book then return 0 end
    local seen = book.seen
    local got = 0
    for i = 1, math.min(n, 100) do
        local head = InboxHeader(i)
        if head then
            local items = InboxItems(i)
            local sig = InboxSig(head.sender, head.subject, head.money, items)
            local kind = InboxKind(head, items, InboxInvoice(i))
            -- nil = the client has not proven what this mail is (no invoice
            -- answer yet): record nothing and fingerprint nothing, so the next
            -- open can still classify it. Never an unproven row.
            if kind ~= nil and seen[sig] == nil then
                seen[sig] = now
                book.log[#book.log + 1] = {
                    at = now, kind = kind, sender = head.sender, subject = head.subject,
                    copper = head.money, ask = nil, items = items,
                }
                got = got + 1
            end
        end
    end
    InboxPrune(book, now)
    return got
end

--- Everything the digest needs about the mails witnessed AFTER `at` (nil = all
--- of them), aggregated. Never a guess and never a write.
---   mails      every witnessed mail in the window
---   soldMails  mails that carried gold
---   gold       copper received, summed
---   soldItems  { { id, name, count }, ... } the sold mails attached
---   returned   { { id, name, count, ask }, ... } items that came back
function C.InboxSince(at)
    at = tonumber(at)
    local out = { mails = 0, soldMails = 0, gold = 0, soldItems = {}, returned = {} }
    local book = InboxBook(false)
    if not book or type(book.log) ~= "table" then return out end
    for _, rec in ipairs(book.log) do
        local stamp = type(rec) == "table" and tonumber(rec.at) or nil
        if stamp and (not at or stamp > at) then
            out.mails = out.mails + 1
            if rec.kind == "sold" then
                out.soldMails = out.soldMails + 1
                out.gold = out.gold + math.floor(tonumber(rec.copper) or 0)
                for _, it in ipairs(type(rec.items) == "table" and rec.items or {}) do
                    out.soldItems[#out.soldItems + 1] = it
                end
            elseif rec.kind == "returned" then
                for _, it in ipairs(type(rec.items) == "table" and rec.items or {}) do
                    out.returned[#out.returned + 1] = {
                        id = tonumber(it.id), name = it.name, count = tonumber(it.count),
                        ask = tonumber(rec.ask),
                    }
                end
            end
        end
    end
    return out
end

--- How many rows the ledger holds (a count of rows, fresh or not).
function C.InboxCount()
    local book = InboxBook(false)
    return book and #book.log or 0
end

-- ------------------------------------------------------------------ /fac debug

--- "credit: Amelia +14g 50s (optimistic, 3h)" -- one clause per open
--- accumulator, plus the sends this session could not account for, so a credit
--- that was never withdrawn is visible instead of silent.
function C.Line(now)
    now = tonumber(now) or Epoch()
    local open = C.Open()
    local line = "credit: none"
    if #open > 0 then
        local parts = {}
        for _, e in ipairs(open) do
            local at = tonumber(e.at) or now
            parts[#parts + 1] = ("%s +%s (optimistic, %s)"):format(
                tostring(e.to), Coin(e.copper), C.Age(math.max(0, now - at)))
        end
        line = ("credit: %d open - %s"):format(#open, table.concat(parts, ", "))
    end
    local units = C.ItemOpen()
    if #units > 0 then
        line = line .. (", %d item send(s)"):format(#units)
    end
    local info = C.info
    local skipped = math.floor((tonumber(info.self) or 0) + (tonumber(info.zero) or 0)
        + (tonumber(info.unknown) or 0))
    if skipped > 0 then
        line = line .. (" skipped=%d"):format(skipped)
        if type(info.lastUnknown) == "string" and info.lastUnknown ~= "" then
            line = line .. (" (unknown: %s)"):format(info.lastUnknown)
        end
    end
    return line
end

ns.Credits = C

--------------------------------------------------------------------------------
-- QM-176: the mailbox witnesses. These rode UI/GoldGraph.lua's boot frame until
-- the GOLD tab retired; the sent-item ledger and the FilL path still need them,
-- so the module that owns them owns the frame now. Registering at file load is
-- safe: the handlers only pcall this module's own functions.
local boot = CreateFrame("Frame")
C.boot = boot
pcall(boot.RegisterEvent, boot, "MAIL_SEND_SUCCESS")
pcall(boot.RegisterEvent, boot, "MAIL_SEND_INFO_UPDATE")
pcall(boot.RegisterEvent, boot, "MAIL_SHOW")
pcall(boot.RegisterEvent, boot, "MAIL_CLOSED")
-- QM-239: the inbox arrives while the mailbox is open; MAIL_INBOX_UPDATE is the
-- event that says the client just read it. Witnessing both means a mailbox that
-- was already open when the addon loaded is still recorded.
pcall(boot.RegisterEvent, boot, "MAIL_INBOX_UPDATE")
boot:SetScript("OnEvent", function(_, event)
    if event == "MAIL_SEND_SUCCESS" then
        pcall(C.Capture)
        return
    end
    if event == "MAIL_SHOW" or event == "MAIL_INBOX_UPDATE" then
        if event == "MAIL_SHOW" then pcall(C.Arm) end
        -- QM-239: record the auction mail this open witnessed (sold gold /
        -- returned items) for the session digest. Guarded: a client that never
        -- exposes the inbox readers simply records nothing.
        pcall(C.ObserveInbox)
    end
    -- MAIL_SEND_INFO_UPDATE / MAIL_CLOSED / MAIL_SHOW: stash the amount before
    -- the client resets the send page (QM-066's one witness for a hand-typed
    -- amount).
    pcall(C.Stash)
end)
