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

--- "100" (gold) / "1g 50s" / "1g50s20c" / "150s" -> copper. nil when unreadable.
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

--- The keep-amount, in copper (0 = feature off).
function Gold.Keep()
    return tonumber(ns.db.goldKeep) or 0
end

--- Set the keep-amount from a typed string. Returns copper, or nil when the
--- text could not be read. Empty text turns the rule off.
function Gold.SetKeep(text)
    local copper = Gold.ParseMoney(text)
    if copper == nil then return nil end
    if copper < 0 then copper = 0 end
    ns.db.goldKeep = copper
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

--- Fill the Send Mail page with this character's excess, addressed to the bank
--- alt. The player still presses Send.
function Gold.MailExcess()
    local bank = ns.Alts and ns.Alts:Bank()
    if not bank or bank == "" then
        return false, "set a bank alt first (/qms)"
    end
    local excess, carried, keep = Gold.Excess()
    if keep <= 0 then
        return false, "set a keep amount first (/qms)"
    end
    if excess <= 0 then
        return false, ("nothing over the keep amount (%s carried, %s kept)")
            :format(ns.Prices.Money(carried), ns.Prices.Money(keep))
    end
    return ns.Mail:FillMoney(bank, excess)
end

ns.Gold = Gold
