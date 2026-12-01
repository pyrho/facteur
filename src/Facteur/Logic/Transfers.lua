-- Logic/Transfers.lua
-- QM-060: money the account mailed to ITSELF is in transit, not lost.
--
-- The bug this answers (player, 0.26.3): Brinwen mailed ~14g 50s to Amelia,
-- Amelia had not logged in since, so Syndicator still reported her old purse.
-- The sender's purse had already dropped, the destination's had not moved yet,
-- and the account total -- which is only the sum of the purses (QM-046) -- fell
-- by 14g that still existed. A transfer is not a loss.
--
-- This file is a LEDGER OF TRANSFERS, nothing else. It keeps no purse: gold
-- amounts still come from Syndicator plus the live GetMoney() (QM-046), and a
-- character's own number stays the truth (Brinwen really is down). What the
-- ledger adds is the missing half of the move:
--
--   account total = sum(known purses) + sum(open transfers)
--
-- An entry is { from, to, copper, at, mailID? } in ns.db.transfers, appended the
-- moment a send succeeds and removed when
--   * the DESTINATION's purse is next read and covers the amount (reconcile), or
--   * the mail would have died: MAIL_AGE after the send (expire, with a chat
--     line -- a dropped transfer is money, never silently forgotten).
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
-- The events are registered on GoldGraph's existing boot frame (UI/GoldGraph.lua)
-- -- no second frame in the addon, and no hunk in UI/Main.lua.

local _, ns = ...

local T = {}

--- Mail dies after 30 days (mailboxes expire): an entry older than this is
--- dropped with one chat line, because the money either came back or was lost.
T.MAX_AGE = 30 * 86400
--- How long a stashed money amount is trusted. The stash is consumed by the
--- send that uses it, so this only bounds a forgotten mailbox left open.
T.STASH_TTL = 600
--- The smallest visible cap on the chart is 4px tall (UI/GoldGraph.lua); keep
--- the constant next to the ledger so the drawing half and the suite agree.
T.CAP_MIN_H = 4

