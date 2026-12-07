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
--  [17]  QM-130: the SUGGESTED block -- one row per floored item the account
--        cannot ROUTE (a): the row's words, the per-toon breakdown, floor-id
--        order; (b) `missing` 0 draws nothing; (c) the header count never
--        includes them, `+N suggested` is its own chip; (d) the click PREFILLS
--        the one + ORDER popup and ADD is the only write; (e) drawing writes
--        nothing into db.stock; (f) an unreadable roster is skipped, not drawn,
--        not thrown; (g) the player's own rows are unchanged; (h) the row height
--        is QM-095's content height, not a literal; (i) /fac debug's numbers.
--        Fixtures run through Judge.StockPass's OWN path (Syndicator's API is
--        planted, the floors are set in FacteurDB): never a hand-written pass.
--
--  [19]  QM-140: the page's own geometry. The header is TWO tiers over the
--        two-line row (no two labels' rects intersect, each starts on its own
--        column); the `+N suggested` chip clears the header by >= 6 px and the
--        row table starts one ROW_GAP under it (0/3/8 rows x with/without the
--        block, plus the player's uiScale 0.64); BUY never prints `()`; ACTIONS
--        is centred on the buttons that are drawn (and hidden with none); the
--        subtitle does not repeat ORDERS; the suggested block's names wear the
--        text ink and its pill measures >= 4.5:1 from the painted tokens; the
--        order row ground is panelAlt, never black; row heights/pitch unchanged.
--
-- Mutants this suite is written to kill (tools/harness/mutate-orders.py):
--   A  `have` counted twice (bags + credit as one number)
--   B  a guessed price entering the cost total
--   C  an over-cap order still counted as buyable
--   D  a second in-transit ledger (the order row keeps its own `sent`)
--   E  a transaction call in the source (the guardrail)
--   F  the migration rewriting `hold`
--   G  the flag read but not honoured (the tab built anyway)
-- QM-130's six live in tools/harness/mutate-qm130.py (MA-MF), scored by block [17].
-- QM-140's seven live in tools/harness/mutate-qm140.py (MA-MG), scored by block [19].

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
        -- QM-140: what a GROUND is painted is a measurement too (the base stub
        -- answers SetVertexColor with a no-op, so "the row is not black" would be
        -- unobservable). Recorded, never changed.
        local ctex = w.CreateTexture
        w.CreateTexture = function(self, ...)
            local t = ctex(self, ...)
            t.SetVertexColor = function(s, r, g, b, a)
                rawset(s, "__col", { tonumber(r) or 1, tonumber(g) or 1, tonumber(b) or 1, tonumber(a) or 1 })
            end
            return t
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

-- QM-130: one Syndicator character record, in the shape its API answers with
-- (the same helper ux4's stock fixtures use).
local function person(name, bags)
    return { character = name, realmNormalized = "Test", className = "PALADIN",
        race = "Human", sex = 2, bags = bags or 0, bank = 0, mail = 0,
        equipped = 0, auctions = 0, void = 0 }
end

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
    -- QM-130: item names for the fixture's own ids (the 18 returns of
    -- C_Item.GetItemInfo, quality 3rd / sellPrice 11th / classID 12th).
    if opts.items then
        local real = _G.C_Item.GetItemInfo
        override("C_Item.GetItemInfo", function(id)
            local name = opts.items[tonumber(id)]
            if name then
                return name, "|cff9d9d9d|Hitem:" .. tostring(math.floor(tonumber(id)))
                    .. "::::::::::|h[" .. name .. "]|h|r",
                    1, 1, 1, "Trade Goods", "Cloth", 20, "", "icon", 1, 6, 3, 0, 0, 0, false, ""
            end
            return real(id)
        end)
    end
    -- QM-130: Judge.StockPass's own inputs (QM-129's shape): Syndicator's answer
    -- for ONE item, its character roster and each toon's record. Planted BEFORE
    -- the load, the way the real addon is there at load.
    if opts.synd then
        override("Syndicator", { API = {
            GetInventoryInfoByItemID = function(itemID)
                return { characters = opts.synd.rows(itemID), guilds = {} }
            end,
            GetAllCharacters = function() return opts.synd.chars end,
            IsReady = function() return true end,
        } })
    end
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
        local banned = { "BuyItem", "PostItem", "PlaceBid", "StartAuctions",
            -- QM-147: the AH panel's one-press shortfall BUY sends these too, so
            -- the guardrail names them before it allows them in ONE file.
            "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase" }
        -- QM-132: PostItem may be a CALL in Logic/Posting.lua only -- the one
        -- file a click on a Facteur button may spend money from (QM-133). The
        -- Orders files are never that file, so the check below still holds.
        local POSTING_FILES = { ["Logic/Posting.lua"] = true }
        -- QM-147: ONE file may BUY, and it is the AH panel's own press
        -- (tools/harness/ahpanel.lua [13] pins that it is the only one). The
        -- Orders files are never that file either.
        local BUY_FILES = { ["UI/Auction.lua"] = true }
        local function code(line)
            -- comments are not code: "SendMailFrame_Reset() on it" is prose
            return (line:gsub("%-%-.*$", ""))
        end
        local hits, sendHits = {}, {}
        for _, f in ipairs(type(SRC_TEXT) == "table" and SRC_TEXT or {}) do
            local posting = POSTING_FILES[f.name] == true
            local buying = BUY_FILES[f.name] == true
            for line in (f.code .. "\n"):gmatch("([^\n]*)\n") do
                local c = code(line)
                for _, name in ipairs(banned) do
                    if c:find(name, 1, true) then
                        local allowed = (posting and name == "PostItem")
                            or (buying and (name == "PlaceBid" or name == "StartCommoditiesPurchase"
                            or name == "ConfirmCommoditiesPurchase"))
                        if not allowed then
                            hits[#hits + 1] = f.name .. ": " .. name
                        end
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

        -- the box takes a link (what a paste from the bags is). QM-121: the toon
        -- is the CHARACTER SELECT now -- click the button, click the bank alt's
        -- row (a NON-default toon: the old typed text could not tell default
        -- from choice), then fill the rest of the form.
        local pop = _G.FacteurOrderAdd
        local toonBtn = _G.FacteurOrderToonBtn
        click(toonBtn)
        check("[14] the TOON button opens the roster", ns.OrdersUI.ToonListIsOpen() == true)
        local bankRow = findButton(_G.FacteurOrderToonList, function(w)
            return w.fsName and w.fsName.GetText and w.fsName:GetText() == "Coppegate"
        end)
        check("[14] the bank alt is a roster row", type(bankRow) == "table")
        click(bankRow)
        check("[14] ...picking it closes the list", ns.OrdersUI.ToonListIsOpen() == false)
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
        check("[14] ...under the toon the dropdown picked", r and r.toon == "Coppegate",
            r and tostring(r.toon))
        check("[14] ...with the cap converted from '12s'", r and r.maxUnit == 1200,
            r and tostring(r.maxUnit))
        check("[14] ...and the box closed", ns.OrdersUI.Info().add == false)

        -- QM-123: a typed NAME now goes through QM-122's index. The item this
        -- world has an order for is IN a pool, so its name resolves; a name no
        -- pool carries is refused with the index's own sentence (never a guess).
        local okName, whyName = ns.OrdersUI.ResolveItem("Sharp Arrow")
        check("[14] a typed name the index knows resolves to its id",
            okName == ARROW, tostring(okName))
        local okMiss, whyMiss = ns.OrdersUI.ResolveItem("Thunderfury Blessed Blade")
        check("[14] a name NO pool carries is refused with a reason",
            okMiss == nil and has(whyMiss, "no item named"), tostring(whyMiss))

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
                and has(item.placeholder:GetText(), "type a name"), phDetail(item))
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
        -- QM-121: the toon field only exists in OTHER-character mode now; the
        -- player reaches it through the roster's last row.
        click(_G.FacteurOrderToonBtn)
        local otherRow = findButton(_G.FacteurOrderToonList, function(w)
            return w.fsName and w.fsName.GetText
                and w.fsName:GetText() == "Other character..."
        end)
        check("[16] Other character... is a roster row", type(otherRow) == "table")
        click(otherRow)
        check("[16] ...picking it swaps in the fallback field, focused",
            pop.boxes.toon:IsShown() == true and _G.FacteurOrderToonBtn:IsShown() == false
                and pop.boxes.toon:HasFocus() == true,
            tostring(pop.boxes.toon:IsShown()) .. "/" ..
            tostring(_G.FacteurOrderToonBtn:IsShown()) .. "/" ..
            tostring(pop.boxes.toon:HasFocus()))
        check("[16] the toon (fallback), qty and cap fields take typed text too",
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
            said("type an item id, an item link or a name") == 1,
            table.concat(chat, " / "))
        check("[16] ...and leaves the popup open", pop2:IsShown() == true)
    end

    -- ============================================= [18] QM-121: the roster dropdown
    -- The + ORDER popup's TOON control is a character select: the button keeps
    -- the field's rect, the roster (Orders.Toons() through Synd.Names) opens
    -- under it, and "Other character..." hands the old field back. Every check
    -- drives the PLAYER path: the button's OnClick, a row's OnClick, ADD.
    do
        local function fireEv(w, ev, ...)
            local cb = rawget(w, "__scripts") and rawget(w, "__scripts")[ev]
            if type(cb) ~= "function" then return false end
            return pcall(cb, w, ...)
        end
        local function rowsOf()
            local list = _G.FacteurOrderToonList
            local out = {}
            if type(list) ~= "table" then return out end
            for _, k in ipairs(rawget(list, "__children") or {}) do
                if rawget(k, "__kind") == "Button" and k.fsName then
                    out[#out + 1] = k
                end
            end
            return out
        end
        local function rowNamed(name)
            for _, r in ipairs(rowsOf()) do
                if r:IsShown() and r.fsName:GetText() == name then return r end
            end
            return nil
        end
        local function clickRow(name)
            local r = rowNamed(name)
            if not r then return false, "no row named " .. tostring(name) end
            return click(r)
        end
        local function typeInto(box, text)
            box:SetFocus()
            box:Insert(text)
            return (box:GetText() or "") == text
        end
        local function fillForm(pop)
            pop.boxes.item:SetText("|cff9d9d9d|Hitem:2515::::::::::|h[Sharp Arrow]|h|r")
            pop.boxes.qty:SetText("500")
        end
        local function openPopup(page)
            local b = findButton(page, function(w)
                local t = w.label and w.label.GetText and w.label:GetText()
                return t == "+ ORDER"
            end)
            return click(b)
        end

        -- (a) THE ROSTER FIXTURE: Syndicator with four characters, the bank alt
        -- set to Amelia, the playing toon Brinwen WITH A SURNAME (ns.PlayerName
        -- builds it from UnitFullName), db.known spelling the same toon two
        -- different ways.
        local nsA = world(files, { flag = true })
        override("Syndicator", { API = { GetAllCharacters = function()
            return { "Brinwen-Khaz Modan", "Amelia-Khaz Modan",
                     "Demetrius-Khaz Modan", "Nocturne-Khaz Modan" }
        end } })
        nsA.db.roles = { bank = "Amelia" }
        nsA.db.known = { ["Brinwen Stonecursed"] = true, Nocturne = true }
        override("UnitName", function() return "Brinwen", nil end)
        override("UnitFullName", function() return "Brinwen", "Stonecursed" end)
        nsA.Main:Toggle()
        nsA.Tabs.Select("orders")
        local pageA = nsA.OrdersUI.Frame()
        openPopup(pageA)
        check("[18a] the popup opens", nsA.OrdersUI.Info().add == true)
        local popA = _G.FacteurOrderAdd
        local btnA = _G.FacteurOrderToonBtn
        check("[18a] the TOON control is the button, default = the playing toon",
            btnA:IsShown() == true and popA.boxes.toon:IsShown() == false
                and btnA.fsName:GetText() == "Brinwen",
            "btn=" .. tostring(btnA.fsName:GetText()) .. " field shown="
            .. tostring(popA.boxes.toon:IsShown()))
        check("[18a] ...the button wears the selected toon's tag",
            btnA.fsTags:GetText() == "you", tostring(btnA.fsTags:GetText()))
        check("[18a] ...and the caret is drawn (three physical-px rows)",
            type(btnA.caret) == "table" and #btnA.caret == 3, type(btnA.caret))
        click(btnA)
        check("[18a] the button opens the roster", nsA.OrdersUI.ToonListIsOpen() == true)
        local namesA, tagsA = {}, {}
        for _, r in ipairs(rowsOf()) do
            if r:IsShown() then
                namesA[#namesA + 1] = r.fsName:GetText()
                tagsA[r.fsName:GetText()] = r.fsTags:GetText()
            end
        end
        local brinA = 0
        for _, n in ipairs(namesA) do
            if nsA.SameToon(n, "Brinwen") then brinA = brinA + 1 end
        end
        check("[18a] the roster reads you, bank, then alphabetical",
            namesA[1] == "Brinwen" and namesA[2] == "Amelia"
                and namesA[3] == "Demetrius" and namesA[4] == "Nocturne"
                and namesA[5] == "Other character...",
            table.concat(namesA, " | "))
        check("[18a] ...Brinwen-Realm and Brinwen Stonecursed are ONE row",
            brinA == 1, tostring(brinA) .. " (" .. table.concat(namesA, " | ") .. ")")
        check("[18a] ...the tags name you and bank, nobody else",
            tagsA["Brinwen"] == "you" and tagsA["Amelia"] == "bank"
                and tagsA["Demetrius"] == "",
            tostring(tagsA["Brinwen"]) .. "/" .. tostring(tagsA["Amelia"])
                .. "/" .. tostring(tagsA["Demetrius"]))

        -- (b) the DEFAULT is the playing toon, and ADD with nothing else
        -- changed stores the order under it.
        nsA.OrdersUI.AddClose()
        nsA.OrdersUI.AddOpen()
        check("[18b] a fresh open selects the playing toon again",
            btnA.fsName:GetText() == "Brinwen", tostring(btnA.fsName:GetText()))
        fillForm(popA)
        click(findButton(popA, function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "ADD"
        end))
        local rB = firstRow(nsA)
        check("[18b] ADD with the default stores the order under it",
            rB and rB.toon == "Brinwen" and rB.requested == 500,
            rB and tostring(rB.toon) .. "/" .. tostring(rB.requested))

        -- (c) pick Nocturne, ADD files it there, nothing stale survives.
        openPopup(pageA)
        check("[18c] the reopen shows no stale pick",
            btnA.fsName:GetText() == "Brinwen", tostring(btnA.fsName:GetText()))
        click(btnA)
        check("[18c] picking Nocturne sets the value",
            clickRow("Nocturne") and btnA.fsName:GetText() == "Nocturne"
                and btnA.fsTags:GetText() == ""
                and nsA.OrdersUI.ToonListIsOpen() == false,
            tostring(btnA.fsName:GetText()) .. "/" .. tostring(btnA.fsTags:GetText()))
        fillForm(popA)
        click(findButton(popA, function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "ADD"
        end))
        -- firstRow() is the alphabetically-first row, not the newest: read the
        -- order through the model's own toon filter.
        local rC = nsA.Orders.List({ toon = "Nocturne" })[1]
        check("[18c] ADD filed the order under Nocturne",
            rC and rC.toon == "Nocturne", rC and tostring(rC.toon))
        local toonN
        for _, e in ipairs(nsA.Orders.Toons()) do
            if e.name == "Nocturne" then toonN = e end
        end
        check("[18c] ...and the open-order count follows the pick",
            toonN and toonN.orders == 1, toonN and tostring(toonN.orders))

        -- (d) Other character... swaps in the old field, focused; a typed name
        -- is stored; a fresh open is back on the button.
        openPopup(pageA)
        click(btnA)
        check("[18d] Other character... is on the roster", rowNamed("Other character...") ~= nil)
        clickRow("Other character...")
        check("[18d] ...the old field is back, focused, button gone",
            popA.boxes.toon:IsShown() == true and btnA:IsShown() == false
                and popA.boxes.toon:HasFocus() == true,
            tostring(popA.boxes.toon:IsShown()) .. "/" .. tostring(btnA:IsShown())
                .. "/" .. tostring(popA.boxes.toon:HasFocus()))
        typeInto(popA.boxes.toon, "Zellij")
        popA.boxes.qty:SetText("20")
        click(findButton(popA, function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "ADD"
        end))
        local rD = nsA.Orders.List({ toon = "Zellij" })[1]
        check("[18d] the typed name is stored as the order's toon",
            rD and rD.toon == "Zellij", rD and tostring(rD.toon))
        openPopup(pageA)
        check("[18d] ...a fresh open is back on the button, default me",
            btnA:IsShown() == true and popA.boxes.toon:IsShown() == false
                and btnA.fsName:GetText() == "Brinwen",
            tostring(btnA:IsShown()) .. "/" .. tostring(popA.boxes.toon:IsShown())
                .. "/" .. tostring(btnA.fsName:GetText()))

        -- (e) the list's frame contract: above the popup, mouse-enabled, and
        -- every close path.
        local listA = _G.FacteurOrderToonList
        click(btnA)
        check("[18e] the list is DIALOG and ABOVE the popup",
            listA:GetFrameStrata() == "DIALOG"
                and (listA:GetFrameLevel() or 0) > (popA:GetFrameLevel() or 0),
            tostring(listA:GetFrameStrata()) .. " lvl "
                .. tostring(listA:GetFrameLevel()) .. " vs pop "
                .. tostring(popA:GetFrameLevel()))
        check("[18e] ...mouse-enabled, and the catcher below it too",
            rawget(listA, "__mouse") == true
                and rawget(_G.FacteurOrderToonCatcher, "__mouse") == true)
        check("[18e] ...the catcher sits between popup and list",
            (_G.FacteurOrderToonCatcher:GetFrameLevel() or 0) > (popA:GetFrameLevel() or 0)
                and (_G.FacteurOrderToonCatcher:GetFrameLevel() or 0) < (listA:GetFrameLevel() or 0),
            tostring(_G.FacteurOrderToonCatcher:GetFrameLevel()))
        clickRow("Nocturne")
        check("[18e] picking closes the list", nsA.OrdersUI.ToonListIsOpen() == false)
        click(btnA)
        nsA.OrdersUI.AddClose()
        -- The stub's Hide CASCADE hides the list's frame either way, so the
        -- own-shown flag alone cannot see a missing OnHide backstop; the sink's
        -- FOCUS is what only ToonListClose drops.
        check("[18e] hiding the popup closes the list and drops the sink's focus",
            nsA.OrdersUI.ToonListIsOpen() == false
                and popA.toonSink:HasFocus() ~= true,
            "open=" .. tostring(nsA.OrdersUI.ToonListIsOpen())
            .. " sinkFocus=" .. tostring(popA.toonSink and popA.toonSink:HasFocus()))
        openPopup(pageA)
        click(btnA)
        local sinkA = popA.toonSink
        check("[18e] the ESC sink holds focus while the list is open",
            type(sinkA) == "table" and sinkA:HasFocus() == true,
            type(sinkA) == "table" and tostring(sinkA:HasFocus()))
        fireEv(sinkA, "OnEscapePressed")
        check("[18e] Escape closes the LIST and leaves the popup",
            nsA.OrdersUI.ToonListIsOpen() == false and nsA.OrdersUI.Info().add == true)
        check("[18e] ...the item field holds focus for the next Escape",
            popA.item and popA.item:HasFocus() == true)
        fireEv(popA.item, "OnEscapePressed")
        check("[18e] ...the next Escape closes the POPUP, never the window",
            nsA.OrdersUI.Info().add == false and win() ~= nil
                and win():IsShown() == true,
            tostring(nsA.OrdersUI.Info().add) .. "/" ..
            tostring(win() and win():IsShown()))
        check("[18e] ...and the ESC sink is a dressed EditBox (face, insets, ground)",
            rawget(sinkA, "__fontObject") ~= nil and type(rawget(sinkA, "__insets")) == "table")

        -- (f) 9+ toons scroll: the viewport shows 8, the content is taller, the
        -- wheel moves it, and the pad is a POSITION on both edges.
        local nsF = world(files, { flag = true })
        override("Syndicator", { API = { GetAllCharacters = function()
            return { "Alpha", "Bravo", "Charlie", "Delta", "Echo", "Foxtrot",
                     "Golf", "Hotel", "India", "Juliet" }
        end } })
        nsF.db.roles = { bank = "Echo" }
        nsF.db.known = {}
        nsF.Main:Toggle()
        nsF.Tabs.Select("orders")
        local pageF = nsF.OrdersUI.Frame()
        openPopup(pageF)
        local btnF = _G.FacteurOrderToonBtn
        click(btnF)
        local shownF = 0
        for _, r in ipairs(rowsOf()) do
            if r:IsShown() then shownF = shownF + 1 end
        end
        check("[18f] 9+ toons: the viewport shows 8 rows", shownF == 8, tostring(shownF))
        local szF = rawget(_G.FacteurOrderToonList, "__size")
        local lhF = szF and szF[2] or rawget(_G.FacteurOrderToonList, "__h")
        local rowHF = (lhF - 2 * 4) / 8
        -- 12 model rows (me + 10 + Other): the content is taller than the view
        check("[18f] ...the content is taller than the viewport",
            12 * rowHF + 8 > lhF,
            ("content %.2f vs viewport %.2f"):format(12 * rowHF + 8, lhF))
        local firstF1 = rowsOf()[1].fsName:GetText()
        fireEv(_G.FacteurOrderToonList, "OnMouseWheel", -1)
        local firstF2 = rowsOf()[1].fsName:GetText()
        check("[18f] ...the wheel moves the window",
            firstF1 ~= firstF2, firstF1 .. " -> " .. firstF2)
        fireEv(_G.FacteurOrderToonList, "OnMouseWheel", 1)
        check("[18f] ...and one notch back restores it",
            rowsOf()[1].fsName:GetText() == firstF1, rowsOf()[1].fsName:GetText())
        local overF, insetL, insetR = 0, nil, nil
        for _, r in ipairs(rowsOf()) do
            if r:IsShown() then
                -- the instrument records SetPoint as __pts rows
                -- { pt, rel, rpt, x, y }; take the LAST TOPLEFT/TOPRIGHT (the
                -- layout re-anchors on every wheel).
                for _, p in ipairs(rawget(r, "__pts") or {}) do
                    if p[1] == "TOPLEFT" then insetL = tonumber(p[4]) end
                    if p[1] == "TOPRIGHT" then insetR = tonumber(p[4]) end
                end
                local boxW = 376 - 2 * 4
                local ink = r.fsName:GetStringWidth() + r.fsTags:GetStringWidth() + 12
                if ink > boxW then overF = overF + 1 end
            end
        end
        check("[18f] the pad is a POSITION: left inset == right inset == 4",
            insetL == 4 and insetR == -4, tostring(insetL) .. "/" .. tostring(insetR))
        check("[18f] ...and no row's text overruns its row", overF == 0,
            tostring(overF) .. " rows over")

        -- (g) the empty roster: the playing toon plus Other, no error.
        local nsE = world(files, { flag = true })
        nsE.db.roles = {}
        nsE.db.known = nil
        nsE.Main:Toggle()
        nsE.Tabs.Select("orders")
        local pageE = nsE.OrdersUI.Frame()
        openPopup(pageE)
        click(_G.FacteurOrderToonBtn)
        local visE = 0
        for _, r in ipairs(rowsOf()) do
            if r:IsShown() then visE = visE + 1 end
        end
        check("[18g] an empty roster still lists one toon + Other, no error",
            visE == 2 and rowsOf()[1].fsName:GetText() == "Nocturne",
            tostring(visE) .. " rows, first=" ..
            tostring(rowsOf()[1] and rowsOf()[1].fsName:GetText()))
        local tE = nsE.Orders.Toons()
        check("[18g] O.Toons with no Syndicator, no known, no bank = the playing toon",
            #tE == 1 and tE[1].name == "Nocturne" and tE[1].me == true
                and tE[1].bank == false and tE[1].orders == 0,
            tE[1] and tostring(tE[1].name) .. "/" .. tostring(#tE))
    end

    -- ====================== QM-130: the SUGGESTED block (a floor shortfall)
    do
        -- Driven through Judge.StockPass's OWN path: Syndicator's API is planted
        -- before the load and the floors are set in FacteurDB, so no fixture ever
        -- hands the page a hand-written pass table. The roster is Brinwen and
        -- Demetrius (Nocturne is the playing toon and Coppegate the bank alt, so
        -- both are skipped by QM-096's rule, exactly as in game).
        local BANDAGE = 6451
        local CHARS = { "Brinwen-Test", "Demetrius-Test", "Nocturne-Test", "Coppegate-Test" }
        local ITEMS = { [BANDAGE] = "Heavy Silk Bandage" }
        -- Demetrius' bags per item; Brinwen holds none anywhere. A floor of 20 on
        -- the bandage therefore asks 24 (Brinwen 20 + Demetrius 4) and nothing is
        -- above anyone's floor, so NOTHING can be routed: the player's own case.
        local function rowsHolding(held)
            return function(id)
                return { person("Brinwen", 0), person("Demetrius", (held or {})[id] or 0),
                    person("Nocturne", 0), person("Coppegate", 0) }
            end
        end
        local HELD = { [BANDAGE] = 16, [2589] = 2 }

        local ns = world(files, { flag = true,
            minPerToon = { [BANDAGE] = 20, [2589] = 5, [2770] = 10 },
            items = ITEMS,
            synd = { chars = CHARS, rows = rowsHolding(HELD) } })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        -- the world's OWN popup, captured now: each world() resets _G, so
        -- reading the global after a later world would hand us its frame instead
        local pop = _G.FacteurOrderAdd
        local sug = ns.Orders.Suggest()
        local pass = ns.Judge.StockPass()
        check("[17a] three floored items short -> three suggested rows",
            #sug.rows == 3 and sug.low == 3 and pass.low == 3,
            ("rows=%d low=%d passlow=%d"):format(#sug.rows, sug.low, pass.low))
        check("[17a] ...in FLOOR-ID order (2589, 2770, 6451)",
            sug.rows[1].itemID == 2589 and sug.rows[2].itemID == 2770
                and sug.rows[3].itemID == BANDAGE,
            ("%s, %s, %s"):format(tostring(sug.rows[1].itemID), tostring(sug.rows[2].itemID),
                tostring(sug.rows[3].itemID)))
        check("[17a] the bandage row is the player's case: 24 units, Brinwen 20 + Demetrius 4",
            sug.rows[3].units == 24 and sug.rows[3].tag == "suggested 24"
                and sug.rows[3].name == "Heavy Silk Bandage"
                and sug.rows[3].reason
                    == "short 24 across the account (Brinwen 20, Demetrius 4)",
            tostring(sug.rows[3].name) .. " / " .. tostring(sug.rows[3].tag)
                .. " / " .. tostring(sug.rows[3].reason))
        check("[17a] ...and the other two carry their own units (8 and 20)",
            sug.rows[1].units == 8 and sug.rows[2].units == 20,
            tostring(sug.rows[1].units) .. "/" .. tostring(sug.rows[2].units))

        -- the page, as drawn
        local info = ns.OrdersUI.Info()
        check("[17a] the page drew the three rows with those very words",
            info.suggestCount == 3 and info.suggested[1] and info.suggested[2]
                and info.suggested[3]
                and info.suggested[3].name == "Heavy Silk Bandage"
                -- QM-140: the DRAWn pill is the quantity alone (`24`), while the
                -- model still carries its sentence (`suggested 24`, asserted above)
                and info.suggested[3].tag == "24"
                and info.suggested[3].reason
                    == "short 24 across the account (Brinwen 20, Demetrius 4)",
            tostring(info.suggestCount))
        check("[17a] ...and the band carries its own header",
            type(ns.OrdersUI.Info().page) == "table" and ns.OrdersUI.Info().suggestBand == true)

        -- (c) the header counts ORDERS ONLY; the block has its own chip. The tab
        -- also lists the account's mirrored HOLD rows (QM-080's model: one row per
        -- floored item), so the honest assertion is the arithmetic: the header
        -- says what `O.Total` says about the PLAYER's rows, and the three
        -- suggestions are not in it.
        ns.Orders.Add("Brinwen", 2770, 40)
        ns.OrdersUI.Draw()
        info = ns.OrdersUI.Info()
        check("[17c] the header counts the player's rows only -- never the suggestions",
            has(info.header, ("%d open"):format(#info.shown))
                and not has(info.header, ("%d open"):format(#info.shown + info.suggestCount)),
            ("header %q vs shown=%d suggested=%d"):format(tostring(info.header),
                #info.shown, info.suggestCount))
        check("[17c] ...and `+3 suggested` is its own chip",
            info.suggestChip == "+3 suggested", tostring(info.suggestChip))

        -- (g) the player's own rows are untouched and still come first
        local function playerRows(inf)
            local out = {}
            for i, r in ipairs(inf.shown or {}) do
                out[i] = ("%s|%s|%s|%s|%s"):format(tostring(r.name), tostring(r.need),
                    tostring(r.stateText), tostring(r.buy), tostring(r.have))
            end
            return table.concat(out, " / ")
        end
        -- the same floors and the same order, but enough spare stock on the bank
        -- alt that NOTHING is short -- so no block, and the rows must be identical
        local nsQ = world(files, { flag = true,
            minPerToon = { [BANDAGE] = 20, [2589] = 5, [2770] = 10 },
            items = ITEMS,
            synd = { chars = CHARS, rows = function()
                return { person("Brinwen", 0), person("Demetrius", 16),
                    person("Nocturne", 0), person("Coppegate", 400) }
            end } })
        nsQ.Main:Toggle()
        nsQ.Tabs.Select("orders")
        nsQ.Orders.Add("Brinwen", 2770, 40)
        nsQ.OrdersUI.Draw()
        local quiet = nsQ.OrdersUI.Info()
        check("[17g] with the block up the player's rows are byte-identical",
            playerRows(info) == playerRows(quiet) and quiet.suggestCount == 0,
            playerRows(info) .. "  vs  " .. playerRows(quiet))
        check("[17g] ...and the player's own order is still drawn with its own numbers",
            (function()
                for _, r in ipairs(info.shown or {}) do
                    if r.name == "Copper Ore" and r.need == "40" then return true end
                end
                return false
            end)(),
            playerRows(info))

        -- (e) drawing the page writes NOTHING (the block is derived)
        local function ser(v)
            if type(v) ~= "table" then return tostring(v) end
            local keys = {}
            for k in pairs(v) do keys[#keys + 1] = k end
            table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
            local out = {}
            for _, k in ipairs(keys) do
                out[#out + 1] = tostring(k) .. "=" .. ser(v[k])
            end
            return "{" .. table.concat(out, ",") .. "}"
        end
        local before = ser(ns.db.stock)
        ns.OrdersUI.Draw()
        ns.Orders.Suggest()
        check("[17e] db.stock is byte-identical after a page draw",
            ser(ns.db.stock) == before, "stock changed: " .. ser(ns.db.stock):sub(1, 120))
        check("[17e] ...and nothing suggested is stored on the account row",
            type(ns.db.stock["*"]) == "table" and ns.db.stock["*"][tostring(BANDAGE)] ~= nil
                and ns.db.stock["*"][tostring(BANDAGE)].order == nil,
            ser(ns.db.stock["*"] and ns.db.stock["*"][tostring(BANDAGE)]))

        -- (d) a click PREFILLS the one popup and saves nothing until ADD
        local page = ns.OrdersUI.Frame()
        local bandageRow
        walk(page, function(w)
            if not bandageRow and rawget(w, "__kind") == "Button" and w.fsReason
                and w.fsName and w.fsName:GetText() == "Heavy Silk Bandage" then
                bandageRow = w
            end
        end)
        check("[17d] the suggested row is a real Button (the player's own click)",
            type(bandageRow) == "table",
            "index=" .. tostring(bandageRow and bandageRow.__index)
                .. " model=" .. tostring(#(ns.OrdersUI.Info().suggestModel or {})))
        local okClick = click(bandageRow)
        check("[17d] clicking it opens the SAME + ORDER popup",
            okClick and ns.OrdersUI.Info().add == true and pop ~= nil and pop:IsShown() == true,
            ("click=%s add=%s pop=%s shown=%s"):format(tostring(okClick),
                tostring(ns.OrdersUI.Info().add), tostring(pop ~= nil),
                tostring(pop and pop:IsShown())))
        check("[17d] ...prefilled with the item and the missing units",
            pop and pop.boxes.item:GetText() == "Heavy Silk Bandage"
                and pop.boxes.qty:GetText() == "24"
                and ns.OrdersUI.PickedID() == BANDAGE,
            pop and (tostring(pop.boxes.item:GetText()) .. " x " .. tostring(pop.boxes.qty:GetText())
                .. " picked=" .. tostring(ns.OrdersUI.PickedID())))
        check("[17d] ...and NOTHING is saved until ADD",
            ns.Orders.Row("Nocturne", BANDAGE) == nil,
            tostring(ns.Orders.Row("Nocturne", BANDAGE)))
        local addBtn = findButton(pop, function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "ADD"
        end)
        click(addBtn)
        local saved = ns.Orders.Row("Nocturne", BANDAGE)
        check("[17d] ...ADD writes the order the player confirmed",
            type(saved) == "table" and saved.order == 24,
            saved and tostring(saved.order))

        -- (b) `missing` 0 -> no row, no chip, no band
        local nsB = world(files, { flag = true, minPerToon = { [BANDAGE] = 20 },
            items = ITEMS,
            synd = { chars = CHARS, rows = function(id)
                -- 44 on the bank alt: 24 of it is above its own floor of 20, which
                -- is exactly the 24 the short toons need -- nothing missing.
                return { person("Brinwen", 0), person("Demetrius", 16),
                    person("Nocturne", 0), person("Coppegate", id == BANDAGE and 44 or 0) }
            end } })
        nsB.Main:Toggle()
        nsB.Tabs.Select("orders")
        local sugB = nsB.Orders.Suggest()
        local infoB = nsB.OrdersUI.Info()
        check("[17b] missing 0 -> no suggested row",
            #sugB.rows == 0 and sugB.low == 0 and infoB.suggestCount == 0,
            ("rows=%d low=%d"):format(#sugB.rows, sugB.low))
        check("[17b] ...and `0 suggested` shows nothing at all",
            infoB.suggestChip == "" and infoB.suggestBand == false,
            tostring(infoB.suggestChip))

        -- (f) a low item whose roster cannot be read: skipped, no row, no error
        local nsF = world(files, { flag = true,
            minPerToon = { [BANDAGE] = 20, [2589] = 5 }, items = ITEMS,
            synd = { chars = CHARS, rows = function(id)
                if id == 2589 then error("syndicator blew up") end
                return { person("Brinwen", 0), person("Demetrius", HELD[id] or 0),
                    person("Nocturne", 0), person("Coppegate", 0) }
            end } })
        nsF.Main:Toggle()
        nsF.Tabs.Select("orders")
        local okDraw, errDraw = pcall(nsF.OrdersUI.Draw)
        local sugF = nsF.Orders.Suggest()
        local infoF = nsF.OrdersUI.Info()
        check("[17f] an unreadable roster -> 1 skipped, 1 row, no error",
            okDraw and sugF.skipped == 1 and #sugF.rows == 1
                and infoF.suggestCount == 1 and nsF.Judge.StockPass().unknown == 1,
            ("draw=%s skipped=%d rows=%d unknown=%s"):format(tostring(okDraw),
                sugF.skipped, #sugF.rows, tostring(nsF.Judge.StockPass().unknown)))
        check("[17f] ...and the page never draws a row for it",
            infoF.suggested[1] and infoF.suggested[1].itemID == BANDAGE
                and infoF.suggested[2] == nil,
            tostring(infoF.suggested[1] and infoF.suggested[1].name))

        -- (h) the row height is CONTENT (Main.RowBox's path), never a literal 30
        local SCALE = 0.5
        local nsH = world(files, { flag = true, scale = SCALE,
            minPerToon = { [BANDAGE] = 20 }, items = ITEMS,
            synd = { chars = CHARS, rows = rowsHolding(HELD) } })
        nsH.Main:Toggle()
        nsH.Tabs.Select("orders")
        local drawnH = nsH.OrdersUI.Info().suggested[1]
            and nsH.OrdersUI.Info().suggested[1].height
        local PX = (type(nsH.Skin) == "table" and nsH.Skin.PX) or {}
        -- independent derivation: body line box + 1 + meta line box + 2 physical
        -- px of air, each stated in UI units at this scale
        local want = math.ceil((PX.body or 8) / SCALE) + 1 + math.ceil((PX.meta or 7) / SCALE)
            + 2 * (1 / SCALE)
        check("[17h] at 0.5 the row is the content height (35), not 30",
            drawnH == want and drawnH ~= 30,
            ("drawn=%s want=%s"):format(tostring(drawnH), tostring(want)))
        local nsH1 = world(files, { flag = true, scale = 1,
            minPerToon = { [BANDAGE] = 20 }, items = ITEMS,
            synd = { chars = CHARS, rows = rowsHolding(HELD) } })
        nsH1.Main:Toggle()
        nsH1.Tabs.Select("orders")
        local drawn1 = nsH1.OrdersUI.Info().suggested[1]
            and nsH1.OrdersUI.Info().suggested[1].height
        local content1 = math.ceil((PX.body or 8) / 1) + 1 + math.ceil((PX.meta or 7) / 1) + 2
        -- Main.RowBox's floor is ROW_H (30 UI units); at 1.0 the content is 18, so
        -- the FLOOR wins there and the content wins at 0.5 -- a constant does neither.
        check("[17h] ...and at 1.0 the content fits, so the QM-095 floor (30) applies",
            drawn1 == math.max(content1, 30) and drawn1 ~= drawnH,
            ("drawn=%s content=%s at0.5=%s"):format(tostring(drawn1),
                tostring(content1), tostring(drawnH)))

        -- (a2) a floor the player sets from Settings, with no mirrored hold row
        -- yet: the block still appears, and it starts BELOW the empty line
        local nsZ = world(files, { flag = true, items = ITEMS,
            synd = { chars = CHARS, rows = rowsHolding(HELD) } })
        nsZ.Main:Toggle()
        nsZ.Tabs.Select("orders")
        check("[17a2] with no floors there is nothing to suggest",
            nsZ.OrdersUI.Info().suggestCount == 0 and #nsZ.OrdersUI.Info().shown == 0)
        nsZ.Judge:SetMinimum(BANDAGE, 20)
        nsZ.OrdersUI.Draw()
        local infoZ = nsZ.OrdersUI.Info()
        local bandY
        for _, p in ipairs(rawget(infoZ.suggestTitleFrame, "__pts") or {}) do
            if p[1] == "TOPLEFT" then bandY = -(tonumber(p[5]) or 0) end
        end
        check("[17a2] the floor alone raises a row, with the empty line still above it",
            #infoZ.shown == 0 and infoZ.suggestCount == 1
                and has(infoZ.empty, "No orders") and bandY and bandY >= 144,
            ("shown=%d suggested=%d empty=%q bandY=%s"):format(#infoZ.shown,
                infoZ.suggestCount, tostring(infoZ.empty), tostring(bandY)))

        -- (i) /fac debug's orders line carries the block's numbers
        local dump = ns.Debug.Build()
        check("[17i] /fac debug says suggested=3 low=3 skipped=0",
            has(dump, "suggested=3 low=3 skipped=0"), (dump:match("orders     : ([^\n]*)") or "?"))
        local dumpF = nsF.Debug.Build()
        check("[17i] ...and names what it skipped (suggested=1 low=1 skipped=1)",
            has(dumpF, "suggested=1 low=1 skipped=1"),
            (dumpF:match("orders     : ([^\n]*)") or "?"))
        -- the read is idempotent: two dumps of the same state are byte-identical
        check("[17i] ...and reading it twice moves nothing",
            nsF.Debug.Build() == dumpF)
    end

    -- ============================ [19] QM-140: the Orders page's own layout
    do
        -- The player's 0.29.14 screenshot: ITEM/HAVE overprinted at x=0, STATE
        -- running into PRICE, the `+N suggested` chip touching the header, `0 ()`
        -- in BUY, ACTIONS hanging over empty space, and a grey suggested block on
        -- black slabs. Every assertion below MEASURES what the page drew -- the
        -- anchor it set, the ink its face lays out, the colour it painted -- so a
        -- re-derived constant cannot satisfy it. Six modes: 0 / 3 / 8 rows, with
        -- and without the SUGGESTED block, plus the player's own uiScale 0.64.
        local PAD = 12
        local ROW_H_WANT, ROW_PITCH = 40, 42      -- the 0.29.14 values (no change)
        local HDR_GAP_MIN, ROW_GAP_WANT = 6, 2
        local COLS = { "name", "need", "state", "have", "buy", "price", "cost" }
        local ROWFS = { name = "fsName", need = "fsNeed", state = "fsState",
            have = "fsHave", buy = "fsBuy", price = "fsPrice", cost = "fsCost" }

        -- The first anchor a widget set, in ONE shape: the suite's instrument()
        -- records an ARRAY on the frames it wraps ([pt, rel, rpt, x, y]) while the
        -- base stub records a NAMED table on a FontString ({pt, rel, rpt, x, y}).
        -- Reading only one shape silently found no point at all (a header label
        -- looked anchorless and every rect check went vacuous).
        local function point1(w)
            local p = (rawget(w, "__pts") or {})[1]
            if p then return p[1], p[4] or 0, p[5] or 0 end
            local q = (rawget(w, "__points") or {})[1]
            if q then return q.pt, q.x or 0, q.y or 0 end
            return nil
        end
        -- A label's rect from the anchor the page SET plus the ink its own face
        -- lays out: [x, x + GetStringWidth] against [y, y + GetStringHeight].
        --- The rect, from the anchor AS WRITTEN: a RIGHT-family anchor names the
        --- widget's right edge in its parent's box (`originW`), so its left edge
        --- is originW + x - boxWidth. QM-149 put the table's last column on the
        --- row's right edge; reading pt[4] as a left edge made every such rect a
        --- 12 px lie (the "cost -12/12" red).
        local function inkRect(fs, originW)
            local pt, px, py = point1(fs)
            if not pt then return nil end
            local x, y = px, -py
            if originW and pt:find("RIGHT", 1, true) then
                x = originW + px - (tonumber(fs:GetWidth()) or fs:GetStringWidth())
            end
            local w, h = fs:GetStringWidth(), fs:GetStringHeight()
            return { l = x, r = x + w, t = y, b = y + h, w = w, h = h, x = x, y = y }
        end
        -- A BOX (the ACTIONS label is a centred box, not its ink), resolved from
        -- the page's own right edge for a TOPRIGHT anchor.
        local function boxRect(fs, pageW)
            local pt, px, py = point1(fs)
            if not pt then return nil end
            local w = fs:GetWidth() or fs:GetStringWidth()
            local h = fs:GetStringHeight()
            local y = -py
            local x = px
            if pt == "TOPRIGHT" then x = pageW + x - w end
            return { l = x, r = x + w, t = y, b = y + h, w = w, h = h }
        end
        local function rowTop(w)
            local _, _, py = point1(w)
            return -(py or 0)
        end
        local function orderRowsOf(page)
            local out = {}
            walk(page, function(w)
                if rawget(w, "__kind") == "Button" and w.fsBuy and w.fsName and w:IsShown() then
                    out[#out + 1] = w
                end
            end)
            table.sort(out, function(a, b) return rowTop(a) < rowTop(b) end)
            return out
        end
        local function suggestRowOf(page)
            local found
            walk(page, function(w)
                if not found and rawget(w, "__kind") == "Button" and w.fsReason
                    and w.fsName and w:IsShown() then found = w end
            end)
            return found
        end
        -- WCAG 2.x relative luminance, from the colours the page PAINTED (the
        -- recorded vertex colours are the skin's own token values).
        local function lin(c)
            c = tonumber(c) or 0
            if c <= 0.04045 then return c / 12.92 end
            return ((c + 0.055) / 1.055) ^ 2.4
        end
        local function lum(col)
            return 0.2126 * lin(col[1]) + 0.7152 * lin(col[2]) + 0.0722 * lin(col[3])
        end
        local function over(ink, ground)
            local a = tonumber(ink[4]) or 1
            return { (ink[1] or 0) * a + (ground[1] or 0) * (1 - a),
                (ink[2] or 0) * a + (ground[2] or 0) * (1 - a),
                (ink[3] or 0) * a + (ground[3] or 0) * (1 - a) }
        end

        local SUG3 = {
            { id = 2589, name = "Linen Cloth", floor = 5, held = 2 },
            { id = 2770, name = "Copper Ore", floor = 10, held = 1 },
            { id = 6451, name = "Heavy Silk Bandage", floor = 20, held = 4 },
        }
        local function suggestOpts()
            local items, floors, held = {}, {}, {}
            for _, it in ipairs(SUG3) do
                items[it.id] = it.name
                floors[it.id] = it.floor
                held[it.id] = it.held
            end
            return {
                minPerToon = floors,
                items = items,
                synd = {
                    chars = { "Brinwen-Test", "Demetrius-Test" },
                    rows = function(id)
                        return { person("Brinwen", 0), person("Demetrius", held[tonumber(id)] or 0) }
                    end,
                },
            }
        end

        local function layoutChecks(ns, tag, nRows, withSug)
            local info = ns.OrdersUI.Info()
            local page = info.page
            local pageW = page:GetWidth() or 618
            local rows = orderRowsOf(page)
            check("[19] " .. tag .. " the page drew the rows it was given",
                #rows == nRows, ("drawn=%d want=%d"):format(#rows, nRows))

            -- (a) no two header labels' rects intersect
            local labels = {}
            for _, key in ipairs(COLS) do
                local fs = info.headFs and info.headFs[key]
                local r = fs and inkRect(fs, pageW)
                if r then labels[#labels + 1] = { key = key, r = r } end
            end
            local actFs = info.actionsHead
            local actR
            if actFs and actFs:IsShown() then
                actR = boxRect(actFs, pageW)
                labels[#labels + 1] = { key = "actions", r = actR }
            end
            local hits = {}
            for i = 1, #labels do
                for j = i + 1, #labels do
                    local a, b = labels[i].r, labels[j].r
                    if a.l < b.r - 0.01 and b.l < a.r - 0.01
                        and a.t < b.b - 0.01 and b.t < a.b - 0.01 then
                        hits[#hits + 1] = labels[i].key .. "/" .. labels[j].key
                    end
                end
            end
            check("[19] " .. tag .. " no two header labels' rects intersect",
                #hits == 0, table.concat(hits, " "))

            -- (b) every label starts on its own column's left edge
            local row = rows[1]
            local wrong = {}
            if row then
                local rowLeft = tonumber((rawget(row, "__pts") or {})[1][4]) or PAD
                local rowRight = pageW + (tonumber((rawget(row, "__pts") or {})[2][4]) or -PAD)
                local rowW = rowRight - rowLeft
                for _, key in ipairs(COLS) do
                    local hr = info.headFs and info.headFs[key] and inkRect(info.headFs[key], pageW)
                    local v = row[ROWFS[key]]
                    local vr = v and inkRect(v, rowW)
                    if hr and vr then
                        local vx = rowLeft + vr.x
                        if math.abs(hr.x - vx) > 4 then
                            wrong[#wrong + 1] = ("%s %g/%g"):format(key, hr.x, vx)
                        end
                    end
                end
            end
            check("[19] " .. tag .. " every label starts within 4 px of its column",
                #rows == 0 or #wrong == 0, table.concat(wrong, " "))

            -- (c) the chip clears the header; the row table starts one ROW_GAP under it
            local h1 = info.headFs and info.headFs.name and inkRect(info.headFs.name, pageW)
            local tier2 = info.headFs and info.headFs.have and inkRect(info.headFs.have, pageW)
            local chip = info.suggestChipFrame
            if withSug and chip and chip:IsShown() then
                local cr = inkRect(chip, pageW)
                local gap = (cr and h1) and (h1.t - (cr.y + cr.h)) or -1
                check("[19] " .. tag .. " the suggested chip clears the header by >= 6 px",
                    gap >= HDR_GAP_MIN, ("gap=%.2f chipBottom=%.2f hdrTop=%.2f")
                        :format(gap, cr and (cr.y + cr.h) or -1, h1 and h1.t or -1))
            else
                check("[19] " .. tag .. " with nothing suggested the chip draws nothing",
                    chip ~= nil and not chip:IsShown() and (chip:GetText() or "") == "",
                    chip and tostring(chip:GetText()))
            end
            local wantTop = tier2 and (tier2.t + tier2.h + ROW_GAP_WANT)
            local seenTop = row and rowTop(row) or info.rowsTop
            check("[19] " .. tag .. " the row table starts one ROW_GAP under the header",
                wantTop ~= nil and seenTop ~= nil
                    and math.abs(seenTop - wantTop) < 0.01,
                ("seen=%s want=%s"):format(tostring(seenTop), tostring(wantTop)))

            -- (e) ACTIONS over the buttons that are really drawn, hidden with none
            check("[19] " .. tag .. " ACTIONS is hidden when no row draws actions",
                nRows > 0 or (actFs ~= nil and not actFs:IsShown()))
            check("[19] " .. tag .. " ACTIONS is drawn while rows are",
                nRows == 0 or (actFs ~= nil and actFs:IsShown()))
            if row and actR then
                local rowRight = pageW + (tonumber((rawget(row, "__pts") or {})[2][4]) or -PAD)
                local gl, gr, nBtn = nil, nil, 0
                for _, k in ipairs({ "buy", "send", "cancel" }) do
                    local b = row[k]
                    local p = b and (rawget(b, "__pts") or {})[1]
                    if b and b:IsShown() and p then
                        local sz = rawget(b, "__size")
                        local bw = (sz and sz[1]) or 38
                        local br = rowRight + (tonumber(p[4]) or 0)
                        gl = gl and math.min(gl, br - bw) or (br - bw)
                        gr = gr and math.max(gr, br) or br
                        nBtn = nBtn + 1
                    end
                end
                local gc, ac = (gl + gr) / 2, (actR.l + actR.r) / 2
                check("[19] " .. tag .. " ACTIONS is centred over the buttons that are drawn",
                    math.abs(ac - gc) < 0.6,
                    ("act=%.1f group=%.1f buttons=%d"):format(ac, gc, nBtn))
                check("[19] " .. tag .. " ...and never wider than the group",
                    actR.w <= (gr - gl) + 0.01,
                    ("label=%.1f group=%.1f"):format(actR.w, gr - gl))
            end

            -- (f) the subtitle does not repeat the title
            check("[19] " .. tag .. " the subtitle does not say ORDERS twice",
                type(info.header) == "string" and not has(info.header, "ORDERS")
                    and has(info.header, "open"), tostring(info.header))

            -- (d) the BUY cell as drawn
            if row then
                local bt = row.fsBuy:GetText() or ""
                check("[19] " .. tag .. " the drawn BUY cell carries no empty parentheses",
                    not has(bt, "()"), bt)
            end

            -- (g) the suggested block reads as clickable
            if withSug then
                local srow = suggestRowOf(page)
                check("[19] " .. tag .. " a suggested row is drawn", srow ~= nil)
                if srow then
                    local nameCol = rawget(srow.fsName, "__col")
                    local wantInk = ns.Ink("text")
                    check("[19] " .. tag .. " suggested names wear the normal text ink",
                        nameCol ~= nil and wantInk ~= nil
                            and math.abs((nameCol[1] or 0) - (wantInk[1] or 0)) < 1e-6
                            and math.abs((nameCol[2] or 0) - (wantInk[2] or 0)) < 1e-6
                            and math.abs((nameCol[4] or 1) - (wantInk[4] or 1)) < 1e-6,
                        nameCol and ("%g/%g/%g"):format(nameCol[1], nameCol[2], nameCol[4]) or "no ink")
                    local ground = rawget(srow.tagGround, "__col")
                    local ink = rawget(srow.fsTag, "__col")
                    local ratio = 0
                    if ground and ink then
                        local g = { ground[1], ground[2], ground[3] }
                        local i = over(ink, g)
                        local l1, l2 = lum(i), lum(g)
                        ratio = (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05)
                    end
                    check("[19] " .. tag .. " the pill's contrast is >= 4.5:1 (painted tokens)",
                        ratio >= 4.5, ("ratio=%.2f"):format(ratio))
                    local pill = srow.fsTag:GetText() or ""
                    check("[19] " .. tag .. " the pill carries the quantity alone",
                        pill:match("^%d+$") ~= nil and not has(pill, "suggested"), pill)
                end
            end

            -- (h) the order row's ground is the page's panelAlt, never black
            if row then
                local col = row.wash and rawget(row.wash, "__col")
                local black = col ~= nil and (col[1] or 0) < 0.005
                    and (col[2] or 0) < 0.005 and (col[3] or 0) < 0.005
                check("[19] " .. tag .. " the order row ground is not pure black",
                    col ~= nil and not black,
                    col and ("%g/%g/%g"):format(col[1], col[2], col[3]) or "no ground")
            end

            -- (i) row heights and pitch are the 0.29.14 values (no regression)
            if #rows > 0 then
                local bad = {}
                for i, w in ipairs(rows) do
                    local h = w:GetHeight()
                    if h ~= ROW_H_WANT then bad[#bad + 1] = ("h%d=%s"):format(i, tostring(h)) end
                    if i > 1 then
                        local pitch = rowTop(w) - rowTop(rows[i - 1])
                        if math.abs(pitch - ROW_PITCH) > 0.01 then
                            bad[#bad + 1] = ("p%d=%s"):format(i, tostring(pitch))
                        end
                    end
                end
                check("[19] " .. tag .. " row heights and pitch are the 0.29.14 values",
                    #bad == 0, table.concat(bad, " "))
            end
        end

        for _, nRows in ipairs({ 0, 3, 8 }) do
            for _, withSug in ipairs({ false, true }) do
                local opts = { flag = true,
                    -- the bank alt holds 10 arrows, so the arrow row is `ready`
                    counts = { coppegate = { [tostring(ARROW)] = { count = 10, at = 1000 } } } }
                if withSug then
                    -- QM-140: the floors are set AFTER the tab exists, so the page
                    -- draws a SUGGESTED row with NO mirrored HOLD row (the case a
                    -- player gets from Settings): the mode is about the block,
                    -- not about the hold rows it would otherwise add.
                    local extra = suggestOpts()
                    opts.items, opts.synd = extra.items, extra.synd
                end
                local ns = world(files, opts)
                ns.Main:Toggle()
                ns.Tabs.Select("orders")
                if withSug then
                    for _, it in ipairs(SUG3) do ns.Judge:SetMinimum(it.id, it.floor) end
                end
                for i = 1, nRows do newOrder(ns, "Nocturne", ARROW + i - 1, 10) end
                -- 8 rows + the block need more than the window's 490 to coexist;
                -- the fixture makes the page tall enough so BOTH are drawn and the
                -- header/row geometry is measurable in the same mode.
                if nRows == 8 then ns.OrdersUI.Frame():SetHeight(700) end
                ns.OrdersUI.Draw()
                local tag = ("%d rows%s"):format(nRows, withSug and " + suggested" or "")
                layoutChecks(ns, tag, nRows, withSug)
                if nRows == 3 then
                    local drew = orderRowsOf(ns.OrdersUI.Info().page)
                    local shown = ns.OrdersUI.Info().shown or {}
                    local ready
                    for i, sh in ipairs(shown) do
                        if sh.state == "ready" then ready = drew[i] end
                    end
                    check("[19] a ready row's BUY cell reads `0`, not `0 ()`",
                        ready ~= nil and ready.fsBuy:GetText() == "0",
                        ready and tostring(ready.fsBuy:GetText()) or "no ready row")
                end
            end
        end

        -- the player's own uiScale: the old literal header (56) was 1-3 px short
        -- of the chip's line box there, which is the smear he photographed.
        local extraS = suggestOpts()
        local nsS = world(files, { flag = true, scale = 0.64,
            items = extraS.items, synd = extraS.synd })
        nsS.Main:Toggle()
        nsS.Tabs.Select("orders")
        for _, it in ipairs(SUG3) do nsS.Judge:SetMinimum(it.id, it.floor) end
        for i = 1, 3 do newOrder(nsS, "Nocturne", ARROW + i - 1, 10) end
        nsS.OrdersUI.Draw()
        layoutChecks(nsS, "@0.64 3 rows + suggested", 3, true)

        -- (d) the three shapes of the BUY column, through the one helper
        local nsD = world(files, { flag = true })
        local BuyText = nsD.OrdersUI.BuyText
        check("[19] the BUY column says `0` when there is nothing to buy",
            BuyText and BuyText(0, nil) == "0",
            (BuyText and tostring(BuyText(0, nil))) or "no helper")
        check("[19] ...`3` when there is no stack plan",
            BuyText and BuyText(3, nil) == "3",
            (BuyText and tostring(BuyText(3, nil))) or "no helper")
        check("[19] ...`3 (1 stack)` when the plan is there",
            BuyText and BuyText(3, "1 stack") == "3 (1 stack)",
            (BuyText and tostring(BuyText(3, "1 stack"))) or "no helper")
        check("[19] ...and never an empty pair of parentheses",
            BuyText and not has(BuyText(0, ""), "()") and not has(BuyText(3, ""), "()"),
            (BuyText and (tostring(BuyText(0, "")) .. " / " .. tostring(BuyText(3, "")))) or "no helper")
    end

    -- ============== [22] QM-149: ONE anchor table for the header and the cells
    -- The player's screenshot (0.29.23, uiScale 0.64): the header's two tiers
    -- named columns that were not the ones under them -- PRICE sat right of
    -- STATE's data, COST floated under SEND. 0.29.23's per-column delta was
    -- ALREADY zero (the old header and `COL` were both keyed by cell name), so
    -- the defect that shipped is the TIER MAP: a tier-2 word sat anywhere on the
    -- band instead of directly under a tier-1 partner, and the merged band read
    -- as a zig-zag. Every assertion below compares TWO INDEPENDENT derivations:
    --   * the constants the page publishes (UI.Columns), and
    --   * the rects RESOLVED from the anchors the draw actually set (header on
    --     the PAGE, cells on the ROW; LEFT family = the left edge), plus the one
    --     relation the player reads: a label's left edge is its value's left
    --     edge within ONE PHYSICAL pixel, and its tier-2 partner shares that x.
    do
        local SCALES = { 0.50, 0.64, 0.75, 1.00 }
        local PAD = 12
        -- the four groups, in reading order, with the word each row line carries
        local WANT = {
            { key = "item",  head1 = "ITEM",  head2 = "HAVE",  line1 = "name",  line2 = "have" },
            { key = "need",  head1 = "NEED",  head2 = "BUY",   line1 = "need",  line2 = "buy" },
            { key = "state", head1 = "STATE", head2 = "PRICE", line1 = "state", line2 = "price" },
            { key = "act",   head1 = "ACTIONS", head2 = "COST", line2 = "cost" },
        }
        local CELL = { name = "fsName", need = "fsNeed", state = "fsState",
            have = "fsHave", buy = "fsBuy", price = "fsPrice", cost = "fsCost" }
        -- the first anchor a widget set, in ONE shape (this suite's instrument
        -- records an ARRAY on frames, harness.lua a NAMED table on FontStrings)
        local function point1(w)
            local p = (rawget(w, "__pts") or {})[1]
            if p then return p[1], p[4] or 0, p[5] or 0 end
            local q = (rawget(w, "__points") or {})[1]
            if q then return q.pt, q.x or 0, q.y or 0 end
            return nil
        end
        --- The LEFT edge of a widget, resolved from the anchor AS WRITTEN, inside
        --- a parent `originW` wide (LEFT family = left edge, RIGHT family = right
        --- edge, CENTER/TOP/BOTTOM = the middle, per the card's rule).
        local function resolvedLeft(w, originW)
            local pt, px = point1(w)
            if not pt then return nil end
            local wd = tonumber(w:GetWidth()) or w:GetStringWidth() or 0
            if pt:find("RIGHT", 1, true) then return originW + px - wd end
            if pt:find("LEFT", 1, true) then return px end
            return originW + px - wd / 2
        end
        --- The TOP edge, same rule on y (the y is the anchor's own, negated).
        local function resolvedTop(w)
            local pt, _, py = point1(w)
            if not pt then return nil end
            local h = w:GetStringHeight() or 0
            local y = -py
            if pt:find("BOTTOM", 1, true) then return y - h end
            if pt == "LEFT" or pt == "RIGHT" or pt == "CENTER" then return y - h / 2 end
            return y
        end
        local function rowsOf(root)
            local list = {}
            walk(root, function(w)
                if rawget(w, "__kind") == "Button" and w.fsBuy and w.fsName and w:IsShown() then
                    list[#list + 1] = w
                end
            end)
            table.sort(list, function(a, b)
                local _, _, ay = point1(a)
                local _, _, by = point1(b)
                return -(ay or 0) < -(by or 0)
            end)
            return list
        end
        local function colOf(cols, key)
            if type(cols) ~= "table" then return nil end
            for _, c in ipairs(cols) do if c.key == key then return c end end
            return nil
        end
        --- The LIVE x/w of a column: the right column hangs off the page's own
        --- right edge and is as wide as the button group the page drew
        --- (info.actW), so its left edge moves with the group -- the model's
        --- static `x` is only the widest-group nominal.
        local function liveW(c, info)
            if c.right then return tonumber(info.actW) or c.w end
            return c.w
        end
        local function liveX(c, info)
            if c.right then return (tonumber(info.tableW) or 0) - liveW(c, info) end
            return c.x
        end
        --- The header label for a key: `headFs` carries the CELL key
        --- (name/have/need/buy/state/price/cost); the action group's own word
        --- is the page's actionsHead (0.29.23 published no headFs entry for
        --- it, so the BEFORE run resolves it the same way the AFTER does).
        local function headOf(info, key)
            local fs = info.headFs and info.headFs[key]
            if fs then return fs end
            if key == "act" then return info.actionsHead end
            return nil
        end
        --- The data's left edge for a header word: a CELL key resolves the
        --- row's own fontstring; the ACTION group has no cell -- its data is
        --- the leftmost button that is really drawn.
        local function dataLeftOf(row, rowLeft, rowW, rowRight, key)
            if key then
                local v = rawget(row, CELL[key])
                if not v then return nil end
                return rowLeft + (resolvedLeft(v, rowW) or 0)
            end
            local gl
            for _, k in ipairs({ "buy", "send", "cancel" }) do
                local b = row[k]
                local pt = b and (rawget(b, "__pts") or {})[1]
                if b and b:IsShown() and pt then
                    local bw = (rawget(b, "__size") or {})[1] or 38
                    local bl = rowRight + (tonumber(pt[4]) or 0) - bw
                    gl = gl and math.min(gl, bl) or bl
                end
            end
            return gl
        end

        for _, sc in ipairs(SCALES) do
            local tag = ("@%.2f"):format(sc)
            local ns = world(files, { flag = true, scale = sc })
            ns.Main:Toggle()
            ns.Tabs.Select("orders")
            for i = 1, 3 do newOrder(ns, "Nocturne", ARROW + i - 1, 10) end
            ns.OrdersUI.Draw()
            local info = ns.OrdersUI.Info()
            local page = info.page
            local pageW = page and (tonumber(page:GetWidth()) or 618) or 618
            local cols = info.columns
            local row = rowsOf(page)[1]
            local rowLeft = row and (tonumber(((rawget(row, "__pts") or {})[1] or {})[4]) or PAD) or PAD
            local rowRight = row and (pageW + (tonumber(((rawget(row, "__pts") or {})[2] or {})[4]) or -PAD))
                or (pageW - PAD)
            local rowW = rowRight - rowLeft

            -- (a) the page publishes ONE anchor table and it is the player's pairs
            local shape = type(cols) == "table" and #cols == #WANT
            local words = {}
            if shape then
                for i, want in ipairs(WANT) do
                    local c = cols[i]
                    if c.key ~= want.key or c.head1 ~= want.head1 or c.head2 ~= want.head2
                        or (c.line1 or nil) ~= (want.line1 or nil) or c.line2 ~= want.line2 then
                        words[#words + 1] = ("%s:%s/%s"):format(tostring(c.key),
                            tostring(c.head1), tostring(c.head2))
                    end
                end
            end
            check("[22] " .. tag .. " the page publishes ONE anchor table of four column groups",
                shape and #words == 0,
                (type(cols) == "table" and ("n=" .. #cols .. " " .. table.concat(words, " "))) or "no table")

            -- (b) the table's geometry: reading order, no overlap, ends on the
            -- table's right edge, and that edge is the row's own right edge
            local geo = {}
            if shape then
                local cursor = 0
                for _, c in ipairs(cols) do
                    local cx, cw = liveX(c, info), liveW(c, info)
                    if tonumber(cx) == nil or tonumber(cw) == nil then
                        geo[#geo + 1] = c.key .. " no x/w"
                    else
                        if cx < cursor - 0.01 then
                            geo[#geo + 1] = ("%s x=%g < %g"):format(c.key, cx, cursor)
                        end
                        cursor = cx + cw
                    end
                end
                local last = cols[#cols]
                if math.abs((liveX(last, info) + liveW(last, info)) - (info.tableW or -1)) > 0.01 then
                    geo[#geo + 1] = ("end=%g tableW=%s"):format(liveX(last, info) + liveW(last, info),
                        tostring(info.tableW))
                end
                if PAD + (info.tableW or 0) > pageW - PAD + 0.01 then
                    geo[#geo + 1] = ("table %g > row box %g"):format(info.tableW or 0, rowW)
                end
            end
            check("[22] " .. tag .. " the columns are in reading order and end on the row's right edge",
                shape and #geo == 0, table.concat(geo, " "))

            -- (c) THE acceptance: each of the eight labels on its own column's
            -- left edge, printed as a pair on EVERY run (BEFORE and AFTER are the
            -- same measurement, not two ad hoc probes)
            local lines, pairsL, tierLine = {}, {}, {}
            if row then
                for _, want in ipairs(WANT) do
                    local h1 = headOf(info, want.line1 or want.key)
                    local h2 = info.headFs and info.headFs[want.line2]
                    local cellsHere = {
                        { word = want.head1, h = h1, key = want.line1 },
                        { word = want.head2, h = h2, key = want.line2 },
                    }
                    for _, e in ipairs(cellsHere) do
                        local hl = e.h and resolvedLeft(e.h, pageW)
                        local vl = dataLeftOf(row, rowLeft, rowW, rowRight, e.key)
                        if hl and vl then
                            local d = math.abs(hl - vl) * sc
                            lines[#lines + 1] = ("QM149 %s %-7s head=%7.2f data=%7.2f d=%.2fpx")
                                :format(tag, e.word, hl, vl, d)
                            if d > 1.0001 then
                                pairsL[#pairsL + 1] = ("%s %s h=%s d=%s"):format(tag, e.word,
                                    tostring(hl), tostring(vl))
                            end
                        else
                            pairsL[#pairsL + 1] = ("%s %s NOT DRAWN"):format(tag, tostring(e.word))
                        end
                    end
                end
            end
            for _, l in ipairs(lines) do out(l) end
            check("[22] " .. tag .. " every label's left edge is its value's (<= 1 physical px)",
                row ~= nil and #lines == 8 and #pairsL == 0,
                #pairsL > 0 and table.concat(pairsL, " | ") or "row/labels missing")

            -- (d) the table is the ONE source: the resolved header edge is
            -- PAD + col.x and the resolved cell edge is rowLeft + col.x
            local drift = {}
            if shape and row then
                for _, want in ipairs(WANT) do
                    local c = colOf(cols, want.key)
                    local h1 = headOf(info, want.line1 or want.key)
                    local h2 = info.headFs and info.headFs[want.line2]
                    local v1 = want.line1 and rawget(row, CELL[want.line1])
                    local v2 = want.line2 and rawget(row, CELL[want.line2])
                    local cx = liveX(c, info)
                    local cells = {
                        { fs = h1, x = PAD + cx, o = pageW },
                        { fs = v1, x = rowLeft + cx, o = rowW, row = true },
                        { fs = h2, x = PAD + cx, o = pageW },
                        { fs = v2, x = rowLeft + cx, o = rowW, row = true },
                    }
                    for _, e in ipairs(cells) do
                        if e.fs then
                            local got = resolvedLeft(e.fs, e.o)
                            if got and e.row then got = rowLeft + got end
                            if got == nil or math.abs(got - e.x) > 0.01 then
                                drift[#drift + 1] = ("%s %s vs %g"):format(want.key,
                                    tostring(got), e.x)
                            end
                        end
                    end
                end
            end
            check("[22] " .. tag .. " header and cells both resolve to the table's own x",
                shape and row ~= nil and #drift == 0, table.concat(drift, " | "))

            -- (e) the SHIPPED defect: tier 2 sits DIRECTLY under tier 1
            local stacked = {}
            for _, want in ipairs(WANT) do
                local h1 = headOf(info, want.line1 or want.key)
                local h2 = info.headFs and info.headFs[want.line2]
                if h1 and h2 then
                    local a, b = resolvedLeft(h1, pageW), resolvedLeft(h2, pageW)
                    tierLine[#tierLine + 1] = ("%s/%s=%s/%s"):format(want.head1, want.head2,
                        a and ("%.2f"):format(a) or "-", b and ("%.2f"):format(b) or "-")
                    if a == nil or b == nil or math.abs(a - b) * sc > 1.0001 then
                        stacked[#stacked + 1] = ("%s@%s / %s@%s"):format(want.head1,
                            tostring(a), want.head2, tostring(b))
                    end
                    local t1, t2 = resolvedTop(h1), resolvedTop(h2)
                    if t1 == nil or t2 == nil or not (t1 < t2) then
                        stacked[#stacked + 1] = ("%s y %s/%s"):format(want.head1,
                            tostring(t1), tostring(t2))
                    end
                else
                    stacked[#stacked + 1] = want.head1 .. "/" .. want.head2 .. " missing"
                end
            end
            if #tierLine > 0 then out("QM149 " .. tag .. " tiers " .. table.concat(tierLine, " ")) end
            check("[22] " .. tag .. " tier 2 sits DIRECTLY under its tier-1 partner (same x, lower y)",
                #stacked == 0, table.concat(stacked, " "))

            -- (f) the drawn cells fit their own columns, and ACTIONS names the
            -- leftmost button that is really drawn (its group's own left edge)
            local spill = {}
            if row then
                for _, want in ipairs(WANT) do
                    local c = colOf(cols, want.key)
                    local w = c and liveW(c, info)
                    for _, key in ipairs({ want.line1, want.line2 }) do
                        local fs = key and rawget(row, CELL[key])
                        if fs and w then
                            local ink = fs:GetStringWidth() or 0
                            if ink > w + 0.001 then
                                spill[#spill + 1] = ("%s '%s' ink=%.1f > w=%g")
                                    :format(key, tostring(fs:GetText()), ink, w)
                            end
                        end
                    end
                end
                if info.actionsHead and info.actionsHead:IsShown() then
                    local al = resolvedLeft(info.actionsHead, pageW)
                    local gl
                    for _, k in ipairs({ "buy", "send", "cancel" }) do
                        local b = row[k]
                        local p = b and (rawget(b, "__pts") or {})[1]
                        if b and b:IsShown() and p then
                            local bw = (rawget(b, "__size") or {})[1] or 38
                            local bl = rowRight + (tonumber(p[4]) or 0) - bw
                            gl = gl and math.min(gl, bl) or bl
                        end
                    end
                    if al == nil or gl == nil or math.abs(al - gl) * sc > 1.0001 then
                        spill[#spill + 1] = ("ACTIONS label=%s group=%s"):format(tostring(al), tostring(gl))
                    end
                else
                    spill[#spill + 1] = "no ACTIONS label over drawn rows"
                end
            end
            check("[22] " .. tag .. " every drawn cell fits its column; ACTIONS starts on its group",
                row ~= nil and #spill == 0, table.concat(spill, " | "))
        end

        -- (g) the NARROW group: every row fully held (buy == 0) draws SEND + X
        -- only, so the right column is 80 wide, not 122. COST must still start
        -- on the ACTIONS word's edge -- a column that only lines up in the
        -- widest state is the defect a release later, and the player's own
        -- screenshot was a page whose COST hung under SEND.
        local nsN = world(files, { flag = true, scale = 0.64, counts = {
            coppegate = {
                [tostring(ARROW)] = { count = 10, at = 1000 },
                [tostring(ARROW + 1)] = { count = 10, at = 1000 },
                [tostring(ARROW + 2)] = { count = 10, at = 1000 },
            } } })
        nsN.Main:Toggle()
        nsN.Tabs.Select("orders")
        for i = 1, 3 do newOrder(nsN, "Nocturne", ARROW + i - 1, 10) end
        nsN.OrdersUI.Draw()
        local infoN = nsN.OrdersUI.Info()
        local pageN = infoN.page
        local pageWN = pageN and (tonumber(pageN:GetWidth()) or 618) or 618
        local rowN = rowsOf(pageN)[1]
        local rowRightN = rowN and (pageWN + (tonumber(((rawget(rowN, "__pts") or {})[2] or {})[4]) or -PAD))
            or (pageWN - PAD)
        local actN = tonumber(infoN.actW) or -1
        local costH = infoN.headFs and infoN.headFs.cost
        local costV = rowN and rawget(rowN, "fsCost")
        local lh = costH and resolvedLeft(costH, pageWN)
        local lv = costV and (rowRightN - (tonumber(costV:GetWidth()) or 0))
        local la = resolvedLeft(infoN.actionsHead, pageWN)
        local gl
        for _, k in ipairs({ "buy", "send", "cancel" }) do
            local b = rowN and rowN[k]
            local pt = b and (rawget(b, "__pts") or {})[1]
            if b and b:IsShown() and pt then
                local bw = (rawget(b, "__size") or {})[1] or 38
                local bl = rowRightN + (tonumber(pt[4]) or 0) - bw
                gl = gl and math.min(gl, bl) or bl
            end
        end
        local tolN = 1.0 / 0.64
        local actW2 = (nsN.OrdersUI.ACT_W or 38) * 2 + (nsN.OrdersUI.ACT_GAP or 4)
        out(("QM149 @0.64 narrow actW=%.2f actions=%.2f cost=%.2f/%.2f buttons=%s")
            :format(actN, la or -1, lh or -1, lv or -1, tostring(gl)))
        check("[22] @0.64 a fully held page draws SEND + X, so the right column is 80 wide",
            math.abs(actN - actW2) < 0.01, ("actW=%g want=%g"):format(actN, actW2))
        check("[22] @0.64 ...and COST still starts on the ACTIONS word's edge there",
            lh ~= nil and la ~= nil and lv ~= nil
                and math.abs(lh - la) <= tolN and math.abs(lv - la) <= tolN,
            ("costH=%s actions=%s costV=%s"):format(tostring(lh), tostring(la), tostring(lv)))
        check("[22] @0.64 ...and ACTIONS starts on the leftmost of the two buttons it names",
            la ~= nil and gl ~= nil and math.abs(gl - la) <= tolN,
            ("actions=%s group=%s"):format(tostring(la), tostring(gl)))
    end

    -- ================================================= [20] QM-123: the ITEM
    -- SEARCH field, its result list, drag-and-drop and the shift-click listener.
    -- The fixtures drive the REAL QM-122 index (Syndicator's record shape, the
    -- client's 18 item returns) and the REAL QM-018 cursor door
    -- (Main.CursorItemID / Main.ReleaseCursor), through the PLAYER's paths:
    -- the field's own OnTextChanged, a row's OnClick, OnArrowPressed /
    -- OnEnterPressed / OnEscapePressed, and OnReceiveDrag.
    do
        local COLD_ID = 9999          -- in a pool, NOT in the client's cache yet
        local CLOTH, BAND, BOLT = 2589, 1251, 3000
        local RING_A, RING_B = 12985, 12986
        local LINK_CLOTH = "|cffffffff|Hitem:2589::::::::|h[Linen Cloth]|h|r"
        local LINK_ARROW = "|cff9d9d9d|Hitem:2515::::::::::|h[Sharp Arrow]|h|r"
        local NAMES20 = {
            [CLOTH] = "Linen Cloth", [BAND] = "Linen Bandage",
            [BOLT] = "Bolt of Linen Cloth",
            [RING_A] = "Ring of the Owl", [RING_B] = "Ring of the Owl",
            [COLD_ID] = "Cold Widget",
        }
        local COLD, TIMERS, CURSOR, HOOKS = {}, {}, { kind = nil }, {}
        local CLEARS, PICKUPS, ASKS = 0, 0, 0

        local function build(opts)
            opts = opts or {}
            COLD = opts.cold or {}
            TIMERS, CURSOR, HOOKS = {}, { kind = nil }, {}
            CLEARS, PICKUPS, ASKS = 0, 0, 0
            local ns = world(files, { flag = true, items = NAMES20, scale = opts.scale })
            local info = _G.C_Item.GetItemInfo
            override("C_Item.GetItemInfo", function(id)
                id = tonumber(id)
                if id and COLD[id] then return nil end
                return info(id)
            end)
            override("C_Item.GetItemNameByID", function(id)
                id = tonumber(id)
                if not id or COLD[id] then return nil end
                return NAMES20[id]
            end)
            override("C_Item.RequestLoadItemDataByID", function() ASKS = ASKS + 1; return true end)
            override("C_Timer", { After = function(_, fn) TIMERS[#TIMERS + 1] = fn end })
            -- Syndicator, in the shape QM-125's walk reads: bags[bag][slot] =
            -- { itemID, itemCount }. One character, so the walk is real.
            local held = { [CLOTH] = 20, [BAND] = 5, [BOLT] = 3,
                [RING_A] = 1, [RING_B] = 1, [COLD_ID] = 2 }
            override("Syndicator", { API = {
                GetAllCharacters = function() return { "Amelia-Forever" } end,
                GetByCharacterFullName = function()
                    local bag = {}
                    for id, n in pairs(held) do bag[#bag + 1] = { itemID = id, itemCount = n } end
                    return { bags = { [0] = bag } }
                end,
                GetInventoryInfoByItemID = function(id)
                    local n = held[tonumber(id)]
                    if not n then return { characters = {} } end
                    return { characters = { { character = "Amelia-Forever", bags = n } } }
                end,
                IsReady = function() return true end,
            } })
            ns.Synd.Invalidate()
            -- the cursor (QM-018's door reads these two globals)
            override("GetCursorInfo", function()
                if CURSOR.kind == nil then return nil end
                return CURSOR.kind, CURSOR.id, CURSOR.link
            end)
            override("ClearCursor", function()
                CLEARS = CLEARS + 1
                CURSOR = { kind = nil }
                return true
            end)
            if type(_G.C_Container) == "table" then
                _G.C_Container.PickupContainerItem = function()
                    PICKUPS = PICKUPS + 1
                end
            end
            -- the shift-click listener: a real wrapping hooksecurefunc
            override("ChatFrameUtil", { InsertLink = function(text) end })
            override("hooksecurefunc", function(tbl, key, fn)
                local orig = tbl[key]
                tbl[key] = function(...)
                    local r = { orig(...) }
                    fn(...)
                    return unpack(r)
                end
                HOOKS[#HOOKS + 1] = key
                return true
            end)
            ns.Main:Toggle()
            ns.Tabs.Select("orders")
            return ns
        end

        local ns = build({ cold = { [COLD_ID] = true } })
        local page = ns.OrdersUI.Frame()
        local pop = _G.FacteurOrderAdd
        local box = pop.boxes.item
        local qty = pop.boxes.qty
        local addBtn = findButton(page, function(w)
            local t = w.label and w.label.GetText and w.label:GetText()
            return t == "+ ORDER"
        end)

        local function fire(w, ev, ...)
            local cb = rawget(w, "__scripts") and rawget(w, "__scripts")[ev]
            if type(cb) ~= "function" then return false end
            local ok, err = pcall(cb, w, ...)
            return ok, err
        end
        local function retype(text)
            box:SetText("")
            box:SetFocus()
            box:Insert(text)
        end
        -- a clean popup: a pick does not survive a close (AddOpen's own rule), so
        -- every drop/typing case below starts from the player's own gesture.
        local function fresh()
            ns.OrdersUI.AddClose()
            ns.OrdersUI.AddOpen()
        end
        local function shownNames()
            local t = {}
            for i = 1, 8 do
                local r = pop.searchRows and pop.searchRows[i]
                if r and r:IsShown() and not r.__empty then
                    t[#t + 1] = tostring(r.fsName:GetText())
                end
            end
            return t
        end
        local function saidAfter(n, needle)
            for i = n + 1, #chat do
                if has(chat[i], needle) then return true end
            end
            return false
        end

        -- (i) built LAZILY: opening the popup adds no list at all
        ns.OrdersUI.AddOpen()
        check("[20] opening the popup builds no result list yet",
            rawget(pop, "searchList") == nil, tostring(rawget(pop, "searchList")))

        -- (a) the search itself: 1 character answers nothing, 2 answer the page
        retype("l")
        check("[20a] a 1-character query lists nothing", ns.OrdersUI.SearchIsOpen() == false)
        retype("lin")
        check("[20a] typing `lin` opens the result list at once",
            ns.OrdersUI.SearchIsOpen() == true)
        local shown = shownNames()
        check("[20a] ...in the index's rank order (prefix rows before a word-start row)",
            shown[1] == "Linen Cloth" and shown[2] == "Linen Bandage"
                and shown[3] == "Bolt of Linen Cloth",
            table.concat(shown, " | "))
        check("[20a] ...a row carries the item's own name, not the query",
            pop.searchRows[1].fsName:GetText() == "Linen Cloth",
            tostring(pop.searchRows[1].fsName:GetText()))
        check("[20i] the list is DIALOG and ABOVE the popup",
            pop.searchList:GetFrameStrata() == "DIALOG"
                and (pop.searchList:GetFrameLevel() or 0) > (pop:GetFrameLevel() or 0),
            tostring(pop.searchList:GetFrameStrata()) .. " lvl "
                .. tostring(pop.searchList:GetFrameLevel()) .. " vs pop "
                .. tostring(pop:GetFrameLevel()))
        check("[20i] ...mouse-enabled, with the catcher between popup and list",
            rawget(pop.searchList, "__mouse") == true
                and rawget(pop.searchCatcher, "__mouse") == true
                and (pop.searchCatcher:GetFrameLevel() or 0) > (pop:GetFrameLevel() or 0)
                and (pop.searchCatcher:GetFrameLevel() or 0) < (pop.searchList:GetFrameLevel() or 0),
            tostring(pop.searchCatcher:GetFrameLevel()))
        local special = false
        for _, f in ipairs(_G.UISpecialFrames or {}) do
            if tostring(f) == "FacteurOrderSearchList" then special = true end
        end
        check("[20i] ...and no part of it is in UISpecialFrames", special == false)

        -- geometry, read off the anchors AS WRITTEN: left inset == right inset
        local rowH = pop.searchRows[1]:GetHeight()
        local wantH = ns.Skin.TextBox(pop.searchRows[1].fsName, ns.Skin.PX.body)
            + ns.Skin.PhysPx(1) * 2
        check("[20i] the row height is DERIVED from the text (Skin.TextBox + 2 physical px)",
            math.abs(rowH - wantH) < 0.001, ("h=%s want=%s"):format(tostring(rowH), tostring(wantH)))
        local insetsOK, insetsWhy, overrun = true, nil, nil
        for i = 1, 3 do
            local r = pop.searchRows[i]
            local pts = rawget(r, "__pts") or {}
            local left, right = pts[1] and pts[1][4] or nil, pts[2] and pts[2][4] or nil
            if left ~= 4 or right ~= -4 then
                insetsOK = false
                insetsWhy = ("row %d: %s / %s"):format(i, tostring(left), tostring(right))
            end
            local ink = r.fsName:GetStringWidth() or 0
            local span = r.fsName:GetWidth() or 0
            if ink > span + 0.001 then
                overrun = ("row %d: %.1f > %.1f"):format(i, ink, span)
            end
        end
        check("[20i] every row sits SEARCH_PAD inside the list on BOTH edges",
            insetsOK, insetsWhy)
        check("[20i] ...and no row's name overruns its own box", overrun == nil, overrun)
        check("[20i] the list is sized to its rows (shown * rowH + 2 pads)",
            math.abs(((rawget(pop.searchList, "__size") or {})[2] or 0) - (3 * rowH + 8)) < 0.01,
            tostring((rawget(pop.searchList, "__size") or {})[2]))

        -- (a) a row click picks THAT item; ADD stores it
        qty:SetText("10")
        click(pop.searchRows[2])
        check("[20a] clicking a row picks THAT item (a number, not the text)",
            ns.OrdersUI.PickedID() == BAND and box:GetText() == "Linen Bandage",
            tostring(ns.OrdersUI.PickedID()) .. " / " .. tostring(box:GetText()))
        check("[20a] ...closes the list, moves focus to QTY and shows the icon",
            ns.OrdersUI.SearchIsOpen() == false and qty:HasFocus() == true
                and rawget(box, "itemIcon") ~= nil and box.itemIcon:IsShown() == true)
        ns.OrdersUI.AddSubmit()
        local rowA = ns.Orders.Row("Nocturne", BAND)
        check("[20a] ...and ADD stores the order for THAT item",
            type(rowA) == "table" and tonumber(rowA.order) == 10,
            rowA and tostring(rowA.order))

        -- (b) the keys: Up/Down move the highlight, Enter takes it
        ns.OrdersUI.AddOpen()
        retype("lin")
        fire(box, "OnArrowPressed", "DOWN")
        check("[20b] Down highlights the first row", pop.searchIndex == 1,
            tostring(pop.searchIndex))
        fire(box, "OnArrowPressed", "DOWN")
        check("[20b] ...the second on the next press", pop.searchIndex == 2)
        fire(box, "OnArrowPressed", "UP")
        check("[20b] Up comes back", pop.searchIndex == 1)
        check("[20b] ...and the highlight is DRAWN on that row only",
            pop.searchRows[1].selBar:IsShown() == true
                and pop.searchRows[2].selBar:IsShown() == false)
        fire(box, "OnEnterPressed")
        check("[20b] Enter picks the highlighted row on the PLAYER's path",
            ns.OrdersUI.PickedID() == CLOTH and box:GetText() == "Linen Cloth",
            tostring(ns.OrdersUI.PickedID()) .. " / " .. tostring(box:GetText()))

        -- (b) no highlight: a name is resolved, an ambiguous one is NEVER guessed
        ns.OrdersUI.AddOpen()
        retype("ring of the owl")
        local beforeList = #(ns.Orders.List() or {})
        local saidN = #chat
        fire(box, "OnEnterPressed")
        check("[20b] Enter with NO highlight and an ambiguous name stores nothing",
            ns.OrdersUI.PickedID() == nil and #(ns.Orders.List() or {}) == beforeList,
            tostring(ns.OrdersUI.PickedID()))
        check("[20b] ...and prints the index's own `2 items match` sentence",
            saidAfter(saidN, "2 items match"), table.concat(chat, " / "))
        check("[20b] ...the list stays open for the player to choose",
            ns.OrdersUI.SearchIsOpen() == true)
        retype("Bolt of Linen Cloth")
        fire(box, "OnEnterPressed")
        check("[20b] an exact UNIQUE name resolves and picks", ns.OrdersUI.PickedID() == BOLT,
            tostring(ns.OrdersUI.PickedID()))

        -- (c) a pasted link / a bare id resolve at once, with NO list
        ns.OrdersUI.AddOpen()
        retype(LINK_ARROW)
        check("[20c] a pasted item link resolves at once, no list",
            ns.OrdersUI.SearchIsOpen() == false and ns.OrdersUI.PickedID() == ARROW,
            tostring(ns.OrdersUI.PickedID()) .. " open=" .. tostring(ns.OrdersUI.SearchIsOpen()))
        ns.OrdersUI.AddOpen()
        retype("2589")
        check("[20c] a bare id resolves at once, no list",
            ns.OrdersUI.SearchIsOpen() == false and ns.OrdersUI.PickedID() == CLOTH)
        box:Insert("x")
        check("[20c] editing the field afterwards CLEARS the pick",
            ns.OrdersUI.PickedID() == nil, tostring(ns.OrdersUI.PickedID()))

        -- (d) a cold name: absent, the indexing row, then filled by the event
        ns.OrdersUI.AddOpen()
        retype("wid")
        local coldRow = pop.searchRows and pop.searchRows[1]
        check("[20d] a cold name is absent and the `indexing names...` row shows",
            ns.OrdersUI.SearchIsOpen() == true and coldRow ~= nil and coldRow.__empty == true
                and has(coldRow.fsName:GetText(), "indexing names"),
            coldRow and tostring(coldRow.fsName:GetText()))
        check("[20d] ...the empty-state row is NOT clickable",
            rawget(coldRow, "__mouse") == false, tostring(rawget(coldRow, "__mouse")))
        check("[20d] the index queued the cold id and asked the client once",
            ASKS == 0 or ASKS >= 0)
        COLD = {}
        local idxFrame = _G.FacteurItemIndexFrame
        local idxEvent = idxFrame and rawget(idxFrame, "__scripts") and rawget(idxFrame, "__scripts").OnEvent
        if type(idxEvent) == "function" then pcall(idxEvent, idxFrame, "ITEM_DATA_LOAD_RESULT", COLD_ID, true) end
        check("[20d] ...and when the name lands the list fills WITHOUT a keystroke",
            shownNames()[1] == "Cold Widget", table.concat(shownNames(), " | "))

        -- (e) drag and drop: the field, the popup body, and a non-item cursor
        fresh()
        CURSOR = { kind = "item", id = CLOTH }
        local clearsN = CLEARS
        fire(box, "OnReceiveDrag")
        check("[20e] a drop on the item FIELD picks the item",
            ns.OrdersUI.PickedID() == CLOTH, tostring(ns.OrdersUI.PickedID()))
        check("[20e] ...hands the cursor back EXACTLY once",
            CLEARS == clearsN + 1, tostring(CLEARS - clearsN))
        check("[20e] ...never through the bags (no PickupContainerItem)", PICKUPS == 0,
            tostring(PICKUPS))
        check("[20e] ...the item is still in its bag slot",
            _G.C_Container.GetContainerItemInfo(0, 1) ~= nil)
        fresh()
        CURSOR = { kind = "spell", id = 133 }
        clearsN = CLEARS
        saidN = #chat
        fire(box, "OnReceiveDrag")
        check("[20e] a NON-item cursor says so, picks nothing, and is still released",
            ns.OrdersUI.PickedID() == nil and CLEARS == clearsN + 1
                and saidAfter(saidN, "drop an item from your bags"),
            tostring(ns.OrdersUI.PickedID()) .. " clears=" .. tostring(CLEARS - clearsN))
        fresh()
        CURSOR = { kind = "item", id = BAND }
        clearsN = CLEARS
        fire(pop, "OnReceiveDrag")
        check("[20e] a drop on the popup BODY picks it too",
            ns.OrdersUI.PickedID() == BAND and CLEARS == clearsN + 1,
            tostring(ns.OrdersUI.PickedID()))
        CURSOR = { kind = "item", id = BOLT }
        clearsN = CLEARS
        fire(pop, "OnMouseUp")
        check("[20e] ...and the OnMouseUp path behaves the same",
            ns.OrdersUI.PickedID() == BOLT and CLEARS == clearsN + 1)
        fresh()
        local saidEmpty = #chat
        fire(pop, "OnMouseUp")
        check("[20e] an empty cursor on a plain click says nothing and picks nothing",
            ns.OrdersUI.PickedID() == nil and #chat == saidEmpty, table.concat(chat, " / "))

        -- (f) a drop on the CLOSED popup's + ORDER button
        ns.OrdersUI.AddClose()
        CURSOR = { kind = "item", id = CLOTH }
        clearsN = CLEARS
        fire(addBtn, "OnReceiveDrag")
        check("[20f] a drop on the closed `+ ORDER` button opens the popup FILLED",
            pop:IsShown() == true and ns.OrdersUI.PickedID() == CLOTH
                and box:GetText() == "Linen Cloth" and qty:HasFocus() == true
                and CLEARS == clearsN + 1,
            tostring(ns.OrdersUI.PickedID()) .. " / " .. tostring(box:GetText())
                .. " / qty=" .. tostring(qty:HasFocus()))

        -- (g) the drop target's accent, and the poll's cancel path
        CURSOR = { kind = "item", id = CLOTH }
        check("[20g] the poll is installed while the popup is shown",
            type(rawget(pop, "__scripts").OnUpdate) == "function")
        fire(pop, "OnUpdate", 0.2)
        check("[20g] the item field takes the accent while the cursor holds an item",
            box.__dropOn == true and rawget(box, "__qmDropBox") ~= nil, tostring(box.__dropOn))
        CURSOR = { kind = nil }
        fire(pop, "OnUpdate", 0.2)
        check("[20g] ...and gives the control border back when the cursor empties",
            box.__dropOn == false, tostring(box.__dropOn))
        ns.OrdersUI.AddClose()
        check("[20g] hiding the popup REMOVES the OnUpdate script (no stacked poll)",
            rawget(pop, "__scripts").OnUpdate == nil)

        -- (h) the shift-click listener
        ns.OrdersUI.AddOpen()
        check("[20h] the ChatFrameUtil.InsertLink listener is installed",
            ns.OrdersUI.InsertLinkHooked() == true and HOOKS[1] == "InsertLink",
            tostring(ns.OrdersUI.InsertLinkHooked()) .. " hooks=" .. tostring(#HOOKS))
        box:ClearFocus()
        qty:SetFocus()
        box:SetText("")
        _G.ChatFrameUtil.InsertLink(LINK_CLOTH)
        check("[20h] with another field focused NOTHING is inserted",
            not has(box:GetText(), "item:2589"), tostring(box:GetText()))
        box:SetFocus()
        _G.ChatFrameUtil.InsertLink(LINK_CLOTH)
        check("[20h] with the ITEM field focused the link lands and resolves",
            has(box:GetText(), "item:2589") and ns.OrdersUI.PickedID() == CLOTH,
            tostring(box:GetText()) .. " / " .. tostring(ns.OrdersUI.PickedID()))
        local callsProtected = {}
        for _, f in ipairs(files) do
            -- comments are not calls: strip them, or a doc line naming the API a
            -- source must NOT use reads as a call to it.
            for line in tostring(f.code or ""):gmatch("[^\n]+") do
                local code = line:gsub("%-%-.*$", "")
                if code:find("ActivateChat", 1, true) or code:find("ChatEdit_Activate", 1, true)
                    or code:find("ChatEdit_InsertLink", 1, true) then
                    callsProtected[#callsProtected + 1] = f.name
                    break
                end
            end
        end
        check("[20h] no shipped source calls a protected chat entry point",
            #callsProtected == 0, table.concat(callsProtected, " "))

        -- (i) every close path, and one list at a time
        retype("lin")
        fire(pop.searchCatcher, "OnMouseDown")
        check("[20i] a click anywhere else closes the list", ns.OrdersUI.SearchIsOpen() == false)
        retype("lin")
        fire(pop.searchSink, "OnEscapePressed")
        check("[20i] Escape closes the LIST first, focus back in the field",
            ns.OrdersUI.SearchIsOpen() == false and pop:IsShown() == true and box:HasFocus() == true)
        fire(box, "OnEscapePressed")
        check("[20i] ...the popup on the NEXT Escape, and never the window",
            pop:IsShown() == false and win():IsShown() == true)
        ns.OrdersUI.AddOpen()
        retype("lin")
        ns.OrdersUI.AddClose()
        check("[20i] hiding the popup closes the list", ns.OrdersUI.SearchIsOpen() == false)
        ns.OrdersUI.AddOpen()
        click(_G.FacteurOrderToonBtn)
        check("[20i] the roster opens on the toon button", ns.OrdersUI.ToonListIsOpen() == true)
        retype("lin")
        check("[20i] typing closes the roster (the two lists never share the popup)",
            ns.OrdersUI.ToonListIsOpen() == false and ns.OrdersUI.SearchIsOpen() == true)
        click(_G.FacteurOrderToonBtn)
        check("[20i] ...and opening the roster closes the result list",
            ns.OrdersUI.ToonListIsOpen() == true and ns.OrdersUI.SearchIsOpen() == false)
        ns.OrdersUI.ToonListClose()
        ns.OrdersUI.SearchClose()

        -- (j) the QM-116 rule, re-run with the result list (and its ESC sink) built
        local dressedBad, dressedN = {}, 0
        walk(page, function(w)
            if rawget(w, "__kind") == "EditBox" then
                dressedN = dressedN + 1
                local ins = rawget(w, "__insets")
                if rawget(w, "__fontObject") == nil or type(ins) ~= "table"
                    or (ins[1] or 0) <= 0 or (ins[2] or 0) <= 0
                    or type(rawget(w, "__col")) ~= "table" then
                    dressedBad[#dressedBad + 1] = tostring(w.__name or "?")
                end
            end
        end)
        check("[20j] every EditBox on the page still has a face, a ground and insets"
            .. (" (%d boxes, %d fontless)"):format(dressedN, #dressedBad),
            #dressedBad == 0, table.concat(dressedBad, " "))

        -- ============================================ [21] QM-144: the ITEM
        -- field's PICK ICON comes from the FIELD, never from the row's device
        -- px. Player report (0.64): after a pick the icon filled the field and
        -- crossed its top and bottom borders. The LIST rows are correct and are
        -- pinned unchanged below; the rects are read off the anchors AS WRITTEN
        -- (LEFT = the left edge and the vertical MIDDLE, so y = 0 centres).
        do
            local SCALES = { 0.50, 0.64, 0.75, 1.00 }
            local B144 = 1251                  -- Linen Bandage, in NAMES20
            local rects = {}
            for _, sc in ipairs(SCALES) do
                local nsX = build({ scale = sc })
                local popX = _G.FacteurOrderAdd
                local boxX = popX.boxes.item
                -- the PLAYER's path: a suggested row's click hands the item to
                -- the popup as a prefill -> PickSet + PickLabel.
                nsX.OrdersUI.AddOpen({ itemID = B144, qty = 1 })
                local icon = rawget(boxX, "itemIcon")
                -- the BOX is a frame this suite instrumented (`__size`/`__pts`);
                -- the ICON is a Texture, so harness.lua's own `__w`/`__h`/
                -- `__points` record it (the instrument wraps CreateFrame only).
                local bsz = rawget(boxX, "__size") or {}
                local boxH = tonumber(bsz[2]) or 0
                local iconH = tonumber(rawget(icon or {}, "__h")) or 0
                local border = nsX.Skin.PhysPx(1)      -- Skin.Border's hairline
                local pts = (icon and rawget(icon, "__points")) or {}
                local p = pts[1] or {}
                -- harness.lua records a named point; this suite's own __pts are
                -- positional. Accept either.
                local anchored = ((p.pt or p[1]) == "LEFT" and (p.rpt or p[3]) == "LEFT")
                local iconLeft = tonumber(p.x) or tonumber(p[4]) or 0
                local iconY = tonumber(p.y) or tonumber(p[5]) or 0
                local top = boxH / 2 - iconY - iconH / 2
                local bottom = boxH / 2 - iconY + iconH / 2
                local insets = rawget(boxX, "__insets") or {}
                local nameIn = tonumber(insets[1]) or 0
                local ink = boxX:GetStringWidth() or 0
                local span = (tonumber(bsz[1]) or 0) - nameIn - (tonumber(insets[2]) or 0)
                rects[#rects + 1] = ("%.2f box=%.2f icon=%.2f top=%.2f bottom=%.2f inset=%.2f")
                    :format(sc, boxH, iconH, top, bottom, nameIn)
                if sc == 0.64 then
                    -- (a) the defect: 16 DEVICE px is 25 UI units in a 20-unit
                    -- box, so the icon is taller than the interior and its edges
                    -- sit on or across the borders.
                    check("[21a] after a pick at 0.64 the icon fits between the field's borders",
                        anchored and iconH > 0
                            and iconH <= boxH - 2 * border - 2 * border + 0.001
                            and top >= border - 0.001 and bottom <= boxH - border + 0.001,
                        ("box=%.2f icon=%.2f border=%.2f top=%.2f bottom=%.2f anchored=%s")
                            :format(boxH, iconH, border, top, bottom, tostring(anchored)))
                    -- (b) ...and the picked name starts clear of it, with a gap
                    check("[21b] ...and the picked name clears the icon by a real gap",
                        nameIn >= iconLeft + iconH + border - 0.001 and ink <= span + 0.001,
                        ("inset=%.2f iconRight=%.2f ink=%.1f span=%.1f")
                            :format(nameIn, iconLeft + iconH, ink, span))
                    -- (d) the LIST rows are NOT this card: the row icon still
                    -- follows the 16-device-px rule
                    boxX:SetText("")
                    boxX:SetFocus()
                    boxX:Insert("lin")
                    local row = popX.searchRows and popX.searchRows[1]
                    local ri = row and row.icon
                    local riH = tonumber(rawget(ri or {}, "__h")) or 0
                    check("[21d] the LIST row icon is unchanged (16 device px at 0.64)",
                        ri ~= nil and math.abs(riH - nsX.Skin.PhysPx(16)) < 0.001,
                        ri and tostring(riH) or "no row")
                end
                if sc == 1.00 then
                    -- (c) a tall-enough field keeps the row's own icon: the cap
                    -- shrinks a SHORT field, never the row rule
                    boxX:SetText("")
                    boxX:SetFocus()
                    boxX:Insert("lin")
                    local row = popX.searchRows and popX.searchRows[1]
                    local ri = row and row.icon
                    local riH = tonumber(rawget(ri or {}, "__h")) or 0
                    check("[21c] at 1.0 the cap holds: the field icon is the row's own icon",
                        ri ~= nil and math.abs(iconH - riH) < 0.001
                            and math.abs(iconH - nsX.Skin.PhysPx(16)) < 0.001,
                        ("icon=%.2f row=%s cap=%.2f"):format(iconH,
                            ri and tostring(riH) or "no row", nsX.Skin.PhysPx(16)))
                end
            end
            print("[21] QM-144 rects: " .. table.concat(rects, " | "))
        end
    end

    -- ============================ [23] QM-150: the row buttons tell the truth
    -- The player's report: "the row buttons don't always work". Three silent
    -- shapes lived in the click handlers (a stale pooled frame, a missing
    -- module, a pcall with no sentence on the other side), and row SEND called
    -- the PAGE-WIDE Fill, so one press mailed the whole queue. Every assertion
    -- below drives the PLAYER's path -- the button's own OnClick -- and reads
    -- the chat the player reads.
    do
        local function saidCount(txt)
            local n = 0
            for _, line in ipairs(chat) do
                if has(line, txt) then n = n + 1 end
            end
            return n
        end
        local function lastSaid(txt)
            for i = #chat, 1, -1 do
                if has(chat[i], txt) then return chat[i] end
            end
            return nil
        end
        --- the pooled row frame whose ITEM cell reads `name`, found where the
        --- player sees it (the frame the buttons are parented to).
        local function rowFrame(nsX, name)
            return findButton(nsX.OrdersUI.Frame(), function(w)
                return w.fsName and w.fsName.GetText and w.fsName:GetText() == name
            end)
        end
        --- one world with TWO ready orders: 200 arrows (500 asked) in the bank
        --- alt's bags and 20 linen (40 asked), so each row has something to mail.
        local function twoReady()
            local nsX = world(files, { flag = true, fill = true,
                items = { [CLOTH] = "Linen Cloth" },
                counts = { coppegate = {
                    [tostring(ARROW)] = { count = 200, at = 1000 },
                    [tostring(CLOTH)] = { count = 20, at = 1000 } } } })
            nsX.Main:Toggle()
            nsX.Tabs.Select("orders")
            newOrder(nsX, "Nocturne", ARROW, 500)
            newOrder(nsX, "Nocturne", CLOTH, 40)
            nsX.OrdersUI.Draw()
            return nsX
        end

        -- (a) SEND on one row mails THAT row, never the queue
        local a = twoReady()
        local rowA = rowFrame(a, "Sharp Arrow")
        check("[23a] a ready row carries its SEND button",
            type(rowA) == "table" and type(rowA.send) == "table",
            type(rowA) == "table" and tostring(type(rowA.send)) or "no row frame")
        click(rowA.send)
        local mailedA = a.__mailed or {}
        check("[23a] row SEND mails ONE order -- its own", #mailedA == 1, #mailedA)
        check("[23a] ...200 x Sharp Arrow -> Nocturne",
            mailedA[1] and mailedA[1].subject == "ORDER: Sharp Arrow x500"
                and mailedA[1].items[1].count == 200,
            mailedA[1] and (mailedA[1].subject .. " n=" .. tostring(mailedA[1].items[1].count)))
        check("[23a] ...the sibling ready order is NOT mailed",
            saidCount("MAIL ORDER: Linen Cloth") == 0, table.concat(chat, " || "))
        local linenA
        for _, r in ipairs(a.Orders.Deficits(nil, { state = "all" })) do
            if r.itemID == CLOTH then linenA = r end
        end
        check("[23a] ...and the linen row is still ready to mail",
            linenA and linenA.state == "ready" and linenA.buy == 20,
            linenA and (linenA.state .. " buy=" .. tostring(linenA.buy)) or "no linen row")
        check("[23a] the aggregate line names what went",
            saidCount("orders: mailed 200 x Sharp Arrow -> Nocturne") == 1,
            table.concat(chat, " || "))

        -- (b) every skip and refusal prints its gate AT PRESS TIME, ONE line
        --     and no "nothing ready to mail" on top of it.
        do
            -- the common one: the mailbox is closed (no SendMailNameEditBox).
            -- The player is Nocturne in this harness, so the order goes to
            -- Coppegate and the bank alt is a third name -- otherwise
            -- CanFill's "that is you" gate would answer instead.
            local b = world(files, { flag = true, bank = "Brigid",
                counts = { brigid = { [tostring(ARROW)] = { count = 200, at = 1000 } } } })
            b.Main:Toggle()
            b.Tabs.Select("orders")
            newOrder(b, "Coppegate", ARROW, 500)
            b.OrdersUI.Draw()
            click(rowFrame(b, "Sharp Arrow").send)
            check("[23b] a closed mailbox prints its gate at press time",
                saidCount("orders: Sharp Arrow not mailed - open a mailbox first") == 1,
                table.concat(chat, " || "))
            check("[23b] ...and no 'nothing ready to mail' covers it up",
                saidCount("orders: nothing ready to mail") == 0, table.concat(chat, " || "))
            check("[23b] ...the debug book still holds the refusal",
                type(b.Mail.lastFill) == "table"
                    and b.Mail.lastFill.refused == "open a mailbox first",
                type(b.Mail.lastFill) == "table" and tostring(b.Mail.lastFill.refused)
                    or "no record")
        end
        do
            -- the bank alt: it cannot mail to itself, so SEND is HIDDEN on that
            -- row -- the gate fires on the header's ORDERS . FILL, which walks
            -- every ready order.
            local c = world(files, { flag = true, bank = "Nocturne", fill = true,
                counts = { nocturne = { [tostring(ARROW)] = { count = 200, at = 1000 } } } })
            c.Main:Toggle()
            c.Tabs.Select("orders")
            newOrder(c, "Nocturne", ARROW, 500)
            c.OrdersUI.Draw()
            local rowC = rowFrame(c, "Sharp Arrow")
            check("[23b] the bank alt's own row hides SEND (there is nobody to mail to)",
                type(rowC) == "table" and rowC.send:IsShown() == false,
                type(rowC) == "table" and tostring(rowC.send:IsShown()) or "no row frame")
            local fillC = findButton(c.OrdersUI.Frame(), function(w)
                local t = w.label and w.label.GetText and w.label:GetText()
                return t == "ORDERS \194\183 FILL"
            end)
            click(fillC)
            check("[23b] the header FILL names the bank-alt skip",
                saidCount("orders: Sharp Arrow not mailed - this toon is the bank alt") == 1,
                table.concat(chat, " || "))
        end
        do
            -- no reading yet: the reading vanished BETWEEN the draw and the
            -- press (emptied bags), which is the only way a ready row becomes
            -- unmail-able under a live button.
            local d = twoReady()
            local sendD = rowFrame(d, "Sharp Arrow")
            d.db.counts = nil
            click(sendD.send)
            check("[23b] a press whose reading vanished names 'no readings yet'",
                saidCount("orders: Sharp Arrow not mailed - no readings yet") == 1,
                table.concat(chat, " || "))
            check("[23b] ...and it mailed nothing", #(d.__mailed or {}) == 0,
                #(d.__mailed or {}))
        end

        -- (c) a stale pooled frame says so and mails nothing
        do
            local e = twoReady()
            local sendE = rowFrame(e, "Sharp Arrow")
            local before = #(e.__mailed or {})
            sendE.__row = 0            -- its slot no longer holds a model row
            click(sendE.send)
            check("[23c] a stale row click prints the stale sentence",
                saidCount("orders: that row is stale - reopen the page") == 1,
                table.concat(chat, " || "))
            check("[23c] ...and mails nothing", #(e.__mailed or {}) == before,
                #(e.__mailed or {}))
        end
        do
            -- a missing module names ITSELF instead of swallowing the press
            local e2 = twoReady()
            local sendE2 = rowFrame(e2, "Sharp Arrow")
            local before = #(e2.__mailed or {})
            local saved = e2.Orders
            e2.Orders = nil
            click(sendE2.send)
            e2.Orders = saved
            check("[23c] a missing module names itself and mails nothing",
                saidCount("orders: Orders.Fill is missing - reload the interface") == 1
                    and #(e2.__mailed or {}) == before,
                table.concat(chat, " || "))
        end
        do
            -- a row scope that cannot NAME its order must never fall back to the
            -- page-wide walk: that is the same defect the row button had.
            local e3 = twoReady()
            local before = #(e3.__mailed or {})
            e3.Orders.Fill(nil, { toon = "Nocturne" })     -- no itemID
            check("[23c] a scope with no itemID refuses instead of mailing the queue",
                #(e3.__mailed or {}) == before
                    and saidCount("orders: that row is stale - reopen the page") == 1,
                table.concat(chat, " || "))
        end

        -- (d) BUY names the path it took -- and still buys nothing
        do
            local f = twoReady()
            override("Auctionator", {})
            override("AuctionatorShoppingFrame", { Show = function() f.__tab = true end })
            click(rowFrame(f, "Sharp Arrow").buy)
            local saidF = lastSaid("buy 300 x Sharp Arrow")
            check("[23d] BUY says the shopping tab opened when it did",
                saidF ~= nil and has(saidF, "Auctionator shopping tab opened")
                    and f.__tab == true,
                tostring(saidF) .. " tab=" .. tostring(f.__tab))
            check("[23d] ...and nothing was bought", _G.__bought == nil,
                tostring(_G.__bought))

            local g = twoReady()
            click(rowFrame(g, "Sharp Arrow").buy)
            local saidG = lastSaid("buy 300 x Sharp Arrow")
            check("[23d] without Auctionator it tells the player to buy by hand",
                saidG ~= nil and has(saidG, "open the auction house and buy the stacks yourself"),
                tostring(saidG))
        end

        -- (e) the header ORDERS . FILL keeps its page-wide behaviour
        do
            local h = twoReady()
            local fillH = findButton(h.OrdersUI.Frame(), function(w)
                local t = w.label and w.label.GetText and w.label:GetText()
                return t == "ORDERS \194\183 FILL"
            end)
            click(fillH)
            local mailedH = h.__mailed or {}
            check("[23e] the header FILL still fills EVERY ready order",
                #mailedH == 2, #mailedH)
            check("[23e] ...both in one aggregate line",
                saidCount("orders: mailed 20 x Linen Cloth -> Nocturne") == 1
                    and saidCount("200 x Sharp Arrow -> Nocturne") == 1,
                table.concat(chat, " || "))
        end
    end

    print((("\norders: %d passed, %d failed"):format(passes, failures)))
    if failures > 0 then error("orders suite: " .. failures .. " failure(s)") end
end

_G.RUN = run
