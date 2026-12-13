-- digest.lua -- QM-239: the session digest (Logic/Digest.lua + the inbound mail
-- ledger in Logic/Credits.lua).
--
-- Run AFTER harness.lua (it replaces RUN):
--   node run.js <addonDir> harness.lua digest.lua
--
-- The rule this suite defends: ONE chat block, in the order the player acts,
-- assembled from the models that already own each number -- never a second
-- ledger and never a "sold" that a mail does not prove.
--
--   [1] the full fixture block: header + sold/returned/short/buy/surplus/WATCH
--       in that order, with those numbers (the joined string, exact)
--   [2] a quiet session prints ONE line and never a zero row ("sold 0")
--   [3] run twice with no new mail: the second run does not repeat sold/returned
--       AND the account-wide stamp advanced (db.digest.at)
--   [4] gold with no item ids: the honest `auction mail` wording, no "stack"
--   [5] WATCH only for an order with a cap and a quote STRICTLY below it;
--       at-cap and no-cap orders print nothing
--   [6] flag off: the login path prints nothing, `/fac digest` still works
--   [7] mechanics: first-ever line, glue frame suppresses the login run, the
--       block never exceeds 8 lines
--   [8] the witness prints ONLY provably-auction mail (the client's own invoice,
--       "seller"): a player-sent package and a player's gold carry no invoice, so
--       they are not recorded as auctions at all; a `buyer` invoice is logged as
--       `other` and never printed; a sale the client answers on a later open is
--       still recorded, and the auction invoice prints exactly as pinned
--
-- Mutants this suite is written to kill (tools/harness/mutate-qm239.py):
--   MA  the stamp is not advanced after the print  -> [3] repeats the sold row
--   MB  a zero-valued row is printed (sold 0)      -> [2] no longer one line
--   ME  the auction-invoice guard is dropped       -> [8] a player's own mail
--       prints as a returned/sold auction row

unpack = unpack or table.unpack

local out = print
local failures, passes = 0, 0
local function check(name, cond, detail)
    if cond then
        passes = passes + 1
        out("PASS  " .. name)
    else
        failures = failures + 1
        out("FAIL  " .. name .. (detail and ("  :: " .. tostring(detail)) or ""))
    end
end

local function has(text, needle)
    return type(text) == "string" and text:find(needle, 1, true) ~= nil
end

local NOW = 1700000000        -- an arbitrary wall clock; every ask is explicit
local DAY, HOUR = 86400, 3600

-- ----------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}

local function override(name, value)
    local head, field = name:match("^([^%.]+)%.(.+)$")
    if head then
        local holder = _G[head]
        if type(holder) ~= "table" then holder = {}; _G[head] = holder end
        if originals[name] == nil then originals[name] = { value = holder[field] } end
        holder[field] = value
        return
    end
    if originals[name] == nil then
        originals[name] = { had = rawget(_G, name) ~= nil, value = rawget(_G, name) }
    end
    _G[name] = value
end

local function reset()
    for name, o in pairs(originals) do
        local head, field = name:match("^([^%.]+)%.(.+)$")
        if head then
            if type(_G[head]) == "table" and o.value ~= nil then _G[head][field] = o.value end
        else
            _G[name] = o.had and o.value or nil
        end
    end
    originals = {}
    for k in pairs(_G) do
        if not baseline[k] then _G[k] = nil end
    end
    _G.SlashCmdList = {}
    _G.UISpecialFrames = {}
    _G.FacteurDB = nil
end

local LoadFile = _G.LoadFile or function(file, ns)
    local chunk, err = load(file.code, "@" .. file.name)
    if not chunk then error("LOAD error: " .. file.name .. ": SYNTAX " .. tostring(err), 0) end
    local ok, e = pcall(chunk, "Facteur", ns)
    if not ok then error("LOAD error: " .. file.name .. ": " .. tostring(e), 0) end
    return true
end

local function loadFresh(files)
    local ns = {}
    for _, f in ipairs(files) do LoadFile(f, ns) end
    return ns
end