-- What the ledger did this session, read-only for /fac debug. Never a number
-- that decides anything.
T.info = {
    seen = 0, self = 0, zero = 0, unknown = 0,
    stashed = 0, reconciled = 0, reconciledToday = 0, expired = 0,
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

T.Coin = Coin

--- "34s" / "5m" / "2.1h" / "31.4d" from seconds.
function T.Age(seconds)
    seconds = tonumber(seconds)
    if not seconds or seconds < 0 then return "?" end
    if seconds < 90 then return ("%ds"):format(math.floor(seconds)) end
    if seconds < 5400 then return ("%dm"):format(math.floor(seconds / 60)) end
    if seconds < 172800 then return ("%.1fh"):format(seconds / 3600) end
    return ("%.1fd"):format(seconds / 86400)
end

--- The saved ledger, created on first write. nil without a db (never in game).
local function Ledger(create)
    local db = type(ns.db) == "table" and ns.db or nil
    if not db then return nil end
    local list = db.transfers
    if type(list) ~= "table" then
        if not create then return nil end
        list = {}
        db.transfers = list
    end
    return list
end

--- An entry this file can use: a real transfer, not a half-written row.
local function Valid(e)
    if type(e) ~= "table" then return false end
    if type(e.from) ~= "string" or e.from == "" then return false end
    if type(e.to) ~= "string" or e.to == "" then return false end
    if tonumber(e.copper) == nil or tonumber(e.copper) <= 0 then return false end
    if tonumber(e.at) == nil then return false end
    return true
end

--- Rewrite the ledger in place (the table is the same object SavedVariables
--- holds, so nothing else has to be re-pointed).
local function Replace(list, keep)
    for i = #list, 1, -1 do list[i] = nil end
    for i, e in ipairs(keep) do list[i] = e end
end

-- --------------------------------------------------------------------- ledger

--- Every open transfer, oldest first. Tables are the saved ones (callers may
--- read them, nothing may mutate them).
function T.Open()
    local out = {}
    local list = Ledger(false)
    if not list then return out end
    for _, e in ipairs(list) do
        if Valid(e) then out[#out + 1] = e end
    end
    table.sort(out, function(a, b)
        local at, bt = tonumber(a.at) or 0, tonumber(b.at) or 0
        if at == bt then return tostring(a.to) < tostring(b.to) end
        return at < bt
    end)
    return out
end

--- Copper still in the mail: the money the account total must carry on top of
--- the purses. Returns copper, how many entries, and the oldest epoch.
function T.InTransit()
    local total, n, oldest = 0, 0, nil
    for _, e in ipairs(T.Open()) do
        total = total + math.floor(tonumber(e.copper) or 0)
        n = n + 1
        local at = tonumber(e.at) or 0
        if not oldest or at < oldest then oldest = at end
    end
    return total, n, oldest
end

--- The destinations of the open transfers (deduplicated, oldest send first) and
--- the copper behind them -- what the chart's cap names on hover.
function T.Destinations()
    local names, seen, total = {}, {}, 0
    for _, e in ipairs(T.Open()) do
        total = total + math.floor(tonumber(e.copper) or 0)
        -- "Amelia" and "Amelia Bankerson" are one character (SameToon's rule:
        -- the first word is the toon), so the cap never lists a toon twice
        local text = tostring(e.to)
        local key = text:lower():match("^(%S+)") or text:lower()
        if not seen[key] then
            seen[key] = true
            names[#names + 1] = text
        end
    end
    return names, total
end

--- Record one transfer. Returns the entry, or nil when there is nothing to
--- record (no db, no recipient, no money).
function T.Add(from, to, copper, at, mailID)
    local list = Ledger(true)
    if not list then return nil end
    copper = math.floor(tonumber(copper) or 0)
    if copper <= 0 then return nil end
    if type(to) ~= "string" or to == "" then return nil end
    local entry = { from = tostring(from or ""), to = to, copper = copper, at = tonumber(at) or Epoch() }
    if mailID then entry.mailID = mailID end
    list[#list + 1] = entry
    return entry
end

-- ---------------------------------------------------------------- the capture

--- A character name this addon can account for: you, a toon it has seen, or one
--- Syndicator answers for. A name outside that set is somebody else's mail (a
--- gift to a friend) and must never enter the ledger.
function T.Me()
    local name = type(ns.PlayerName) == "function" and ns.PlayerName() or ""
    return type(name) == "string" and name or ""
end

function T.Tracked(name)
    if type(name) ~= "string" then return false end
    name = name:match("^%s*(.-)%s*$") or ""
    if name == "" then return false end
    local me = T.Me()
    if me ~= "" and Same(name, me) then return true end
    local known = type(ns.db) == "table" and ns.db.known or nil
    if type(known) == "table" then
        for other in pairs(known) do
            if Same(name, tostring(other)) then return true end
        end
    end
    local synd = rawget(_G, "Syndicator")
    local api = type(synd) == "table" and synd.API or nil
    if type(api) == "table" and type(api.GetAllCharacters) == "function" then
        local ok, names = pcall(api.GetAllCharacters)
        if ok and type(names) == "table" then
            for _, fullName in ipairs(names) do
                if type(fullName) == "string" and fullName ~= "" then
                    -- records are keyed "Name-NormalizedRealm"
                    local short = fullName:match("^([^%-]+)") or fullName
                    if Same(name, short) then return true end
                end
            end
        end
    end
    return false
end

--- The copper the send-money field holds RIGHT NOW, or nil when nothing on this
--- client can answer. MoneyInputFrame_GetCopper is what Blizzard's own Send
--- reads (MailFrame.lua:1258), so it is the authority; GetSendMailMoney() is the
--- named global the same value comes from and is tried first.
function T.ReadMoneyField()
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

--- Remember the money on the send page before the client resets it. A zero
--- CLEARS the stash: an item-only letter must not inherit the last amount.
function T.Stash()
    local copper = T.ReadMoneyField()
    if copper and copper > 0 then
        T.stash = { copper = copper, at = Epoch() }
        T.info.stashed = T.info.stashed + 1
        return copper
    end
    if copper == 0 then T.stash = nil end
    return nil
end

--- What this send carries: the live field if it still holds anything, else the
--- stashed amount (the client zeroes the field on success, so the stash is the
--- only witness left).
function T.Amount(now)
    now = tonumber(now) or Epoch()
    local live = T.ReadMoneyField()
    if live and live > 0 then return live end
    local stash = T.stash
    if type(stash) ~= "table" then return nil end
    local copper = tonumber(stash.copper)
    local at = tonumber(stash.at) or 0
    if not copper or copper <= 0 then return nil end
    if (now - at) > T.STASH_TTL then return nil end
    return math.floor(copper)
end

--- Hook the Send button once per mailbox, if this client lets us: Blizzard's
--- OnClick reads the money field and rewrites SetSendMailMoney(copper) just
--- before SendMail(), which is the last moment the amount is readable for a
--- hand-typed send. Best effort -- MAIL_SEND_INFO_UPDATE is the primary witness.
function T.Arm()
    local button = rawget(_G, "SendMailMailButton")
    if type(button) ~= "table" or type(button.HookScript) ~= "function" then return false end
    if T.armed == button then return false end
    local ok = pcall(button.HookScript, button, "OnClick", function() T.Stash() end)
    if ok then T.armed = button end
    return ok
end

--- The send-page name box, trimmed ("Amelia Bankerson"), or nil.
function T.Recipient()
    local box = rawget(_G, "SendMailNameEditBox")
    if type(box) ~= "table" or type(box.GetText) ~= "function" then return nil end
    local ok, text = pcall(box.GetText, box)
    if not ok or type(text) ~= "string" then return nil end
    text = text:match("^%s*(.-)%s*$")
    if text == "" then return nil end
    return text
end

--- MAIL_SEND_SUCCESS: the mail is gone, so the money left the purse. Record it
--- when it went to another of your own characters; say why not otherwise.
--- Returns the entry, or nil and a short reason.
function T.Capture(now)
    now = tonumber(now) or Epoch()
    local info = T.info
    info.seen = info.seen + 1
    local to = T.Recipient()
    -- The amount is read BEFORE anything can clear it, and the stash is spent
    -- by this send whatever happens next (a skipped send still resets the page).
    local copper = T.Amount(now)
    T.stash = nil
    local from = T.Me()
    if not to then
        info.unknown = info.unknown + 1
        info.lastSkip = "no recipient in the name box"
        return nil, "no recipient"
    end
    if from ~= "" and Same(to, from) then
        info.self = info.self + 1
        info.lastSkip = "sent to yourself"
        return nil, "self"
    end
    if not copper then
        info.zero = info.zero + 1
        info.lastSkip = "no money on that send"
        return nil, "no amount"
    end
    if not T.Tracked(to) then
        info.unknown = info.unknown + 1
        info.lastUnknown = to
        info.lastSkip = ("%s is not one of your characters"):format(to)
        return nil, "unknown recipient"
    end
    return T.Add(from, to, copper, now)
end

-- ------------------------------------------------- settle: reconcile + expire

local function BumpToday(count, now)
    local day = math.floor((tonumber(now) or 0) / 86400)
    local info = T.info
    if info.day ~= day then
        info.day = day
        info.reconciledToday = 0
    end
    info.reconciledToday = info.reconciledToday + count
end

--- A purse was just read. Clear every transfer whose DESTINATION now holds the
--- money. Oldest first against a running balance, so two sends to one toon are
--- cleared in the order they were mailed and a purse that only covers one of
--- them leaves the other open. The SENDER's purse is never evidence: it is
--- already down the moment the mail leaves.
--- `per` is Gold.Snapshot's map { [name] = copper }.
function T.Reconcile(per, now)
    now = tonumber(now) or Epoch()
    if type(per) ~= "table" then return 0 end
    local list = Ledger(false)
    if not list then return 0 end
    local left = {}
    for name, copper in pairs(per) do
        local value = tonumber(copper)
        if type(name) == "string" and name ~= "" and value then left[name] = math.floor(value) end
    end
    local open = T.Open()
    if #open == 0 then return 0 end
    local cleared, done = 0, {}
    for _, entry in ipairs(open) do
        local match
        for name in pairs(left) do
            if Same(entry.to, name) then match = name; break end
        end
        if match and left[match] >= math.floor(tonumber(entry.copper) or 0) then
            left[match] = left[match] - math.floor(tonumber(entry.copper) or 0)
            done[entry] = true
            cleared = cleared + 1
        end
    end
    if cleared == 0 then return 0 end
    local keep = {}
    for _, entry in ipairs(list) do
        if not done[entry] then keep[#keep + 1] = entry end
    end
    Replace(list, keep)
    T.info.reconciled = T.info.reconciled + cleared
    BumpToday(cleared, now)
    return cleared
end

--- Drop the entries whose mail would have expired, one chat line each. An
--- entry that cannot even be read (a corrupted save) goes away silently: it was
--- never counted, so there is no money to explain.
function T.Expire(now)
    now = tonumber(now) or Epoch()
    local list = Ledger(false)
    if not list then return 0 end
    local keep, dropped, junk = {}, {}, 0
    for _, entry in ipairs(list) do
        if not Valid(entry) then
            junk = junk + 1
        elseif (now - (tonumber(entry.at) or 0)) > T.MAX_AGE then
            dropped[#dropped + 1] = entry
        else
            keep[#keep + 1] = entry
        end
    end
    if #dropped == 0 and junk == 0 then return 0 end
    Replace(list, keep)
    for _, entry in ipairs(dropped) do
        ns.Print(("transfer to %s expired - was it returned?"):format(tostring(entry.to)))
    end
    T.info.expired = T.info.expired + #dropped
    return #dropped
end

--- Both halves of "the ledger is still honest", called from the one purse-read
--- path (Gold.Snapshot). Expire first: money whose mail is gone must not be
--- reconciled against a purse that happens to be big enough today.
function T.Settle(per, now)
    now = tonumber(now) or Epoch()
    local expired = T.Expire(now)
    local cleared = T.Reconcile(per, now)
    return cleared, expired
end

-- ------------------------------------------------------------------ /fac debug

--- "transfers: open=1 inTransit=14g 50s oldest=3h reconciledToday=0" -- plus the
--- sends this session could not account for, so a dropped transfer is visible
--- instead of silent.
function T.Line(now)
    now = tonumber(now) or Epoch()
    local total, count, oldest = T.InTransit()
    local info = T.info
    -- today's clears only: the counter is reset when a clear lands on a new day,
    -- and a read that never clears must not keep reporting yesterday's number
    local today = 0
    if info.day == math.floor(now / 86400) then
        today = math.floor(tonumber(info.reconciledToday) or 0)
    end
    local line = ("transfers: open=%d inTransit=%s oldest=%s reconciledToday=%d"):format(
        count, Coin(total), oldest and T.Age(now - oldest) or "-", today)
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

ns.Transfers = T
