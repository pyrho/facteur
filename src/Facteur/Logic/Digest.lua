-- Logic/Digest.lua
-- QM-239: the session digest -- ONE chat block, once per session, that says
-- where to look in the order the player would act:
--
--   --- Facteur :: since 2d 6h ago ---
--   sold      2 auctions - Mageweave Bandage 3 stacks - 6s 40c net
--   returned  Heavy Silk Bandage - no buyer at 1s 40c - market now 1s 05c
--   short     3 floors - Superior Healing Potion 12/20 (Brinwen)
--   buy       2 orders open - 60 units - est. 4g 12s
--   surplus   40 Copper Ore on Demetrius
--   WATCH     Copper Ore is below your 12s cap (6s 30c)
--
-- Lines with nothing to say are OMITTED (never "sold 0"); a session where
-- nothing moved prints ONE line: `nothing changed since <age>`. Never more than
-- eight lines including the header.
--
-- This module is ASSEMBLY, not a second model. Every number comes from the
-- surface that already owns it:
--   sold / returned  Logic/Credits.lua's inbound mail ledger (the ONLY honest
--                    source -- no combat log on this client, so a sale is what
--                    an auction mail proves, never a bag delta)
--   short            Judge.Demand -- the same floors/readings the STOCK page draws
--   buy / WATCH      Orders.Deficits(nil, { state = "open" }) -- QM-216's reader
--   surplus          the rows a Mail fill would carry today (Judge.DeliveryTo)
--
-- Mechanics:
--   * ns.db.digest.at (account-wide) is when the last digest ran. Everything is
--     "since" it. It is written ONCE PER RUN, AFTER the print, so a /reload
--     cannot double-count a mail.
--   * PLAYER_ENTERING_WORLD schedules it once per session per character, at most
--     20 s after login, through a C_Timer.After cancelled by a token (a reload
--     bumps the token and the stale callback returns). It never fires while a
--     full-screen glue frame is up. `/fac digest` prints on demand and refreshes
--     the stamp.
--   * ns.db.flags.digest == false turns the LOGIN one off (absent = ON, the
--     itemindex_auc shape); `/fac digest` still works.

local _, ns = ...

local D = {}

D.MAX_LINES = 8
-- Scheduled after login. The card's ceiling is 20 s; a short delay lets the
-- client's own first passes settle so the digest reads a world, not a loading
-- screen.
D.LOGIN_DELAY = 8
D.SESSION = "PLAYER_ENTERING_WORLD"

local state = {
    token = 0,        -- bumps on every schedule; a stale callback returns
    firedFor = nil,   -- the character the session's one shot was spent on
    frame = nil,
}

local function Epoch()
    local fn = rawget(_G, "time")
    if type(fn) == "function" then
        local ok, t = pcall(fn)
        return (ok and tonumber(t)) or 0
    end
    return 0
end

--- Money in the addon's one format, with a plain fallback so a bare VM still
--- prints a number (never a second money format).
local function Money(copper)
    local prices = ns.Prices
    if type(prices) == "table" and type(prices.Money) == "function" then
        local ok, text = pcall(prices.Money, math.floor(tonumber(copper) or 0))
        if ok and type(text) == "string" then return text end
    end
    return tostring(math.floor(tonumber(copper) or 0)) .. "c"
end
D.Money = Money

--- The short coin form (zero parts dropped: "12s", "5g 20s") Orders already
--- prints a cap with. Reused here so the WATCH line reads exactly like the
--- orders row that set the cap -- never a second number format.
local function ShortCoin(copper)
    local orders = ns.Orders
    if type(orders) == "table" and type(orders.ShortCoin) == "function" then
        local ok, text = pcall(orders.ShortCoin, math.floor(tonumber(copper) or 0))
        if ok and type(text) == "string" then return text end
    end
    return Money(copper)
end

--- "2d 6h" / "3h 12m" / "45m" / "30s" -- the age the header and the quiet line
--- speak. Whole units, zero parts dropped.
function D.Age(seconds)
    seconds = tonumber(seconds)
    if not seconds or seconds < 0 then return "?" end
    seconds = math.floor(seconds)
    local d = math.floor(seconds / 86400)
    local h = math.floor((seconds % 86400) / 3600)
    local m = math.floor((seconds % 3600) / 60)
    if d > 0 then
        return h > 0 and ("%dd %dh"):format(d, h) or ("%dd"):format(d)
    end
    if h > 0 then
        return m > 0 and ("%dh %dm"):format(h, m) or ("%dh"):format(h)
    end
    if m > 0 then return ("%dm"):format(m) end
    return ("%ds"):format(seconds % 60)
