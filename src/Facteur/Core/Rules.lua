-- Core/Rules.lua
-- QM-201: "one number, one owner" -- the decision resolver.
--
-- ONE question ("what do I do with these units?") has exactly four answers, in
-- this order, and no other rule may decide any of them:
--
--   1. have   held.bags. The bank and in-flight mail counts are CARRIED in the
--             answer and never added to it: held.bank never moves, held.mail is
--             already in flight, so only the bags are a quantity a route may act
--             on.
--   2. want   floors[itemID] -- the per-toon floor, the ONLY quantity rule. A
--             floor of 0 is no floor (the shipped cap pass' own rule).
--             !!! ns.db.keepCounts is the SAME rule stored a second time: this
--             module never reads it. A caller that still lives on the old store
--             maps it into `floors` on the way in (QM-202+'s business).
--   3. route  override.verdict -- a VETO, never a quantity -- else the caller's
--             automatic call in facts.verdict, else HOLD (`keep`): with nothing
--             named the module never invents a send or a sale. Four hard gates
--             beat every route and every floor.
--   4. then   the surplus above `want` is the ONLY quantity a route touches.
--             First match wins: short -> demand/keep, surplus -> the route.
--
-- `sentBy` is the QM-100 ledger and it owns ONE thing: a letter is never
-- bounced straight back, so it suppresses the MAIL route. It never outranks a
-- route the player named (vendor / auction / disenchant / bank), and with a
-- floor in force the floor owns the quantity, so only the surplus returns.
--
-- Sentences: `Keep 20` / `Keep 20, mail 12 to Amelia` / `Keep 0, send the rest`
-- / `Sent here by Amelia` / `Vendor 32` / `Keep 20, vendor 12` /
-- `Keep 32 (no bank alt)` / `Keep 5, short 15`.
--
-- Pure: no frame, no event, no timer, no client call, no `ns.db` read or write,
-- no global. The caller assembles `state`; this file answers from that table
-- alone, so it can be loaded and driven with nothing but Lua.
--
--   state = {
--     toon   = "Brinwen",          -- playing toon
--     bank   = "Amelia Bankerson", -- bank alt, or nil
--     held   = { bags = 32, bank = 0, mail = 0 },
--     floors = { [8544] = 20 },    -- per-toon floor (the only quantity rule)
--     override = { verdict = "keep", to = nil },
--     facts  = { bound = false, quest = false, equipSet = nil, conjured = false,
--                verdict = nil,   -- the caller's automatic call: keep/mail/...
--                sellPrice = 0, auctionOk = false, deTarget = nil, unitValue = 0 },
--     sentBy = nil,                -- toon that mailed this item here, or nil
--     demand = { { toon = "Brinwen", floor = 20, held = 12 } },
--   }
--
--   ns.Rules.Resolve(state, itemID) ->
--     { route, qty, to, want, have, why,               -- the answer
--       direction, gap, surplus, gate, floor,           -- why it is that answer
--       sentBy, atBank, inMail, demand, itemID }        -- carried, never summed
--
-- `to` is the MAIL destination and nothing else. A local route (vendor /
-- auction / disenchant / bank) answers to = nil even when the surplus will be
-- posted by the bank alt, because the posting toon is the caller's own
-- `state.bank` -- the resolver does not get to name a second destination.
--
-- NOT WIRED (QM-201 is additive): nothing in Logic/ or UI/ reads ns.Rules yet.
-- Model + sentences for the player: notes/model-v2.md.

local addonName, ns = ...

local Rules = {}
ns.Rules = Rules

-- The six routes a state may name. Anything else falls through to the caller's
-- automatic call, and then to `mail` -- an unknown word never invents a route.
local ROUTES = {
    keep = true, mail = true, vendor = true, auction = true,
    disenchant = true, bank = true,
}

-- The routes a unit that cannot leave the toon may still take. `mail`, `auction`
-- and `bank` are the ones a bound or conjured unit is refused (the client will
-- not let it travel, so the module must not plan for it).
local LOCAL_ONLY = { keep = true, vendor = true, disenchant = true }

-- What a handling route's sentence calls its action.
local VERB = { vendor = "vendor", auction = "sell", disenchant = "disenchant", bank = "bank" }

--- The capitalised verb a handling route's SENTENCE opens with ("Vendor 32").
--- One verb family, one spelling: the gate branch and the surplus ladder both
--- come through here, so a gated row cannot read "vendor 32" next to "Vendor 32".
local function VerbWord(route)
    local v = VERB[route]
    if type(v) ~= "string" or v == "" then return "" end
    return v:sub(1, 1):upper() .. v:sub(2)
end

local EMPTY = {}

--- The whole number of units a field names: a negative, a NaN, an infinity or
--- a word is 0. Counts are integers in the client; the clamp is what keeps a
--- corrupt save from producing a negative mail quantity.
local function Count(value)
    local n = tonumber(value)
    if not n or n ~= n then return 0 end
    if n == math.huge or n == -math.huge then return 0 end
    if n < 0 then return 0 end
    return math.floor(n)
end

--- "Amelia" of "Amelia Bankerson" -- the sentence form, exactly what the rows
--- say today (Logic/Judge.lua's ShortName).
local function Short(name)
    if type(name) ~= "string" then return "" end
    return name:match("^%s*(%S+)") or name
end

--- Two names are the same toon written two ways: trimmed, case-insensitive,
--- and the first word compared (Core.lua's ns.SameToon rule). Kept LOCAL so
--- this file loads and answers with nothing but `ns` -- the suite pins that the
--- two implementations still agree.
local function SameName(a, b)
    if type(a) ~= "string" or type(b) ~= "string" then return false end
    a = a:lower():match("^%s*(.-)%s*$") or ""
    b = b:lower():match("^%s*(.-)%s*$") or ""
    if a == "" or b == "" then return false end
    if a == b then return true end
    local af, bf = a:match("^(%S+)"), b:match("^(%S+)")
    return af ~= nil and bf ~= nil and af == bf
end

--- Answer one item. `state` is the caller's table (never mutated); `itemID` is
--- the floor's key and the echo in the answer.
function Rules.Resolve(state, itemID)
    if type(state) ~= "table" then state = EMPTY end
    local held = type(state.held) == "table" and state.held or EMPTY
    local facts = type(state.facts) == "table" and state.facts or EMPTY
    local over = type(state.override) == "table" and state.override or EMPTY
    local demand = type(state.demand) == "table" and state.demand or EMPTY
    local toon = type(state.toon) == "string" and state.toon or nil
    local bank = type(state.bank) == "string" and state.bank:match("^%s*(.-)%s*$") or ""
    if bank == "" then bank = nil end

    -- 1. HAVE -- three numbers, never summed. Only `bags` may move.
    local have = Count(held.bags)
    local atBank = Count(held.bank)
    local inMail = Count(held.mail)
    local sink = toon ~= nil and bank ~= nil and SameName(bank, toon)

    -- The hard gates, most specific first. quest wins over equipSet (a quest
    -- item that is also a set piece still says "Quest item", today's word).
    local gate
    if facts.quest then gate = "quest"
    elseif facts.equipSet then gate = "equipSet"
    elseif facts.conjured then gate = "conjured"
    elseif facts.bound then gate = "bound" end

    -- 2. WANT -- the per-toon floor, the ONLY quantity rule. The bank alt is the
    -- sink and keeps everything, so its floor is not read into `want`; a gate
    -- retires the floor too, because a floor's only expression is mail-to-bank
    -- and a gate forbids it. `floor` keeps the number the state carried either
    -- way, so a caller can say "ignored here".
    local floor = nil
    if type(state.floors) == "table" and state.floors[itemID] ~= nil then
        floor = Count(state.floors[itemID])
        -- A floor of 0 is NO floor: the same rule the shipped cap pass applied
        -- (`cap <= 0` clears it), so an old 0 left in a save cannot mean "keep
        -- nothing and mail the lot".
        if floor == 0 then floor = nil end
    end
    local want = (sink or gate ~= nil) and 0 or (floor or 0)

    local result = {
        itemID = itemID,
        have = have, want = want, floor = floor,
        atBank = atBank, inMail = inMail,
        surplus = have > want and (have - want) or 0,
        qty = 0, to = nil, route = "keep", why = "", direction = nil,
        demand = #demand > 0 and demand or nil,
    }

    -- The bank alt is where the surplus lands: keep the lot, no mail, no demand.
    -- A sink has nothing short and nothing to send, so it echoes no demand row
    -- even when the caller supplied one.
    if sink then
        result.demand = nil
        result.why = ("Keep %d here (bank alt)"):format(have)
        return result
    end

    -- A gate answers before the route does. "Stays" and "never handled" move
    -- nothing; "cannot leave the toon" allows only a local handling route.
    if gate == "quest" then
        result.route, result.qty, result.to, result.gate = "keep", 0, nil, gate
        result.why = "Quest item"
        return result
    end
    if gate == "equipSet" then
        result.route, result.qty, result.to, result.gate = "keep", 0, nil, gate
        result.why = type(facts.equipSet) == "string"
            and ("In equipment set " .. facts.equipSet) or "In an equipment set"
        return result
    end

    -- 3. ROUTE -- the player's veto, else the caller's automatic call, else HOLD.
    -- With nothing named the module never invents a send or a sale: it keeps,
    -- and only a floor (which it also owns) can make part of the stack travel.
    local route = over.verdict
    if type(route) ~= "string" or not ROUTES[route] then route = nil end
    if route == nil then
        route = facts.verdict
        if type(route) ~= "string" or not ROUTES[route] then route = nil end
    end
    if route == nil then route = "keep" end

    if gate then
        -- bound / conjured: the floor is gone (want is 0), so the whole stack is
        -- what the route would act on -- and only a local route may act at all.
        result.gate = gate
        local word = gate == "bound" and "Bound" or "Conjured"
        if LOCAL_ONLY[route] and route ~= "keep" then
            result.route, result.qty, result.to = route, have, nil
            result.why = ("%s %d"):format(VerbWord(route), have)
        else
            result.route, result.qty, result.to = "keep", 0, nil
            result.why = word
        end
        return result
    end

    local sentBy = type(state.sentBy) == "string" and state.sentBy or nil
    local dest = type(over.to) == "string" and over.to or nil
    if dest and toon ~= nil and SameName(dest, toon) then dest = nil end   -- never mail yourself
    dest = dest or bank

    -- 4. THE SURPLUS LADDER -- first match wins.
    --
    -- (a) nothing above the floor: no route may act. The only question left is
    -- whether somebody is short of this item; this card answers the OUT
    -- direction, so the IN one is named (`gap`) and left to QM-202.
    if result.surplus <= 0 then
        if want > have and (#demand > 0 or bank ~= nil) then
            result.route, result.direction, result.gap = "demand", "in", want - have
            result.why = ("Keep %d, short %d"):format(have, want - have)
        else
            result.why = ("Keep %d"):format(have)
        end
        return result
    end

    -- (b) the QM-100 ledger: the bank mailed this item here, so a letter is never
    -- bounced straight back. It suppresses the MAIL route and nothing else --
    -- `sentBy` is a fact about postage, not a fifth owner of the route: a route
    -- the player named (vendor / auction / disenchant / bank) still wins, exactly
    -- as Logic/Judge.lua asks the override first and reads the ledger after it.
    -- With a floor in force the floor owns the quantity and only the surplus
    -- above it may return (QM-194).
    if want == 0 and route == "mail" and sentBy and dest and SameName(sentBy, dest) then
        result.route, result.qty, result.to = "keep", 0, nil
        result.sentBy = sentBy
        result.why = "Sent here by " .. Short(sentBy)
        return result
    end

    -- (c) keep / mail: the floor's own expression is mail-to-bank. `keep` is the
    -- veto "never sell", which still lets the floor's surplus travel; with no
    -- floor there is no surplus, so a plain keep keeps the lot.
    if route == "keep" and want == 0 then
        result.why = ("Keep %d"):format(have)
        return result
    end
    if route == "mail" or route == "keep" then
        if not dest then
            -- nothing to mail to: hold, and say so (never invent a destination).
            -- The number printed is what the toon KEEPS: the floor when one is in
            -- force, the whole stack when none is ("Keep 32", never "Keep 0").
            result.route, result.qty = "keep", 0
            result.why = ("Keep %d (no bank alt)"):format(want > 0 and want or have)
            return result
        end
        result.route, result.qty, result.to, result.direction = "mail", result.surplus, dest, "out"
        result.why = want > 0
            and ("Keep %d, mail %d to %s"):format(want, result.surplus, Short(dest))
            or ("Keep %d, send the rest"):format(want)
        return result
    end

    -- (d) a handling route (vendor / auction / disenchant / bank) acts on the
    -- surplus and on nothing else -- and never mails it to the bank.
    local verb = VERB[route]
    result.route, result.qty, result.to = route, result.surplus, nil
    result.why = want > 0
        and ("Keep %d, %s %d"):format(want, verb, result.surplus)
        or ("%s %d"):format(VerbWord(route), result.surplus)
    return result
end
