-- Logic/Gold.lua
-- Gold across the account, and the "keep X on each toon" rule.
--
-- QM-046: gold AMOUNTS come from Syndicator, and only from Syndicator. This
-- file keeps no purse of its own, writes no SavedVariables amount and never
-- remembers a number between sessions: the per-toon ledger QM-026 built (and
-- the login / money / logout hooks that fed it) is gone on purpose. Every
-- read goes through the installed Syndicator's own read-only API
-- (AddOns/Syndicator/API/Main.lua: GetAllCharacters / GetByCharacterFullName)
-- plus a live GetMoney() for the character you are on. With
-- Syndicator absent there is NO amount at all -- an honest absence beats a
-- guess (Gold.Snapshot answers source = "off" and the gold tab says so).
-- QM-050: characters are the WHOLE account here. Forever has no account-bank
-- purse, so none is read, counted or shown.
--
-- The keep rule stays a rule, not tracking: keep on each toon / keep on this
-- toon are read back from ns.db.goldKeep / ns.db.goldKeepToon and nothing
-- writes a purse anywhere. Nothing here moves money by itself either: the
-- excess is only ever written into the Send Mail fields for the bank alt, and
-- the player presses Send.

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
-- No backfill is possible: Syndicator only knows what each toon last reported.
--
-- QM-039/QM-046: every row also carries `per` = { [toonName] = copper }, the
-- breakdown the chart stacks. Since QM-046 every `per` value is read from
-- Syndicator AT SAMPLE TIME (the logged-in character from GetMoney()), and the
-- row carries `source` = "syndicator" | "live" so a chart never has to guess
-- where its numbers came from. `total` is exactly the sum of `per`
-- (Gold.SumPer), so the stacked bar and the number above it are one quantity.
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

-- ------------------------------------------------------------------ QM-046
-- Where gold comes from: Syndicator's own read-only API, plus a live GetMoney()
-- for the character you are on. Nothing in this section writes a number.
-- ---------------------------------------------------------------------------

--- The Syndicator API table gold needs, or nil when it is not on this client
--- (or has not loaded yet -- Facteur loads first, alphabetically).
--- Read through rawget and never through ns.Call: a rawget walk costs nothing,
--- so an absent Syndicator does not leave a "missing API" mark in the counters
--- /fac debug reports.
local function MoneyAPI()
    local synd = rawget(_G, "Syndicator")
    local api = type(synd) == "table" and synd.API or nil
    if type(api) ~= "table" then return nil end
    if type(api.GetAllCharacters) ~= "function" then return nil end
    if type(api.GetByCharacterFullName) ~= "function" then return nil end
    return api
end

--- One character's recorded gold, from Syndicator's character record.
--- Every failure -- no record, a record whose `money` is nil, an API that
--- throws -- is nil ("no amount for that character"), never a 0: a made-up 0
--- reads as a real empty purse and cannot be told apart from one.
local function RecordMoney(api, fullName)
    if type(fullName) ~= "string" or fullName == "" then return nil end
    local ok, record = ns.Silent(api.GetByCharacterFullName, fullName)
    if not ok or type(record) ~= "table" then return nil end
    local money = tonumber(record.money)
    if not money then return nil end
    return math.floor(money)
end

--- QM-060: has this character already been counted? The same toon reaches this
--- file as "Brinwen", "Brinwen Stonecursed" or "Brinwen-Forever" depending on
--- the source, and one toon is one toon (SameToon's rule: the first word
--- decides). A strict string compare let a surname double-count the purse the
--- player is carrying.
function Gold.SeenName(seen, name)
    if type(seen) ~= "table" or type(name) ~= "string" or name == "" then return false end
    if seen[name:lower()] then return true end
    local first = name:match("^(%S+)")
    return first ~= nil and seen[first:lower()] == true
end