end

--- The first word of a toon name, the shape every other surface uses.
local function ShortName(name)
    if type(name) ~= "string" then return tostring(name or "") end
    return name:match("^%s*(%S+)") or name
end

--- An item's name, from the saved STOCK row first (so the digest reads the name
--- the player typed/ordered with), then the Orders formatter. Never invents one.
local function ItemName(toon, itemID)
    local id = tonumber(itemID)
    if not id then return "item ?" end
    local orders = ns.Orders
    local db = type(ns.db) == "table" and ns.db or nil
    if db and type(db.stock) == "table" and type(toon) == "string"
        and type(orders) == "table" and type(orders.Key) == "function" then
        local okKey, key = pcall(orders.Key, toon)
        local book = okKey and key and db.stock[key]
        local row = type(book) == "table" and book[tostring(id)]
        if type(row) == "table" and type(row.name) == "string" and row.name ~= "" then
            return row.name
        end
    end
    if type(orders) == "table" and type(orders.Name) == "function" then
        local ok, name = pcall(orders.Name, id)
        if ok and type(name) == "string" and name ~= "" then return name end
    end
    return "item " .. tostring(id)
end

--- A current market unit price for one item, or nil. The SAME quote source the
--- orders read (Midas, then Auctionator), never a second one.
local function UnitQuote(itemID)
    local prices = ns.Prices
    if type(prices) ~= "table" or type(prices.Unit) ~= "function" then return nil end
    local ok, unit = pcall(prices.Unit, tonumber(itemID))
    unit = ok and tonumber(unit) or nil
    if not unit or unit <= 0 then return nil end
    return math.floor(unit + 0.5)
end

-- ---------------------------------------------------------------- the sources

