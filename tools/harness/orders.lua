-- orders.lua -- QM-080 evidence: the ORDERS tab (Logic/Orders.lua, UI/Orders.lua).
--
-- Run after harness.lua (it replaces RUN, so it runs on its own):
--   cd tools/harness && node run.js <addonDir> harness.lua orders.lua
--
-- The fixture world is a bank alt ("Coppegate"), a hunter on "Nocturne" (the
-- stub's UnitName) and sharp arrows (item 2515) at a 200 stack cap -- the one
-- item whose stack maths the card names.
--
--   [1]  the FLAG: off by default. No ORDERS tab, no page, no frames, no
--        Credits read/write; the window's frame count is identical to a world
--        where this module does not exist at all; /fac debug says "orders: off".
--   [2]  the flag ON: four tabs, ORDERS between ITEMS and SETTINGS, a real page
--        child of the window, the tab click (the player path) lands on it.
--   [3]  MIGRATION: today's minimums become `hold` verbatim on the account row,
--        `order` starts nil, Judge's table is untouched, the verdicts/mail
--        counts are identical before and after, and a player-edited hold is
--        never rewritten.
--   [4]  STACK MATHS: 500 arrows at 200 = "2 x 200 + 100"; the mail split never
--        exceeds 12 attachments.
--   [5]  acceptance 1: 500 arrows, no price -> requested, buy = the stack plan,
--        cost "-", header "1 item unpriced", row says "no readings yet".
--   [6]  acceptance 2: 120 in the bank alt's bags + 80 in the mail -> have reads
--        "120 + 80 in the mail" (TWO numbers) and buy is 300, never 380.
--   [7]  acceptance 3: cap 12s with a 14s quote -> amber, "14s ea > 12s cap",
--        excluded from the cost total, still requested.
--   [8]  acceptance 4: 200 in stock -> ready; the FILL button (the player's
--        click) mails 200 with subject ORDER:, the row becomes in_transit with
--        "sent 200 of 500", and the units live in ns.Credits (no second ledger).
--   [9]  acceptance 5: the destination logs in with 500 -> the EXISTING scan
--        (Main.Refresh) records it, the order reads filled, the credit clears.
--  [10]  acceptance 6: cancel keeps the row as `cancelled`.
--  [11]  acceptance 7: "no readings yet", never an invented zero.
--  [12]  the GUARDRAIL: no transaction call in any built source, and an
--        ORDER: subject round-trips off the inbox.
--  [13]  physical-pixel text at 0.5/0.64/0.75/1.0 and the QM-078 padding rule
--        (the inset is the POSITION: both row edges land PAD inside the page).
--  [14]  the UI path: + ORDER box -> ADD, BUY stages (one chat line, no buy).
--  [16]  QM-116: every EditBox on the page is DRESSED (face, ground, insets,
--        ink) and the player's path is driven -- click, TYPE via Insert, Enter
--        submits; Escape closes the popup only; Enter on an empty item field
--        answers once.
--
-- Mutants this suite is written to kill (tools/harness/mutate-orders.py):
--   A  `have` counted twice (bags + credit as one number)
--   B  a guessed price entering the cost total
--   C  an over-cap order still counted as buyable
--   D  a second in-transit ledger (the order row keeps its own `sent`)
--   E  a transaction call in the source (the guardrail)
--   F  the migration rewriting `hold`
--   G  the flag read but not honoured (the tab built anyway)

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

-- --------------------------------------------------------------- the world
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

local frames = {}
local chat = {}

--- Instrument CreateFrame BEFORE the load: every frame the addon builds is
--- kept, and the stub's nondescript setters are recorded (sizes, anchors, the
--- text colour a string wears -- which is how "amber" is measured).
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        local cfs = w.CreateFontString
        w.CreateFontString = function(self, ...)
            local fs = cfs(self, ...)
            fs.SetTextColor = function(s, r, g, b, a)
                rawset(s, "__col", { tonumber(r) or 1, tonumber(g) or 1, tonumber(b) or 1, tonumber(a) or 1 })
            end
            return fs
        end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        w.EnableMouse = function(s, v) rawset(s, "__mouse", v ~= false) end
        return w
    end)
end

-- QM-085: the shared load funnel from harness.lua (a throwing file is named and
-- the run fails); the fallback keeps the contract for a standalone run.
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

--- Without the two QM-080 files: the "module absent" baseline for [1].
local function withoutOrders(files)
    local list = {}
    for _, f in ipairs(files) do
        if f.name ~= "Logic/Orders.lua" and f.name ~= "UI/Orders.lua" then
            list[#list + 1] = f
        end
    end
    return list
end

local ARROW = 2515           -- Sharp Arrow, a 200 stack (the fixture below)
local CLOTH = 2589           -- Linen Cloth, a 20 stack (harness fixture)

--- The item cache the world reads: the harness's own items plus Sharp Arrow at
--- a 200 cap. Written to the client's own shape (the 18 returns of
--- C_Item.GetItemInfo on 16001).
local function withArrows()
    local real = _G.C_Item and _G.C_Item.GetItemInfo
    override("C_Item.GetItemInfo", function(id)
        if tonumber(id) == ARROW then
            return "Sharp Arrow", "|cff9d9d9d|Hitem:2515::::::::::|h[Sharp Arrow]|h|r",
                1, 1, 1, "Projectile", "Arrow", 200, "", "icon", 1, 6, 3, 0, 0, 0, false, ""
        end
        return real(id)
    end)
end