--- QM-046: the account's gold, read fresh from Syndicator every call. One read
--- path for the chart, the detail rows, /fac gold and /fac debug, so no two
--- surfaces can disagree.
---
--- Returns a table (never nil, never throws):
---   ok       true when at least one amount was read
---   source   "syndicator" | "live" | "off"
---                syndicator = at least one character record answered
---                live       = only this character's purse could be read
---                off        = nothing answered: Syndicator is absent
---   rows     { { name, fullName, copper, live } }, richest first; `live` is
---            true for the character you are on (a GetMoney read)
---   per      { [name] = copper }, exactly the characters -- no synthetic key
---   total    copper, exactly the sum of `per`
---   chars    characters counted
function Gold.Snapshot()
    local snap = { ok = false, source = "off", rows = {}, per = {}, total = 0, chars = 0 }
    local me = (ns.PlayerName and ns.PlayerName()) or ""
    local purse = tonumber(ns.Call("GetMoney"))
    local api = MoneyAPI()
    if not api then
        -- QM-046: no Syndicator, no amounts. There is deliberately NO fallback
        -- to a number QM remembers -- a guess is worse than an honest absence.
        return snap
    end
    local okList, names = ns.Silent(api.GetAllCharacters)
    if not okList or type(names) ~= "table" then names = {} end
    local live, records, seen = 0, 0, {}
    for _, fullName in ipairs(names) do
        if type(fullName) == "string" and fullName ~= "" then
            -- GetByCharacterFullName keys are "Name-NormalizedRealm"; the
            -- character name is the part before the first dash.
            local name = fullName:match("^([^%-]+)") or fullName
            local key = name:lower()
            if name ~= "" and not seen[key] then
                seen[key] = true
                local isMe = me ~= "" and ns.SameToon(name, me) or false
                local copper
                if isMe and purse then
                    copper = math.floor(purse)
                    live = live + 1
                else
                    copper = RecordMoney(api, fullName)
                    if copper then records = records + 1 end
                end
                if copper then
                    snap.per[name] = copper
                    snap.rows[#snap.rows + 1] = {
                        name = name, fullName = fullName,
                        copper = copper, live = isMe and purse ~= nil or false,
                    }
                end
            end
        end
    end
    -- Syndicator with no record for the character you are on is not a reason to
    -- invent one, but the purse IS readable: a live row, flagged as such.
    -- QM-060: the comparison is SameToon's, not a string equality -- a character
    -- with a surname ("Brinwen Stonecursed") answered a Syndicator key of
    -- "Brinwen-Forever" as a DIFFERENT character and the purse was counted
    -- twice, which reads as an account total 17g too high.
    if me ~= "" and purse and not Gold.SeenName(seen, me) then
        live = live + 1
        snap.per[me] = math.floor(purse)
        snap.rows[#snap.rows + 1] = { name = me, copper = math.floor(purse), live = true }
    end
    -- QM-060: the ledger's own "next purse read". A destination whose purse now
    -- covers what was mailed to it has received it, so that transfer is done and
    -- leaves the ledger; one whose mail would have expired is dropped with a
    -- chat line. Both live here because this is the file's ONE purse-read path
    -- (chart, details rows, /fac gold and /fac debug all come through it), so no
    -- two surfaces can disagree about whether a transfer is still open.
    if type(ns.Transfers) == "table" and type(ns.Transfers.Settle) == "function" then
        ns.Silent(ns.Transfers.Settle, snap.per)
    end
    local total = 0
    for _, copper in pairs(snap.per) do total = total + copper end
    snap.total = total
    snap.chars = #snap.rows
    if records > 0 then
        snap.source = "syndicator"
    elseif live > 0 then
        snap.source = "live"
    end
    snap.ok = (records + live) > 0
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

--- The account total in copper and how many characters back it -- Syndicator's
--- view, the same numbers Gold.Snapshot hands the chart (QM-046).
function Gold.Total()
    local snap = Gold.Snapshot()
    return snap.total, snap.chars
end

--- QM-060: copper the account has mailed to itself and not collected yet, read
--- from the transfer ledger (Logic/Transfers.lua). Zero when that module is not
--- there, so every caller keeps working on a tree without it.
function Gold.InTransit(now)
    local transfers = ns.Transfers
    if type(transfers) ~= "table" or type(transfers.InTransit) ~= "function" then return 0 end
    local ok, copper = pcall(transfers.InTransit, now)
    if not ok then return 0 end
    copper = math.floor(tonumber(copper) or 0)
    if copper < 0 then copper = 0 end
    return copper
end

--- Take one sample of the account total. Dot-declared like the rest of this
--- table: a colon call (`ns.Gold:Sample(now)`) lands the module in `now`, so a
--- table there is read as "the real argument is the second one".
--- Returns the row and "new" / "rolled", or nil and why it did not sample:
--- "combat", "rate" (inside the 15 minutes), "empty" (no amount known yet) or
--- "no syndicator" (the source itself is missing -- QM-046 never samples a
--- number it cannot source).
function Gold.Sample(now, second)
    if type(now) == "table" then now = second end
    now = tonumber(now) or Epoch()
    local info = Gold.sampleInfo
    if type(ns.db) ~= "table" then return nil, "no db" end
    if InCombat() then
        info.combat, info.last, Gold.pendingCombat = info.combat + 1, "combat", true
        return nil, "combat"
    end
    -- QM-046: every `per` value is read from Syndicator at sample time (the
    -- logged-in character from the live purse). Nothing is remembered, so a
    -- sample can only ever hold what the source said at that moment.
    local snap = Gold.Snapshot()
    if not snap.ok then
        local why = snap.source == "off" and "no syndicator" or "empty"
        info.empty, info.last = info.empty + 1, why
        return nil, why
    end
    local per, total, chars = snap.per, snap.total, snap.chars
    if type(ns.db.goldHistory) ~= "table" then ns.db.goldHistory = {} end
    local hist = ns.db.goldHistory
    local lastRow = hist[#hist]
    local lastT = type(lastRow) == "table" and tonumber(lastRow.t) or nil
    if lastT and now - lastT < Gold.SAMPLE_GAP then
        info.limited, info.last = info.limited + 1, "rate"
        return nil, "rate"
    end
    Gold.pendingCombat = false
    -- QM-060: the sampled total carries money the account has mailed to itself.
    -- `per` stays the purses as read -- a character's own number is true -- and
    -- the difference is what the chart draws as a cap on top of the stack.
    local transit = Gold.InTransit(now)
    local row = { t = now, total = total + transit, known = total, inTransit = transit,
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

--- QM-060: the transfer ledger just changed (a send was recorded). The newest
--- row may have been written a moment BEFORE it -- the purses already down, the
--- transit not known yet -- which is exactly the fake cliff the player reported
--- (PLAYER_MONEY and MAIL_SEND_SUCCESS race, and either can arrive first). So
--- re-read the source and rewrite that row IN PLACE: the same `t`, so history
--- does not move; a transfer does not change the adjusted total, only how it is
--- split between purses and money in transit. Outside the sample gap nothing is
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
    local transit = Gold.InTransit(now)
    local row = { t = lastT, total = snap.total + transit, known = snap.total,
        inTransit = transit, chars = snap.chars, per = snap.per, source = snap.source }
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

--- Downsample `rows` to at most `n` bars. Rows are cut into `n` contiguous runs
--- by position and each run is drawn as its LAST row (the closing balance), so
--- the final bar is always the final value. `merged` says how many rows a bar
--- stands for. n >= #rows returns every row unchanged. `per` rides along: a bar
--- is a row, and a row's breakdown is part of what it says (QM-039).
function Gold.Bucket(rows, n)
    local out = {}
    rows = type(rows) == "table" and rows or {}
    n = math.floor(tonumber(n) or 0)
    local count = #rows
    if n < 1 or count == 0 then return out end
    if count <= n then
        for i, row in ipairs(rows) do
            out[i] = { t = row.t, total = row.total, chars = row.chars, per = row.per, merged = 1,
                known = row.known, inTransit = row.inTransit }
        end
        return out
    end
    local from = 1
    for i = 1, n do
        local upto = math.floor(i * count / n)
        if upto < from then upto = from end
        local row = rows[upto]
        out[#out + 1] = { t = row.t, total = row.total, chars = row.chars, per = row.per,
            merged = upto - from + 1, known = row.known, inTransit = row.inTransit }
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
