-- Logic/Gold.lua
-- Gold across the account, and the "keep X on each toon" rule.
--
-- QM-067: gold AMOUNTS are Facteur's OWN purse ledger, and only its own. The
-- ledger is ns.db.purses[key] = { name, copper, at, src } and it is written by
-- ONE kind of read -- GetMoney() for the character you are on -- on the
-- client's three triggers: PLAYER_LOGIN, PLAYER_MONEY and the sampling tick.
-- Nothing else is consulted for gold: no Syndicator, no mail money, no auction
-- deposits.
--
-- QM-046 shipped the opposite rule ("gold comes from Syndicator, and only from
-- Syndicator") so the addon would never carry a purse it could not prove. QM-067
-- reverses that on the player's call -- a dependency that exists to answer one
-- number can expire, lie or be uninstalled -- and answers the "prove it" worry
-- with a timestamp instead: every reading carries `at`, a stale purse shows its
-- age (`as of 2d ago`) and only the character being played can say `live`.
-- A character appears in the ledger the first time it is logged in with this
-- build; until then it is ABSENT -- not zero, not an error.
-- QM-050: characters are the WHOLE account here. Forever has no account-bank
-- purse, so none is read, counted or shown.
--
-- The keep rule stays a rule, not tracking: keep on each toon / keep on this
-- toon are read back from ns.db.goldKeep / ns.db.goldKeepToon and nothing here
-- moves money by itself either: the excess is only ever written into the Send
-- Mail fields for the bank alt, and the player presses Send.

local _, ns = ...

local Gold = {}

--- "100" (gold) / "1g 50s" / "1g50s20c" / "150s" / "1c" -> copper. nil when unreadable.
function Gold.ParseMoney(text)
    if type(text) == "number" then return math.floor(text * 10000) end
    if type(text) ~= "string" then return nil end
    text = text:lower():gsub("%s+", "")
    if text == "" then return 0 end
    local g = text:match("([%d%.]+)g")
    local s = text:match("(%d+)s")
    local c = text:match("(%d+)c")
    if not (g or s or c) then
        local bare = tonumber(text)
        if not bare then return nil end
        g = bare
    end
    local copper = 0
    if g then copper = copper + math.floor((tonumber(g) or 0) * 10000) end
    if s then copper = copper + (tonumber(s) or 0) * 100 end
    if c then copper = copper + (tonumber(c) or 0) end
    return copper
end

--- A keep-amount for again putting into a box: same money shape the boxes
--- parse back, compact when a unit contributes nothing, but never truncating
--- copper when gold or silver is present ("1g 2s 3c", not "1g 2s"; "100g",
--- not gold-decimal "100"). Parses back losslessly through ParseMoney.
function Gold.BoxMoney(copper)
    copper = math.floor(tonumber(copper) or 0)
    if copper < 0 then copper = 0 end
    local g = math.floor(copper / 10000)
    local s = math.floor(copper / 100) % 100
    local c = copper % 100
    if g > 0 then
        if s == 0 and c == 0 then return ("%dg"):format(g) end
        if c == 0 then return ("%dg %ds"):format(g, s) end
        return ("%dg %ds %dc"):format(g, s, c)
    elseif s > 0 then
        if c == 0 then return ("%ds"):format(s) end
        return ("%ds %dc"):format(s, c)
    end
    return ("%dc"):format(c)
end

--- The account-wide keep-amount, in copper (0 = not set).
function Gold.AccountKeep()
    return tonumber(ns.db.goldKeep) or 0
end

--- This toon's own keep-amount in copper, or nil when it uses the account one.
--- Stored per character name in ns.db.goldKeepToon; 0 is never stored.
function Gold.ToonKeep()
    local name = (ns.PlayerName and ns.PlayerName()) or ""
    if name == "" or type(ns.db.goldKeepToon) ~= "table" then return nil end
    local copper = tonumber(ns.db.goldKeepToon[name])
    if copper and copper > 0 then return copper end
    return nil
end

--- The keep-amount that applies to this character, in copper (0 = feature off).
--- The character's own amount wins over the account-wide one.
function Gold.Keep()
    return Gold.ToonKeep() or Gold.AccountKeep()
end

--- Where Keep() comes from: "toon", "account", or nil when the rule is off.
function Gold.KeepSource()
    if Gold.ToonKeep() then return "toon" end
    if Gold.AccountKeep() > 0 then return "account" end
    return nil
end

--- Set the account-wide keep-amount from a typed string. Returns copper, or nil
--- when the text could not be read. Empty text turns the account rule off.
function Gold.SetKeep(text)
    local copper = Gold.ParseMoney(text)
    if copper == nil then return nil end
    if copper < 0 then copper = 0 end
    ns.db.goldKeep = copper
    return copper
end

--- Set this character's own keep-amount from a typed string. Returns copper,
--- or nil when the text could not be read or the character is not known yet.
--- 0 or empty clears it, so this toon falls back to the account amount.
function Gold.SetToonKeep(text)
    local copper = Gold.ParseMoney(text)
    if copper == nil then return nil end
    if copper < 0 then copper = 0 end
    local name = (ns.PlayerName and ns.PlayerName()) or ""
    if name == "" then return nil end
    if type(ns.db.goldKeepToon) ~= "table" then ns.db.goldKeepToon = {} end
    if copper > 0 then
        ns.db.goldKeepToon[name] = copper
    else
        ns.db.goldKeepToon[name] = nil
    end
    return copper
end

--- QM-048: the gold target drawn on the chart, in copper (0 = not set). It is a
--- reference mark only -- no verdict, no routing, no mail rule and no keep rule
--- reads it. nil / 0 / absent all mean "no target", never "a target of zero".
function Gold.Target()
    if type(ns.db) ~= "table" then return 0 end
    local copper = tonumber(ns.db.goldTarget)
    if copper and copper > 0 then return copper end
    return 0
end

--- Set the chart target from a typed string ("12g 50s", "150s", "20"). Returns
--- copper, or nil when the text could not be read. Empty or 0 clears it.
function Gold.SetTarget(text)
    local copper = Gold.ParseMoney(text)
    if copper == nil then return nil end
    if copper < 0 then copper = 0 end
    if type(ns.db) ~= "table" then return nil end
    ns.db.goldTarget = copper
    return copper
end

--- What this character is carrying over the keep-amount.
--- Returns excess, carried, keep (all copper).
function Gold.Excess()
    local carried = tonumber(ns.Call("GetMoney")) or 0
    local keep = Gold.Keep()
    if keep <= 0 then return 0, carried, keep end
    local excess = carried - keep
    if excess < 0 then excess = 0 end
    return excess, carried, keep
end

--- Is the character playing the bank alt? The bank alt has no cap: it keeps
--- everything and never mails money out (QM-010).
function Gold.IsBank()
    return ns.Alts ~= nil and ns.Alts.IsMe ~= nil and ns.Alts:IsMe("bank") and true or false
end

--- The friendly line the bank alt gets instead of an excess, with what it is
--- holding: "you are the bank - the stash stays here (12g 40s)".
function Gold.BankLine()
    local carried = tonumber(ns.Call("GetMoney")) or 0
    return ("you are the bank - the stash stays here (%s)"):format(Gold.BoxMoney(carried))
end

--- Fill the Send Mail page with this character's excess, addressed to the bank
--- alt. The player still presses Send.
--- Every user-facing number here is BoxMoney (full fidelity, copper shown):
--- telling someone "1g 78s carried" when they hold 1g 78s 50c makes a
--- balance-minus-one-copper keep impossible to type correctly.
function Gold.MailExcess()
    local bank = ns.Alts and ns.Alts:Bank()
    if not bank or bank == "" then
        return false, "set a bank alt first (/fs)"
    end
    -- The bank alt keeps everything: it is the one place money is allowed to
    -- pile up, so nothing is ever "over the keep" on it (QM-010).
    if Gold.IsBank() then
        return false, Gold.BankLine()
    end
    local excess, carried, keep = Gold.Excess()
    if keep <= 0 then
        return false, "set a keep amount first (/fs)"
    end
    if excess <= 0 then
        return false, ("nothing over the keep amount (%s carried, %s kept) - lower the keep below what you carry")
            :format(ns.Gold.BoxMoney(carried), ns.Gold.BoxMoney(keep))
    end
    return ns.Mail:FillMoney(bank, excess)
end

--- What should ride a Fill mail, in copper, and at most one chat line (QM-010).
--- Only a mail addressed to the bank alt carries money; any other recipient
--- gets none. The bank alt itself never sends money: it gets the friendly line
--- instead of an excess being computed at all.
---
--- QM-014: this used to be silent, twice over. (1) The caller in UI/Main
--- passed the module table as `to` (the function is declared with a dot but was
--- invoked colon-style through pcall), so the recipient never matched the bank
--- alt and the money was dropped without an error; that is why "gold does not
--- ride with Fill" had no message to go with it. (2) An empty surplus returned
--- a bare nil, so a player carrying less than the keep saw nothing happen and
--- no explanation. Both shapes are accepted below, and every refusal a player
--- can act on now carries the exact numbers.
function Gold.FillMailMoney(to, second)
    -- Dot-declared: a caller that mirrors the colon form --
    -- pcall(ns.Gold.FillMailMoney, ns.Gold, to) -- lands the recipient in
    -- `second` and the module table in `to`. Recover instead of comparing a
    -- table against a name (that silent miss is QM-014's root cause).
    if type(to) == "table" then to = second end
    if Gold.IsBank() then return nil, Gold.BankLine() end
    local excess, carried, keep = Gold.Excess()
    -- No keep set: the rule is off, so there is nothing to expect and nothing
    -- to say. (Saying it on every Fill would nag a player who never uses gold.)
    if keep <= 0 then return nil end
    if excess <= 0 then
        return nil, ("no surplus - you carry %s, the keep is %s - lower the keep to ride gold")
            :format(Gold.BoxMoney(carried), Gold.BoxMoney(keep))
    end
    local bank = ns.Alts and ns.Alts:Bank()
    if not bank or bank == "" then
        return nil, ("surplus %s on you - set a bank alt in /fs to send it")
            :format(Gold.BoxMoney(excess))
    end
    if ns.SameToon(to, bank) then return excess end
    return nil, ("surplus %s on you - it rides a Fill mail to %s, not this one")
        :format(Gold.BoxMoney(excess), bank)
end

-- ---------------------------------------------------------------------------
-- QM-026: account gold history. `ns.db.goldHistory` holds one row per sample,
-- { t = <epoch>, total = <copper>, chars = <n> }, oldest first.
--
-- Sample math (the numbers the card fixed, and why):
--   * 15 min between samples (SAMPLE_GAP): PLAYER_MONEY fires on every loot and
--     vendor sale; a row per event would bury the series in noise and the save
--     file in rows. 15 min still catches a farming session's shape.
--   * one row per hour (ROLLUP): a sample in the same clock hour as the last row
--     REPLACES it, so the series is hourly however busy the hour was, and the
--     row keeps the hour's LAST value (the closing balance).
--   * 720 rows (HISTORY_MAX): 720 hourly rows = exactly 30 days, so the "30d"
--     chip is the full store and "all" is 30 days at most.
-- No backfill is possible: a purse is a READING, and history starts at the
-- oldest sample (QM-067 -- the ledger only knows what it has read).
--
-- QM-039/QM-046: every row also carries `per` = { [toonName] = copper }, the
-- breakdown the chart stacks. QM-067: every `per` value comes from the purse
-- ledger AT SAMPLE TIME (the logged-in character refreshed from GetMoney()),
-- and the row carries `source` = "ledger" so a chart never has to guess where
-- its numbers came from. `total` is the purses summed PLUS the optimistic
-- per-toon credits (QM-066, Logic/Credits.lua) and `known` is the purses alone
-- (Gold.SumPer), so a bar and the number above it are one quantity and the
-- purse-only number stays readable next to it.
-- Rows written before 0.25.0 have no `per`: they keep their own `total` and
-- draw as one neutral band, and nothing ever rewrites them.
-- ---------------------------------------------------------------------------

Gold.SAMPLE_GAP = 15 * 60          -- seconds between two samples
Gold.ROLLUP = 3600                 -- one row per this many seconds
Gold.HISTORY_MAX = 720             -- rows kept (720 h = 30 d)
Gold.RANGES = { ["7d"] = 7 * 86400, ["30d"] = 30 * 86400, all = false }
Gold.RANGE_ORDER = { "7d", "30d", "all" }

-- What Sample did lately, read-only for /fac debug.
Gold.sampleInfo = { taken = 0, rolled = 0, limited = 0, combat = 0, empty = 0, refreshed = 0, last = "none yet" }

local function InCombat()
    local fn = rawget(_G, "InCombatLockdown")
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn)
    return ok and v and true or false
end

local function Epoch()
    return (type(time) == "function") and time() or 0
end

-- ------------------------------------------------------------------ QM-067
-- Where gold comes from: Facteur's OWN purse ledger.
--
--   db.purses[key] = { name, copper, at, src }
--
--   key    the character's first word, lowercased -- SameToon's rule, so
--          "Brinwen" and "Brinwen Stonecursed" are ONE character with ONE purse
--          (QM-060's double count is impossible here by construction: there is
--          no second spelling to add)
--   name   the same first word, as the client spelled it (the details row
--          prints this; the surname is not part of the toon)
--   copper the purse, in copper, as read
--   at     the epoch of that read -- every purse is a READING, not a claim
--   src    "live" = read from GetMoney() on the character being played
--
-- The only writer is Gold.PurseRead: GetMoney() for the toon you are on. It
-- runs on the client's three triggers -- PLAYER_LOGIN, PLAYER_MONEY and the
-- sampling tick (Gold.Sample) -- and NOWHERE else: a draw, /fac gold and
-- /fac debug are pure reads, so no view can invent or refresh a reading.
-- With nothing ever read the ledger is empty, and the gold page says so
-- ("no readings yet") instead of showing a guess.
-- ---------------------------------------------------------------------------

--- The ledger's key for a character name: the first word, lowercased.
function Gold.PurseKey(name)
    if type(name) ~= "string" then return nil end
    local first = name:match("^%s*(%S+)")
    if not first then return nil end
    return first:lower()
end

--- The saved purse book, created on first write. nil without a db (never in
--- game).
local function PurseBook(create)
    local db = type(ns.db) == "table" and ns.db or nil
    if not db then return nil end
    local book = db.purses
    if type(book) ~= "table" then
        if not create then return nil end
        book = {}
        db.purses = book
    end
    return book
end

--- A purse this file can use: a real copper amount and a name. A half-written
--- row is not money and is never counted (and is never a 0 either -- an unseen
--- character must not appear at all).
local function PurseValid(entry)
    if type(entry) ~= "table" then return false end
    if tonumber(entry.copper) == nil then return false end
    if type(entry.name) ~= "string" or entry.name == "" then return false end
    return true
end

--- QM-067: read the purse of the character you are on and write it to the
--- ledger. The ONE live read in the addon: GetMoney() is the client's own
--- answer, nothing is interpreted. Returns the saved entry, or nil when the
--- client cannot answer (GetMoney absent or nil) -- in which case the ledger is
--- left exactly as it was.
function Gold.PurseRead(now)
    now = tonumber(now) or Epoch()
    local copper = tonumber(ns.Call("GetMoney"))
    if not copper then
        -- nothing was read, so nothing may claim to be live any more
        Gold.purseInfo = nil
        return nil
    end
    local name = (ns.PlayerName and ns.PlayerName()) or ""
    local key = Gold.PurseKey(name)
    if not key then return nil end
    -- The ledger's display name is the character's FIRST word, the same word its
    -- key is: Forever hands the client "Brinwen Stonecursed" and the details row
    -- (and every fixture) means "Brinwen" -- the surname is not part of the toon.
    local short = name:match("^%s*(%S+)") or name
    local book = PurseBook(true)
    if not book then return nil end
    local entry = book[key]
    if type(entry) ~= "table" then entry = {}; book[key] = entry end
    entry.name = short
    entry.copper = math.floor(math.max(0, copper))
    entry.at = now
    entry.src = "live"
    -- QM-067: which reading is the live one, and when it was taken. Gold.Snapshot
    -- marks a row `live` only when it IS this reading -- an entry written in an
    -- earlier session is a reading with an age, not a live number.
    Gold.purseInfo = { key = key, at = now }
    return entry
end

--- Every saved purse, richest first, as copies (a caller reads the ledger, it
--- never edits the save). Empty table when nothing has been read yet.
function Gold.Purses()
    local out = {}
    local book = PurseBook(false)
    if not book then return out end
    for key, entry in pairs(book) do
        if PurseValid(entry) then
            out[#out + 1] = {
                key = key, name = entry.name,
                copper = math.floor(tonumber(entry.copper) or 0),
                at = tonumber(entry.at), src = entry.src,
            }
        end
    end
    table.sort(out, function(a, b)
        if a.copper == b.copper then
            local la, lb = a.name:lower(), b.name:lower()
            if la == lb then return a.name < b.name end
            return la < lb
        end
        return a.copper > b.copper
    end)
    return out
end

--- One saved purse by name (same-toon rule), or nil when that character has
--- never been read. Read-only.
function Gold.Purse(name)
    local key = Gold.PurseKey(name)
    if not key then return nil end
    local book = PurseBook(false)
    local entry = type(book) == "table" and book[key] or nil
    if not PurseValid(entry) then return nil end
    return {
        key = key, name = entry.name,
        copper = math.floor(tonumber(entry.copper) or 0),
        at = tonumber(entry.at), src = entry.src,
    }
end

--- Copper in the ledger: the purses alone, without the optimistic credits
--- (which Gold.Snapshot adds on top).
function Gold.PurseTotal()
    local total = 0
    for _, entry in ipairs(Gold.Purses()) do total = total + entry.copper end
    return total
end

--- QM-067: how old one purse reading is, in the shortest honest form ("3d",
--- "5h", "12m", "40s"). Every surface that prints a purse prints its age: a
--- reading is not a live number unless it is the character you are on.
function Gold.Age(seconds)
    seconds = tonumber(seconds)
    if not seconds then return nil end
    if seconds < 0 then seconds = 0 end
    if seconds < 60 then return ("%ds"):format(math.floor(seconds)) end
    if seconds < 3600 then return ("%dm"):format(math.floor(seconds / 60)) end
    if seconds < 86400 then return ("%dh"):format(math.floor(seconds / 3600)) end
    return ("%dd"):format(math.floor(seconds / 86400))
end

--- "as of 3d ago" for a purse that is not the character you are on. A reading
--- with no timestamp says so rather than guessing an age.
function Gold.AgeText(at, now)
    at = tonumber(at)
    if not at then return "age unknown" end
    now = tonumber(now) or Epoch()
    return "as of " .. tostring(Gold.Age(now - at) or "?") .. " ago"
end

--- QM-067: the account's gold, from the ledger. One read path for the chart,
--- the detail rows, /fac gold, /fac debug and the mail credit's base, so no two
--- surfaces can disagree. It is a PURE READ: the purse of the character you are
--- on is written by Gold.PurseRead on the client's own triggers (login, money,
--- the sample tick), never by a draw -- so opening the page cannot invent or
--- refresh a reading.
---
--- Returns a table (never nil, never throws):
---   ok       true when the ledger holds at least one purse
---   source   "ledger" | "off"
---                ledger = at least one character has been read
---                off    = nothing has been read yet on this account
---   rows     { { name, copper, at, src, live } }, richest first; `live` is
---            true only for the character you are on whose purse was read from
---            GetMoney in THIS session (Gold.purseInfo), never for an old one
---   per      { [name] = copper }, exactly the characters -- no synthetic key
---   known    copper, exactly the sum of `per` (the purses as they were read)
---   credit   copper the account has credited to its own toons optimistically
---            (QM-066); zero when none is standing
---   creditPer { [toon] = copper } behind `credit`, so a details row can own it
---   total    copper, `known + credit` -- the account as the player reads it
---   chars    characters counted
function Gold.Snapshot()
    local snap = { ok = false, source = "off", rows = {}, per = {}, total = 0, chars = 0 }
    local now = Epoch()
    local me = (ns.PlayerName and ns.PlayerName()) or ""
    local info = Gold.purseInfo
    for _, entry in ipairs(Gold.Purses()) do
        snap.per[entry.name] = entry.copper
        snap.rows[#snap.rows + 1] = {
            name = entry.name, copper = entry.copper,
            at = entry.at, src = entry.src,
            live = (me ~= "" and ns.SameToon(entry.name, me)
                and info ~= nil and info.key == entry.key
                and tonumber(info.at) == entry.at) or false,
        }
    end
    -- QM-066: the credits half of the total. A credit is money this account
    -- mailed to one of its own toons and has not read back yet; the purse that
    -- was read either supersedes it (and it goes) or leaves it standing.
    -- Settled here because this is the file's ONE purse-read path (chart,
    -- details rows, /fac gold and /fac debug all come through it), so no two
    -- surfaces can disagree about whether a credit is still standing.
    if type(ns.Credits) == "table" and type(ns.Credits.Settle) == "function" then
        -- a live read is the truth by definition: only say so when the purse was
        -- read just now, on the character being played
        local live = (info ~= nil and me ~= "" and info.key == Gold.PurseKey(me)) and me or nil
        ns.Silent(ns.Credits.Settle, snap.per, live, now)
    end
    local known = 0
    for _, copper in pairs(snap.per) do known = known + copper end
    -- QM-066: per-character optimistic credit (0 when the module is not there),
    -- exactly the number the total adds on top of the purses.
    local credit, creditPer = 0, nil
    if type(ns.Credits) == "table" and type(ns.Credits.Total) == "function" then
        local okC, sum, per = pcall(ns.Credits.Total)
        if okC then
            credit = math.max(0, math.floor(tonumber(sum) or 0))
            if type(per) == "table" then creditPer = per end
        end
    end
    if creditPer then
        -- the details row that owns a credit carries it, so the rows and the
        -- account total are one sum (the row's own purse is untouched)
        for _, row in ipairs(snap.rows) do
            for name, copper in pairs(creditPer) do
                if ns.SameToon(row.name, name) then
                    row.credit = (tonumber(row.credit) or 0) + copper
                end
            end
        end
    end
    snap.known = known
    snap.credit = credit
    snap.creditPer = creditPer
    snap.total = known + credit
    snap.chars = #snap.rows
    snap.source = snap.chars > 0 and "ledger" or "off"
    snap.ok = snap.chars > 0
    table.sort(snap.rows, function(a, b)
        if a.copper == b.copper then
            local la, lb = a.name:lower(), b.name:lower()
            if la == lb then return a.name < b.name end
            return la < lb
        end
        return a.copper > b.copper
    end)
    return snap
end

--- The copper total and the number of characters behind a `per` map. Every
--- sample's `total` is exactly this sum, so the stacked bar and the number in
--- the title band cannot disagree (QM-039).
function Gold.SumPer(per)
    local total, chars = 0, 0
    if type(per) == "table" then
        for _, copper in pairs(per) do
            local c = tonumber(copper)
            if c then total = total + c; chars = chars + 1 end
        end
    end
    return total, chars
end

--- The account total in copper and how many characters back it -- the purse
--- ledger's view, the same numbers Gold.Snapshot hands the chart (QM-067).
function Gold.Total()
    local snap = Gold.Snapshot()
    return snap.total, snap.chars
end

--- QM-066: copper the account has credited to its own toons optimistically,
--- read from Logic/Credits.lua. Zero when that module is not there, so every
--- caller keeps working on a tree without it. It is part of `Gold.Total`
--- already; this accessor exists for a caller that needs the split.
function Gold.Credit(now)
    local credits = ns.Credits
    if type(credits) ~= "table" or type(credits.Total) ~= "function" then return 0 end
    local ok, total = pcall(credits.Total, now)
    if not ok then return 0 end
    total = math.floor(tonumber(total) or 0)
    if total < 0 then total = 0 end
    return total
end

--- Take one sample of the account total. Dot-declared like the rest of this
--- table: a colon call (`ns.Gold:Sample(now)`) lands the module in `now`, so a
--- table there is read as "the real argument is the second one".
--- Returns the row and "new" / "rolled", or nil and why it did not sample:
--- "combat", "rate" (inside the 15 minutes) or "no readings" (the ledger is
--- empty AND the client cannot answer GetMoney -- QM-067 never samples a
--- number it cannot source).
function Gold.Sample(now, second)
    if type(now) == "table" then now = second end
    now = tonumber(now) or Epoch()
    local info = Gold.sampleInfo
    if type(ns.db) ~= "table" then return nil, "no db" end
    -- QM-067: the sampling tick is one of the three triggers that refresh this
    -- character's purse in the ledger, and it runs BEFORE the combat and rate
    -- gates: the purse moved even when the fight will not let a row be written.
    Gold.PurseRead(now)
    if InCombat() then
        info.combat, info.last, Gold.pendingCombat = info.combat + 1, "combat", true
        return nil, "combat"
    end
    -- QM-067: every `per` value is the purse ledger at sample time (the
    -- logged-in character refreshed from the live purse). Nothing is invented,
    -- so a sample can only ever hold what Facteur has actually read.
    local snap = Gold.Snapshot()
    if not snap.ok then
        info.empty, info.last = info.empty + 1, "no readings"
        return nil, "no readings"
    end
    local per, chars = snap.per, snap.chars
    if type(ns.db.goldHistory) ~= "table" then ns.db.goldHistory = {} end
    local hist = ns.db.goldHistory
    local lastRow = hist[#hist]
    local lastT = type(lastRow) == "table" and tonumber(lastRow.t) or nil
    if lastT and now - lastT < Gold.SAMPLE_GAP then
        info.limited, info.last = info.limited + 1, "rate"
        return nil, "rate"
    end
    Gold.pendingCombat = false
    -- QM-066: the sampled total is the account total -- the purses that were
    -- read PLUS the optimistic credit the account is still standing behind, so
    -- mailing yourself does not punch a hole in the series. `per` stays the
    -- purses as read (a character's own number is true) and `known` is their
    -- sum, so the difference between the bar and its segments is explainable.
    local row = { t = now, total = snap.total, known = snap.known, credit = snap.credit,
        chars = chars, per = per, source = snap.source }
    local how = "new"
    if lastT and math.floor(now / Gold.ROLLUP) == math.floor(lastT / Gold.ROLLUP) then
        hist[#hist] = row            -- same clock hour: replace, never append
        how = "rolled"
        info.rolled = info.rolled + 1
    else
        hist[#hist + 1] = row
        info.taken = info.taken + 1
    end
    while #hist > Gold.HISTORY_MAX do table.remove(hist, 1) end
    info.last = how
    return row, how
end

--- QM-066: the credit just changed (a send was recorded). The newest row may
--- have been written a moment BEFORE it -- the purses already down, the credit
--- not known yet -- which is exactly the fake cliff the player reported
--- (PLAYER_MONEY and MAIL_SEND_SUCCESS race, and either can arrive first). So
--- re-read the source and rewrite that row IN PLACE: the same `t`, so history
--- does not move; a credit does not change the account total, only how much of
--- it is a purse and how much is optimism. Outside the sample gap nothing is
--- touched -- an older row is a picture of its own moment, and the next sample
--- tells the truth in its own bucket.
function Gold.Refresh(now)
    now = tonumber(now) or Epoch()
    local hist = type(ns.db) == "table" and ns.db.goldHistory or nil
    if type(hist) ~= "table" then return nil, "no history" end
    local last = hist[#hist]
    local lastT = type(last) == "table" and tonumber(last.t) or nil
    if not lastT then return nil, "no row" end
    if (now - lastT) > Gold.SAMPLE_GAP then return nil, "old row" end
    local snap = Gold.Snapshot()
    if not snap.ok then return nil, "no source" end
    local row = { t = lastT, total = snap.total, known = snap.known,
        credit = snap.credit, chars = snap.chars, per = snap.per, source = snap.source }
    hist[#hist] = row
    Gold.sampleInfo.refreshed = (Gold.sampleInfo.refreshed or 0) + 1
    return row, "refreshed"
end

--- Rows inside `range` ("7d" / "30d" / "all", default "all"), oldest first,
--- with { min, max, avg, count, oldest, newest } over their totals (all 0 when
--- there are none). `now` defaults to the clock; the window is [now - span, now].
function Gold.History(range, now)
    local span = Gold.RANGES[range or "all"]
    now = tonumber(now) or Epoch()
    local rows, lo, hi, sum = {}, nil, nil, 0
    local hist = type(ns.db) == "table" and ns.db.goldHistory
    if type(hist) == "table" then
        for _, row in ipairs(hist) do
            local t = type(row) == "table" and tonumber(row.t) or nil
            local v = type(row) == "table" and tonumber(row.total) or nil
            if t and v and (not span or (t >= now - span and t <= now)) then
                rows[#rows + 1] = row
                if not lo or v < lo then lo = v end
                if not hi or v > hi then hi = v end
                sum = sum + v
            end
        end
    end
    local n = #rows
    return rows, {
        min = lo or 0, max = hi or 0, count = n,
        avg = n > 0 and math.floor(sum / n) or 0,
        oldest = n > 0 and rows[1].t or nil,
        newest = n > 0 and rows[n].t or nil,
    }
end

-- --------------------------------------------------- QM-065: the hourly grid
-- The sampler only runs while the client is up (`SAMPLE_GAP`/`ROLLUP` above),
-- so a long absence is a HOLE in the series, not a run of zeroes: the player
-- asked for the hole filled with whatever was there before, and this is that.
-- Every hour of the window AFTER the first reading repeats the most recent
-- total, flagged `carried`.
--
-- A carried hour is an INFERENCE, never a measurement: gold can move while
-- logged off (an auction sale lands in the mail), so the flag rides on the
-- point, the projection refuses to fit it (constant values would drag every
-- slope toward flat) and /fac debug counts it. The chart draws it exactly like
-- a sample -- the player asked for the hole filled, not for a legend about it.

--- The hour a timestamp belongs to (the sampler's own ROLLUP bucket).
local function HourOf(t)
    t = tonumber(t) or 0
    return math.floor(t / Gold.ROLLUP) * Gold.ROLLUP
end

--- One point of the series: the bucket's hour, the value, and where it came
--- from. A carried point keeps the whole row it repeats (`per`, `known`,
--- `credit`, `chars`) so a carried bar stacks in the same proportions as the
--- bar it was carried from, and `sampleT` names the reading it speaks for.
local function Point(row, t, carried)
    return {
        t = t, total = tonumber(row.total), carried = carried and true or false,
        source = carried and "carried" or "sample",
        per = row.per, known = row.known, credit = row.credit,
        chars = row.chars, sampleT = tonumber(row.t),
    }
end

--- QM-065: every clock hour of `range` ("7d" / "30d" / "all"), oldest first:
---   { t = <bucket epoch>, total = <copper>|nil, carried = <bool>,
---     source = "sample" | "carried", per, known, credit, chars, sampleT }
--- `total` is nil for a bucket with nothing to carry (every hour before the
--- window's first reading): that is the start of the world, not a hole, and the
--- chart marks it with its no-sample dash. A bucket that holds a reading is
--- `sample`; every later bucket without one repeats the most recent reading and
--- is `carried`. The series is ACCOUNT-WIDE -- one total per point, never a
--- per-character series -- and `all` opens at the oldest reading itself (there
--- is nothing before it to draw).
function Gold.Series(range, now)
    now = tonumber(now) or Epoch()
    local span = Gold.RANGES[range or "all"]
    local hist = type(ns.db) == "table" and ns.db.goldHistory or nil
    if type(hist) ~= "table" then return {} end
    -- Only a row with a timestamp and a number can be a bucket.
    local rows = {}
    for _, row in ipairs(hist) do
        local t = type(row) == "table" and tonumber(row.t) or nil
        if t and tonumber(row.total) then rows[#rows + 1] = row end
    end
    if #rows == 0 then return {} end
    local startT = HourOf(span and (now - span) or rows[1].t)
    local endT = HourOf(now)
    if endT < startT then return {} end
    local out, carry, ri = {}, nil, 1
    -- Rows older than the window are not a carry origin: their value was true a
    -- week ago, and painting it into this window's first hours would claim a
    -- reading this range never had.
    while rows[ri] and HourOf(rows[ri].t) < startT do ri = ri + 1 end
    for t = startT, endT, Gold.ROLLUP do
        local row
        while rows[ri] do
            local h = HourOf(rows[ri].t)
            if h > t then break end
            if h == t then row = rows[ri] else carry = rows[ri] end
            ri = ri + 1
        end
        if row then
            out[#out + 1] = Point(row, t, false)
            carry = row                 -- this reading is what the next hours repeat
        elseif carry then
            out[#out + 1] = Point(carry, t, true)
        else
            out[#out + 1] = { t = t, total = nil, carried = false, source = nil }
        end
    end
    return out
end

--- QM-065: the series the PLOT draws -- the window grid with its leading
--- no-reading hours dropped. Those hours are the start of the world, not a gap;
--- keeping them would pad a fresh account's page with a dead third of dashes,
--- and the plot has always opened where the data starts. The no-sample dash
--- keeps its meaning for a bucket the data layer really could not fill.
function Gold.SeriesDrawn(range, now)
    local series = Gold.Series(range, now)
    local first = 1
    while series[first] and series[first].total == nil do first = first + 1 end
    if first <= 1 then return series end
    local kept = {}
    for i = first, #series do kept[#kept + 1] = series[i] end
    return kept
end

--- QM-065: the drawn series of `range` and its inference count -- the numbers
--- /fac debug's goldgraph line and the projection's "(+N carried)" report, so
--- no two surfaces count the carry differently. `drawn` counts the plot's own
--- window (leading no-reading hours trimmed); without it, the whole range grid.
function Gold.SeriesInfo(range, now, drawn)
    local series = drawn and Gold.SeriesDrawn(range, now) or Gold.Series(range, now)
    local carried = 0
    for _, p in ipairs(series) do if p.carried then carried = carried + 1 end end
    return carried, #series, series
end

-- ------------------------------------------------- QM-063: time to target
-- The projection is a least-squares fit of the sampled TOTAL against the real
-- sample timestamps. It is deliberately NOT a fit against the bucket index: a
-- sample is taken per session/roll, not per bucket, so two points three days
-- apart and two points a minute apart must not weigh the same. Buckets with no
-- sample never enter the fit at all -- an absent hour is not 0 gold, and a
-- series with a hole in it must answer the same slope as the same points
-- without the hole.
--
-- Nothing here draws, writes the db or remembers a slope: the chart calls it
-- on every draw and formats the answer (UI/GoldGraph.ProjectionText).
Gold.PROJ_MIN_SAMPLES = 3        -- two points are a line, not a trend
Gold.PROJ_MIN_SPAN = 6 * 3600    -- under six hours the fit is noise
Gold.PROJ_NOISE = 100            -- copper per DAY per character: 1 silver
Gold.PROJ_YEAR = 365 * 86400     -- the display stops here ("over a year")

--- Least squares slope of total against time, in copper per hour, over `rows`
--- (n >= 2, oldest first). nil when every sample shares one timestamp.
--- x is hours since the OLDEST sample, so the sums stay small and exact-ish
--- against epoch seconds; the slope is unaffected by that shift.
local function SlopePerHour(rows)
    local n = #rows
    if n < 2 then return nil end
    local t0 = tonumber(rows[1].t)
    if not t0 then return nil end
    local sx, sv = 0, 0
    for i = 1, n do
        sx = sx + (tonumber(rows[i].t) - t0) / 3600
        sv = sv + tonumber(rows[i].total)
    end
    local mx, mv = sx / n, sv / n
    local sxx, sxy = 0, 0
    for i = 1, n do
        local dx = (tonumber(rows[i].t) - t0) / 3600 - mx
        local dv = tonumber(rows[i].total) - mv
        sxx = sxx + dx * dx
        sxy = sxy + dx * dv
    end
    if sxx <= 0 then return nil end
    return sxy / sxx
end

--- QM-063: where the account is heading, from the samples already taken.
--- Returns { state, etaSeconds, ratePerDay, samples, spanHours, current, target,
--- chars, carried, points }. `state` is "reached" / "flat" / "falling" /
--- "insufficient" / "ready"; `etaSeconds` is nil unless there is a usable
--- positive slope (and a target above the current total). Pure: reads the
--- series and the saved target, never writes either, and caches nothing across
--- ranges.
---
--- QM-065: `carried` / `points` are the drawn series' inference count (see
--- Gold.SeriesInfo) -- reported in the line, never fitted. The fit is over the
--- MEASURED rows only: a carried point repeats a value it already contains, so
--- feeding it to least squares adds no slope information and drags every answer
--- toward flat. The guards below (samples, span) count measured rows for the
--- same reason: eighteen carried hours are not eighteen readings.
function Gold.Projection(range, now)
    now = tonumber(now) or Epoch()
    local rows = Gold.History(range, now)   -- the rows only; the min/max stats play no part in the fit
    local carried, points = Gold.SeriesInfo(range, now)
    local target = Gold.Target()
    local n = #rows
    local last = n > 0 and rows[n] or nil
    local first = n > 0 and rows[1] or nil
    local current = type(last) == "table" and tonumber(last.total) or 0
    local chars = type(last) == "table" and tonumber(last.chars) or 0
    if not chars or chars < 1 then chars = 1 end
    local span = 0
    if type(last) == "table" and type(first) == "table" then
        span = (tonumber(last.t) or 0) - (tonumber(first.t) or 0)
        if span < 0 then span = 0 end
    end
    local out = {
        state = "insufficient", etaSeconds = nil, ratePerDay = 0,
        samples = n, spanHours = span / 3600, current = current, target = target,
        chars = chars,
        -- QM-065: how much of the drawn window is inference, for the line and
        -- for /fac debug. Never an input to the slope.
        carried = carried or 0, points = points or 0,
    }
    local slope = SlopePerHour(rows)          -- copper per hour
    if slope then out.ratePerDay = slope * 24 end
    -- "reached" only means something with a target: no target, no verdict.
    if target > 0 and current >= target then
        out.state, out.etaSeconds = "reached", 0
        return out
    end
    if not slope or n < Gold.PROJ_MIN_SAMPLES or span < Gold.PROJ_MIN_SPAN then
        out.state, out.etaSeconds = "insufficient", nil
        return out
    end
    -- A drift under a silver a day per character is rounding, not income: it
    -- must never project a number (one copper a day is 3400 years).
    local rate, noise = out.ratePerDay, Gold.PROJ_NOISE * chars
    if rate >= noise - 1e-6 then
        out.state = "ready"
        if target > current then
            local eta = (target - current) / slope   -- hours
            if eta < 0 then eta = 0 end
            out.etaSeconds = eta * 3600
        end
    elseif rate <= -(noise - 1e-6) then
        out.state, out.etaSeconds = "falling", nil
    else
        out.state, out.etaSeconds = "flat", nil
    end
    return out
end

--- Downsample `rows` to at most `n` bars. Rows are cut into `n` contiguous runs
--- by position and each run is drawn as its LAST row (the closing balance), so
--- the final bar is always the final value. `merged` says how many rows a bar
--- stands for. n >= #rows returns every row unchanged. `per` rides along: a bar
--- is a row, and a row's breakdown is part of what it says (QM-039).
---
--- QM-065: the same call downsamples `Gold.Series`, so a run is a run of HOURS
--- and the bar wears the last hour's `carried` flag. `samples` counts the
--- readings in the run (`merged` counts buckets), so a tooltip can say "closing
--- value of 3 samples" without counting carried hours as readings.
local function BucketRow(row, merged, samples)
    return { t = row.t, total = row.total, chars = row.chars, per = row.per,
        merged = merged, samples = samples, known = row.known, credit = row.credit,
        carried = row.carried and true or false, sampleT = row.sampleT }
end

function Gold.Bucket(rows, n)
    local out = {}
    rows = type(rows) == "table" and rows or {}
    n = math.floor(tonumber(n) or 0)
    local count = #rows
    if n < 1 or count == 0 then return out end
    if count <= n then
        for i, row in ipairs(rows) do
            out[i] = BucketRow(row, 1, row.carried and 0 or 1)
        end
        return out
    end
    local from = 1
    for i = 1, n do
        local upto = math.floor(i * count / n)
        if upto < from then upto = from end
        local row = rows[upto]
        local samples = 0
        for k = from, upto do
            if not rows[k].carried then samples = samples + 1 end
        end
        out[#out + 1] = BucketRow(row, upto - from + 1, samples)
        from = upto + 1
    end
    return out
end

--- "1,234g 56s" (gold with thousands commas, silver only when there is some);
--- under 1g: "56s 3c" / "3c". goldOnly: "1,234g" for an axis label.
function Gold.Coin(copper, goldOnly)
    copper = math.floor(tonumber(copper) or 0)
    if copper < 0 then copper = 0 end
    local g = math.floor(copper / 10000)
    local s = math.floor(copper / 100) % 100
    local c = copper % 100
    local digits = tostring(g)
    while true do
        local grouped, hits = digits:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
        digits = grouped
        if hits == 0 then break end
    end
    if goldOnly then return digits .. "g" end
    if g > 0 then
        if s > 0 then return digits .. "g " .. s .. "s" end
        return digits .. "g"
    end
    if s > 0 then
        if c > 0 then return s .. "s " .. c .. "c" end
        return s .. "s"
    end
    return c .. "c"
end

--- "2026-11-30 12:05" for a row's time (the epoch itself when date() is absent).
function Gold.Stamp(t)
    t = tonumber(t)
    if not t then return "?" end
    if type(date) == "function" then
        local ok, text = pcall(date, "%Y-%m-%d %H:%M", t)
        if ok and type(text) == "string" then return text end
    end
    return tostring(t)
end

ns.Gold = Gold