local function installEmptyBags()
    override("C_Container", {
        GetContainerNumSlots = function() return 0 end,
        GetContainerItemLink = function() return nil end,
        GetContainerItemInfo = function() return nil end,
        PickupContainerItem = function() return nil end,
        SplitContainerItem = function() return nil end,
        UseContainerItem = function() return nil end,
    })
end

--- One addon instance. `now` is what time() answers; `opts.emptyBags` gives a
--- world with nothing judged. InstallMidas is called by the caller after load
--- (so a world can seed different prices).
local function world(files, now, opts)
    opts = opts or {}
    reset()
    override("time", function() return now or NOW end)
    if opts.emptyBags then installEmptyBags() end
    local ns = loadFresh(files)
    if opts.flags == nil then ns.db.flags = nil else ns.db.flags = opts.flags end
    return ns
end

--- Capture what ns.Print says for one call, in order.
local function capture(ns, fn, ...)
    local said, saved = {}, ns.Print
    ns.Print = function(line) said[#said + 1] = tostring(line) end
    local ok, err = pcall(fn, ...)
    ns.Print = saved
    return said, ok, err
end

local function joined(lines)
    return type(lines) == "table" and table.concat(lines, "\n") or ""
end

local function findLine(lines, prefix)
    for _, l in ipairs(type(lines) == "table" and lines or {}) do
        if type(l) == "string" and l:sub(1, #prefix) == prefix then return l end
    end
    return nil
end

-- =============================================================== the runner
local function run(files)
    -- ---------------------------------------------------------------- pin 1
    do
        local ns = world(files, NOW, { flags = { orders = true } })
        local stamp = NOW - (2 * DAY + 6 * HOUR)
        ns.db.digest = { at = stamp }
        -- the witness's own data: two sold mails (one with the stack, one gold
        -- only) and one returned item. Everything is > the stamp.
        ns.db.inbox = { seen = {}, log = {
            { at = stamp + 100, kind = "sold", copper = 400, sender = "Auction House",
              subject = "Auction sold", items = { { id = 2589, name = "Mageweave Bandage", count = 3 } } },
            { at = stamp + 200, kind = "sold", copper = 240, sender = "Auction House",
              subject = "Auction sold", items = {} },
            { at = stamp + 300, kind = "returned", ask = 140, sender = "Auction House",
              subject = "Auction expired", items = { { id = 8544, name = "Heavy Silk Bandage", count = 1 } } },
        } }
        -- one short floor: Brinwen holds 12 against a floor of 20
        ns.db.stock = { brinwen = { ["3928"] = { toon = "Brinwen", hold = 20,
            name = "Superior Healing Potion" } } }
        ns.Synd.Held = function() return 12 end
        -- one open order: 40 units at a 12s cap, quoted 6s 30c
        ns.db.stock.demetrius = { ["2770"] = { toon = "Demetrius", order = 40,
            maxUnit = 1200, name = "Copper Ore" } }
        _G.InstallMidas({ fair = { ["8544"] = 105, ["2770"] = 630 } })
        -- one surplus stack a Mail fill would carry today
        ns.Judge.last = { rows = { {
            verdict = "mail", to = "Demetrius", sendCount = 40,
            entry = { itemID = 2770, name = "Copper Ore", count = 40 },
        } } }

        local said, ok, err = capture(ns, ns.Digest.Run, NOW, { fixture = true })
        local want = table.concat({
            "--- Facteur :: since 2d 6h ago ---",
            "sold      2 auctions \194\183 Mageweave Bandage 3 stacks \194\183 6s 40c net",
            "returned  Heavy Silk Bandage \194\183 no buyer at 1s 40c \194\183 market now 1s 5c",
            "short     1 floor \194\183 Superior Healing Potion 12/20 (Brinwen)",
            "buy       1 order open \194\183 40 units \194\183 est. 2g 52s",
            "surplus   40 Copper Ore on Demetrius",
            "WATCH     Copper Ore is below your 12s cap (6s 30c)",
        }, "\n")
        check("[1] the fixture block is exactly six lines, in the order the player acts",
            ok and joined(said) == want,
            ok and joined(said) or tostring(err))
        -- the digits the player acts on, named individually so a failure points
        local lines = said or {}
        check("[1] the sold line names 2 auctions, 3 stacks and 6s 40c net",
            has(findLine(lines, "sold"), "2 auctions \194\183 Mageweave Bandage 3 stacks \194\183 6s 40c net"),
            tostring(findLine(lines, "sold")))
        check("[1] the returned line names the item, the ask and the market",
            has(findLine(lines, "returned"), "Heavy Silk Bandage \194\183 no buyer at 1s 40c \194\183 market now 1s 5c"),
            tostring(findLine(lines, "returned")))
        check("[1] the short line is the floor pass's own numbers (12/20 Brinwen)",
            has(findLine(lines, "short"), "Superior Healing Potion 12/20 (Brinwen)"),
            tostring(findLine(lines, "short")))
        check("[1] the buy line is Orders' own open count, units and estimate",
            has(findLine(lines, "buy"), "1 order open \194\183 40 units \194\183 est. 2g 52s"),
            tostring(findLine(lines, "buy")))
        check("[1] the surplus line groups the fill pile per toon",
            has(findLine(lines, "surplus"), "40 Copper Ore on Demetrius"),
            tostring(findLine(lines, "surplus")))
        check("[1] WATCH names the cap and the live quote",
            has(findLine(lines, "WATCH"), "Copper Ore is below your 12s cap (6s 30c)"),
            tostring(findLine(lines, "WATCH")))
    end

    -- ---------------------------------------------------------------- pin 2
    do
        local ns = world(files, NOW, { emptyBags = true })
        ns.db.digest = { at = NOW - HOUR }
        ns.Synd.Held = function() return nil end
        local said = capture(ns, ns.Digest.Run, NOW, {})
        check("[2] a quiet session prints exactly one line",
            #said == 1, ("%d line(s): %s"):format(#said, joined(said)))
        check("[2] ...and that line is `nothing changed since <age>`",
            said[1] == "nothing changed since 1h", tostring(said[1]))
        check("[2] ...and no zero-valued row is printed (no `sold 0`)",
            not has(joined(said), "sold") and not has(joined(said), "0 mails"),
            joined(said))
    end

    -- ---------------------------------------------------------------- pin 3
    do
        local ns = world(files, NOW, { emptyBags = true })
        local t0, t1, t2 = NOW, NOW + 100, NOW + 160
        ns.db.digest = { at = t0 }
        ns.db.inbox = { seen = {}, log = {
            { at = t0 + 10, kind = "sold", copper = 640, sender = "Auction House",
              subject = "Auction sold", items = {} },
        } }
        ns.Synd.Held = function() return nil end
        local first = capture(ns, ns.Digest.Run, t1, {})
        local stampAfterOne = ns.db.digest.at
        local second = capture(ns, ns.Digest.Run, t2, {})
        check("[3] the first run reports the sold mail",
            has(joined(first), "1 auction mail"), joined(first))
        check("[3] the account-wide stamp ADVANCES after the print",
            stampAfterOne == t1 and ns.db.digest.at == t2,
            ("after one=%s after two=%s (want %s then %s)"):format(
                tostring(stampAfterOne), tostring(ns.db.digest.at), tostring(t1), tostring(t2)))
        check("[3] the second run does NOT repeat the sold/returned lines",
            not has(joined(second), "sold") and not has(joined(second), "returned"),
            joined(second))
        check("[3] ...and it says nothing changed since the stamp",
            second[1] == "nothing changed since 1m", tostring(second[1]))
    end

    -- ---------------------------------------------------------------- pin 4
    do
        local ns = world(files, NOW, { emptyBags = true })
        ns.db.digest = { at = NOW - HOUR }
        ns.db.inbox = { seen = {}, log = {
            { at = NOW - 60, kind = "sold", copper = 640, sender = "Auction House",
              subject = "Auction sold", items = {} },
        } }
        ns.Synd.Held = function() return nil end
        local said = capture(ns, ns.Digest.Run, NOW, {})
        local sold = findLine(said, "sold")
        check("[4] gold with no item ids prints the honest `1 auction mail` wording",
            sold == "sold      1 auction mail \194\183 6s 40c", tostring(sold))
        check("[4] ...and the word `stack` does NOT appear",
            not has(joined(said), "stack"), joined(said))
        -- two such mails: the plural is `2 mails`, not a stack count
        ns.db.digest = { at = NOW - HOUR }
        ns.db.inbox = { seen = {}, log = {
            { at = NOW - 61, kind = "sold", copper = 300, sender = "Auction House",
              subject = "Auction sold", items = {} },
            { at = NOW - 60, kind = "sold", copper = 340, sender = "Auction House",
              subject = "Auction sold", items = {} },
        } }
        local said2 = capture(ns, ns.Digest.Run, NOW, {})
        check("[4] two gold-only mails read `2 mails`, still with no stack word",
            findLine(said2, "sold") == "sold      2 mails \194\183 6s 40c"
                and not has(joined(said2), "stack"),
            tostring(findLine(said2, "sold")))
    end

    -- ---------------------------------------------------------------- pin 5
    local function orderWorld(cap, quote)
        local ns = world(files, NOW, { emptyBags = true, flags = { orders = true } })
        ns.db.digest = { at = NOW - HOUR }
        ns.Synd.Held = function() return nil end
        ns.db.stock = { demetrius = { ["2770"] = { toon = "Demetrius", order = 10,
            maxUnit = cap, name = "Copper Ore" } } }
        _G.InstallMidas({ fair = quote and { ["2770"] = quote } or {} })
        return capture(ns, ns.Digest.Run, NOW, {})
    end
    do
        local under = orderWorld(1200, 630)
        check("[5] a cap with a quote strictly below it prints WATCH",
            has(joined(under), "WATCH     Copper Ore is below your 12s cap (6s 30c)"),
            joined(under))
        local atCap = orderWorld(630, 630)
        check("[5] a quote EQUAL to the cap prints no WATCH",
            not has(joined(atCap), "WATCH"), joined(atCap))
        local noCap = orderWorld(nil, 630)
        check("[5] an order with no cap prints no WATCH",
            not has(joined(noCap), "WATCH"), joined(noCap))
    end

    -- ---------------------------------------------------------------- pin 6
    do
        local ns = world(files, NOW, { emptyBags = true, flags = { digest = false } })
        ns.db.digest = { at = NOW - HOUR }
        ns.Synd.Held = function() return nil end
        local said = capture(ns, function()
            local frame = ns.Digest.frame
            if frame and frame.__scripts and frame.__scripts.OnEvent then
                frame.__scripts.OnEvent(frame, "PLAYER_ENTERING_WORLD")
            end
            if type(_G.RUN_TIMERS) == "function" then _G.RUN_TIMERS(20) end
        end)
        check("[6] flag off: the login path prints nothing",
            #said == 0, joined(said))
        local onDemand = capture(ns, _G.SlashCmdList.FACTEUR, "digest")
        check("[6] flag off: `/fac digest` still prints",
            #onDemand >= 1, ("%d line(s)"):format(#onDemand))
        check("[6] ...and it refreshed the stamp",
            ns.db.digest.at ~= NOW - HOUR, tostring(ns.db.digest.at))
    end

    -- ---------------------------------------------------------------- pin 6b
    -- the SETTINGS switch: a real button, state in its label, ONE reader shared
    -- with the login path, OFF writes `false`, ON CLEARS the key to nil.
    do
        local ns = world(files, NOW, { emptyBags = true })
        ns.db.digest = { at = NOW - HOUR }
        ns.Synd.Held = function() return nil end
        local opened = pcall(function() ns.Settings:Open() end)
        local sw = _G.FacteurDigestToggle
        check("[6] the SETTINGS tab carries a real digest button",
            opened and type(sw) == "table", tostring(sw))
        local click = type(sw) == "table" and sw.__scripts and sw.__scripts.OnClick
        check("[6] ...and it is a Button the player clicks, not a slash line",
            type(click) == "function", type(click))
        local label = sw and sw.label and sw.label.GetText and sw.label:GetText() or ""
        check("[6] ...the absent flag reads ON in the label",
            has(label, "SESSION DIGEST \194\183 ON"), label)
        check("[6] ...and the fill is painted while it is on",
            sw and sw.fill and sw.fill.__shown == true, sw and tostring(sw.fill and sw.fill.__shown))
        local off = capture(ns, function() click(sw) end)
        check("[6] click OFF writes db.flags.digest == false",
            type(ns.db.flags) == "table" and ns.db.flags.digest == false,
            tostring(ns.db.flags and ns.db.flags.digest))
        check("[6] ...repaints to OFF immediately, without another reveal",
            has(sw.label:GetText(), "SESSION DIGEST \194\183 OFF"), sw.label:GetText())
        check("[6] ...and the fill is hidden",
            sw.fill.__shown == false, tostring(sw.fill.__shown))
        check("[6] ...and the login reader honours it (Enabled() == false)",
            ns.Digest.Enabled() == false, tostring(ns.Digest.Enabled()))
        check("[6] ...while `/fac digest` still prints (a deliberate ask)",
            (#capture(ns, _G.SlashCmdList.FACTEUR, "digest")) >= 1, "no lines")
        local on = capture(ns, function() click(sw) end)
        check("[6] click ON CLEARS the key to nil, never writes true",
            type(ns.db.flags) == "table" and ns.db.flags.digest == nil,
            tostring(ns.db.flags and ns.db.flags.digest))
        check("[6] ...the label reads ON again and the login digest returns",
            has(sw.label:GetText(), "SESSION DIGEST \194\183 ON") and ns.Digest.Enabled() == true,
            sw.label:GetText())
        check("[6] ...the player is told it takes effect at the next login",
            has(table.concat(off, " "), "next login"), table.concat(off, " / "))
        check("[6] ...and the ON click says the same for the return",
            has(table.concat(on, " "), "next login"), table.concat(on, " / "))
    end

    -- ---------------------------------------------------------------- pin 7
    do
        -- first ever: one line, then the stamp.
        local ns = world(files, NOW, { emptyBags = true })
        ns.Synd.Held = function() return nil end
        local said = capture(ns, ns.Digest.Run, NOW, {})
        check("[7] first ever run prints the first-session line once",
            #said == 1 and said[1] == "first session - nothing to compare yet", joined(said))
        check("[7] ...and sets the stamp so it never repeats",
            ns.db.digest.at == NOW, tostring(ns.db.digest and ns.db.digest.at))
    end
    do
        -- the login path is scheduled, one shot, and a glue frame suppresses it.
        local ns = world(files, NOW, { emptyBags = true })
        ns.db.digest = { at = NOW - HOUR }
        ns.Synd.Held = function() return nil end
        _G.CharacterSelectFrame = _G.CreateFrame("Frame")
        _G.CharacterSelectFrame:Show()
        local said = capture(ns, function()
            local frame = ns.Digest.frame
            frame.__scripts.OnEvent(frame, "PLAYER_ENTERING_WORLD")
            if type(_G.RUN_TIMERS) == "function" then _G.RUN_TIMERS(20) end
        end)
        check("[7] a full-screen glue frame suppresses the login run",
            #said == 0, joined(said))
        _G.CharacterSelectFrame:Hide()
        local said2 = capture(ns, function()
            local frame = ns.Digest.frame
            frame.__scripts.OnEvent(frame, "PLAYER_ENTERING_WORLD")
            if type(_G.RUN_TIMERS) == "function" then _G.RUN_TIMERS(20) end
        end)
        check("[7] once the world is up the login run prints once",
            #said2 >= 1, ("%d line(s)"):format(#said2))
        -- a second PLAYER_ENTERING_WORLD in the same session is not a second run
        local said3 = capture(ns, function()
            local frame = ns.Digest.frame
            frame.__scripts.OnEvent(frame, "PLAYER_ENTERING_WORLD")
            if type(_G.RUN_TIMERS) == "function" then _G.RUN_TIMERS(20) end
        end)
        check("[7] one shot per session: a second entering-world prints nothing",
            #said3 == 0, joined(said3))
    end
    do
        -- the block never exceeds eight lines: a noisy world is trimmed, header first.
        local ns = world(files, NOW, { flags = { orders = true } })
        ns.db.digest = { at = NOW - HOUR }
        ns.db.inbox = { seen = {}, log = {
            { at = NOW - 50, kind = "sold", copper = 640, items = { { id = 2589, name = "Linen Cloth", count = 2 } } },
            { at = NOW - 40, kind = "returned", ask = 100, items = { { id = 8544, name = "Heavy Silk Bandage", count = 1 } } },
        } }
        ns.Synd.Held = function() return 0 end
        ns.db.stock = { brinwen = { ["3928"] = { toon = "Brinwen", hold = 20, name = "Superior Healing Potion" } } }
        ns.db.stock.demetrius = { ["2770"] = { toon = "Demetrius", order = 40, maxUnit = 1200, name = "Copper Ore" } }
        _G.InstallMidas({ fair = { ["8544"] = 105, ["2770"] = 630 } })
        ns.Judge.last = { rows = {
            { verdict = "mail", to = "Demetrius", sendCount = 40, entry = { itemID = 2770, name = "Copper Ore", count = 40 } },
            { verdict = "mail", to = "Amelia", sendCount = 5, entry = { itemID = 2589, name = "Linen Cloth", count = 5 } },
        } }
        local said = capture(ns, ns.Digest.Run, NOW)
        -- the composition is FIXED: six content rows exist, so a world that has
        -- something to say in all six prints header + 6 = 7 lines. Pin that, not a
        -- vacuous `<= 8`: a bound no fixture can cross proves nothing.
        check("[7] a world with all six rows prints header + six lines",
            #said == 7, ("%d line(s): %s"):format(#said, joined(said)))
        local labels = { "sold", "returned", "short", "buy", "surplus", "WATCH" }
        local orderOk = true
        for i, label in ipairs(labels) do
            if not has(said[i + 1], label) then orderOk = false end
        end
        check("[7] ...in the order the player acts, none dropped",
            orderOk and has(said[1], "--- Facteur :: since 1h ago ---"), joined(said))
    end
    -- ---------------------------------------------------------------- pin 8
    do
        -- the witness classifies ONLY provably-auction mail: an invoice the
        -- client marks "seller". A player-sent package, a player's own gold and
        -- a purchase are logged for the dedupe and must NEVER print as a
        -- sold/returned auction row.
        local ns = world(files, NOW, { emptyBags = true })
        ns.db.digest = { at = NOW - HOUR }
        ns.Synd.Held = function() return nil end
        local mails = {
            { sender = "Auction House", subject = "Auction sold", money = 640,
              cod = 0, invoice = "seller" },
        }
        local function fakeInbox(list)
            override("GetInboxNumItems", function() return #list end)
            -- the client's order (MailFrame.lua:340): packageIcon,
            -- stationeryIcon, sender, subject, money (the attached copper),
            -- CODAmount, daysLeft, itemCount, wasRead, x, y, canReply, isGM
            override("GetInboxHeaderInfo", function(i)
                local m = list[i]
                if not m then return nil end
                return "pkg", "stat", m.sender, m.subject, m.money, m.cod or 0,
                    0, 0, true, 0, 0, false, false
            end)
            -- GetInboxText: text, texture, stationery, money, isInvoice
            override("GetInboxText", function(i)
                local m = list[i]
                return (m and m.body) or "", "tex", "stat", (m and m.money) or 0,
                    (m and m.invoice ~= nil) or false
            end)
            override("GetInboxInvoiceInfo", function(i)
                local m = list[i]
                if not m or not m.invoice then return nil end
                return m.invoice, m.subject, 0
            end)
            override("GetInboxItem", function(i, a)
                local m = list[i]
                local it = m and m.items and m.items[a]
                if not it then return nil end
                return it.name, it.id, "tex", it.count
            end)
        end
        fakeInbox(mails)
        local first = ns.Credits.ObserveInbox(NOW)
        local second = ns.Credits.ObserveInbox(NOW + 5)
        check("[8] the witness records a new mail once and dedupes a reopen",
            first == 1 and second == 0 and ns.Credits.InboxCount() == 1,
            ("first=%s second=%s count=%s"):format(tostring(first), tostring(second),
                tostring(ns.Credits.InboxCount())))
        local agg = ns.Credits.InboxSince(NOW - 1)
        check("[8] the witnessed gold is what the digest will claim",
            agg.soldMails == 1 and agg.gold == 640, ("soldMails=%s gold=%s"):format(
                tostring(agg.soldMails), tostring(agg.gold)))
        local said = capture(ns, ns.Digest.Run, NOW, {})
        check("[8] ...and the auction invoice still prints as the pinned line",
            findLine(said, "sold") == "sold      1 auction mail \194\183 6s 40c",
            tostring(findLine(said, "sold")))

        -- a C.O.D. letter carries copper in the 6th return, NOT in `money`: it is
        -- not a sale and must never be summed as one.
        mails[2] = { sender = "Auction House", subject = "C.O.D.", money = 0, cod = 640 }
        -- a package from the player's own character (Facteur's Mail fill
        -- main -> bank alt lands in this inbox) and a player's gold: neither is
        -- an auction, so neither may ever print.
        mails[3] = { sender = "Amelia", subject = "Materials", money = 0,
            items = { { id = 2589, name = "Linen Cloth", count = 20 } } }
        mails[4] = { sender = "Brinwen", subject = "Repayment", money = 500 }
        -- a purchase: the client marks it "buyer", so it is money SPENT, not sold
        mails[5] = { sender = "Auction House", subject = "Auction won", money = 0,
            invoice = "buyer", items = { { id = 3860, name = "Mithril Bar", count = 5 } } }
        -- a mail the client has not answered yet (no invoice): it must NOT be
        -- fingerprinted, because a real sale can look like this before its
        -- invoice loads. It is answered further below.
        mails[6] = { sender = "Auction House", subject = "Auction sold", money = 900 }
        local third = ns.Credits.ObserveInbox(NOW + 10)
        local agg2 = ns.Credits.InboxSince(NOW - 1)
        check("[8] a C.O.D. letter is witnessed but is NOT counted as a sale",
            third == 1 and agg2.soldMails == 1 and agg2.gold == 640,
            ("new=%s soldMails=%s gold=%s"):format(tostring(third),
                tostring(agg2.soldMails), tostring(agg2.gold)))
        local kinds = {}
        for _, rec in ipairs(ns.db.inbox.log) do kinds[#kinds + 1] = rec.kind end
        check("[8] a mail the client cannot prove yet is NOT recorded at all",
            ns.Credits.InboxCount() == 2, ("rows=%s kinds=%s"):format(
                tostring(ns.Credits.InboxCount()), table.concat(kinds, ",")))
        check("[8] a player-sent package is never logged as an auction mail",
            #agg2.returned == 0 and table.concat(kinds, ",") == "sold,other",
            table.concat(kinds, ","))
        check("[8] a player's gold never inflates the sold line",
            agg2.soldMails == 1 and agg2.gold == 640 and #agg2.soldItems == 0,
            ("soldMails=%s gold=%s"):format(tostring(agg2.soldMails), tostring(agg2.gold)))
        check("[8] a `buyer` invoice is the player's purchase, not a sale nor a return",
            kinds[2] == "other", table.concat(kinds, ","))
        ns.db.digest = { at = NOW - HOUR }
        local said2 = capture(ns, ns.Digest.Run, NOW, {})
        check("[8] ...so the block carries no `returned` row for the player's own mail",
            not has(joined(said2), "returned") and not has(joined(said2), "Linen Cloth")
                and not has(joined(said2), "Mithril Bar"),
            joined(said2))
        check("[8] ...and the player's 5s gift did not inflate the sold line",
            findLine(said2, "sold") == "sold      1 auction mail \194\183 6s 40c",
            tostring(findLine(said2, "sold")))
        -- the skip above costs a read, not a sale: the client answers the invoice
        -- on the next open and the sale is recorded then.
        mails[6].invoice = "seller"
        local fourth = ns.Credits.ObserveInbox(NOW + 20)
        local agg3 = ns.Credits.InboxSince(NOW - 1)
        check("[8] a sale the client answers on a LATER open is still recorded",
            fourth == 1 and agg3.soldMails == 2 and agg3.gold == 1540,
            ("new=%s soldMails=%s gold=%s"):format(tostring(fourth),
                tostring(agg3.soldMails), tostring(agg3.gold)))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("digest failures: " .. failures) end
end

_G.RUN = run
