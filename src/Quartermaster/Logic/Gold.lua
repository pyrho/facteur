-- Logic/Gold.lua
-- Gold across the account, and the "keep X on each toon" rule.
--
-- Every character records its own purse when it logs in and whenever its money
-- changes (PLAYER_MONEY). The ledger is account wide, keyed by the character's
-- full name, so it survives logging around. Nothing here moves money by
-- itself: the excess is only ever written into the Send Mail fields for the
-- bank alt, and the player presses Send.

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

--- Write this character's purse into the ledger. Returns the copper read.
--- `copper` lets a caller that already read the purse hand it over instead of
--- asking GetMoney twice (QM-039's sampler does).
---
--- QM-039: ns.db.gold IS the per-toon ledger the gold chart stacks: one
--- last-known purse + the epoch it was seen, per character name, never pruned
--- (a toon seen once keeps its band forever). No second ledger was added: a
--- parallel copy would drift from the one the keep rule and the who-is-who
--- boxes already read.
function Gold.Record(copper)
    local name = (ns.PlayerName and ns.PlayerName()) or ""
    if name == "" then return nil end
    local money = tonumber(copper)
    if not money then money = tonumber(ns.Call("GetMoney")) end
    -- An unreadable purse writes nothing: a made-up 0 would put a character in
    -- the ledger with no gold and no way to tell it apart from a real empty one.
    if not money then return nil end
    money = math.floor(money)
    if type(ns.db.gold) ~= "table" then ns.db.gold = {} end
    ns.db.gold[name] = {
        copper = money,
        at = (type(time) == "function") and time() or true,
    }
    return money
end

--- Every known character, richest first. Returns rows, totalCopper.
function Gold.Ledger()
    local rows, total = {}, 0
    local me = (ns.PlayerName and ns.PlayerName()) or ""
    if type(ns.db.gold) == "table" then
        for name, record in pairs(ns.db.gold) do
            local copper = tonumber(type(record) == "table" and record.copper) or 0
            total = total + copper
            rows[#rows + 1] = {
                name = name, copper = copper,
                at = type(record) == "table" and record.at or nil,
                isMe = ns.SameToon(name, me),
            }
        end
    end
    table.sort(rows, function(a, b)
        if a.copper == b.copper then return a.name:lower() < b.name:lower() end
        return a.copper > b.copper
    end)
    return rows, total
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
        return false, "set a bank alt first (/qms)"
    end
    -- The bank alt keeps everything: it is the one place money is allowed to
    -- pile up, so nothing is ever "over the keep" on it (QM-010).
    if Gold.IsBank() then
        return false, Gold.BankLine()
    end
    local excess, carried, keep = Gold.Excess()
    if keep <= 0 then
        return false, "set a keep amount first (/qms)"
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
        return nil, ("surplus %s on you - set a bank alt in /qms to send it")
            :format(Gold.BoxMoney(excess))
    end
    if ns.SameToon(to, bank) then return excess end
    return nil, ("surplus %s on you - it rides a Fill mail to %s, not this one")
        :format(Gold.BoxMoney(excess), bank)
end

-- ---------------------------------------------------------------------------
-- QM-026: account gold history. `ns.db.gold` stays what it was -- one purse
-- snapshot per character. `ns.db.goldHistory` is the new part: one row per
-- sample, { t = <epoch>, total = <copper>, chars = <n> }, oldest first.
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
-- No backfill is possible: the ledger only knows what each toon last reported.
--
-- QM-039: every row also carries `per` = { [toonName] = copper }, the breakdown
-- the chart stacks -- this toon refreshed from the live purse, every other one
-- from the ledger. `total` is exactly the sum of `per` (Gold.SumPer), so the
-- stacked bar and the number above it are the same quantity. Rows written
-- before 0.25.0 have no `per`: they keep their own `total` and draw as one
-- neutral band, and nothing ever rewrites them.
-- ---------------------------------------------------------------------------

Gold.SAMPLE_GAP = 15 * 60          -- seconds between two samples
Gold.ROLLUP = 3600                 -- one row per this many seconds
Gold.HISTORY_MAX = 720             -- rows kept (720 h = 30 d)
Gold.RANGES = { ["7d"] = 7 * 86400, ["30d"] = 30 * 86400, all = false }
Gold.RANGE_ORDER = { "7d", "30d", "all" }

-- What Sample did lately, read-only for /qm debug.
Gold.sampleInfo = { taken = 0, rolled = 0, limited = 0, combat = 0, empty = 0, last = "none yet" }

local function InCombat()
    local fn = rawget(_G, "InCombatLockdown")
    if type(fn) ~= "function" then return false end
    local ok, v = pcall(fn)
    return ok and v and true or false
end

local function Epoch()
    return (type(time) == "function") and time() or 0
end

--- QM-039: one sample's per-character breakdown, name -> copper.
--- The ledger (ns.db.gold) read as a flat map, with THIS character refreshed
--- from the purse it carries right now -- the client can only read the money of
--- the character that is logged in, so every other toon's number is the last
--- one it reported. A toon the ledger never saw has NO key (not a zero).
function Gold.Per(charCopper)
    local per = {}
    if type(ns.db) == "table" and type(ns.db.gold) == "table" then
        for name, record in pairs(ns.db.gold) do
            local copper = type(record) == "table" and tonumber(record.copper) or nil
            if type(name) == "string" and name ~= "" and copper then
                per[name] = math.floor(copper)
            end
        end
    end
    local me = (ns.PlayerName and ns.PlayerName()) or ""
    local mine = tonumber(charCopper)
    if me ~= "" and mine then per[me] = math.floor(mine) end
    return per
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

--- The ledger read for drawing: the character names ALPHABETICALLY (a stable
--- order, so a toon keeps its colour slot between redraws), each one's
--- last-seen epoch, and each one's last-known copper.
--- Returns list, at, copper.
function Gold.Seen()
    local list, at, copper = {}, {}, {}
    if type(ns.db) == "table" and type(ns.db.gold) == "table" then
        for name, record in pairs(ns.db.gold) do
            if type(name) == "string" and name ~= "" then
                list[#list + 1] = name
                if type(record) == "table" then
                    at[name] = tonumber(record.at)
                    copper[name] = tonumber(record.copper)
                end
            end
        end
        table.sort(list, function(a, b)
            local la, lb = a:lower(), b:lower()
            if la == lb then return a < b end
            return la < lb
        end)
    end
    return list, at, copper
end

--- "just now" / "5m ago" / "2h ago" / "3d ago", and "never" when the toon was
--- never seen (no timestamp at all).
function Gold.Ago(t, now)
    t = tonumber(t)
    if not t then return "never" end
    now = tonumber(now) or Epoch()
    local d = now - t
    if d < 0 then d = 0 end
    if d < 60 then return "just now" end
    if d < 3600 then return ("%dm ago"):format(math.floor(d / 60)) end
    if d < 86400 then return ("%dh ago"):format(math.floor(d / 3600)) end
    return ("%dd ago"):format(math.floor(d / 86400))
end

--- The account total in copper and how many characters contributed.
--- QM-039: this is now the sum of the same `per` map a sample carries --
--- each character's last-known purse plus the live one of the toon you are on.
--- The number the chart stacks and the number in the title band are one number.
--- A record without a numeric copper (or a character with no record at all)
--- adds 0 and does not count.
function Gold.Total()
    return Gold.SumPer(Gold.Per(tonumber(ns.Call("GetMoney"))))
end

--- Take one sample of the account total. Dot-declared like the rest of this
--- table: a colon call (`ns.Gold:Sample(now)`) lands the module in `now`, so a
--- table there is read as "the real argument is the second one".
--- Returns the row and "new" / "rolled", or nil and why it did not sample:
--- "combat", "rate" (inside the 15 minutes), "empty" (no purse known yet).
function Gold.Sample(now, second)
    if type(now) == "table" then now = second end
    now = tonumber(now) or Epoch()
    local info = Gold.sampleInfo
    if type(ns.db) ~= "table" then return nil, "no db" end
    if InCombat() then
        info.combat, info.last, Gold.pendingCombat = info.combat + 1, "combat", true
        return nil, "combat"
    end
    -- QM-039: the ledger takes this character's live purse on every tick, then
    -- the sample's `per` is built from it. `total` is the exact sum of `per`.
    local money = tonumber(ns.Call("GetMoney"))
    if money then Gold.Record(money) end
    local per = Gold.Per(money)
    local total, chars = Gold.SumPer(per)
    if chars == 0 then
        info.empty, info.last = info.empty + 1, "empty"
        return nil, "empty"
    end
    if type(ns.db.goldHistory) ~= "table" then ns.db.goldHistory = {} end
    local hist = ns.db.goldHistory
    local lastRow = hist[#hist]
    local lastT = type(lastRow) == "table" and tonumber(lastRow.t) or nil
    if lastT and now - lastT < Gold.SAMPLE_GAP then
        info.limited, info.last = info.limited + 1, "rate"
        return nil, "rate"
    end
    Gold.pendingCombat = false
    local row = { t = now, total = total, chars = chars, per = per }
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
            out[i] = { t = row.t, total = row.total, chars = row.chars, per = row.per, merged = 1 }
        end
        return out
    end
    local from = 1
    for i = 1, n do
        local upto = math.floor(i * count / n)
        if upto < from then upto = from end
        local row = rows[upto]
        out[#out + 1] = { t = row.t, total = row.total, chars = row.chars, per = row.per,
            merged = upto - from + 1 }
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