--- One world. `opts`:
---   flag      ns.db.flags.orders before the load (nil = off)
---   bank      the bank alt's name (default Coppegate)
---   minPerToon today's minimums (Judge's table)
---   stock     ns.db.stock rows (the order book)
---   counts    ns.db.counts readings
---   price     a per-item unit price table, stubbed through ns.Prices.Unit
---   fill      replace ns.Mail.Fill with a recorder (returns true)
---   bags      { [itemID] = count } in the PLAYER's bags (the scan reads it)
---   scale     the client's uiScale
local function world(files, opts)
    opts = opts or {}
    reset()
    frames = {}
    chat = {}
    instrument()
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = tostring(t) end })
    withArrows()
    if opts.scale then
        override("C_CVar", { GetCVar = function(name)
            if name == "uiScale" then return tostring(opts.scale) end
            return nil
        end })
    end
    if opts.bags then
        local count = opts.bags[ARROW] or 0
        override("C_Container", {
            GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end,
            GetContainerItemLink = function(bag, slot)
                if bag ~= 0 or slot ~= 1 then return nil end
                return "|cff9d9d9d|Hitem:2515::::::::::|h[Sharp Arrow]|h|r"
            end,
            GetContainerItemInfo = function(bag, slot)
                if bag ~= 0 or slot ~= 1 then return nil end
                return { itemID = ARROW, stackCount = count, quality = 1 }
            end,
            PickupContainerItem = function() return nil end,
        })
    end

    local db = { flags = opts.flag and { orders = true } or nil }
    if opts.minPerToon then db.minPerToon = opts.minPerToon end
    if opts.stock then db.stock = opts.stock end
    if opts.counts then db.counts = opts.counts end
    _G.FacteurDB = db

    local ns = loadFresh(files)
    ns.db.roles = { bank = opts.bank or "Coppegate" }
    ns.db.known = { Nocturne = true, Coppegate = true }

    if opts.price then
        local prices = ns.Prices
        local realUnit, realProv = prices.Unit, prices.Provenance
        prices.Unit = function(id)
            local unit = opts.price[tonumber(id)]
            if unit then return unit end
            return realUnit(id)
        end
        prices.Provenance = function(id)
            if opts.price[tonumber(id)] then return "CJ" end
            return realProv(id)
        end
    end
    if opts.fill then
        ns.Mail.Fill = function(self, delivery)
            chat[#chat + 1] = "MAIL " .. tostring(delivery.subject)
            ns.__mailed = ns.__mailed or {}
            ns.__mailed[#ns.__mailed + 1] = delivery
            return true
        end
    end
    return ns
end

-- ------------------------------------------------------------------ readers
local function kids(w) return rawget(w, "__children") or {} end
local function walk(w, fn)
    fn(w)
    for _, k in ipairs(kids(w)) do walk(k, fn) end
end
local function win() return _G.FacteurFrame end
local function click(btn, ...)
    if type(btn) ~= "table" or type(btn.__scripts) ~= "table"
        or type(btn.__scripts.OnClick) ~= "function" then
        return false, "no OnClick"
    end
    return pcall(btn.__scripts.OnClick, btn, ...)
end
local function findButton(root, pred)
    local found
    walk(root, function(w)
        if not found and rawget(w, "__kind") == "Button" and pred(w) then found = w end
    end)
    return found
end
local function firstRow(ns)
    local list = ns.Orders.Deficits(nil, { state = "all" })
    return list[1]
end
local function rowText(ns, i)
    return ns.OrdersUI.Info().shown[i or 1]
end
local function newOrder(ns, toon, item, qty, cap, note)
    return ns.Orders.Add(toon or "Nocturne", item or ARROW, qty or 500, cap, note)
end
local function frameCount() return #frames end

-- ===========================================================================
local function run(files)
    -- ================================================= [1] the flag, off
    do
        local ns = world(files, {})
        check("[1] the flag is OFF on a fresh install", ns.Orders.On() == false)
        check("[1] ...and Deficits answers empty", #ns.Orders.Deficits() == 0)
        check("[1] ...and List answers empty", #ns.Orders.List() == 0)
        check("[1] ...and no Credits book is created", ns.db.credits == nil,
            tostring(ns.db.credits))

        -- an order written into the save is INERT while the flag is off
        ns.db.stock = { nocturne = { [tostring(ARROW)] = { order = 500, toon = "Nocturne" } } }
        check("[1] a saved order is inert with the flag off", #ns.Orders.Deficits() == 0)
        check("[1] ...and no credits read happens", ns.Orders.Mailed("Nocturne", ARROW) == 0)

        -- the window: three tabs, no page, and the module read is not reached
        ns.Main:Toggle()
        local keys = ns.Tabs.KEYS
        check("[1] the window has three tabs", #keys == 3, #keys)
        check("[1] ...ITEMS / SETTINGS / GOLD, in that order",
            keys[1] == "items" and keys[2] == "settings" and keys[3] == "gold",
            table.concat(keys, ","))
        check("[1] selecting ORDERS answers false (no page exists)",
            ns.Tabs.Select("orders") == false)
        check("[1] the Orders page was never built",
            ns.OrdersUI.Frame() == nil and ns.OrdersUI.Info().built == 0)
        local off = frameCount()

        -- the same world with the two files absent: the SAME frame count
        local nsB = world(withoutOrders(files), {})
        nsB.Main:Toggle()
        check("[1] frame count with the flag off == frame count without the module",
            frameCount() == off, ("with=%d without=%d"):format(off, frameCount()))
        check("[1] ...and the module-absent world has the same three tabs",
            #nsB.Tabs.KEYS == 3)

        -- /fac debug: the one line that answers "where is the tab"
        local nsC = world(files, {})
        local dump = nsC.Debug.Build()
        check("[1] /fac debug prints 'orders: off'", has(dump, "orders     : orders: off"),
            (dump:match("orders[^\n]*") or "?"))
    end

    -- ================================================== [2] the flag, on
    do
        local ns = world(files, { flag = true })
        ns.Main:Toggle()
        local keys = ns.Tabs.KEYS
        check("[2] four tabs with the flag on", #keys == 4, #keys)
        check("[2] ...ORDERS sits between ITEMS and SETTINGS",
            keys[1] == "items" and keys[2] == "orders" and keys[3] == "settings"
            and keys[4] == "gold", table.concat(keys, ","))
        local page = ns.OrdersUI.Frame()
        check("[2] the page is built", type(page) == "table", tostring(page))
        check("[2] ...as a page of the one window (not a window of its own)",
            page and rawget(page, "__parent") == win())
        check("[2] ...raised above the window's content",
            page and (rawget(page, "__frameLevel") or 0) > (rawget(win(), "__frameLevel") or 1))

        -- the player path: a click on the ORDERS tab
        local tab = findButton(win(), function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "ORDERS"
        end)
        check("[2] the ORDERS tab button exists", type(tab) == "table")
        local okClick = click(tab)
        check("[2] clicking ORDERS lands on the tab",
            okClick and ns.Tabs.Current() == "orders", ns.Tabs.Current())
        check("[2] ...and the items page is hidden while it is up",
            ns.Tabs.Info().shown.items == false)

        -- the Items tab still works exactly as before
        ns.Tabs.Select("items")
        check("[2] ITEMS still selects", ns.Tabs.Current() == "items")
        check("[2] ...with its page shown", ns.Tabs.Info().shown.items == true)
    end

    -- ============================================== [3] the migration
    do
        local floors = { [CLOTH] = 20, [2770] = 5 }
        local ns = world(files, { flag = true, minPerToon = floors })
        -- the keep/mail behaviour BEFORE the migration runs
        local function summary()
            local out2 = {}
            for _, row in ipairs(ns.Judge:Verdicts()) do
                out2[#out2 + 1] = ("%s:%s:%s:%s"):format(
                    tostring(row.entry.itemID), tostring(row.verdict),
                    tostring(row.to), tostring(row.sendCount or row.keepCount or ""))
            end
            table.sort(out2)
            return table.concat(out2, "|")
        end
        local before = summary()
        ns.Orders.Migrate()
        local after = summary()
        check("[3] the migration leaves item behaviour byte-identical",
            before == after, before:sub(1, 60) .. " vs " .. after:sub(1, 60))
        check("[3] today's minimums are the hold, verbatim",
            ns.db.stock["*"][tostring(CLOTH)].hold == 20
            and ns.db.stock["*"]["2770"].hold == 5,
            tostring(ns.db.stock["*"][tostring(CLOTH)].hold))
        check("[3] ...and `order` starts nil",
            ns.db.stock["*"][tostring(CLOTH)].order == nil)
        check("[3] Judge's own table is untouched",
            ns.db.minPerToon[CLOTH] == 20 and ns.db.minPerToon[2770] == 5)
        local seeded = ns.Orders.Migrate()
        check("[3] a second migration seeds nothing (idempotent)", seeded == 0, seeded)
        -- a hold the player edited is never rewritten
        ns.db.stock["*"][tostring(CLOTH)].hold = 99
        ns.db.stockVersion = nil
        ns.Orders.Migrate()
        check("[3] a player-edited hold survives a re-run",
            ns.db.stock["*"][tostring(CLOTH)].hold == 99,
            tostring(ns.db.stock["*"][tostring(CLOTH)].hold))
        check("[3] ...and the account floor is still Judge's own number",
            ns.Judge:Minimum(CLOTH) == 20, tostring(ns.Judge:Minimum(CLOTH)))
    end

    -- ================================================= [4] stack maths
    do
        local ns = world(files, { flag = true })
        local s = ns.Orders.Stacks(ARROW, 500)
        check("[4] 500 arrows at 200 = 2 x 200 + 100",
            s.text == "2 x 200 + 100" and s.count == 3, s.text)
        check("[4] ...one plan entry per attachment",
            #s.plan == 3 and s.plan[1] == 200 and s.plan[3] == 100)
        check("[4] 400 arrows = 2 x 200", ns.Orders.Stacks(ARROW, 400).text == "2 x 200")
        check("[4] 200 arrows = one full stack", ns.Orders.Stacks(ARROW, 200).text == "200")
        local plan = ns.Orders.MailPlan(ARROW, 2500)
        check("[4] 2500 arrows split into two mails (13 stacks > 12)",
            plan.mailCount == 2 and plan.mails[1].stacks == 12 and plan.mails[2].units == 100,
            ("mails=%d first=%s"):format(plan.mailCount, tostring(plan.mails[1].units)))
    end

    -- ============================ [5] acceptance 1: no price, no reading
    do
        local ns = world(files, { flag = true })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        newOrder(ns, "Nocturne", ARROW, 500)
        ns.OrdersUI.Draw()
        local r = firstRow(ns)
        check("[5] state is requested", r.state == "requested", r.state)
        check("[5] buy is the whole 500", r.buy == 500, r.buy)
        check("[5] ...with the stack plan", r.stackText == "2 x 200 + 100", r.stackText)
        check("[5] no price -> cost nil, price column '-'",
            r.cost == nil and r.priceText == "-", tostring(r.cost))
        check("[5] ...and the row says 'no readings yet'", r.stateText == "no readings yet", r.stateText)
        local total = ns.Orders.Total(ns.Orders.Deficits())
        check("[5] the header says '1 item unpriced'",
            has(total.text, "1 item unpriced") and has(total.text, "1 open"),
            total.text)
        local ui = rowText(ns)
        check("[5] UI: need 500 / have '-' / buy '500 (2 x 200 + 100)'",
            ui and ui.need == "500" and ui.have == "-"
            and ui.buy == "500 (2 x 200 + 100)", ui and (ui.need .. "|" .. ui.have .. "|" .. ui.buy))
        check("[5] UI: price '-' and cost '-'",
            ui and ui.price == "-" and ui.cost == "-", ui and (ui.price .. "|" .. ui.cost))
        check("[5] UI: the state column carries the sentence",
            ui and ui.stateText == "no readings yet", ui and ui.stateText)
    end

    -- ================= [6] acceptance 2: bags + mail are TWO numbers
    do
        local ns = world(files, { flag = true,
            counts = { coppegate = { [tostring(ARROW)] = { count = 120, at = 1000 } } } })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        newOrder(ns, "Nocturne", ARROW, 500)
        ns.Credits.CreditItems("Nocturne", ARROW, 80, "order", 1000, 0, "Sharp Arrow")
        ns.OrdersUI.Draw()
        local r = firstRow(ns)
        check("[6] have reads '120 + 80 in the mail'", r.haveText == "120 + 80 in the mail", r.haveText)
        check("[6] buy is 300, never 380", r.buy == 300, r.buy)
        check("[6] ...and the stack plan follows the 300",
            r.stackText == "200 + 100", r.stackText)
        check("[6] the state is in_transit while the mail is in the air",
            r.state == "in_transit" and r.stateText == "sent 80 of 500", r.stateText)
        check("[6] the 80 is the ONE credit book's answer",
            ns.Credits.ItemsFor("Nocturne", ARROW) == 80)
        local ui = rowText(ns)
        check("[6] UI: have '120 + 80 in the mail', buy starts with 300",
            ui and ui.have == "120 + 80 in the mail" and ui.buy:sub(1, 3) == "300",
            ui and (ui.have .. "|" .. ui.buy))
    end

    -- ====================== [7] acceptance 3: over the cap, never buyable
    do
        local ns = world(files, { flag = true, price = { [ARROW] = 1400, [CLOTH] = 500 },
            counts = { coppegate = { [tostring(ARROW)] = { count = 0, at = 1000 } } } })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        newOrder(ns, "Nocturne", ARROW, 500, 1200)          -- 12s cap
        newOrder(ns, "Nocturne", CLOTH, 10)                -- 500c each, no cap
        ns.OrdersUI.Draw()
        local rows = ns.Orders.Deficits()
        local over, inside
        for _, row in ipairs(rows) do
            if row.itemID == ARROW then over = row else inside = row end
        end
        check("[7] the 14s quote is over the 12s cap", over and over.fit == "over", over and over.fit)
        check("[7] ...and the row says '14s ea > 12s cap'",
            over and over.priceText == "14s ea > 12s cap", over and over.priceText)
        check("[7] ...its cost is not computed", over and over.cost == nil)
        check("[7] ...and it is STILL requested (never counted as buyable)",
            over and over.state == "requested", over and over.state)
        check("[7] the priced, in-cap row has a cost", inside and inside.cost == 5000,
            inside and tostring(inside.cost))
        local total = ns.Orders.Total(rows)
        check("[7] the total EXCLUDES the over-cap order", total.cost == 5000, total.cost)
        check("[7] ...and says '1 item over cap'", has(total.text, "1 item over cap"), total.text)
        -- amber: the price string wears the badge token, the in-cap one does not
        local page = ns.OrdersUI.Frame()
        local amber, normal
        walk(page, function(w)
            if rawget(w, "__kind") == "FontString" then
                local t = w:GetText()
                if t == "14s ea > 12s cap" then amber = rawget(w, "__col") end
                if t == "5s ea" then normal = rawget(w, "__col") end
            end
        end)
        local badge = ns.OrdersUI.AMBER
        local function isBadge(col)
            if not col or not badge then return false end
            return math.abs(col[1] - badge[1]) < 0.01 and math.abs(col[2] - badge[2]) < 0.01
                and math.abs(col[3] - badge[3]) < 0.01
        end
        check("[7] the over-cap price is drawn in the amber (badge) token",
            amber and isBadge(amber),
            amber and table.concat(amber, ",") or "nil")
        check("[7] ...and an in-cap price is not",
            normal and not isBadge(normal),
            normal and table.concat(normal, ",") or "nil")
    end

    -- ============ [8] acceptance 4: ready -> FILL -> in_transit, credits
    do
        local ns = world(files, { flag = true, fill = true,
            counts = { coppegate = { [tostring(ARROW)] = { count = 200, at = 1000 } } } })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        newOrder(ns, "Nocturne", ARROW, 500)
        ns.OrdersUI.Draw()
        local r = firstRow(ns)
        check("[8] 200 in the bank alt's bags -> ready",
            r.state == "ready" and has(r.stateText, "mail 200"), r.stateText)

        -- the player's click on ORDERS . FILL
        local fillBtn = findButton(ns.OrdersUI.Frame(), function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "ORDERS \194\183 FILL"
        end)
        check("[8] the FILL button exists", type(fillBtn) == "table")
        click(fillBtn)
        ns.OrdersUI.Draw()

        local mailed = ns.__mailed or {}
        check("[8] ONE mail was filled", #mailed == 1, #mailed)
        check("[8] ...addressed to the order's toon", mailed[1] and mailed[1].to == "Nocturne",
            mailed[1] and mailed[1].to)
        check("[8] ...carrying 200 units", mailed[1] and mailed[1].items[1].count == 200,
            mailed[1] and mailed[1].items[1].count)
        check("[8] ...with an ORDER: subject",
            mailed[1] and mailed[1].subject == "ORDER: Sharp Arrow x500",
            mailed[1] and mailed[1].subject)
        check("[8] ...and a body that states the shortfall (200 of 500)",
            mailed[1] and has(mailed[1].body, "sent 200 of 500")
            and has(mailed[1].body, "300 still on the shopping list"),
            mailed[1] and mailed[1].body)

        local after = firstRow(ns)
        check("[8] the order is in_transit", after.state == "in_transit", after.state)
        check("[8] ...saying 'sent 200 of 500'", after.stateText == "sent 200 of 500", after.stateText)
        check("[8] ...with have '0 + 200 in the mail'", after.haveText == "0 + 200 in the mail",
            after.haveText)
        check("[8] ...and 300 still to buy", after.buy == 300, after.buy)
        check("[8] the units are in ns.Credits (the one ledger)",
            ns.Credits.ItemsFor("Nocturne", ARROW) == 200)
        local open = ns.Credits.ItemOpen()
        check("[8] ...with a reason", #open == 1 and open[1].reason == "order",
            open[1] and tostring(open[1].reason))
        -- NO SECOND LEDGER: the order row holds no count of its own
        local saved = ns.db.stock["nocturne"][tostring(ARROW)]
        check("[8] the order row keeps no `sent` field (no second tracker)",
            saved.sent == nil and saved.inTransit == nil and saved.mailed == nil,
            tostring(saved.sent))
        check("[8] ...and nothing in the save mirrors the credit",
            ns.db.itemCredits == nil and ns.db.transit == nil)
    end

    -- ============ [9] acceptance 5: the destination's own scan fills it
    do
        local ns = world(files, { flag = true, fill = true,
            counts = { coppegate = { [tostring(ARROW)] = { count = 200, at = 1000 } } } })
        ns.Main:Toggle()
        newOrder(ns, "Nocturne", ARROW, 500)
        ns.Orders.Fill()
        local mid = firstRow(ns)
        check("[9] before the destination logs in: in_transit, 200 in the mail",
            mid.state == "in_transit" and ns.Credits.ItemsFor("Nocturne", ARROW) == 200,
            mid.state)

        -- the destination logs in WITH 500 arrows in its bags: the EXISTING scan
        local base = _G.C_Container
        override("C_Container", {
            GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end,
            GetContainerItemLink = function(bag, slot)
                if bag ~= 0 or slot ~= 1 then return nil end
                return "|cff9d9d9d|Hitem:2515::::::::::|h[Sharp Arrow]|h|r"
            end,
            GetContainerItemInfo = function(bag, slot)
                if bag ~= 0 or slot ~= 1 then return nil end
                return { itemID = ARROW, stackCount = 500, quality = 1 }
            end,
            PickupContainerItem = base and base.PickupContainerItem or function() end,
        })
        ns.Main.Refresh()          -- one pass of the addon's own scan
        local done = firstRow(ns)
        check("[9] the scan recorded the destination's bags",
            ns.Orders.Count("Nocturne", ARROW) == 500,
            tostring(ns.Orders.Count("Nocturne", ARROW)))
        check("[9] the order reads filled (measured, not assumed)", done.state == "filled", done.state)
        check("[9] ...and the in-transit credit is settled by that reading",
            ns.Credits.ItemsFor("Nocturne", ARROW) == 0)
        check("[9] a filled order leaves the open list",
            #ns.Orders.Deficits() == 0)
        check("[9] ...but is still on the all list",
            #ns.Orders.Deficits(nil, { state = "all" }) == 1)
    end

    -- ======================================= [10] acceptance 6: cancel
    do
        local ns = world(files, { flag = true })
        newOrder(ns, "Nocturne", ARROW, 500)
        ns.Orders.Cancel("Nocturne", ARROW)
        local all = ns.Orders.Deficits(nil, { state = "all" })
        check("[10] a cancelled order stays on the list", #all == 1, #all)
        check("[10] ...reading cancelled", all[1].state == "cancelled", all[1].state)
        check("[10] ...and it is not open",
            #ns.Orders.Deficits() == 0)
        check("[10] ...and the row is still in the save",
            ns.db.stock["nocturne"][tostring(ARROW)] ~= nil)
    end

    -- ============================ [11] acceptance 7: no invented zeros
    do
        local ns = world(files, { flag = true })
        newOrder(ns, "Nocturne", ARROW, 500)
        local r = firstRow(ns)
        check("[11] a toon with no reading has NO count", r.held == nil, tostring(r.held))
        check("[11] ...and no zero was written for it",
            ns.Orders.Count("Coppegate", ARROW) == nil
            and (ns.db.counts == nil or ns.db.counts.coppegate == nil),
            tostring(ns.Orders.Count("Coppegate", ARROW)))
        check("[11] ...have reads '-'", r.haveText == "-", r.haveText)
        check("[11] ...and the row says 'no readings yet'", r.stateText == "no readings yet")
    end

    -- ============================= [12] the guardrail: no automation
    do
        local banned = { "BuyItem", "PostItem", "PlaceBid", "StartAuctions" }
        local function code(line)
            -- comments are not code: "SendMailFrame_Reset() on it" is prose
            return (line:gsub("%-%-.*$", ""))
        end
        local hits, sendHits = {}, {}
        for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
            for line in (f.code .. "\n"):gmatch("([^\n]*)\n") do
                local c = code(line)
                for _, name in ipairs(banned) do
                    if c:find(name, 1, true) then
                        hits[#hits + 1] = f.name .. ": " .. name
                    end
                end
                if c:match("SendMail%s*%(") then
                    sendHits[#sendHits + 1] = f.name
                end
            end
        end
        check("[12] no BuyItem / PostItem / PlaceBid / StartAuctions in any built source",
            #hits == 0, table.concat(hits, ", "))
        check("[12] no SendMail() call anywhere (the player presses Send)", #sendHits == 0,
            table.concat(sendHits, ", "))
        -- and the two new files carry none of the five at all
        local ours, orderHits = { "Logic/Orders.lua", "UI/Orders.lua" }, {}
        for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
            for _, name in ipairs(ours) do
                if f.name == name then
                    for line in (f.code .. "\n"):gmatch("([^\n]*)\n") do
                        local c = code(line)
                        for _, word in ipairs({ "BuyItem", "PostItem", "PlaceBid", "StartAuctions", "SendMail" }) do
                            if c:find(word, 1, true) then
                                orderHits[#orderHits + 1] = f.name .. ": " .. word
                            end
                        end
                    end
                end
            end
        end
        check("[12] the Orders files carry no transaction call", #orderHits == 0,
            table.concat(orderHits, ", "))

        -- the ORDER: subject round-trip (the crafter's side reads it off mail)
        local ns = world(files, { flag = true })
        local parsed = ns.Orders.ParseSubject("ORDER: Enchant Bracer x4")
        check("[12] 'ORDER: Enchant Bracer x4' parses", parsed and parsed.name == "Enchant Bracer"
            and parsed.count == 4, parsed and parsed.name)
        check("[12] a subject that is not an order parses as nil",
            ns.Orders.ParseSubject("Re: hi") == nil)
        override("GetInboxNumItems", function() return 1 end)
        override("GetInboxHeaderInfo", function() return "ORDER: Enchant Bracer x4", nil, "Nocturne" end)
        local incoming = ns.Orders.Incoming()
        check("[12] the inbox carries the incoming order", #incoming == 1
            and incoming[1].count == 4 and incoming[1].from == "Nocturne",
            #incoming)
    end

    -- =============== [13] physical-pixel text and the QM-078 padding rule
    do
        local SCALES = { 0.5, 0.64, 0.75, 1.0 }
        local PAD = 12
        for _, scale in ipairs(SCALES) do
            local tag = ("@%.2f"):format(scale)
            local ns = world(files, { flag = true, scale = scale,
                counts = { coppegate = { [tostring(ARROW)] = { count = 50, at = 1000 } } } })
            ns.Main:Toggle()
            ns.Tabs.Select("orders")
            newOrder(ns, "Nocturne", ARROW, 500)
            ns.OrdersUI.Draw()
            local page = ns.OrdersUI.Frame()
            check("[13] " .. tag .. " the page exists", type(page) == "table")

            -- every string states a WHOLE physical pixel size
            local strings, pxed, fractional = 0, 0, 0
            walk(page, function(w)
                if rawget(w, "__kind") == "FontString" then
                    strings = strings + 1
                    local px = rawget(w, "__qmPx")
                    if px then
                        pxed = pxed + 1
                        if px ~= math.floor(px) then fractional = fractional + 1 end
                        local _, size = w:GetFont()
                        local want = px / scale
                        if math.abs((size or 0) - want) > 0.001 then
                            fractional = fractional + 1000
                        end
                    end
                end
            end)
            check("[13] " .. tag .. " every page string is sized in physical px",
                strings > 10 and pxed == strings, ("strings=%d px=%d"):format(strings, pxed))
            check("[13] " .. tag .. " ...and each size is that px / uiScale (no fractions)",
                fractional == 0, fractional)

            -- QM-078: the inset lives in the POSITION, on both edges
            local row = kids(page)[1]
            local foundRow
            for _, kid in ipairs(kids(page)) do
                local pts = rawget(kid, "__pts")
                if pts and pts[1] and pts[1][1] == "TOPLEFT" and pts[1][4] == PAD
                    and pts[2] and pts[2][1] == "TOPRIGHT" then
                    foundRow = kid
                end
            end
            row = foundRow or row
            local pts = rawget(row, "__pts") or {}
            local left, right
            for _, p in ipairs(pts) do
                if p[1] == "TOPLEFT" then left = tonumber(p[4]) end
                if p[1] == "TOPRIGHT" then right = tonumber(p[4]) end
            end
            check("[13] " .. tag .. " a row is anchored on BOTH edges", left ~= nil and right ~= nil,
                tostring(left) .. "/" .. tostring(right))
            check("[13] " .. tag .. " ...PAD in from the left and PAD in from the right",
                left and right and math.abs(left - PAD) < 0.001
                and math.abs(right + PAD) < 0.001,
                tostring(left) .. "/" .. tostring(right))
        end
    end

    -- ================================= [14] the UI path: + ORDER and BUY
    do
        local ns = world(files, { flag = true })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        local page = ns.OrdersUI.Frame()
        local addBtn = findButton(page, function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "+ ORDER"
        end)
        check("[14] the + ORDER button exists", type(addBtn) == "table")
        click(addBtn)
        check("[14] ...and opens the order box", ns.OrdersUI.Info().add == true)

        -- the box takes a link (what a paste from the bags is)
        local pop = _G.FacteurOrderAdd
        pop.boxes.toon:SetText("Nocturne")
        pop.boxes.item:SetText("|cff9d9d9d|Hitem:2515::::::::::|h[Sharp Arrow]|h|r")
        pop.boxes.qty:SetText("500")
        pop.boxes.cap:SetText("12s")
        local submit = findButton(pop, function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "ADD"
        end)
        click(submit)
        ns.OrdersUI.Draw()
        local r = firstRow(ns)
        check("[14] ADD wrote the order", r and r.requested == 500, r and r.requested)
        check("[14] ...with the cap converted from '12s'", r and r.maxUnit == 1200,
            r and tostring(r.maxUnit))
        check("[14] ...and the box closed", ns.OrdersUI.Info().add == false)

        -- a typed NAME cannot be resolved offline: refused with a sentence
        local okName, why = ns.OrdersUI.ResolveItem("Sharp Arrow")
        check("[14] a typed name is refused with a reason",
            okName == nil and has(why, "item link"), tostring(why))

        -- BUY stages and never transacts
        local before = #chat
        local buyBtn = findButton(page, function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "BUY"
        end)
        check("[14] a BUY button is on the first row", type(buyBtn) == "table")
        local okBuy, buyErr = click(buyBtn)
        local staged
        for i = before + 1, #chat do
            if has(chat[i], "buy 500 x Sharp Arrow") then staged = chat[i] end
        end
        check("[14] BUY stages one chat line with the stack count",
            staged ~= nil and has(staged, "2 x 200 + 100"),
            tostring(okBuy) .. "/" .. tostring(buyErr) .. " :: " .. table.concat(chat, " || "))
        check("[14] ...and buys nothing (no transaction stub was reached)",
            _G.__bought == nil)
    end

    -- ================================= [15] QM-085: a degraded tab says so
    do
        -- The QM-080 regression shape: the module is not there at all. The tab
        -- must keep working AND say which dependency it lost, once.
        local ns = world(files, { flag = true })
        ns.Credits = nil
        check("[15] with ns.Credits missing the reader answers 0, it does not throw",
            ns.Orders.Mailed("Nocturne", ARROW) == 0)
        check("[15] ...and a second read is still 0 (pcall, not a crash)",
            ns.Orders.Mailed("Nocturne", ARROW) == 0)
        local info = ns.Orders.Info() or {}
        local rec = type(info.degraded) == "table" and info.degraded["Credits.ItemsFor"] or nil
        check("[15] ...the first failure is kept once, with a count",
            type(rec) == "table" and rec.n == 2 and tostring(rec.err):find("missing", 1, true) ~= nil,
            type(rec) == "table" and (tostring(rec.err) .. " x" .. tostring(rec.n)) or "no record")
        local said = ns.Orders.Line()
        check("[15] ...and /fac debug's orders line NAMES it",
            has(said, "degraded") and has(said, "Credits.ItemsFor"), said)

        -- the same world with the module back: no degradation is invented
        local clean = world(files, { flag = true })
        check("[15] a healthy world reports no degradation",
            next(clean.Orders.Info().degraded or {}) == nil)
    end

    -- ================================= [16] QM-116: the fields the player types into
    do
        -- An EditBox with no face draws no text and no caret, and with no
        -- ground there is nothing to aim at: the "+ ORDER" popup read as an
        -- empty panel. So every field on the page is walked, not just the four
        -- the card names -- the crafts boxes a player types a count into are
        -- built by the same one builder.
        local function groundOf(box)
            for _, kid in ipairs(kids(box)) do
                if rawget(kid, "__kind") == "Texture"
                    and rawget(kid, "__layer") == "BACKGROUND" then return kid end
            end
            return nil
        end
        local function insetsOf(box)
            local ins = rawget(box, "__insets")
            if type(ins) ~= "table" then return nil end
            if (ins[1] or 0) <= 0 or (ins[2] or 0) <= 0 then return nil end
            return ins
        end
        local function dressed(box)
            return rawget(box, "__fontObject") and groundOf(box) and insetsOf(box)
                and (type(rawget(box, "__col")) == "table")
        end
        local function fireEv(w, ev)
            local cb = rawget(w, "__scripts") and rawget(w, "__scripts")[ev]
            if type(cb) ~= "function" then return false end
            return pcall(cb, w)
        end
        local function said(txt)
            local n = 0
            for _, line in ipairs(chat) do
                if has(line, txt) then n = n + 1 end
            end
            return n
        end

        local ns = world(files, { flag = true })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        local page = ns.OrdersUI.Frame()
        local pop = _G.FacteurOrderAdd
        local openBtn = findButton(page, function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "+ ORDER"
        end)
        click(openBtn)
        check("[16] the popup is open for the field checks",
            pop ~= nil and pop:IsShown() == true)

        local boxes = {}
        walk(page, function(w)
            if rawget(w, "__kind") == "EditBox" then boxes[#boxes + 1] = w end
        end)
        local popSet, fontlessPopup = {}, {}
        for _, key in ipairs({ "toon", "item", "qty", "cap" }) do
            local box = pop.boxes[key]
            popSet[box] = true
            if not dressed(box) then fontlessPopup[#fontlessPopup + 1] = key end
        end
        local crafts, fontlessCrafts = 0, 0
        for _, box in ipairs(boxes) do
            if not popSet[box] then
                crafts = crafts + 1
                if not dressed(box) then fontlessCrafts = fontlessCrafts + 1 end
            end
        end
        local bad = #fontlessPopup + fontlessCrafts
        local detail
        if bad > 0 then
            detail = ("%d fontless: %s; %d fontless: crafts boxes")
                :format(#fontlessPopup, table.concat(fontlessPopup, " "), fontlessCrafts)
        else
            detail = ("%d boxes, 0 fontless"):format(#boxes)
        end
        -- the count rides in the NAME: this suite prints a detail only on FAIL,
        -- and "14 boxes, 0 fontless" is the number the card wants to read back.
        check(("[16] every Order EditBox has a face and a ground (%d boxes, %d fontless)")
            :format(#boxes, bad), bad == 0, detail)
        check("[16] ...and the crafts boxes are the only other EditBoxes on the page",
            crafts > 0 and #boxes == crafts + 4, ("%d boxes, %d crafts"):format(#boxes, crafts))

        -- ONE composition point: the popup fields and the crafts boxes wear the
        -- same font object and the same insets, so a restyle is one edit.
        local refFO = rawget(pop.boxes.item, "__fontObject")
        local refIns = rawget(pop.boxes.item, "__insets")
        local mixed = 0
        for _, box in ipairs(boxes) do
            local ins = rawget(box, "__insets")
            if rawget(box, "__fontObject") ~= refFO or type(ins) ~= "table"
                or ins[1] ~= (refIns and refIns[1]) or ins[2] ~= (refIns and refIns[2]) then
                mixed = mixed + 1
            end
        end
        check("[16] popup fields and crafts boxes come from ONE builder (same face, same insets)",
            mixed == 0, ("%d of %d differ"):format(mixed, #boxes))

        -- placeholders: an empty field still says what it wants
        local item, capBox = pop.boxes.item, pop.boxes.cap
        local function phDetail(box)
            local ph = rawget(box, "placeholder")
            if type(ph) ~= "table" then return "no placeholder" end
            return ("shown=%s text=%s"):format(tostring(ph:IsShown()), tostring(ph:GetText()))
        end
        check("[16] the empty item field shows its placeholder",
            type(item.placeholder) == "table" and item.placeholder:IsShown() == true
                and has(item.placeholder:GetText(), "item link"), phDetail(item))
        check("[16] ...and so does the empty cap field",
            type(capBox.placeholder) == "table" and capBox.placeholder:IsShown() == true
                and has(capBox.placeholder:GetText(), "no cap"), phDetail(capBox))

        -- THE PLAYER'S PATH: click the item field (an EditBox focuses itself on a
        -- click), TYPE through the box's own path (Insert -- no SetText anywhere
        -- in this case), press Enter.
        item:SetFocus()
        check("[16] clicking the item field focuses it", item:HasFocus() == true)
        -- the client fires this itself on focus; the stub leaves script events to
        -- the suite (see harness.lua), so drive it the way the player would.
        fireEv(item, "OnEditFocusGained")
        check("[16] ...which hides the placeholder",
            type(item.placeholder) == "table" and item.placeholder:IsShown() == false)
        item:Insert("|cff9d9d9d|Hitem:2515::::::::::|h[Sharp Arrow]|h|r")
        check("[16] the typed link lands in the field", has(item:GetText(), "item:2515"),
            tostring(item:GetText()))
        local function typeInto(box, text)
            box:SetFocus()
            box:Insert(text)
            return (box:GetText() or "") == text
        end
        check("[16] the toon, qty and cap fields take typed text too",
            typeInto(pop.boxes.toon, "Nocturne") and typeInto(pop.boxes.qty, "120")
                and typeInto(capBox, "9s"))
        check("[16] ...and each one drops its placeholder once it holds text",
            type(capBox.placeholder) == "table" and capBox.placeholder:IsShown() == false)

        local unwired = {}
        for _, key in ipairs({ "toon", "item", "qty", "cap" }) do
            local cb = rawget(pop.boxes[key], "__scripts").OnEnterPressed
            if type(cb) ~= "function" then unwired[#unwired + 1] = key end
        end
        check("[16] Enter is wired on every popup field", #unwired == 0,
            table.concat(unwired, " "))

        fireEv(item, "OnEnterPressed")
        ns.OrdersUI.Draw()
        local r = firstRow(ns)
        check("[16] Enter submitted the typed order", r and r.requested == 120,
            r and tostring(r.requested))
        check("[16] ...with the cap typed as '9s'", r and r.maxUnit == 900,
            r and tostring(r.maxUnit))
        check("[16] ...and the popup closed", ns.OrdersUI.Info().add == false)

        -- [17] QM-121: LAYOUT IS MEASURABLE NOW. The frame stub records SetPoint,
        -- SetSize, SetFrameLevel and SetFrameStrata, so a popover can be measured
        -- instead of eyeballed. The 0.29.0 bug was invisible to 5614 checks: the
        -- popup had no level of its own (the table drew straight through it) and
        -- its four rows were crammed into 176 units (QTY/CAP collided).
        local function first(w)
            local pts = rawget(w, "__pts")            -- this suite's own SetPoint
            local p = pts and pts[1]
            if p then
                return { pt = p[1], rel = p[2], rpt = p[3],
                         x = tonumber(p[4]) or 0, y = tonumber(p[5]) or 0 }
            end
            local sp = (rawget(w, "__points") or {})[1]   -- the stub's own record
            return sp
        end
        local function wh(w)
            local s = rawget(w, "__size")             -- { w, h } from this suite
            if s then return tonumber(s[1]), tonumber(s[2]) end
            return rawget(w, "__w"), rawget(w, "__h")
        end
        local function tlRect(w)
            local p = first(w)
            local W, H = wh(w)
            if not p or not W or not H then return nil end
            if p.pt ~= "TOPLEFT" or p.rpt ~= "TOPLEFT" then return nil end
            return { l = p.x, t = -p.y, r = p.x + W, b = -p.y + H }
        end
        local popW, popH = wh(pop)
        check("[17] the popover states its own size (400x214)", popW == 400 and popH == 214,
            tostring(popW) .. "x" .. tostring(popH))
        check("[17] ...and sits on DIALOG, not the page's own strata",
            pop:GetFrameStrata() == "DIALOG", tostring(pop:GetFrameStrata()))
        check("[17] ...at a level ABOVE its page (the table must not draw through it)",
            (pop:GetFrameLevel() or 0) > (page:GetFrameLevel() or 0),
            tostring(pop:GetFrameLevel()) .. " vs page " .. tostring(page:GetFrameLevel()))

        local keys = { "toon", "item", "qty", "cap" }
        local rects, missing = {}, {}
        for _, key in ipairs(keys) do
            rects[key] = tlRect(pop.boxes[key])
            if not rects[key] then missing[#missing + 1] = key end
        end
        check("[17] every field states a TOPLEFT anchor and a size", #missing == 0,
            table.concat(missing, " "))
        if #missing == 0 then
            local outside = {}
            for _, key in ipairs(keys) do
                local r = rects[key]
                if r.l < 0 or r.t < 0 or r.r > popW + 1e-9 or r.b > popH + 1e-9 then
                    outside[#outside + 1] = ("%s[%d..%d x %d..%d]")
                        :format(key, r.l, r.r, r.t, r.b)
                end
            end
            check("[17] no field escapes the popover", #outside == 0,
                table.concat(outside, " ") .. (" popover %dx%d"):format(popW, popH))

            local over = {}
            for i = 1, #keys do
                for j = i + 1, #keys do
                    local a, b = rects[keys[i]], rects[keys[j]]
                    if a.l < b.r and b.l < a.r and a.t < b.b and b.t < a.b then
                        over[#over + 1] = keys[i] .. "/" .. keys[j]
                    end
                end
            end
            check("[17] no two fields overlap", #over == 0, table.concat(over, " "))

            local order = { "toon", "item" }
            local stacked = {}
            for i = 2, #order do
                local prev, cur = rects[order[i - 1]], rects[order[i]]
                if cur.t <= prev.b then stacked[#stacked + 1] = order[i - 1] .. "/" .. order[i] end
            end
            if rects.qty.t <= rects.item.b then stacked[#stacked + 1] = "item/qty" end
            check("[17] the rows are stacked top to bottom, no overlaps", #stacked == 0,
                table.concat(stacked, " "))

            local p = first(pop.boxes.cap)
            check("[17] QTY and CAP share a row", rects.qty.t == rects.cap.t,
                tostring(rects.qty.t) .. " vs " .. tostring(rects.cap.t))

            local function popBtn(text)
                for _, child in ipairs(rawget(pop, "__children") or {}) do
                    if rawget(child, "__kind") == "Button" and child.label
                        and (child.label:GetText() or "") == text then
                        return child
                    end
                end
                return nil
            end
            local addBtnEl, cancelEl = popBtn("ADD"), popBtn("CANCEL")
            local addP = addBtnEl and first(addBtnEl)
            local cancelP = cancelEl and first(cancelEl)
            local addH = addBtnEl and select(2, wh(addBtnEl))
            check("[17] ADD is anchored to the popover's own bottom-right",
                addP and addP.pt == "BOTTOMRIGHT" and addP.rel == pop,
                addP and tostring(addP.pt))
            local addTop = addP and addH and (popH - addP.y - addH)
            local lastBottom = rects.cap.b
            check("[17] ...and clears the last field row", addTop and addTop > lastBottom,
                tostring(addTop) .. " vs fields ending at " .. tostring(lastBottom))
            check("[17] CANCEL sits left of ADD, same row",
                cancelP and cancelP.pt == "BOTTOMRIGHT" and cancelP.rel == addBtnEl
                    and cancelP.rpt == "BOTTOMLEFT" and cancelP.y == 0,
                cancelP and (tostring(cancelP.pt) .. " " .. tostring(cancelP.rpt)
                    .. " " .. tostring(cancelP.y)))
            -- every label sits ABOVE its own field, inside the popover
            local want = { toon = "TOON", item = "ITEM LINK / ID", qty = "QTY",
                           cap = "CAP (s/unit)" }
            local seenLabels = {}
            local badLabel = {}
            for _, key in ipairs(keys) do
                local found = nil
                for _, child in ipairs(rawget(pop, "__children") or {}) do
                    if rawget(child, "__kind") == "FontString" then
                        local ok, t = pcall(function() return child:GetText() end)
                        t = ok and tostring(t) or "?"
                        seenLabels[#seenLabels + 1] = t
                        if t == want[key] then found = child end
                    end
                end
                local lr = found and first(found)
                local boxAnchor = first(pop.boxes[key])
                if not lr then
                    badLabel[#badLabel + 1] = key .. "(no label '" .. want[key] .. "')"
                elseif not (boxAnchor and lr.y > boxAnchor.y) then
                    badLabel[#badLabel + 1] = key .. "(label not above its field)"
                end
            end
            check("[17] every field has its label directly above it", #badLabel == 0,
                table.concat(badLabel, " ") .. "  labels=" .. table.concat(seenLabels, "|"))
        end

        -- Escape in a field closes the POPUP only
        click(openBtn)
        check("[16] the popup reopens", pop:IsShown() == true)
        fireEv(pop.boxes.qty, "OnEscapePressed")
        check("[16] Escape closes the popup, not the window",
            pop:IsShown() == false and win() ~= nil and win():IsShown() == true,
            tostring(pop:IsShown()) .. "/" .. tostring(win() and win():IsShown()))

        -- Enter on an EMPTY item field answers once and keeps the popup open
        local ns2 = world(files, { flag = true })
        ns2.Main:Toggle()
        ns2.Tabs.Select("orders")
        local page2 = ns2.OrdersUI.Frame()
        local pop2 = _G.FacteurOrderAdd
        click(findButton(page2, function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "+ ORDER"
        end))
        fireEv(pop2.boxes.item, "OnEnterPressed")
        check("[16] Enter on an empty item field says what to do, once",
            said("paste an item link or type the item id") == 1,
            table.concat(chat, " / "))
        check("[16] ...and leaves the popup open", pop2:IsShown() == true)
    end

    print((("\norders: %d passed, %d failed"):format(passes, failures)))
    if failures > 0 then error("orders suite: " .. failures .. " failure(s)") end
end

_G.RUN = run