--- sold: mails that carried gold. With attached item ids the line names them
--- (the stack count is what the MAIL carries, so it is supportable); with gold
--- only it says `auction mail`, the honest wording -- NEVER an invented stack.
local function SoldLine(agg)
    if not agg or (agg.soldMails or 0) <= 0 then return nil end
    local n = agg.soldMails
    local parts = {}
    if #agg.soldItems > 0 then
        local it = agg.soldItems[1]
        local count = math.max(1, math.floor(tonumber(it.count) or 1))
        local item = ("%s %d %s"):format(it.name or ("item " .. tostring(it.id)),
            count, count == 1 and "stack" or "stacks")
        if #agg.soldItems > 1 then
            item = item .. (" +%d more"):format(#agg.soldItems - 1)
        end
        parts[#parts + 1] = ("%d auction%s"):format(n, n == 1 and "" or "s")
        parts[#parts + 1] = item
        parts[#parts + 1] = Money(agg.gold) .. " net"
    else
        -- gold and no item ids: `1 auction mail` / `2 mails`, and no stack word.
        parts[#parts + 1] = n == 1 and "1 auction mail" or ("%d mails"):format(n)
        parts[#parts + 1] = Money(agg.gold)
    end
    return "sold      " .. table.concat(parts, " \194\183 ")
end

--- returned: items that came back. "no buyer at <ask>" only when the ask is
--- genuinely known; the market clause is a live quote, or omitted.
local function ReturnedLine(agg)
    if not agg or #agg.returned == 0 then return nil end
    local it = agg.returned[1]
    local parts = { it.name or ("item " .. tostring(it.id)) }
    if it.ask and it.ask > 0 then
        parts[#parts + 1] = "no buyer at " .. Money(it.ask)
    else
        parts[#parts + 1] = "no buyer"
    end
    local quote = UnitQuote(it.id)
    if quote then parts[#parts + 1] = "market now " .. Money(quote) end
    if #agg.returned > 1 then
        parts[#parts + 1] = ("+%d more"):format(#agg.returned - 1)
    end
    return "returned  " .. table.concat(parts, " \194\183 ")
end

--- short: the floors' own pass (Judge.Demand -- the numbers STOCK draws). One
--- line: how many floors are short, and the biggest gap by name and holder.
local function ShortLine()
    local judge = ns.Judge
    if type(judge) ~= "table" or type(judge.Demand) ~= "function" then return nil end
    local ok, got = pcall(judge.Demand, nil)
    if not ok or type(got) ~= "table" or type(got.list) ~= "table" then return nil end
    local n, top = 0, nil
    for _, d in ipairs(got.list) do
        local gap = tonumber(d.gap) or 0
        if gap > 0 then
            n = n + 1
            if not top or gap > top.gap then top = d end
        end
    end
    if n == 0 then return nil end
    local name = ItemName(top.toon, top.itemID)
    return ("short     %d floor%s \194\183 %s %d/%d (%s)"):format(
        n, n == 1 and "" or "s", name, math.floor(tonumber(top.held) or 0),
        math.floor(tonumber(top.floor) or 0), ShortName(top.toon))
end

--- The open orders, computed ONCE per run so the buy line and WATCH read the
--- same rows (one Deficits call, never two).
local function OpenOrders(now)
    local orders = ns.Orders
    if type(orders) ~= "table" or type(orders.Deficits) ~= "function" then return nil, nil end
    local ok, rows = pcall(orders.Deficits, now, { state = "open" })
    if not ok or type(rows) ~= "table" then return nil, nil end
    local total
    if type(orders.Total) == "function" then
        local okT, t = pcall(orders.Total, rows)
        if okT and type(t) == "table" then total = t end
    end
    return rows, total
end

--- buy: how many open orders, their units, and the priced estimate.
local function BuyLine(rows, total)
    if not total or (tonumber(total.open) or 0) <= 0 then return nil end
    local n = tonumber(total.open) or 0
    return ("buy       %d order%s open \194\183 %d units \194\183 est. %s"):format(
        n, n == 1 and "" or "s", math.floor(tonumber(total.units) or 0),
        Money(total.cost))
end

--- surplus: the rows a Mail fill would carry today (Judge.last is the last
--- judged pass the Mail fill itself reads), grouped per destination toon. When
--- no pass has run yet, one bounded Judge:Verdicts pass supplies them -- the
--- same pass the window runs.
local function SurplusLine()
    local judge = ns.Judge
    if type(judge) ~= "table" then return nil end
    local rows = type(judge.last) == "table" and judge.last.rows or nil
    if type(rows) ~= "table" and type(judge.Verdicts) == "function" then
        local ok, got = pcall(judge.Verdicts, judge)
        if ok and type(got) == "table" then rows = got end
    end
    if type(rows) ~= "table" then return nil end
    local deliverTo = type(judge.DeliveryTo) == "function" and judge.DeliveryTo or nil
    if not deliverTo then return nil end
    local groups, order = {}, {}
    for _, row in ipairs(rows) do
        local to = deliverTo(row)
        if to then
            local e = type(row) == "table" and row.entry or nil
            local units = tonumber(row.sendCount) or (e and tonumber(e.count)) or 0
            if units > 0 then
                local g = groups[to]
                if not g then
                    g = { to = to, units = 0, name = nil, top = 0 }
                    groups[to] = g
                    order[#order + 1] = g
                end
                g.units = g.units + units
                if e and units > g.top then
                    g.top = units
                    g.name = e.name or ItemName(to, e.itemID)
                end
            end
        end
    end
    if #order == 0 then return nil end
    table.sort(order, function(a, b)
        if a.units ~= b.units then return a.units > b.units end
        return tostring(a.to) < tostring(b.to)
    end)
    local top = order[1]
    local line = ("surplus   %d %s on %s"):format(
        math.floor(top.units), top.name or "items", ShortName(top.to))
    if #order > 1 then
        line = line .. (" \194\183 and %d more"):format(#order - 1)
    end
    return line
end

--- WATCH: an order whose `cap` (maxUnit) is set and whose market quote is
--- STRICTLY below it. No cap -> no line; a quote at or above the cap -> no line.
local function WatchLine(rows)
    if type(rows) ~= "table" then return nil end
    local first, cap, price, extra = nil, nil, nil, 0
    for _, r in ipairs(rows) do
        local c, p = tonumber(r.maxUnit), tonumber(r.price)
        if c and p and p > 0 and p < c then
            if not first then
                first, cap, price = r, c, p
            else
                extra = extra + 1
            end
        end
    end
    if not first then return nil end
    local line = ("WATCH     %s is below your %s cap (%s)"):format(
        first.name or ItemName(first.toon, first.itemID), ShortCoin(cap), Money(price))
    if extra > 0 then line = line .. (" \194\183 +%d more"):format(extra) end
    return line
end

-- ---------------------------------------------------------------- composition

--- The account-wide stamp: when the last digest ran, or nil (first ever run).
local function Stamp()
    local db = type(ns.db) == "table" and ns.db or nil
    local digest = db and db.digest
    return type(digest) == "table" and tonumber(digest.at) or nil
end

--- Compose the block, WITHOUT printing and WITHOUT moving the stamp.
--- Returns (lines, stamp, firstEver). Callers print, then D.Stamp(now).
function D.Compose(now)
    now = tonumber(now) or Epoch()
    local stamp = Stamp()
    if not stamp then
        -- first ever run: one line, then the stamp is set by Run.
        return { "first session - nothing to compare yet" }, now, true
    end
    local age = math.max(0, now - stamp)
    local lines = {}

    local credits = ns.Credits
    local agg
    if type(credits) == "table" and type(credits.InboxSince) == "function" then
        local ok, got = pcall(credits.InboxSince, stamp)
        if ok and type(got) == "table" then agg = got end
    end
    local function add(line)
        if type(line) == "string" and line ~= "" then lines[#lines + 1] = line end
    end
    add(SoldLine(agg))
    add(ReturnedLine(agg))
    add(ShortLine())
    local rows, total = OpenOrders(now)
    add(BuyLine(rows, total))
    add(SurplusLine())
    add(WatchLine(rows))

    if #lines == 0 then
        return { "nothing changed since " .. D.Age(age) }, now, false
    end
    -- Six content rows exist, so the block is header + 6 at most; this guard only
    -- matters if a seventh source is ever added (the card's hard cap is eight).
    while #lines > D.MAX_LINES - 1 do table.remove(lines) end
    table.insert(lines, 1, "--- Facteur :: since " .. D.Age(age) .. " ago ---")
    return lines, now, false
end

--- Print the block, then move the stamp. Returns the lines printed.
function D.Run(now)
    now = tonumber(now) or Epoch()
    local lines, stamped = D.Compose(now)
    local say = type(ns.Print) == "function" and ns.Print or print
    for _, line in ipairs(lines) do say(line) end
    D.Stamp(stamped or now)
    return lines
end

--- Write the account-wide stamp AFTER a print so a /reload cannot double-count.
function D.Stamp(now)
    local db = type(ns.db) == "table" and ns.db or nil
    if not db then return false end
    if type(db.digest) ~= "table" then db.digest = {} end
    db.digest.at = math.floor(tonumber(now) or Epoch())
    return true
end

--- Is the LOGIN digest on? Absent or non-false = ON (the itemindex_auc shape);
--- only an explicit `false` turns it off. `/fac digest` bypasses this.
function D.Enabled()
    local db = type(ns.db) == "table" and ns.db or nil
    local flags = db and db.flags
    return not (type(flags) == "table" and flags.digest == false)
end

--- Flip the login digest (the SETTINGS switch). OFF writes the explicit
--- `false`; ON CLEARS the key to nil (never `true`) so a future change to the
--- documented default is respected -- the itemindex_auc shape.
function D.SetFlag(on)
    local db = type(ns.db) == "table" and ns.db or nil
    if not db then return false end
    if type(db.flags) ~= "table" then db.flags = {} end
    if on then
        db.flags.digest = nil
    else
        db.flags.digest = false
    end
    return D.Enabled()
end

-- ------------------------------------------------------------- the login path

--- A full-screen glue frame is up: never print behind it.
local function GlueUp()
    for _, name in ipairs({ "CharacterSelectFrame", "GlueParent", "CharacterCreateFrame" }) do
        local f = rawget(_G, name)
        if type(f) == "table" and type(f.IsShown) == "function" then
            local ok, shown = pcall(f.IsShown, f)
            if ok and shown then return true end
        end
    end
    return false
end
D.GlueUp = GlueUp

--- Schedule the login digest via C_Timer.After, cancelled by the token pattern:
--- a later Schedule bumps the token and the older callback returns. The delay
--- is clamped to the card's 20 s ceiling.
function D.Schedule(delay)
    state.token = state.token + 1
    local token = state.token
    local wait = tonumber(delay) or D.LOGIN_DELAY
    if wait < 0 then wait = 0 end
    if wait > 20 then wait = 20 end
    local timer = rawget(_G, "C_Timer")
    if type(timer) ~= "table" or type(timer.After) ~= "function" then return false end
    timer.After(wait, function()
        if state.token ~= token then return end
        if GlueUp() then return end
        if not D.Enabled() then return end
        D.Run()
    end)
    return true
end

--- PLAYER_ENTERING_WORLD: one shot per session per character, at most 20 s
--- after login, never behind a glue frame. Returns whether it scheduled.
function D.OnEnteringWorld()
    local me = type(ns.PlayerName) == "function" and ns.PlayerName() or ""
    if state.firedFor ~= nil and state.firedFor == me then return false end
    if GlueUp() then return false end
    state.firedFor = me
    return D.Schedule(D.LOGIN_DELAY)
end

state.frame = CreateFrame("Frame", "FacteurDigestFrame")
state.frame:RegisterEvent(D.SESSION)
state.frame:SetScript("OnEvent", function(_, event)
    if event == D.SESSION then pcall(D.OnEnteringWorld) end
end)
D.frame = state.frame

ns.Digest = D
