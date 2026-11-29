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
function Gold.Record()
    local name = (ns.PlayerName and ns.PlayerName()) or ""
    if name == "" then return nil end
    local money = tonumber(ns.Call("GetMoney")) or 0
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

ns.Gold = Gold
