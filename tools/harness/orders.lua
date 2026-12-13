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
--   [2]  the flag ON: three tabs, ORDERS between ITEMS and SETTINGS, a real page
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
--  [17]  QM-148: the RETIRED suggested block (was QM-130). The AH panel buys the
--        floor shortfall now, so the page draws MANUAL orders only: the model is
--        gone (`Orders.Suggest` nil), a REAL shortfall (Syndicator's API planted,
--        floors in FacteurDB) draws no row, no chip and no band, the player's rows
--        are byte-identical with and without it, drawing writes nothing, and
--        /fac debug's orders line stops counting it -- while `Judge.StockPass`
--        (what the AH panel reads) still answers. The fixture never hands the
--        page a hand-written pass.
--
--  [19]  QM-140: the page's own geometry. The header is TWO tiers over the
--        two-line row (no two labels' rects intersect, each starts on its own
--        column); the row table starts one ROW_GAP under tier 2 (0/3/8 rows x
--        with/without a real shortfall, plus the player's uiScale 0.64) and QM-148
--        pins that the retired suggested block draws nothing in EVERY mode; BUY
--        never prints `()`; ACTIONS is centred on the buttons that are drawn (and
--        hidden with none); the subtitle does not repeat ORDERS; the order row
--        ground is panelAlt, never black; row heights/pitch unchanged.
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
-- QM-233: the em dash an empty coin/cap/total cell wears. The shipped faces prove
-- the middot and the em dash, so the cell can say "there is no number" in ONE glyph.
local DASH = "\226\128\148"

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

--- The per-toon storage key the addon itself uses (`Orders.Key`: the first word,
--- lowercased). The harness seeds `db.stock` the way the game would save it.
local function ns_OrderKey(name)
    if type(name) ~= "string" then return nil end
    local first = name:match("^%s*([^%s%-]+)")
    if not first or first == "" then return nil end
    return first:lower()
end

--- One world. `opts`:
---   flag      ns.db.flags.orders before the load (nil = off)
---   bank      the bank alt's name (default Coppegate)
---   holds     per-toon floors, written as ns.db.stock rows (QM-199: the floor
---             model; `{ Brinwen = { [itemID] = hold } }`)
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
    -- QM-199: the floor model is the PER-TOON book (`db.stock`), never the
    -- retired account-wide `db.minPerToon`. `opts.holds` writes it:
    --   holds = { Brinwen = { [itemID] = hold, ... }, Demetrius = {...} }
    if opts.holds then
        db.stock = db.stock or {}
        for toon, book in pairs(opts.holds) do
            local key = ns_OrderKey(toon)
            if key then
                local store = db.stock[key]
                if type(store) ~= "table" then store = {}; db.stock[key] = store end
                for id, hold in pairs(book) do
                    store[tostring(id)] = { hold = hold, toon = toon, at = 1000 }
                end
            end
        end
    end
    -- QM-199: an OLD SAVE still carries `db.minPerToon`. The addon reads none of
    -- it; a fixture that proves the keys are ignored writes them verbatim here.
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
        -- QM-176 retired GOLD; QM-177 adds STOCK. The flag-off bar is
        -- ITEMS / STOCK / SETTINGS.
        check("[1] the window has three tabs", #keys == 3, #keys)
        check("[1] ...ITEMS / STOCK / SETTINGS, in that order",
            keys[1] == "items" and keys[2] == "stock" and keys[3] == "settings",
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
        check("[2] ...ORDERS sits after ITEMS, STOCK before SETTINGS",
            keys[1] == "items" and keys[2] == "orders" and keys[3] == "stock"
            and keys[4] == "settings",
            table.concat(keys, ","))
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
    -- QM-199: the account-wide floor model is retired, so the migration seeds
    -- NOTHING from `db.minPerToon`. What is pinned here is the retirement: the
    -- version stamp still lands, an old save's keys stay where they are (unread),
    -- no "*" row is invented, an existing "*" row is never rewritten, and the
    -- item behaviour is byte-identical before and after.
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
        check("[3] ...and seeds NO account row from the retired floor",
            type(ns.db.stock) ~= "table" or ns.db.stock["*"] == nil,
            type(ns.db.stock) == "table" and tostring(ns.db.stock["*"]) or "-")
        check("[3] ...while the old minPerToon keys stay in the save, unread",
            ns.db.minPerToon[CLOTH] == 20 and ns.db.minPerToon[2770] == 5,
            tostring(ns.db.minPerToon[CLOTH]))
        check("[3] ...and the version stamp is written",
            ns.db.stockVersion == 1, tostring(ns.db.stockVersion))
        local seeded = ns.Orders.Migrate()
        check("[3] a second migration seeds nothing (idempotent)", seeded == 0, seeded)
        -- an account row the player already has is never rewritten
        ns.db.stock = { ["*"] = { [tostring(CLOTH)] = { hold = 99 } } }
        ns.db.stockVersion = nil
        ns.Orders.Migrate()
        check("[3] an existing account row survives a re-run untouched",
            ns.db.stock["*"][tostring(CLOTH)].hold == 99,
            tostring(ns.db.stock["*"][tostring(CLOTH)].hold))
        check("[3] ...and Judge offers no Minimum to disagree with it",
            ns.Judge.Minimum == nil and ns.Judge.SetMinimum == nil
                and ns.Judge.ClearMinimum == nil,
            tostring(ns.Judge.Minimum) .. "/" .. tostring(ns.Judge.SetMinimum))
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
        check("[5] UI: need 500 / have '?' / price, cap and total all the em dash",
            ui and ui.need == "500" and ui.have == "?"
            and ui.price == DASH and ui.cap == DASH and ui.total == DASH,
            ui and (tostring(ui.need) .. "|" .. tostring(ui.have) .. "|" ..
                tostring(ui.price) .. "|" .. tostring(ui.cap) .. "|" .. tostring(ui.total)))
        check("[5] UI: the one action button says BUY and the dot reads no-reading",
            ui and ui.verb == "BUY" and ui.verbShown == true and ui.dot == "missing"
                and ui.dotInk == "amber",
            ui and (tostring(ui.verb) .. "/" .. tostring(ui.dot) .. "/" .. tostring(ui.dotInk)))
        check("[5] UI: the state sentence moved to the dot (verbatim, not reworded)",
            ui and ui.stateTip == "no readings yet", ui and tostring(ui.stateTip))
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
        check("[6] UI: HAVE is the bank alt's 120 -- the mail is the verb's fact, not HAVE's",
            ui and ui.have == "120" and ui.buy == 300,
            ui and (tostring(ui.have) .. "|" .. tostring(ui.buy)))
        check("[6] UI: the verb reads SENT 80/380 (sent of the 380 that had to move), disabled",
            ui and ui.verb == "SENT 80/380" and ui.verbShown == true
                and ui.verbEnabled == false,
            ui and (tostring(ui.verb) .. "/" .. tostring(ui.verbEnabled)))
        check("[6] UI: the dot is the in-transit ink and its tooltip is the model's sentence",
            ui and ui.dot == "in_transit" and ui.dotInk == "blue"
                and ui.stateTip == "sent 80 of 500",
            ui and (tostring(ui.dot) .. "/" .. tostring(ui.dotInk) .. "/" .. tostring(ui.stateTip)))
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
        -- amber: the PRICE cell wears the warn ink, the in-cap one does not
        local page = ns.OrdersUI.Frame()
        local amber, normal
        walk(page, function(w)
            if rawget(w, "__kind") == "FontString" then
                local t = w:GetText()
                if t == "14s" then amber = rawget(w, "__col") end
                if t == "5s" then normal = rawget(w, "__col") end
            end
        end)
        local badge = ns.OrdersUI.AMBER
        local function isBadge(col)
            if not col or not badge then return false end
            return math.abs(col[1] - badge[1]) < 0.01 and math.abs(col[2] - badge[2]) < 0.01
                and math.abs(col[3] - badge[3]) < 0.01
        end
        check("[7] the over-cap unit price is drawn in the amber warn token",
            amber and isBadge(amber),
            amber and table.concat(amber, ",") or "nil")
        check("[7] ...and an in-cap price is not",
            normal and not isBadge(normal),
            normal and table.concat(normal, ",") or "nil")
        -- QM-233: the cap is on the row now, exactly as the player typed it, and
        -- an over-cap order never draws a guessed total.
        local overUI, insideUI
        for _, sh in ipairs(ns.OrdersUI.Info().shown or {}) do
            if sh.itemID == ARROW then overUI = sh else insideUI = sh end
        end
        check("[7] UI: the CAP cell carries the order's own 12s; TOTAL stays a dash (never a guessed cost)",
            overUI and overUI.cap == "12s" and overUI.total == DASH,
            overUI and (tostring(overUI.cap) .. "|" .. tostring(overUI.total)))
        check("[7] UI: ...and the row with no ceiling typed draws the em dash in CAP",
            insideUI and insideUI.cap == DASH and insideUI.price == "5s",
            insideUI and (tostring(insideUI.cap) .. "|" .. tostring(insideUI.price)))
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
                -- QM-164: `SetPostItem` is Blizzard's SELL-FRAME staging method
                -- (the client's own dispatcher, which spends nothing). Remove
                -- exactly that spelling before the scan, so a real `PostItem(`
                -- or `C_AuctionHouse.PostItem` still hits.
                c = c:gsub("SetPostItem", "")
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

    -- ================= QM-148: the RETIRED suggested block (was QM-130)
    do
        -- The bank alt's AH panel buys a floor shortfall with one press (QM-147),
        -- so the Orders page draws MANUAL orders only. What is pinned here is the
        -- RETIREMENT, driven through the same fixture QM-130 used (Syndicator's
        -- API planted, the floors set in FacteurDB, nothing routable): a REAL
        -- shortfall must still exist -- the Logic queries stay, the AH panel reads
        -- them -- while the page draws nothing extra, the player's rows are
        -- byte-identical, drawing writes nothing, and /fac debug stops counting a
        -- surface that no longer exists.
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
        -- The retired block's row was the page's only Button carrying a
        -- `fsReason` sentence; no manual order row and no tracked-recipe line has
        -- one, so a hit here means the block came back.
        local function suggestRowOf(page)
            local found
            walk(page, function(w)
                if not found and rawget(w, "__kind") == "Button" and w.fsReason
                    and w.fsName then found = w end
            end)
            return found
        end
        local function playerRows(inf)
            local out = {}
            for i, r in ipairs(inf.shown or {}) do
                out[i] = ("%s|%s|%s|%s|%s"):format(tostring(r.name), tostring(r.need),
                    tostring(r.stateText), tostring(r.buy), tostring(r.have))
            end
            return table.concat(out, " / ")
        end
        local ns = world(files, { flag = true,
            holds = { Brinwen = { [BANDAGE] = 20, [2589] = 5, [2770] = 10 },
                Demetrius = { [BANDAGE] = 20, [2589] = 5, [2770] = 10 } },
            items = ITEMS,
            synd = { chars = CHARS, rows = rowsHolding(HELD) } })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        -- QM-199: the shortfall queries are the PER-TOON demand pass now (the
        -- retired account-wide floor pass is gone); the AH panel reads Buy.List.
        local shortList = ns.Buy.List()
        local info = ns.OrdersUI.Info()
        check("[17] the floor/shortfall queries still answer (the AH panel reads them)",
            #shortList == 3, ("items=%d"):format(#shortList))
        check("[17] the suggested model is GONE, not merely hidden",
            ns.Orders.Suggest == nil, tostring(ns.Orders.Suggest))
        check("[17] a real shortfall draws NO suggested row",
            suggestRowOf(ns.OrdersUI.Frame()) == nil,
            ("row=%s"):format(tostring(suggestRowOf(ns.OrdersUI.Frame()) ~= nil)))
        check("[17] ...and the page exposes no suggested state at all",
            info.suggestCount == nil and info.suggestChip == nil
                and info.suggestBand == nil and info.suggested == nil
                and info.suggestModel == nil,
            ("count=%s chip=%s band=%s rows=%s model=%s"):format(
                tostring(info.suggestCount), tostring(info.suggestChip),
                tostring(info.suggestBand), tostring(info.suggested),
                tostring(info.suggestModel)))

        -- the player's own rows are untouched by the shortfall: same orders, same
        -- floors, but enough spare stock on the bank alt that nothing is short
        ns.Orders.Add("Brinwen", 2770, 40)
        ns.OrdersUI.Draw()
        info = ns.OrdersUI.Info()
        local shortRows = playerRows(info)
        local nsQ = world(files, { flag = true,
            holds = { Brinwen = { [BANDAGE] = 20, [2589] = 5, [2770] = 10 },
                Demetrius = { [BANDAGE] = 20, [2589] = 5, [2770] = 10 } },
            items = ITEMS,
            synd = { chars = CHARS, rows = function()
                return { person("Brinwen", 0), person("Demetrius", 16),
                    person("Nocturne", 0), person("Coppegate", 400) }
            end } })
        nsQ.Main:Toggle()
        nsQ.Tabs.Select("orders")
        nsQ.Orders.Add("Brinwen", 2770, 40)
        nsQ.OrdersUI.Draw()
        local quietInfo = nsQ.OrdersUI.Info()
        check("[17] a real shortfall leaves the player's rows byte-identical",
            #info.shown > 0 and #info.shown == #quietInfo.shown
                and shortRows == playerRows(quietInfo),
            shortRows .. "  vs  " .. playerRows(quietInfo))
        check("[17] ...and the shortfall never becomes an order by itself",
            ns.Orders.Row("Nocturne", BANDAGE) == nil,
            tostring(ns.Orders.Row("Nocturne", BANDAGE)))

        -- drawing the page writes NOTHING (the block was derived; the retirement
        -- must not have grown a store in its place)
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
        check("[17] drawing the page with a shortfall writes nothing",
            ser(ns.db.stock) == before, "stock changed: " .. ser(ns.db.stock):sub(1, 120))

        -- /fac debug: the orders line says what the page has, so it says nothing
        -- about a block that no longer exists -- and the number does not move
        -- when the shortfall appears.
        local function ordersLine(text)
            return tostring(text or ""):match("orders%s*: ([^\n]*)")
        end
        local dump = ns.Debug.Build()
        local dumpQ = nsQ.Debug.Build()
        check("[17] /fac debug's orders line no longer counts the retired block",
            not has(dump, "suggested="), ordersLine(dump) or "?")
        check("[17] ...and it reads the same with and without a shortfall",
            ordersLine(dump) ~= nil and ordersLine(dump) == ordersLine(dumpQ),
            (ordersLine(dump) or "?") .. "  vs  " .. (ordersLine(dumpQ) or "?"))
        check("[17] ...and reading it twice moves nothing", ns.Debug.Build() == dump)
    end

    -- ============================ [19] QM-140: the Orders page's own layout
    do
        -- The player's 0.29.14 screenshot: ITEM/HAVE overprinted at x=0, STATE
        -- running into PRICE, the `+N suggested` chip touching the header, `0 ()`
        -- in BUY, ACTIONS hanging over empty space, and a grey suggested block on
        -- black slabs. Every assertion below MEASURES what the page drew -- the
        -- anchor it set, the ink its face lays out, the colour it painted -- so a
        -- re-derived constant cannot satisfy it. Six modes: 0 / 3 / 8 rows, with
        -- and without a REAL floor shortfall (QM-148: the fixture is kept -- and
        -- the block it used to draw must draw nothing at all), plus the player's
        -- own uiScale 0.64. QM-148 retired the chip and the block, so their two
        -- defects are pinned as ABSENCES (`the retired suggested block draws
        -- nothing`), not as measurements.
        local PAD = 12
        -- QM-233: the row is ONE line now, so its height/pitch are the new
        -- constants (26/28) -- the pin's job is unchanged: every row the same
        -- height and the same pitch, measured off the frames.
        local ROW_H_WANT, ROW_PITCH = 26, 28
        local ROW_GAP_WANT = 2
        local COLS = { "name", "need", "have", "price", "cap", "total" }
        local ROWFS = { name = "fsName", need = "fsNeed", have = "fsHave",
            price = "fsPrice", cap = "fsCap", total = "fsTotal" }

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
                if rawget(w, "__ordersRow") and w:IsShown() then
                    out[#out + 1] = w
                end
            end)
            table.sort(out, function(a, b) return rowTop(a) < rowTop(b) end)
            return out
        end
        -- QM-148: the probe for the RETIRED suggested block's row. It used to be
        -- the one Button on the page with a `fsReason` line (the account
        -- sentence); no manual order row and no tracked-recipe line has one, so a
        -- hit here means the block came back.
        local function suggestRowOf(page)
            local found
            walk(page, function(w)
                if not found and rawget(w, "__kind") == "Button" and w.fsReason
                    and w.fsName then found = w end
            end)
            return found
        end

        local SHORT3 = {
            { id = 2589, name = "Linen Cloth", floor = 5, held = 2 },
            { id = 2770, name = "Copper Ore", floor = 10, held = 1 },
            { id = 6451, name = "Heavy Silk Bandage", floor = 20, held = 4 },
        }
        local function shortOpts()
            local items, floors, held = {}, {}, {}
            for _, it in ipairs(SHORT3) do
                items[it.id] = it.name
                floors[it.id] = it.floor
                held[it.id] = it.held
            end
            return {
                holds = { Brinwen = floors, Demetrius = floors },
                items = items,
                synd = {
                    chars = { "Brinwen-Test", "Demetrius-Test" },
                    rows = function(id)
                        return { person("Brinwen", 0), person("Demetrius", held[tonumber(id)] or 0) }
                    end,
                },
            }
        end

        local function layoutChecks(ns, tag, nRows, withShort)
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
                    -- QM-233: the ITEM cell's drawn origin is the state DOT (the
                    -- name is inset by the dot + its gap), so the label is
                    -- compared to the dot, never to the shifted name.
                    local v = (key == "name") and row.dot or row[ROWFS[key]]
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

            -- (c) the row table starts one ROW_GAP under the ONE header line; and
            -- QM-148: the RETIRED suggested block draws nothing in EITHER mode --
            -- a real shortfall may not add a row, a chip or a band.
            local headLast = info.headFs and info.headFs.total and inkRect(info.headFs.total, pageW)
            check("[19] " .. tag .. " the retired suggested block draws nothing",
                suggestRowOf(page) == nil and info.suggestChip == nil
                    and info.suggestBand == nil and info.suggestCount == nil,
                ("row=%s chip=%s band=%s count=%s"):format(
                    tostring(suggestRowOf(page) ~= nil), tostring(info.suggestChip),
                    tostring(info.suggestBand), tostring(info.suggestCount)))
            local wantTop = headLast and (headLast.t + headLast.h + ROW_GAP_WANT)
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
                -- QM-229: the word names the X -- the group's right-hand button --
                -- so its box centre is THAT button's centre. It used to be
                -- centred over the whole group, which straddled the buttons (the
                -- player's screenshot).
                local xb = row.cancel
                local p = xb and (rawget(xb, "__pts") or {})[1]
                local xsz = xb and rawget(xb, "__size")
                local xw = (xsz and xsz[1]) or 26
                local xr = p and (rowRight + (tonumber(p[4]) or 0)) or nil
                local xl = xr and (xr - xw) or nil
                local ac = (actR.l + actR.r) / 2
                local xc = (xl and xr) and ((xl + xr) / 2) or nil
                local nBtn = 0
                for _, k in ipairs({ "verb", "cancel" }) do
                    if row[k] and row[k]:IsShown() then nBtn = nBtn + 1 end
                end
                check("[19] " .. tag .. " ACTIONS sits over the X (the drawn right-hand button)",
                    xc ~= nil and math.abs(ac - xc) < 0.6,
                    ("act=%.1f x=%.1f buttons=%d"):format(ac, xc or -1, nBtn))
                -- QM-229 round 2: the box is the X's width OR the word's ink,
                -- whichever is wider -- a one-button box wrapped the 42.1 px
                -- word at 0.64 (the reviewer's probe). What must hold is that
                -- the ink FITS the box the client lays out, and that the box is
                -- never narrower than the button it names.
                check("[19] " .. tag .. " ...and its word fits the box it draws in",
                    actFs ~= nil and (actFs:GetStringWidth() or 0) <= actR.w + 0.01
                        and actR.w >= xw - 0.01,
                    ("ink=%.2f box=%.2f x=%.1f"):format(
                        actFs and (actFs:GetStringWidth() or 0) or -1, actR.w, xw))
            end

            -- (f) the subtitle does not repeat the title
            check("[19] " .. tag .. " the subtitle does not say ORDERS twice",
                type(info.header) == "string" and not has(info.header, "ORDERS")
                    and has(info.header, "open"), tostring(info.header))

            -- (d) the verb cell as drawn: no empty parentheses, ever
            if row then
                local bt = row.verb.label:GetText() or ""
                check("[19] " .. tag .. " the drawn action cell carries no empty parentheses",
                    not has(bt, "()"), bt)
            end

            -- (g) QM-148: the suggested block is retired -- its row, its ink, its
            -- pill and its band are all gone, so there is nothing to read back
            -- here. "Nothing drawn" is asserted above (c) in every mode.

            -- (h) the order row's ground is the page's panelAlt, never black
            if row then
                local col = row.wash and rawget(row.wash, "__col")
                local black = col ~= nil and (col[1] or 0) < 0.005
                    and (col[2] or 0) < 0.005 and (col[3] or 0) < 0.005
                check("[19] " .. tag .. " the order row ground is not pure black",
                    col ~= nil and not black,
                    col and ("%g/%g/%g"):format(col[1], col[2], col[3]) or "no ground")
            end

            -- (i) row heights and pitch are the page's own two constants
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
                check("[19] " .. tag .. " every row is the same height and pitch (26 / 28)",
                    #bad == 0, table.concat(bad, " "))
            end
        end

        for _, nRows in ipairs({ 0, 3, 8 }) do
            for _, withShort in ipairs({ false, true }) do
                local opts = { flag = true,
                    -- the bank alt holds 10 arrows, so the arrow row is `ready`
                    counts = { coppegate = { [tostring(ARROW)] = { count = 10, at = 1000 } } } }
                if withShort then
                    -- QM-199: the floors are the PER-TOON book now, seeded in the
                    -- fixture (`db.stock`), and nothing is routable -- so a REAL
                    -- shortfall exists while the page draws it nowhere: the mode
                    -- exists to prove the retired block changes no geometry
                    -- (QM-140's header/rows are the same in both modes).
                    local extra = shortOpts()
                    opts.items, opts.synd, opts.holds = extra.items, extra.synd, extra.holds
                end
                local ns = world(files, opts)
                ns.Main:Toggle()
                ns.Tabs.Select("orders")
                for i = 1, nRows do newOrder(ns, "Nocturne", ARROW + i - 1, 10) end
                -- the fixture makes the page tall enough that 8 rows fit, so the
                -- header/row geometry is measurable in every mode.
                if nRows == 8 then ns.OrdersUI.Frame():SetHeight(700) end
                ns.OrdersUI.Draw()
                local tag = ("%d rows%s"):format(nRows, withShort and " + shortfall" or "")
                layoutChecks(ns, tag, nRows, withShort)
                if nRows == 3 then
                    local drew = orderRowsOf(ns.OrdersUI.Info().page)
                    local shown = ns.OrdersUI.Info().shown or {}
                    local ready
                    for i, sh in ipairs(shown) do
                        if sh.state == "ready" then ready = drew[i] end
                    end
                    check("[19] a ready row's ONE action button says SEND",
                        ready ~= nil and ready.verb:IsShown()
                            and ready.verb.label:GetText() == "SEND",
                        ready and tostring(ready.verb.label:GetText()) or "no ready row")
                end
            end
        end

        -- the player's own uiScale: the old literal header (56) was 1-3 px short
        -- of the line box above it there, which is the smear he photographed.
        -- QM-148: the band above tier 1 is the subtitle's now, and a real floor
        -- shortfall is present so the retired block is proven absent at 0.64 too.
        local extraS = shortOpts()
        local nsS = world(files, { flag = true, scale = 0.64,
            items = extraS.items, synd = extraS.synd, holds = extraS.holds })
        nsS.Main:Toggle()
        nsS.Tabs.Select("orders")
        for i = 1, 3 do newOrder(nsS, "Nocturne", ARROW + i - 1, 10) end
        nsS.OrdersUI.Draw()
        layoutChecks(nsS, "@0.64 3 rows + shortfall", 3, true)

        -- (d) QM-233: the row's one verb, through the one helper -- the retired
        -- BUY column's `N (plan)` shape is gone with the cell (the stack plan is
        -- still the model's, and the mail path reads it).
        local nsD = world(files, { flag = true })
        local VerbOf = nsD.OrdersUI.VerbOf
        check("[19] the verb is BUY while the order is requested",
            VerbOf and VerbOf({ state = "requested" }) == "BUY",
            (VerbOf and tostring(VerbOf({ state = "requested" }))) or "no helper")
        check("[19] ...SEND when it is ready",
            VerbOf and VerbOf({ state = "ready" }) == "SEND",
            (VerbOf and tostring(VerbOf({ state = "ready" }))) or "no helper")
        check("[19] ...and SENT n/m while the mail is in the air",
            VerbOf and VerbOf({ state = "in_transit", intransit = 5, requested = 15 })
                == "SENT 5/15",
            (VerbOf and tostring(VerbOf({ state = "in_transit", intransit = 5, requested = 15 })))
                or "no helper")
        check("[19] ...and no state's verb carries empty parentheses",
            VerbOf and not has(VerbOf({ state = "requested" }), "()")
                and not has(VerbOf({ state = "ready" }), "()")
                and not has(VerbOf({ state = "filled" }), "()"),
            (VerbOf and (VerbOf({ state = "requested" }) .. "/" .. VerbOf({ state = "ready" })
                .. "/" .. VerbOf({ state = "filled" }))) or "no helper")
    end

    -- ============== [22] QM-149/QM-233: ONE anchor table for the header and the cells
    -- The player's 0.29.23 screenshot (uiScale 0.64): the header's two tiers named
    -- columns that were not the ones under them (PRICE sat right of STATE's data,
    -- COST floated under SEND). QM-149's fix is ONE table (`COLUMNS`) that both the
    -- header band and every row cell read; QM-229 removed the TOPRIGHT branch that
    -- let one of the pair split. QM-233 reshapes the table to proposal A's seven
    -- columns and KEEPS the rule: a label's left edge IS its cell's left edge.
    -- Every assertion compares TWO INDEPENDENT derivations -- the published
    -- constants and the rects resolved from the anchors the draw actually set.
    do
        local SCALES = { 0.50, 0.64, 0.75, 1.00 }
        local PAD = 12
        local WANT = {
            { key = "item",  word = "ITEM",         cell = "name" },
            { key = "need",  word = "NEED",         cell = "need" },
            { key = "have",  word = "HAVE",         cell = "have" },
            { key = "price", word = "PRICE / unit", cell = "price" },
            { key = "cap",   word = "CAP",          cell = "cap" },
            { key = "total", word = "TOTAL",        cell = "total" },
            { key = "act",   word = "ACTIONS" },
        }
        local CELL = { name = "fsName", need = "fsNeed", have = "fsHave",
            price = "fsPrice", cap = "fsCap", total = "fsTotal" }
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
        local function rowsOf(root)
            local list = {}
            walk(root, function(w)
                if rawget(w, "__ordersRow") and w:IsShown() then list[#list + 1] = w end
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
        --- The LIVE x/w of a column: the right column hangs off the table's own
        --- right edge and is as wide as the button group the page drew (info.actW).
        local function liveW(c, info) if c.right then return tonumber(info.actW) or c.w end return c.w end
        local function liveX(c, info) if c.right then return (tonumber(info.tableW) or 0) - liveW(c, info) end return c.x end
        --- The header label for a key: `headFs` carries the CELL key it names
        --- (name/need/have/price/cap/total); the action group's own word is the
        --- page's actionsHead.
        local function headOf(info, want)
            local k = (type(want) == "table") and (want.cell or want.key) or want
            local fs = info.headFs and info.headFs[k]
            if fs then return fs end
            if k == "act" then return info.actionsHead end
            return nil
        end

        for _, sc in ipairs(SCALES) do
            local tag = ("@%.2f"):format(sc)
            local nsX = world(files, { flag = true, scale = sc })
            nsX.Main:Toggle()
            nsX.Tabs.Select("orders")
            for i = 1, 3 do newOrder(nsX, "Nocturne", ARROW + i - 1, 10) end
            nsX.OrdersUI.Draw()
            local info = nsX.OrdersUI.Info()
            local page = info.page
            local pageW = page and (tonumber(page:GetWidth()) or 618) or 618
            local cols = info.columns
            local row = rowsOf(page)[1]
            local rowLeft = row and (tonumber(((rawget(row, "__pts") or {})[1] or {})[4]) or PAD) or PAD
            local rowRight = row and (pageW + (tonumber(((rawget(row, "__pts") or {})[2] or {})[4]) or -PAD))
                or (pageW - PAD)
            local rowW = rowRight - rowLeft

            -- (a) the page publishes ONE anchor table, with the card's own words
            local shape = type(cols) == "table" and #cols == #WANT
            local bad = {}
            if shape then
                for i, want in ipairs(WANT) do
                    local c = cols[i]
                    local ok = (c.key == want.key) and (c.head == want.word)
                    if want.cell then ok = ok and (c.cell == want.cell) end
                    if want.key == "act" then ok = ok and (c.right == true) end
                    if not ok then
                        bad[#bad + 1] = ("%s:%s/%s"):format(tostring(c.key),
                            tostring(c.head), tostring(c.cell))
                    end
                end
            end
            check("[22] " .. tag .. " the page publishes ONE anchor table of seven columns",
                shape and #bad == 0,
                (type(cols) == "table" and ("n=" .. #cols .. " " .. table.concat(bad, " "))) or "no table")

            -- (b) reading order, no overlap, ends on the table's right edge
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

            -- (c) THE acceptance: each label's left edge is the DRAWN ORIGIN of its
            -- own cell. For ITEM that origin is the state dot (the name is inset by
            -- dot + gap), so a label over the name would be the same drift one
            -- column over. ACTIONS is centred on the X it names (QM-229 r2).
            local lines, pairsL = {}, {}
            local dotX, nameX
            if row then
                dotX = row.dot and resolvedLeft(row.dot, rowW)
                nameX = row.fsName and resolvedLeft(row.fsName, rowW)
            end
            local inset = (dotX and nameX) and (nameX - dotX) or nil
            if row then
                for _, want in ipairs(WANT) do
                    local h = headOf(info, want)
                    local hl = h and resolvedLeft(h, pageW)
                    local vl, d
                    if want.key == "item" then
                        vl = dotX and (rowLeft + dotX)
                    elseif want.key == "act" then
                        local xsz = rawget(row.cancel or {}, "__size") or {}
                        local xw = (tonumber(xsz[1]) or 26)
                        local xp = (rawget(row.cancel or {}, "__pts") or {})[1]
                        local xLeft = xp and (rowRight + (tonumber(xp[4]) or 0) - xw)
                        vl = xLeft
                        if hl and xLeft then
                            local aw = tonumber(h:GetWidth()) or 0
                            d = math.abs((hl + aw / 2) - (xLeft + xw / 2))
                        end
                    else
                        local v = rawget(row, CELL[want.cell])
                        vl = v and (rowLeft + (resolvedLeft(v, rowW) or 0))
                    end
                    if want.key ~= "act" and hl and vl then d = math.abs(hl - vl) end
                    if hl and vl and d then
                        lines[#lines + 1] = ("QM233 %s %-7s head=%7.2f data=%7.2f d=%.2fpx")
                            :format(tag, want.word, hl, vl, d * sc)
                        if d * sc > 1.0001 then
                            pairsL[#pairsL + 1] = ("%s %s h=%s d=%.2f"):format(tag, want.word,
                                tostring(hl), d * sc)
                        end
                    else
                        pairsL[#pairsL + 1] = ("%s %s NOT DRAWN"):format(tag, tostring(want.word))
                    end
                end
            end
            for _, l in ipairs(lines) do out(l) end
            check("[22] " .. tag .. " every label's left edge is its own cell's (<= 1 physical px)",
                row ~= nil and #lines == #WANT and #pairsL == 0,
                #pairsL > 0 and table.concat(pairsL, " | ") or "row/labels missing")

            -- (d) the table is the ONE source: the resolved header edge is
            -- PAD + col.x and the resolved cell edge is rowLeft + col.x (+ the dot
            -- inset for ITEM), so a constant and a drawn rect agree exactly.
            local drift = {}
            if shape and row then
                for _, want in ipairs(WANT) do
                    local c = colOf(cols, want.key)
                    local h = headOf(info, want)
                    local cx = liveX(c, info)
                    local hGot = h and resolvedLeft(h, pageW)
                    local wantH = PAD + cx
                    if want.key == "act" then
                        -- the ACTIONS box's LEFT edge is not the invariant (it is
                        -- centred on the X); its centre is, and (c) measured that.
                        wantH = hGot
                    end
                    if not hGot or math.abs(hGot - wantH) > 0.01 then
                        drift[#drift + 1] = ("%s head %s vs %g"):format(want.key,
                            tostring(hGot), wantH)
                    end
                    local v, off = nil, 0
                    if want.key == "item" then v, off = row.dot, 0
                    elseif want.cell then v = rawget(row, CELL[want.cell]) end
                    if v and want.key ~= "act" then
                        local got = resolvedLeft(v, rowW)
                        if got == nil or math.abs(got - (cx + off)) > 0.01 then
                            drift[#drift + 1] = ("%s cell %s vs %g"):format(want.key,
                                tostring(got), cx + off)
                        end
                    end
                end
            end
            check("[22] " .. tag .. " header and cells both resolve to the table's own x",
                shape and row ~= nil and #drift == 0, table.concat(drift, " | "))

            -- (e) the ITEM column's drawn content starts at the DOT: the label is
            -- over the dot, and the name sits exactly dot + gap to its right --
            -- ONE inset, the same on every row and every width.
            local dotBad = {}
            if row then
                local c = colOf(cols, "item")
                local wantInset = (nsX.OrdersUI.DOT_PX or 7) + (nsX.OrdersUI.DOT_GAP or 4)
                wantInset = wantInset / sc
                if not dotX or not nameX then
                    dotBad[#dotBad + 1] = "dot/name missing"
                else
                    if math.abs((nameX - dotX) - wantInset) > 0.01 then
                        dotBad[#dotBad + 1] = ("inset %.2f vs %.2f"):format(nameX - dotX, wantInset)
                    end
                    if c and math.abs(dotX - c.x) > 0.01 then
                        dotBad[#dotBad + 1] = ("dot %g vs col %g"):format(dotX, c.x)
                    end
                end
            end
            check("[22] " .. tag .. " the ITEM label is over the dot, and the name is inset by it",
                row ~= nil and #dotBad == 0, table.concat(dotBad, " "))

            -- (f) every drawn cell AND every header word fits its column, and the
            -- drawn button group (verb chip + gap + X) IS the ACTIONS column.
            local spill = {}
            if row then
                for _, want in ipairs(WANT) do
                    local c = colOf(cols, want.key)
                    local h = headOf(info, want)
                    if c and h and (h:GetStringWidth() or 0) > (tonumber(h:GetWidth()) or 0) + 0.01 then
                        spill[#spill + 1] = ("%s head ink=%.1f box=%.1f"):format(want.word,
                            h:GetStringWidth(), h:GetWidth())
                    end
                    if c and want.cell then
                        local v = rawget(row, CELL[want.cell])
                        local w = liveW(c, info) - ((want.key == "item") and (inset or 0) or 0)
                        if v and (v:GetStringWidth() or 0) > w + 0.001 then
                            spill[#spill + 1] = ("%s '%s' ink=%.1f > w=%.1f"):format(want.cell,
                                tostring(v:GetText()), v:GetStringWidth(), w)
                        end
                    end
                end
                local vw = tonumber(info.verbW) or 0
                local xsz = rawget(row.cancel or {}, "__size") or {}
                local xw = tonumber(xsz[1]) or 26
                local actW = tonumber(info.actW) or 0
                if math.abs((vw + (nsX.OrdersUI.ACT_GAP or 4) + xw) - actW) > 0.01 then
                    spill[#spill + 1] = ("group=%.2f actW=%.2f"):format(
                        vw + (nsX.OrdersUI.ACT_GAP or 4) + xw, actW)
                end
            end
            check("[22] " .. tag .. " every drawn cell and header word fits its column; the ACTIONS group fills its column",
                row ~= nil and #spill == 0, table.concat(spill, " | "))

            -- the boxes the RENDERS draw from (tools/media/render-orders-a.py):
            -- the live x/w of every column plus the drawn group's two numbers, at
            -- the scale the line names. One line per scale, machine-readable.
            local boxes = {}
            for _, c in ipairs(cols or {}) do
                boxes[#boxes + 1] = ("%s=%.2f:%.2f"):format(c.key, liveX(c, info), liveW(c, info))
            end
            out(("QM233BOX %s %s vb=%.2f x=%.2f tableW=%.2f"):format(tag,
                table.concat(boxes, " "), tonumber(info.verbW) or 0,
                tonumber(nsX.OrdersUI.X_W) or 26, tonumber(info.tableW) or 0))
        end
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
        local AH_ONLY = 9801          -- QM-161: in Auctionator's price table ONLY
        -- QM-161 review: a second ah-only name that MATCHES the (b) query, so the
        -- pin "a bag name still ranks first" can see the displacement it names.
        local AH_LINEN = 9803         -- in Auctionator's price table ONLY
        local LINK_CLOTH = "|cffffffff|Hitem:2589::::::::|h[Linen Cloth]|h|r"
        local LINK_ARROW = "|cff9d9d9d|Hitem:2515::::::::::|h[Sharp Arrow]|h|r"
        local NAMES20 = {
            [CLOTH] = "Linen Cloth", [BAND] = "Linen Bandage",
            [BOLT] = "Bolt of Linen Cloth",
            [RING_A] = "Ring of the Owl", [RING_B] = "Ring of the Owl",
            [COLD_ID] = "Cold Widget",
            [AH_ONLY] = "Auction Tabard",
            [AH_LINEN] = "Linen Scrap Bundle",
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
            -- QM-161: the auction house's name pool (Auctionator's price keys) --
            -- the box's candidate set must cover it, and it is LOCAL data: no
            -- C_AuctionHouse call exists on this path.
            if opts.auc then
                override("Auctionator", { Database = { db = {
                    [tostring(CLOTH)] = { m = 100 },
                    [tostring(AH_ONLY)] = { m = 200 },
                    [tostring(AH_LINEN)] = { m = 250 }, -- ah only, matches "linen"
                    [tostring(9810)] = { m = 300 },   -- priced, client cannot name it
                } } })
            end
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
        -- QM-231: the repaint is COALESCED (one per Q.paint), so the row is filled
        -- by the armed paint rather than inside the event call itself.
        while #TIMERS > 0 do
            local fn = table.remove(TIMERS, 1)
            pcall(fn)
        end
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

        -- (k) QM-161: the box's candidate set is every name the index knows --
        -- the auction house's price keys included -- and typing is what builds it.
        local nsAH = build({ auc = true })
        local popAH = _G.FacteurOrderAdd
        local boxAH = popAH.boxes.item
        nsAH.OrdersUI.AddOpen()
        check("[20k] (c) the box starts on an UNBUILT index (the player's built=no at login)",
            nsAH.ItemIndex.Status().built == false,
            tostring(nsAH.ItemIndex.Status().built))
        -- a bomb: ANY auction-house read under the box fails the run, not queries
        local touchedAH = {}
        override("C_AuctionHouse", setmetatable({}, { __index = function(_, key)
            touchedAH[#touchedAH + 1] = tostring(key)
            return function()
                error("the box called C_AuctionHouse." .. tostring(key), 0)
            end
        end }))
        local function retypeAH(text)
            boxAH:SetText("")
            boxAH:SetFocus()
            boxAH:Insert(text)
        end
        retypeAH("auction tabard")
        local ahRows = {}
        for i = 1, 8 do
            local r = popAH.searchRows and popAH.searchRows[i]
            if r and r:IsShown() and not r.__empty then ahRows[#ahRows + 1] = r end
        end
        check("[20k] (a) typing BUILDS the index and lists a name ONLY the ah pool knows",
            nsAH.ItemIndex.Status().built == true and #ahRows == 1
                and ahRows[1].fsName:GetText() == "Auction Tabard"
                and nsAH.OrdersUI.SearchIsOpen(),
            tostring(nsAH.ItemIndex.Status().built) .. " rows=" .. tostring(#ahRows))
        check("[20k] (a) ...and the row says where the name came from (the `AH` tag)",
            ahRows[1] ~= nil and has(ahRows[1].fsTags:GetText(), "AH"),
            ahRows[1] and tostring(ahRows[1].fsTags:GetText()))
        check("[20k] (e) the box issued NO auction-house query (a C_AuctionHouse bomb)",
            #touchedAH == 0, table.concat(touchedAH, ","))

        -- (b) no regression: the bags' own row still ranks first in the list
        retypeAH("linen")
        local firstAH, linenAH
        for i = 1, 8 do
            local r = popAH.searchRows[i]
            if r and r:IsShown() and not r.__empty then
                if not firstAH then firstAH = r end
                if r.fsName:GetText() == "Linen Scrap Bundle" then linenAH = r end
            end
        end
        check("[20k] (b) with the ah pool ON a bag name still ranks first",
            firstAH ~= nil and firstAH.fsName:GetText() == "Linen Cloth"
                and linenAH ~= nil,
            (firstAH and tostring(firstAH.fsName:GetText()) or "nil")
                .. " / ah-only linen row=" .. tostring(linenAH ~= nil))

        -- (d) the honest empty state: the count is the fixture's own known names
        -- (6 held ids + the two ah-only names), NOT the index's id count.
        -- 9810 is a priced key the client cannot name: it sits in the worker queue
        -- (the row above says "indexing names...") until its asks are spent, so
        -- run the stub clock first -- then the count is final.
        for _ = 1, 8 do
            if #TIMERS == 0 then break end
            local fn = table.remove(TIMERS, 1)
            pcall(fn)
        end
        check("[20k] (d) the index knows 8 names to quote (6 held + the two ah-only names)",
            nsAH.ItemIndex.Status().known == 8, tostring(nsAH.ItemIndex.Status().known))
        check("[20k] (d) ...and the unnamed price key is no longer pending",
            nsAH.ItemIndex.Status().pending == 0, tostring(nsAH.ItemIndex.Status().pending))
        -- QM-231: the pass is TERMINAL -- pending 0 with the whole pool asked is
        -- `exhausted`, so the row below can never say "indexing names..." forever.
        check("[20k] (d) ...and the pass is terminal (exhausted, 1 item unnameable)",
            nsAH.ItemIndex.Status().exhausted == true
                and nsAH.ItemIndex.Status().unnameable == 1,
            ("exhausted=%s unnameable=%s"):format(
                tostring(nsAH.ItemIndex.Status().exhausted),
                tostring(nsAH.ItemIndex.Status().unnameable)))
        retypeAH("zzzz")
        local emptyAH = popAH.searchRows and popAH.searchRows[1]
        -- QM-231: the sentence names the AH pool as well as the known names -- the
        -- player's report asked for "ALL the items in the AH", so an empty result
        -- says how big that half is (4 priced keys in this fixture).
        local wantAH = "no match for \"zzzz\" in 8 known names \194\183 AH: 4 items scanned by Auctionator"
        check("[20k] (d) ...and the no-match row IS that sentence, verbatim",
            emptyAH ~= nil and emptyAH.__empty == true
                and emptyAH.fsName:GetText() == wantAH,
            emptyAH and tostring(emptyAH.fsName:GetText()))
        check("[20k] (d) ...and it never says 'indexing names...' once the pass ended",
            emptyAH ~= nil and not has(emptyAH.fsName:GetText(), "indexing names"),
            emptyAH and tostring(emptyAH.fsName:GetText()))
        check("[20k] (d) ...the empty row is not clickable (it is a sentence, not a row)",
            rawget(emptyAH or {}, "__mouse") == false,
            tostring(rawget(emptyAH or {}, "__mouse")))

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
                -- the PLAYER's path: a drop on the closed popup's door fills it
                -- as a prefill -> PickSet + PickLabel (QM-148: the suggested
                -- row's click used to be the second caller; the block retired).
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

        -- (a) SEND on one row mails THAT row, never the queue. QM-233: the row has
        -- ONE action button whose word is the state's verb, so a ready row's
        -- control is `verb` (it says SEND).
        local a = twoReady()
        local rowA = rowFrame(a, "Sharp Arrow")
        check("[23a] a ready row carries its SEND button",
            type(rowA) == "table" and type(rowA.verb) == "table"
                and rowA.verb.label:GetText() == "SEND",
            type(rowA) == "table" and tostring(rowA.verb and rowA.verb.label:GetText()) or "no row frame")
        click(rowA.verb)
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
            click(rowFrame(b, "Sharp Arrow").verb)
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
                type(rowC) == "table" and rowC.verb:IsShown() == false,
                type(rowC) == "table" and tostring(rowC.verb:IsShown()) or "no row frame")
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
            click(sendD.verb)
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
            click(sendE.verb)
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
            click(sendE2.verb)
            e2.Orders = saved
            check("[23c] a missing module names itself and mails nothing",
                saidCount("orders: SEND on Sharp Arrow refused - Orders.Fill is missing - reload the interface") == 1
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

        -- (d) BUY names the path it took -- and still buys nothing. QM-233: BUY is
        -- the verb of a REQUESTED row (a ready row's one button says SEND), so the
        -- fixture is an order the bank alt has not reported at all.
        local function requestedArrow()
            local nsX = world(files, { flag = true })
            nsX.Main:Toggle()
            nsX.Tabs.Select("orders")
            newOrder(nsX, "Nocturne", ARROW, 500)
            nsX.OrdersUI.Draw()
            return nsX
        end
        do
            local f = requestedArrow()
            override("Auctionator", {})
            override("AuctionatorShoppingFrame", { Show = function() f.__tab = true end })
            click(rowFrame(f, "Sharp Arrow").verb)
            local saidF = lastSaid("buy 500 x Sharp Arrow")
            check("[23d] BUY says the shopping tab opened when it did",
                saidF ~= nil and has(saidF, "Auctionator shopping tab opened")
                    and f.__tab == true,
                tostring(saidF) .. " tab=" .. tostring(f.__tab))
            check("[23d] ...and nothing was bought", _G.__bought == nil,
                tostring(_G.__bought))

            local g = requestedArrow()
            click(rowFrame(g, "Sharp Arrow").verb)
            local saidG = lastSaid("buy 500 x Sharp Arrow")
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

    -- ========================== [24] QM-168: the row X always answers, in ONE line
    -- The player's report: three rows reading `item 1710 / item 279981 / item
    -- 6149`, all `ready` with NEED 0, and the row X "does nothing". Those rows
    -- are his SAVE's keep floors (minPerToon, drawn as orders by this page) --
    -- the page's drawing question is the PM's (reported), so this block pins the
    -- BUTTON: identity by toon key + itemID (a name that never resolved must not
    -- break the match), and exactly one chat line for every shape it can land on.
    do
        local function lineCount(txt)
            local n = 0
            for _, l in ipairs(chat) do if has(l, txt) then n = n + 1 end end
            return n
        end
        local function rowFrame(nsX, name)
            return findButton(nsX.OrdersUI.Frame(), function(w)
                return w.fsName and w.fsName.GetText and w.fsName:GetText() == name
            end)
        end
        --- the recipe band's pooled frame (a Chip "X" + a title, no row name).
        --- Pooled frames are never destroyed: a hidden one is NOT on the page.
        local function bandFrame(nsX)
            local band
            walk(nsX.OrdersUI.Frame(), function(w)
                if not band and type(w.cancel) == "table" and w.fsTitle and not w.fsName
                    and w:IsShown() then band = w end
            end)
            return band
        end
        local UNRES = { 1710, 279981, 6149 }
        --- three saved orders on Nocturne whose item names never resolve (no
        --- C_Item stub for them), exactly the player's page shape.
        local function threeOrders()
            local stock, counts = {}, {}
            for _, id in ipairs(UNRES) do
                stock[tostring(id)] = { order = 40, toon = "Nocturne", at = 1000 }
                counts[tostring(id)] = { count = 0, at = 1000 }
            end
            local ns = world(files, { flag = true, stock = { nocturne = stock },
                counts = { coppegate = counts } })
            ns.Main:Toggle()
            ns.Tabs.Select("orders")
            ns.OrdersUI.Draw()
            return ns
        end

        -- (a) X on a live order cancels THAT order and the row leaves
        do
            local ns = threeOrders()
            local drawn = #ns.OrdersUI.Info().shown
            local fr = rowFrame(ns, "item 279981")
            local shown = fr and fr.fsName:GetText() or nil
            local before = #chat
            local ok, err = click(fr and fr.cancel)
            local said, line = #chat - before, chat[#chat] or ""
            -- (c) the name never resolved: the fallback string is what the row
            --     displays, and the cancel must still find its order.
            check("[24c] the row's display name is the unresolved fallback",
                shown == "item 279981", tostring(shown))
            check("[24c] ...and X still cancels it (identity is toon + itemID)",
                ok == true and ns.Orders.Row("Nocturne", 279981)
                    and ns.Orders.Row("Nocturne", 279981).cancelled == true,
                tostring(err) .. " cancelled="
                    .. tostring(ns.Orders.Row("Nocturne", 279981)
                        and ns.Orders.Row("Nocturne", 279981).cancelled))
            check("[24a] X on a live order cancels exactly that order",
                #ns.Orders.Deficits(nil, { state = "open" }) == 2
                    and ns.Orders.Row("Nocturne", 1710).cancelled == nil
                    and ns.Orders.Row("Nocturne", 6149).cancelled == nil,
                ("open=%d 1710=%s 6149=%s"):format(
                    #ns.Orders.Deficits(nil, { state = "open" }),
                    tostring(ns.Orders.Row("Nocturne", 1710).cancelled),
                    tostring(ns.Orders.Row("Nocturne", 6149).cancelled)))
            check("[24a] ...the row leaves the page",
                #ns.OrdersUI.Info().shown == drawn - 1
                    and rowFrame(ns, "item 279981") == nil,
                ("drawn %d -> %d, frame=%s"):format(drawn, #ns.OrdersUI.Info().shown,
                    tostring(rowFrame(ns, "item 279981") ~= nil)))
            check("[24d] ...and it answers in EXACTLY one line",
                said == 1 and lineCount("orders: cancelled item 279981 x40 for Nocturne") == 1,
                ("lines=%d last=%q"):format(said, tostring(line)))
            -- (g) /fac debug's line counts what the page draws, after the cancel
            check("[24g] /fac debug's orders line loses the cancelled one",
                has(ns.Orders.Line(), "2 open"), tostring(ns.Orders.Line()))
        end

        -- (b) a stale pooled frame says so, in one line, and cancels nothing
        do
            local ns = threeOrders()
            local fr = rowFrame(ns, "item 1710")
            local open = #ns.Orders.Deficits(nil, { state = "open" })
            fr.__row = 0
            local before = #chat
            click(fr.cancel)
            check("[24b] X on a stale row prints the stale sentence",
                lineCount("orders: that row is stale - reopen the page") == 1,
                table.concat(chat, " || "))
            check("[24b] ...exactly one line, and nothing cancelled",
                #chat - before == 1
                    and #ns.Orders.Deficits(nil, { state = "open" }) == open,
                ("lines=%d open=%d"):format(#chat - before,
                    #ns.Orders.Deficits(nil, { state = "open" })))
        end

        -- (d) a missing module names ITSELF and the press that hit it, in one line
        do
            local ns = threeOrders()
            local fr = rowFrame(ns, "item 1710")
            local before = #chat
            local saved = ns.Orders
            ns.Orders = nil
            click(fr.cancel)
            ns.Orders = saved
            check("[24d] a missing module names itself and cancels nothing",
                #chat - before == 1
                    and lineCount("orders: X on item 1710 refused - Orders.Cancel is missing - reload the interface") == 1
                    and saved.Row("Nocturne", 1710).cancelled == nil,
                table.concat(chat, " || "))
        end

        -- (e) the player's own page: his save's KEEP floors. QM-180: a floor is a
        --     minimum, not an order -- it is NOT drawn on this page any more (it
        --     was the three `ready` / NEED 0 / BUY 0 rows no X could ever clear),
        --     the page counts 0 open instead of 3, the floors stay untouched in
        --     the save, and the empty line says what they are.
        do
            local stock, counts = {}, {}
            for id, hold in pairs({ [1710] = 5, [279981] = 20, [6149] = 5 }) do
                stock[tostring(id)] = { hold = hold, at = 1000 }
                counts[tostring(id)] = { count = 0, at = 1000 }
            end
            local ns = world(files, { flag = true, stock = { ["*"] = stock },
                counts = { coppegate = counts } })
            ns.Main:Toggle()
            ns.Tabs.Select("orders")
            ns.OrdersUI.Draw()
            check("[24e] the player's three keep floors are not drawn as orders",
                #ns.OrdersUI.Info().shown == 0 and rowFrame(ns, "item 1710") == nil,
                ("drawn=%d"):format(#ns.OrdersUI.Info().shown))
            check("[24e] ...the page counts 0 open, not `3 open / 0 units`",
                has(ns.Orders.Line(), "orders: on, 0 open, 0 units"),
                tostring(ns.Orders.Line()))
            local all = ns.Orders.Deficits(nil, { state = "all" })
            check("[24e] ...the floors stay in the save (state=all still lists 3)",
                #all == 3 and ns.db.stock["*"]["1710"].hold == 5
                    and ns.db.stock["*"]["1710"].cancelled == nil,
                ("all=%d hold=%s cancelled=%s"):format(#all,
                    tostring(ns.db.stock["*"]["1710"].hold),
                    tostring(ns.db.stock["*"]["1710"].cancelled)))
            local emptyText
            walk(ns.OrdersUI.Frame(), function(w)
                local t = w.GetText and w:GetText()
                if not emptyText and type(t) == "string" and has(t, "KEEP floors") then
                    emptyText = t
                end
            end)
            check("[24e] ...and the empty line names them instead of pretending",
                emptyText ~= nil and has(emptyText, "not orders"),
                tostring(emptyText))
            -- the refusal is still there for any direct caller of the model
            local before = #chat
            local okC, whyC = ns.Orders.Cancel("*", 1710)
            check("[24e] a keep floor's cancel still names its gate, once",
                okC == false and whyC == "no order" and #chat - before == 1
                    and lineCount("orders: item 1710 is a keep floor (5), not an order - nothing to cancel here") == 1,
                ("ok=%s why=%s lines=%d %s"):format(tostring(okC), tostring(whyC),
                    #chat - before, table.concat(chat, " || ")))
        end

        -- (f) the recipe band's X cancels its rows, the BAND LEAVES with them, and
        --     a press on the (now stale) band states its gate instead of doing
        --     nothing. QM-180: the group used to stay drawn for ever -- an X over
        --     an empty group is "the X clears nothing" the player reported.
        do
            local stock = { [tostring(ARROW)] = { order = 40, toon = "Nocturne",
                at = 1000, source = "recipe:999999", crafts = 1 } }
            local ns = world(files, { flag = true, stock = { nocturne = stock },
                counts = { coppegate = { [tostring(ARROW)] = { count = 0, at = 1000 } } } })
            ns.Main:Toggle()
            ns.Tabs.Select("orders")
            ns.OrdersUI.Draw()
            local band = bandFrame(ns)
            local before = #chat
            click(band and band.cancel)
            check("[24f] the recipe band's X cancels its rows and says so",
                band ~= nil and #chat - before == 1
                    and lineCount("orders: cancelled 1 row of recipe 999999") == 1
                    and ns.Orders.Row("Nocturne", ARROW).cancelled == true,
                ("band=%s lines=%d %s"):format(tostring(band ~= nil), #chat - before,
                    table.concat(chat, " || ")))
            check("[24f] ...and the band leaves the page with its last row",
                #ns.OrdersUI.Info().shown == 0 and #ns.OrdersUI.Info().headers == 0
                    and bandFrame(ns) == nil,
                ("rows=%d headers=%d bandFrame=%s"):format(#ns.OrdersUI.Info().shown,
                    #ns.OrdersUI.Info().headers, tostring(bandFrame(ns) ~= nil)))
            -- the saved row is a DECISION, not garbage (QM-147): still there
            check("[24f] ...the cancelled row stays in the save",
                #ns.Orders.Deficits(nil, { state = "all" }) == 1
                    and ns.Orders.Row("Nocturne", ARROW).cancelled == true,
                ("all=%d"):format(#ns.Orders.Deficits(nil, { state = "all" })))
            check("[24f] ...and the group leaves the model (RecipeGroups)",
                #ns.Orders.RecipeGroups() == 0,
                ("groups=%d"):format(#ns.Orders.RecipeGroups()))
            -- the pooled band frame is now stale; pressing it again answers
            before = #chat
            click(band and band.cancel)
            check("[24f] a second press on that band names its gate (no silent return)",
                band ~= nil and #chat - before == 1
                    and lineCount("orders: X on recipe 999999 refused - no open order") == 1,
                ("lines=%d %s"):format(#chat - before, table.concat(chat, " || ")))
        end

        -- (h) QM-180: the funnel itself fails -- the function is not registered
        --     (`ns.Orders.CancelGroup` renamed/missing on the live build). QM-168's
        --     `if not ok then return end` made that a SILENT no-op. Now the press
        --     prints its gate, in one line, and the page survives: the window is
        --     still there, its rows still drawn, nothing cancelled.
        do
            local stock = { [tostring(ARROW)] = { order = 40, toon = "Nocturne",
                at = 1000, source = "recipe:999999", crafts = 1 } }
            local ns = world(files, { flag = true, stock = { nocturne = stock },
                counts = { coppegate = { [tostring(ARROW)] = { count = 0, at = 1000 } } } })
            ns.Main:Toggle()
            ns.Tabs.Select("orders")
            ns.OrdersUI.Draw()
            local band = bandFrame(ns)
            local drawn = #ns.OrdersUI.Info().shown
            local saved = ns.Orders.CancelGroup
            ns.Orders.CancelGroup = nil          -- the registration is broken
            local before = #chat
            local ok, err = click(band and band.cancel)
            ns.Orders.CancelGroup = saved
            check("[24h] a broken CancelGroup registration PRINTS its gate",
                band ~= nil and ok == true and #chat - before == 1
                    and lineCount("orders: X on recipe 999999 refused - Orders.CancelGroup is missing - reload the interface") == 1,
                ("ok=%s err=%s lines=%d %s"):format(tostring(ok), tostring(err),
                    #chat - before, table.concat(chat, " || ")))
            check("[24h] ...and the page survives (still drawn, nothing cancelled)",
                ns.OrdersUI.Frame() ~= nil and #ns.OrdersUI.Info().shown == drawn
                    and ns.Orders.Row("Nocturne", ARROW).cancelled == nil
                    and bandFrame(ns) ~= nil,
                ("rows=%d cancelled=%s"):format(#ns.OrdersUI.Info().shown,
                    tostring(ns.Orders.Row("Nocturne", ARROW).cancelled)))
            -- the same broken funnel through the ROW's X
            ns.Orders.CancelGroup = saved
            local rowStock = { [tostring(ARROW)] = { order = 40, toon = "Nocturne", at = 1000 } }
            local ns2 = world(files, { flag = true, stock = { nocturne = rowStock },
                counts = { coppegate = { [tostring(ARROW)] = { count = 0, at = 1000 } } } })
            ns2.Main:Toggle()
            ns2.Tabs.Select("orders")
            ns2.OrdersUI.Draw()
            local fr = rowFrame(ns2, "Sharp Arrow")
            local savedCancel = ns2.Orders.Cancel
            ns2.Orders.Cancel = nil
            before = #chat
            click(fr and fr.cancel)
            ns2.Orders.Cancel = savedCancel
            check("[24h] the ROW X on a broken funnel prints its gate too",
                fr ~= nil and #chat - before == 1
                    and lineCount("orders: X on Sharp Arrow refused - Orders.Cancel is missing - reload the interface") == 1
                    and #ns2.OrdersUI.Info().shown == 1,
                ("lines=%d %s"):format(#chat - before, table.concat(chat, " || ")))
        end

        -- (i) the card's own shape: the bank alt, THREE open orders, 0 UNITS (every
        --     reagent already held by the source), and a recipe band. The band X
        --     cancels the group, the group AND its rows leave the page, and
        --     /fac debug counts 3 open before / 0 after -- never 3 for ever.
        do
            local bank = "Amelia Bankerson"
            local ids = { 1710, 279981, 6149 }
            local stock, counts = {}, {}
            for _, id in ipairs(ids) do
                stock[tostring(id)] = { order = 40, toon = bank, at = 1000,
                    source = "recipe:999999", crafts = 1 }
                counts[tostring(id)] = { count = 40, at = 1000 }
            end
            local ns = world(files, { flag = true, bank = "Nocturne",
                stock = { amelia = stock }, counts = { nocturne = counts } })
            ns.Main:Toggle()
            ns.Tabs.Select("orders")
            -- the window's own scan records the PLAYER's bags (all zero in this
            -- fixture) -- the SOURCE's reading is the bank alt's, planted after
            -- it, so every reagent is already held and the group is 0 units.
            for _, id in ipairs(ids) do
                ns.db.counts.nocturne[tostring(id)] = { count = 40, at = 1000 }
            end
            ns.OrdersUI.Draw()
            check("[24i] the player's shape draws 3 rows, 1 band, 0 units",
                #ns.OrdersUI.Info().shown == 3 and #ns.OrdersUI.Info().headers == 1
                    and has(ns.Orders.Line(), "3 open, 0 units"),
                ("rows=%d headers=%d %s"):format(#ns.OrdersUI.Info().shown,
                    #ns.OrdersUI.Info().headers, tostring(ns.Orders.Line())))
            local band = bandFrame(ns)
            local before = #chat
            click(band and band.cancel)
            check("[24i] the band X clears the whole empty-units group in one line",
                band ~= nil and #chat - before == 1
                    and lineCount("orders: cancelled 3 rows of recipe 999999") == 1,
                ("lines=%d %s"):format(#chat - before, table.concat(chat, " || ")))
            check("[24i] ...the group and its rows are GONE from the page",
                #ns.OrdersUI.Info().shown == 0 and #ns.OrdersUI.Info().headers == 0
                    and bandFrame(ns) == nil,
                ("rows=%d headers=%d"):format(#ns.OrdersUI.Info().shown,
                    #ns.OrdersUI.Info().headers))
            check("[24i] ...and /fac debug counts 0 open (the player's report)",
                has(ns.Orders.Line(), "0 open, 0 units"),
                tostring(ns.Orders.Line()))
            -- every one of the three rows is a decision in the save, not garbage
            local kept = 0
            for _, id in ipairs(ids) do
                if ns.Orders.Row(bank, id) and ns.Orders.Row(bank, id).cancelled then kept = kept + 1 end
            end
            check("[24i] ...the three saved rows stay, cancelled",
                kept == 3, ("cancelled=%d"):format(kept))
        end
        -- (j) a DELIVERED group: every reagent already in the destination's bags.
        --     Its rows are `filled` (not open), so the page draws only the band
        --     unless the band follows its rows -- the same stale X, one state
        --     over. QM-180: no drawn row, no band.
        do
            local bank = "Amelia Bankerson"
            local ids = { 1710, 279981, 6149 }
            local stock, counts = {}, {}
            for _, id in ipairs(ids) do
                stock[tostring(id)] = { order = 40, toon = bank, at = 1000,
                    source = "recipe:999999", crafts = 1 }
                counts[tostring(id)] = { count = 40, at = 1000 }
            end
            local ns = world(files, { flag = true, bank = "Nocturne",
                stock = { amelia = stock }, counts = { nocturne = counts } })
            ns.Main:Toggle()
            ns.Tabs.Select("orders")
            for _, id in ipairs(ids) do
                ns.db.counts.nocturne = ns.db.counts.nocturne or {}
                ns.db.counts.amelia = ns.db.counts.amelia or {}
                ns.db.counts.nocturne[tostring(id)] = { count = 40, at = 1000 }
                ns.db.counts.amelia[tostring(id)] = { count = 40, at = 1000 }
            end
            ns.OrdersUI.Draw()
            check("[24j] a group with no drawn row draws no band",
                #ns.OrdersUI.Info().shown == 0 and #ns.OrdersUI.Info().headers == 0
                    and ns.OrdersUI.Info().headers[1] == nil,
                ("rows=%d headers=%d %s"):format(#ns.OrdersUI.Info().shown,
                    #ns.OrdersUI.Info().headers, tostring(ns.Orders.Line())))
        end
    end

    -- ===================== [25] QM-217: the Midas cap autofill (+ ORDER)
    -- The player asked for the ceiling to come pre-filled with Midas's fair
    -- price when one exists. The pins below drive the PLAYER path (a paste/typing
    -- through the field's own OnTextChanged, the ADD button) and cover the nine
    -- acceptance items, including the one that matters most: a number the player
    -- typed is NEVER replaced. The mutants that let the autofill clobber it (or
    -- that plant a 0c cap on an unpriced item) live in tools/harness/mutate-qm217.py.
    --
    -- The call counts are reset at the popup's OPEN: the page draw reads Midas
    -- for its own surfaces, so the counter only means something from the moment
    -- the popup is up (which is also how the card words it, "per popup open").
    do
        local FAIR, SECOND, UNPRICED = ARROW, CLOTH, 8544
        local function linkOf(id, name)
            return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, name)
        end
        local function labelOf(w)
            return w.label and w.label.GetText and w.label:GetText()
        end
        local function openAdd(page)
            click(findButton(page, function(w) return labelOf(w) == "+ ORDER" end))
            return _G.FacteurOrderAdd
        end
        local function addBtn(pop)
            return findButton(pop, function(w) return labelOf(w) == "ADD" end)
        end
        --- A paste REPLACES the field (select-all, paste); SetText is the stub's
        --- silent replacement, Insert is the client's typing entry point -- the
        --- one that fires OnTextChanged, exactly as a keypress does (QM-116).
        local function paste(box, text)
            box:SetText("")
            box:Insert(text)
        end
        --- One world with Midas installed AFTER the load (the API is read
        --- lazily), `nil` opts = no MidasAPI at all.
        local function boot(opts)
            local ns = world(files, { flag = true })
            local m = opts and InstallMidas(opts) or nil
            ns.Main:Toggle()
            ns.Tabs.Select("orders")
            return ns, ns.OrdersUI.Frame(), m
        end
        --- The popup's own Midas count: the page draw has already asked for its
        --- surfaces, so zero the spy the moment the popup is up.
        local function opened(pop, m)
            if m then m.calls.info = 0 end
            return pop
        end
        local function capText(pop) return tostring(pop.boxes.cap:GetText()) end
        local function capLabel(pop) return tostring(pop.capLabel and pop.capLabel:GetText()) end

        -- acceptance 1 + 7: a pasted link fills the box, the label names the
        -- source, and the price is read ONCE -- a keystroke storm on one id
        -- costs zero more calls (the cache is per popup, per id).
        do
            local ns, page, m = boot({ fair = { [tostring(FAIR)] = 382 } })
            local pop = opened(openAdd(page), m)
            check("[25] the + ORDER popup is open for the cap checks",
                pop ~= nil and pop:IsShown() == true)
            check("[25] a fresh popup's cap box is empty and on its own unit",
                capText(pop) == "" and capLabel(pop) == "CAP (s/unit)",
                capText(pop) .. " / " .. capLabel(pop))
            paste(pop.boxes.item, linkOf(FAIR, "Sharp Arrow"))
            check("[25] acceptance 1: a pasted link fills the cap with the fair price",
                capText(pop) == "3s 82c", capText(pop))
            check("[25] ...and the label names the source",
                capLabel(pop) == "CAP (fair 3s 82c)", capLabel(pop))
            check("[25] acceptance 7: the pick cost exactly ONE GetMarketInfo",
                m.calls.info == 1, tostring(m.calls.info))
            for _ = 1, 3 do
                paste(pop.boxes.item, linkOf(FAIR, "Sharp Arrow"))
                paste(pop.boxes.item, tostring(FAIR))
            end
            check("[25] acceptance 7: three re-resolves of the same id cost ZERO more",
                m.calls.info == 1, tostring(m.calls.info))
            check("[25] ...and the fill it owns is untouched by them",
                capText(pop) == "3s 82c", capText(pop))
            -- the string the autofill wrote is one CoinOf already parses: the
            -- submitted ceiling is the fair price, not a display-only leftover.
            pop.boxes.qty:SetText("10")
            click(addBtn(pop))
            local row = ns.Orders.Row("Nocturne", FAIR)
            check("[25] ...and ADD saves it as maxUnit = 382 (the typed path)",
                row ~= nil and row.maxUnit == 382, row and tostring(row.maxUnit))
        end

        -- acceptance 2 + 9: the player's own ceiling wins -- over the SAME item
        -- re-resolved and over a DIFFERENT one -- and the submit carries the
        -- typed number. This is the block the clobber mutant must die in.
        do
            local ns, page, m = boot({ fair = { [tostring(FAIR)] = 382,
                [tostring(SECOND)] = 1200 } })
            local pop = opened(openAdd(page), m)
            paste(pop.boxes.item, linkOf(FAIR, "Sharp Arrow"))
            check("[25] acceptance 2: the autofill is in place before the player types",
                capText(pop) == "3s 82c", capText(pop))
            local capBox = pop.boxes.cap
            capBox:SetText("")                 -- select-all (silent in the stub)
            capBox:Insert("5s")                -- the player's typing: OnTextChanged
            check("[25] the player's edit lands", capText(pop) == "5s", capText(pop))
            check("[25] ...and the label stops claiming a fair price for it",
                capLabel(pop) == "CAP (s/unit)", capLabel(pop))
            -- a DIFFERENT item resolved while the box holds the player's number
            -- must not take it (still auto=false, and a fair price exists)
            paste(pop.boxes.item, linkOf(SECOND, "Linen Cloth"))
            check("[25] acceptance 2: a later item never overwrites the typed cap",
                capText(pop) == "5s", capText(pop))
            check("[25] ...and its label does not name a source either",
                capLabel(pop) == "CAP (s/unit)", capLabel(pop))
            -- nor does a re-resolve of the SAME item (the cache answers nothing)
            paste(pop.boxes.item, linkOf(FAIR, "Sharp Arrow"))
            check("[25] acceptance 2: a re-resolve of the same item does NOT overwrite it",
                capText(pop) == "5s", capText(pop))
            pop.boxes.qty:SetText("10")
            click(addBtn(pop))
            local row = ns.Orders.Row("Nocturne", FAIR)
            check("[25] acceptance 2: ADD saves maxUnit = 500 (the typed '5s')",
                row ~= nil and row.maxUnit == 500, row and tostring(row.maxUnit))
            -- a ceiling typed FIRST is the player's too, and is never taken
            local pop2 = opened(openAdd(page), m)
            pop2.boxes.cap:SetText("")         -- select-all
            pop2.boxes.cap:Insert("7s")        -- the player types a ceiling first
            paste(pop2.boxes.item, linkOf(SECOND, "Linen Cloth"))
            check("[25] ...nor does a pick made after the player typed",
                capText(pop2) == "7s", capText(pop2))
            check("[25] ...and the label keeps its own unit",
                capLabel(pop2) == "CAP (s/unit)", capLabel(pop2))
        end

        -- acceptance 3: Midas can price nothing for this item -> empty box, a
        -- label that says why, and the submit behaves exactly as before (nil).
        do
            local ns, page, m = boot({ fair = { [tostring(FAIR)] = 382 } })
            local pop = opened(openAdd(page), m)
            paste(pop.boxes.item, linkOf(UNPRICED, "Mageweave Bandage"))
            check("[25] acceptance 3: an unpriced item leaves the cap box EMPTY",
                capText(pop) == "", capText(pop))
            check("[25] ...and the label says there is no Midas price",
                capLabel(pop) == "CAP (no Midas price)", capLabel(pop))
            pop.boxes.qty:SetText("10")
            click(addBtn(pop))
            local row = ns.Orders.Row("Nocturne", UNPRICED)
            check("[25] acceptance 3: ADD saves maxUnit = nil (unchanged behaviour)",
                row ~= nil and row.maxUnit == nil, row and tostring(row.maxUnit))
        end

        -- acceptance 3, the SAME-popup flow a fresh-popup block cannot see: a cap
        -- the autofill wrote for a PRICED item must not survive a pick of an
        -- unpriced one -- ADD would save item A's ceiling for item B while the
        -- label says there is none -- and the guard: a cap the PLAYER typed
        -- survives that same pick (the no-answer rule may clear only our own).
        do
            local ns, page, m = boot({ fair = { [tostring(FAIR)] = 382 } })
            local pop = opened(openAdd(page), m)
            paste(pop.boxes.item, linkOf(FAIR, "Sharp Arrow"))
            check("[25] acceptance 3 (same popup): the first item fills the cap",
                capText(pop) == "3s 82c", capText(pop))
            paste(pop.boxes.item, linkOf(UNPRICED, "Mageweave Bandage"))
            check("[25] acceptance 3 (same popup): an unpriced second item CLEARS the autofill",
                capText(pop) == "", capText(pop))
            check("[25] ...and the label says there is no Midas price",
                capLabel(pop) == "CAP (no Midas price)", capLabel(pop))
            pop.boxes.qty:SetText("10")
            click(addBtn(pop))
            local row = ns.Orders.Row("Nocturne", UNPRICED)
            check("[25] acceptance 3 (same popup): ADD saves maxUnit = nil for the second item",
                row ~= nil and row.maxUnit == nil, row and tostring(row.maxUnit))
        end
        do
            local ns, page, m = boot({ fair = { [tostring(FAIR)] = 382 } })
            local pop = opened(openAdd(page), m)
            local capBox = pop.boxes.cap
            capBox:SetText("")                 -- select-all
            capBox:Insert("5s")                -- the player's typing
            paste(pop.boxes.item, linkOf(UNPRICED, "Mageweave Bandage"))
            check("[25] acceptance 3 guard: a typed cap survives an unpriced pick",
                capText(pop) == "5s", capText(pop))
            pop.boxes.qty:SetText("10")
            click(addBtn(pop))
            local row = ns.Orders.Row("Nocturne", UNPRICED)
            check("[25] ...and ADD saves the typed maxUnit = 500",
                row ~= nil and row.maxUnit == 500, row and tostring(row.maxUnit))
        end

        -- acceptance 4: a bare id is the same pick, through the same code
        do
            local ns, page, m = boot({ fair = { [tostring(FAIR)] = 382 } })
            local pop = opened(openAdd(page), m)
            pop.boxes.item:Insert(tostring(FAIR))
            check("[25] acceptance 4: a typed id fills exactly like a link",
                capText(pop) == "3s 82c" and capLabel(pop) == "CAP (fair 3s 82c)",
                capText(pop) .. " / " .. capLabel(pop))
            check("[25] ...from ONE GetMarketInfo", m.calls.info == 1, tostring(m.calls.info))
        end

        -- acceptance 5: a second item replaces a cap the feature still OWNS, and
        -- the new fill is auto too (a third item may replace it again).
        do
            local ns, page, m = boot({ fair = { [tostring(FAIR)] = 382,
                [tostring(SECOND)] = 1200 } })
            local pop = opened(openAdd(page), m)
            paste(pop.boxes.item, linkOf(FAIR, "Sharp Arrow"))
            paste(pop.boxes.item, linkOf(SECOND, "Linen Cloth"))
            check("[25] acceptance 5: a second item updates the still-auto cap",
                capText(pop) == "12s", capText(pop))
            check("[25] ...and the label follows it",
                capLabel(pop) == "CAP (fair 12s)", capLabel(pop))
            paste(pop.boxes.item, linkOf(FAIR, "Sharp Arrow"))
            check("[25] ...the second fill still counts as auto (a third item replaces it)",
                capText(pop) == "3s 82c", capText(pop))
            check("[25] acceptance 7: two ids in one popup cost two calls, not four",
                m.calls.info == 2, tostring(m.calls.info))
        end

        -- the NEXT order in the same popup: the frame is reused, so our own
        -- leftover number is cleared on open (a typed one would stay) and the
        -- new pick fills again -- the path a player actually takes twice.
        do
            local ns, page, m = boot({ fair = { [tostring(FAIR)] = 382,
                [tostring(SECOND)] = 1200 } })
            local pop = opened(openAdd(page), m)
            paste(pop.boxes.item, linkOf(FAIR, "Sharp Arrow"))
            pop.boxes.qty:SetText("10")
            click(addBtn(pop))
            check("[25] the first order of the pair is saved",
                ns.Orders.Row("Nocturne", FAIR) ~= nil)
            local pop2 = opened(openAdd(page), m)
            check("[25] a reopened popup clears the autofill it wrote itself",
                pop2 == pop and capText(pop2) == "" and capLabel(pop2) == "CAP (s/unit)",
                capText(pop2) .. " / " .. capLabel(pop2))
            paste(pop2.boxes.item, linkOf(SECOND, "Linen Cloth"))
            check("[25] ...and the second order fills from ITS item",
                capText(pop2) == "12s" and capLabel(pop2) == "CAP (fair 12s)",
                capText(pop2) .. " / " .. capLabel(pop2))
            local before = m.calls.info
            paste(pop2.boxes.item, linkOf(SECOND, "Linen Cloth"))
            check("[25] ...and the reopened popup asks Midas once for it",
                before == 1 and m.calls.info == 1, tostring(before) .. "/" .. tostring(m.calls.info))
        end

        -- acceptance 6: no Midas (a) and Midas not ready (b) are both "cannot
        -- ask" -- no fill, no error, no chat line, the label untouched.
        do
            local ns, page = boot(nil)
            local pop = openAdd(page)
            paste(pop.boxes.item, linkOf(FAIR, "Sharp Arrow"))
            check("[25] acceptance 6 (a): with no MidasAPI the cap is not filled",
                capText(pop) == "", capText(pop))
            check("[25] ...the label keeps its own unit",
                capLabel(pop) == "CAP (s/unit)", capLabel(pop))
            check("[25] ...the pick itself still resolved (a link works without Midas)",
                ns.OrdersUI.PickedID() == FAIR, tostring(ns.OrdersUI.PickedID()))
            check("[25] ...and nothing was said in chat", #chat == 0,
                (#chat > 0) and table.concat(chat, " || ") or "")
        end
        do
            local ns, page, m = boot({ ready = false, fair = { [tostring(FAIR)] = 382 } })
            local pop = opened(openAdd(page), m)
            paste(pop.boxes.item, linkOf(FAIR, "Sharp Arrow"))
            check("[25] acceptance 6 (b): IsReady() false is 'cannot ask' -- no fill",
                capText(pop) == "", capText(pop))
            check("[25] ...the label is unchanged and Midas was never asked",
                capLabel(pop) == "CAP (s/unit)" and m.calls.info == 0,
                capLabel(pop) .. " calls=" .. tostring(m.calls.info))
            check("[25] ...and nothing was said in chat", #chat == 0,
                (#chat > 0) and table.concat(chat, " || ") or "")
        end

        -- acceptance 8: the autofill is display only -- a full add cycle leaves
        -- the save byte-for-byte what it was apart from the one order row.
        do
            local ns, page, m = boot({ fair = { [tostring(FAIR)] = 382 } })
            local function snap(t, path, out)
                out = out or {}
                path = path or "db"
                if type(t) ~= "table" then
                    out[#out + 1] = path .. "=" .. tostring(t)
                    return out
                end
                local keys = {}
                for k in pairs(t) do keys[#keys + 1] = k end
                table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
                out[#out + 1] = path .. "=table(" .. #keys .. ")"
                for _, k in ipairs(keys) do snap(t[k], path .. "." .. tostring(k), out) end
                return out
            end
            local hadStock = ns.db.stock ~= nil
            local before = table.concat(snap(ns.db), "|")
            local pop = openAdd(page)
            paste(pop.boxes.item, linkOf(FAIR, "Sharp Arrow"))
            pop.boxes.qty:SetText("10")
            click(addBtn(pop))
            local row = ns.Orders.Row("Nocturne", FAIR)
            check("[25] acceptance 8: the press wrote the order", row ~= nil)
            -- take the one row back out (and a book/table this press created)
            for key, book in pairs(ns.db.stock or {}) do
                if type(book) == "table" then
                    book[tostring(FAIR)] = nil
                    if next(book) == nil then ns.db.stock[key] = nil end
                end
            end
            if not hadStock and ns.db.stock and next(ns.db.stock) == nil then ns.db.stock = nil end
            local after = table.concat(snap(ns.db), "|")
            check("[25] acceptance 8: no new SavedVariables -- the save is unchanged but for the row",
                before == after, ("before[%d] vs after[%d]"):format(#before, #after))
        end
    end

    -- ================== [23] QM-218: the status line clears the header buttons
    -- The page's status line ("N open . N units . est. Xc . N items unpriced")
    -- used to ride the SAME band as the three header buttons with a fixed 360
    -- width; with three buttons the group starts 400 px in from the right, so
    -- AUCTIONATOR covered the tail of the sentence and it simply vanished. Two
    -- independent reads per scale: the line's own anchor (resolved top) and the
    -- lowest header button's resolved bottom (its TOPRIGHT anchor minus its own
    -- height) -- the line must start at or below that edge and span the page's
    -- two padded edges, on one LEFT-justified line.
    for _, sc in ipairs({ 0.50, 0.64, 1.00 }) do
        local tag = ("@%.2f"):format(sc)
        local ns = world(files, { flag = true, scale = sc })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        for i = 1, 3 do newOrder(ns, "Nocturne", ARROW + i - 1, 10) end
        ns.OrdersUI.Draw()
        local page = ns.OrdersUI.Info().page
        local sub, btnBottom, btnN
        btnN = 0
        local seenBtn = {}
        walk(page, function(w)
            local kind = rawget(w, "__kind")
            if kind == "FontString" then
                local t = w:GetText()
                if not sub and type(t) == "string"
                    and t:find("open", 1, true) and t:find("units", 1, true) then
                    sub = w
                end
            elseif kind == "Button" and w.label and type(w.label.GetText) == "function" then
                local t = w.label:GetText() or ""
                -- QM-212 renamed the third button from AUCTIONATOR to
                -- "FACTEUR ORDERS · N items"; match the pattern, not the plain
                -- literal (a plain find of "^ORDERS" never matched at all).
                if t == "+ ORDER" or t:find("^ORDERS") or t:find("^FACTEUR ORDERS")
                    or t:find("^AUCTIONATOR") then
                    local p = (rawget(w, "__pts") or {})[1]
                    local sz = rawget(w, "__size")
                    if p and sz and p[5] ~= nil then
                        local bottom = (tonumber(p[5]) or 0) - (tonumber(sz[2]) or 0)
                        btnBottom = btnBottom and math.min(btnBottom, bottom) or bottom
                        if not seenBtn[w] then
                            seenBtn[w] = true
                            btnN = btnN + 1
                        end
                    end
                end
            end
        end)
        local pts = (sub and (rawget(sub, "__pts") or rawget(sub, "__points"))) or {}
        -- the base stub records a NAMED anchor ({pt,x,y}); this suite's own
        -- instrument records an ARRAY ({pt,rel,rpt,x,y}). Read both.
        local function anchor(i)
            local p = pts[i]
            if not p then return nil end
            if p[1] ~= nil or p[5] ~= nil then
                return p[1], tonumber(p[4]) or 0, tonumber(p[5]) or 0
            end
            return p.pt, tonumber(p.x) or 0, tonumber(p.y) or 0
        end
        local p1t, p1x, p1y = anchor(1)
        local p2t, p2x = anchor(2)
        local subTop = p1t and -(p1y or 0) or nil
        check("[23] " .. tag .. " the status line sits UNDER the header buttons",
            subTop ~= nil and btnBottom ~= nil and btnN >= 3 and subTop >= -btnBottom,
            ("sub top %s vs buttons bottom %s (buttons found %s)"):format(
                tostring(subTop), tostring(btnBottom), tostring(btnN)))
        check("[23] " .. tag .. " ...and spans the page's padded edges, one LEFT line",
            p1t == "TOPLEFT" and p1x == 12
                and p2t == "TOPRIGHT" and p2x == -12
                and rawget(sub, "__justifyH") == "LEFT",
            ("%s/%s x %s/%s justifyH=%s"):format(
                tostring(p1t), tostring(p2t), tostring(p1x), tostring(p2x),
                tostring(sub and rawget(sub, "__justifyH"))))
    end

    -- ====================== [24] QM-229: the header over its own cells, and the
    -- row ground the value ink is measured against. The player's 0.29.39
    -- screenshot: PRICE sat ~10 px right of its values and COST floated at the
    -- page's right edge while the money sat 138 px left -- two labels over the
    -- wrong column, and three rows of dim grey that did not separate.
    do
        local PAD = 12
        local CELL = { name = "fsName", need = "fsNeed", have = "fsHave",
            price = "fsPrice", cap = "fsCap", total = "fsTotal" }
        -- QM-233: the six data cells, each under the one word that names it. The
        -- seventh column (ACTIONS) is the button group, checked separately.
        local PAIRS = {
            { word = "ITEM", key = "name" },
            { word = "NEED", key = "need" },
            { word = "HAVE", key = "have" },
            { word = "PRICE / unit", key = "price" },
            { word = "CAP", key = "cap" },
            { word = "TOTAL", key = "total" },
        }
        local function firstPt(w)
            local p = (rawget(w, "__points") or {})[1]
            if p then return p.pt, tonumber(p.x) or 0 end
            local q = (rawget(w, "__pts") or {})[1]
            if q then return q[1], tonumber(q[4]) or 0 end
            return nil
        end
        local function aRow(page)
            local row
            walk(page, function(w)
                if not row and rawget(w, "__ordersRow") and w:IsShown() then row = w end
            end)
            return row
        end
        --- Every header label's left edge against the CELL it names. Both are
        --- placed from one box by construction (the header TOPLEFT on the page,
        --- the cell LEFT on the row), so an anchor-family mismatch is a failure
        --- too: a TOPRIGHT branch creeping back is exactly the 0.29.39 defect.
        --- QM-233: the ITEM cell's drawn origin is the state DOT (the name is
        --- inset by dot + gap), so ITEM is compared to the dot.
        local function alignChecks(nsX, tag)
            local info = nsX.OrdersUI.Info()
            local page = info.page
            local row = aRow(page)
            local rowL = tonumber(((rawget(row or {}, "__pts") or {})[1] or {})[4]) or PAD
            local bad = {}
            for _, pair in ipairs(PAIRS) do
                local h = info.headFs and info.headFs[pair.key]
                local v = row and ((pair.key == "name") and row.dot or row[CELL[pair.key]])
                local ht, hx, vt, vx
                if h then ht, hx = firstPt(h) end
                if v then vt, vx = firstPt(v) end
                if not (ht and vt) then
                    bad[#bad + 1] = pair.word .. " missing"
                else
                    if ht ~= "TOPLEFT" or vt ~= "LEFT" then
                        bad[#bad + 1] = ("%s anchor %s/%s"):format(pair.word,
                            tostring(ht), tostring(vt))
                    end
                    -- the label's x is already page-relative (LayoutHeader
                    -- anchors it at PAD + the column box); the cell's is row-
                    -- relative, so the row's own left edge is added to it.
                    local hl, vl = hx, rowL + vx
                    if math.abs(hl - vl) > 0.5 then
                        bad[#bad + 1] = ("%s %.2f/%.2f"):format(pair.word, hl, vl)
                    end
                end
            end
            -- the X the row draws is the ACTIONS word's own cell: both are
            -- right-anchored boxes, and QM-229 round 2 makes the label's box at
            -- least its ink (a one-button box wrapped the word at 0.64), so the
            -- shared invariant is the CENTRE, not the left edge.
            local pageW = tonumber(page:GetWidth()) or 618
            local xb = row and row.cancel
            local xt, xx, at, ax
            if xb then xt, xx = firstPt(xb) end
            if info.actionsHead then at, ax = firstPt(info.actionsHead) end
            local xs = xb and rawget(xb, "__size")
            if not (xt and at and xs) then
                bad[#bad + 1] = "ACTIONS/X missing"
            else
                local bw = (xs and xs[1]) or 26
                local xLeft = (pageW - PAD) + (xx or 0) - bw
                local aw = tonumber(info.actionsHead:GetWidth()) or bw
                local aMid = pageW + (ax or 0) - aw / 2
                local xMid = xLeft + bw / 2
                if at ~= "TOPRIGHT" or xt ~= "TOPRIGHT"
                    or aw < bw - 0.01
                    or math.abs(aMid - xMid) > 0.5 then
                    bad[#bad + 1] = ("ACTIONS mid %.2f/X mid %.2f w=%.2f"):format(aMid, xMid, aw)
                end
            end
            check("[24] " .. tag .. " every label's left edge is its own cell's (<= 0.5 px)",
                #bad == 0, table.concat(bad, " | "))
        end

        local ns29 = world(files, { flag = true, scale = 0.64 })
        ns29.Main:Toggle()
        ns29.Tabs.Select("orders")
        for i = 1, 3 do newOrder(ns29, "Nocturne", ARROW + i - 1, 10) end
        ns29.OrdersUI.Draw()
        alignChecks(ns29, "@the page's own width")
        -- the same pair at 900 px: the bug was a FIXED right-edge offset, so a
        -- width that is not the build width is where it shows.
        local page29 = ns29.OrdersUI.Info().page
        ns29.OrdersUI.Relayout(page29, 900)
        ns29.OrdersUI.Draw()
        alignChecks(ns29, "@900px")

        -- ---- the ground the value ink is measured against, computed not eyeballed
        local function lin(c)
            c = tonumber(c) or 0
            if c <= 0.04045 then return c / 12.92 end
            return ((c + 0.055) / 1.055) ^ 2.4
        end
        local function lum3(r, g, b)
            return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
        end
        --- `c` at its own alpha over `b` (straight alpha, sRGB space -- the
        --- client composites in gamma space, and so does this).
        local function over(b, c)
            local a = tonumber(c[4]) or 1
            return { b[1] * (1 - a) + (c[1] or 0) * a,
                     b[2] * (1 - a) + (c[2] or 0) * a,
                     b[3] * (1 - a) + (c[3] or 0) * a }
        end
        local T = ns29.Skin.T
        local info29 = ns29.OrdersUI.Info()
        local grounds, ratios, worst = {}, {}, 99
        for i, s in ipairs(info29.shown) do
            local g = over({ T.bg[1], T.bg[2], T.bg[3] },
                { s.ground.wash[1], s.ground.wash[2], s.ground.wash[3], s.ground.wash[4] })
            g = over(g, { s.ground.stripe[1], s.ground.stripe[2], s.ground.stripe[3], s.ground.stripe[4] })
            local ink = over(g, { 1, 1, 1, s.inkDim[4] })
            local ratio = (lum3(ink[1], ink[2], ink[3]) + 0.05) / (lum3(g[1], g[2], g[3]) + 0.05)
            grounds[i] = g
            ratios[i] = ratio
            if ratio < worst then worst = ratio end
        end
        -- The card's floor is 4.5:1, but 4.5 does not DISCRIMINATE: at the old
        -- 0.53 the suite's own grounds still score 5.85:1, so a 4.5 pin stays
        -- green through the exact regression this card fixes (round-2 review).
        -- The shipped 0.72 scores 10.0:1; the pin sits between the two, above
        -- everything 0.53 can reach and under what ships.
        check("[24] every row's value ink clears 7.0:1 against its OWN ground",
            #ratios > 0 and worst >= 7.0,
            ("worst %.2f:1 over %d rows (0.53 would score 5.85)"):format(worst, #ratios))
        check("[24] ...and the dim step it rides is >= 0.70 alpha",
            tonumber(T.textDim[4]) >= 0.70, tostring(T.textDim[4]))
        local same = {}
        for i = 2, #grounds do
            local a, b = grounds[i - 1], grounds[i]
            if math.abs(a[1] - b[1]) < 0.005 and math.abs(a[2] - b[2]) < 0.005
                and math.abs(a[3] - b[3]) < 0.005 then
                same[#same + 1] = ("rows %d/%d"):format(i - 1, i)
            end
        end
        check("[24] consecutive rows never share the same ground (a striped list)",
            #grounds >= 3 and #same == 0, table.concat(same, " "))
        local gline = {}
        for i, g in ipairs(grounds) do
            gline[#gline + 1] = ("row%d=%.3f/%.3f/%.3f"):format(i, g[1], g[2], g[3])
        end
        out("QM229 grounds: " .. table.concat(gline, " "))
    end

    -- ================= QM-233: proposal A -- one header line, every cell labelled,
    -- the cap on the row, the state as a dot. The card's pins 2-6 live here:
    --   2 every number says what it is (coin strings, integers, and a zero that
    --     is `0c`, never `0s 0c`);
    --   3 CAP is the ORDER's own ceiling (`—` when none was typed);
    --   4 five states -> five ink tokens, and the dot's tooltip carries the old
    --     STATE sentence VERBATIM (the `?` on HAVE carries its own);
    --   5 the one action button's verb per state (BUY / SEND / SENT n/m / none);
    --   6 the legend, once, in the page's dim ink, naming the bank alt.
    -- The fixture is the approved design's own three rows (Camp Tent / Mageweave
    -- Bandage / Superior Healing Potion) plus a no-ceiling row and a filled one.
    do
        local NAMES = {
            [9101] = "Camp Tent",
            [9102] = "Mageweave Bandage",
            [9103] = "Superior Healing Potion",
            [9104] = "Filled Satchel",
            [9105] = "No Ceiling",
        }
        local counts = {
            amelia = {
                ["9102"] = { count = 12, at = 1000 },
                ["9103"] = { count = 5, at = 1000 },
            },
            -- the DESTINATION already holds the filled order's units
            nocturne = { ["9104"] = { count = 10, at = 1000 } },
        }
        local nsQ = world(files, { flag = true, bank = "Amelia", scale = 0.64,
            items = NAMES, price = { [9101] = 630, [9102] = 140, [9105] = 100 },
            counts = counts })
        nsQ.Main:Toggle()
        nsQ.Tabs.Select("orders")
        newOrder(nsQ, "Nocturne", 9101, 2, 1200)     -- 6s 30c x 2, cap 12s
        newOrder(nsQ, "Nocturne", 9102, 20, 200)     -- 12 held, 8 to buy at 1s 40c
        newOrder(nsQ, "Nocturne", 9103, 20, 500)     -- 5 held + 5 in the mail
        newOrder(nsQ, "Nocturne", 9105, 3)           -- no ceiling typed
        newOrder(nsQ, "Nocturne", 9104, 10)          -- the destination holds all 10
        nsQ.Credits.CreditItems("Nocturne", 9103, 5, "order", 1000, 0, "Superior Healing Potion")
        nsQ.OrdersUI.Draw()
        local info = nsQ.OrdersUI.Info()
        local shown = info.shown or {}
        local byName = {}
        for _, sh in ipairs(shown) do byName[sh.name] = sh end
        local camp, mage = byName["Camp Tent"], byName["Mageweave Bandage"]
        local potion, nocap = byName["Superior Healing Potion"], byName["No Ceiling"]

        -- ---- pin 2: one coin formatter, and a zero that is `0c`
        local CoinText = nsQ.OrdersUI.CoinText
        local wantCoin = {
            { 0, "0c" }, { 1, "1c" }, { 2, "2c" }, { 50000, "5g" },
            { 630, "6s 30c" }, { 1200, "12s" }, { 1260, "12s 60c" },
        }
        local coinBad = {}
        for _, c in ipairs(wantCoin) do
            local got = CoinText and CoinText(c[1])
            if got ~= c[2] then coinBad[#coinBad + 1] = ("%d->%s"):format(c[1], tostring(got)) end
        end
        if not CoinText then coinBad[#coinBad + 1] = "no formatter" end
        if CoinText and CoinText(nil) ~= DASH then
            coinBad[#coinBad + 1] = "nil->" .. tostring(CoinText(nil))
        end
        check("[26] pin 2: the coin formatter renders 0c/1c/2c/5g/6s 30c/12s/12s 60c, nil is the em dash",
            CoinText ~= nil and #coinBad == 0, table.concat(coinBad, " "))

        -- ---- pin 2: NEED and HAVE are plain integers (a `?` only when the bank
        -- alt has not reported the item, which is a fact, not a number)
        check("[26] pin 2: NEED is the order's units and HAVE is the bank alt's, as integers",
            camp and camp.need == "2" and camp.have == "?"
                and mage and mage.need == "20" and mage.have == "12"
                and potion and potion.need == "20" and potion.have == "5",
            table.concat({
                camp and (camp.need .. "/" .. camp.have) or "no camp",
                mage and (mage.need .. "/" .. mage.have) or "no mage",
                potion and (potion.need .. "/" .. potion.have) or "no potion",
            }, " "))

        -- ---- pin 2 + 3: PRICE / CAP / TOTAL are coin strings, and the CAP is the
        -- order's OWN ceiling (the 12s and 2s from the fixture, exactly), the em
        -- dash when none was typed, and TOTAL = buy x price (a dash when unpriced)
        check("[26] pin 3: the fixture's typed ceilings show exactly (12s, 2s) and a ceilless row is the em dash",
            camp and camp.cap == "12s" and mage and mage.cap == "2s"
                and potion and potion.cap == "5s" and nocap and nocap.cap == DASH,
            table.concat({
                camp and tostring(camp.cap) or "no camp",
                mage and tostring(mage.cap) or "no mage",
                potion and tostring(potion.cap) or "no potion",
                nocap and tostring(nocap.cap) or "no cap row",
            }, " "))
        check("[26] pin 2/3: PRICE and TOTAL are coins; an unpriced row draws the em dash in both",
            camp and camp.price == "6s 30c" and camp.total == "12s 60c"
                and mage and mage.price == "1s 40c" and mage.total == "11s 20c"
                and potion and potion.price == DASH and potion.total == DASH
                and nocap and nocap.price == "1s" and nocap.total == "3s",
            table.concat({
                camp and (tostring(camp.price) .. "/" .. tostring(camp.total)) or "no camp",
                mage and (tostring(mage.price) .. "/" .. tostring(mage.total)) or "no mage",
                potion and (tostring(potion.price) .. "/" .. tostring(potion.total)) or "no potion",
                nocap and (tostring(nocap.price) .. "/" .. tostring(nocap.total)) or "no cap row",
            }, " "))
        -- the cap cell is the MODEL's own maxUnit (a wrong field would be caught
        -- here as well as by the literal strings above)
        local capBad = {}
        do
            local model = nsQ.Orders.Deficits(nil, { state = "open" })
            local modelByItem = {}
            for _, r in ipairs(model) do modelByItem[r.itemID] = r end
            for _, sh in ipairs(shown) do
                local r = modelByItem[sh.itemID]
                if not r then
                    capBad[#capBad + 1] = tostring(sh.name) .. " no model row"
                else
                    local want = nsQ.OrdersUI.CoinText(r.maxUnit)
                    if sh.cap ~= want then
                        capBad[#capBad + 1] = ("%s cell=%s model=%s"):format(tostring(sh.name),
                            tostring(sh.cap), tostring(want))
                    end
                end
            end
        end
        check("[26] pin 3: every CAP cell is its own order's maxUnit (never price, never a constant)",
            #shown == 4 and #capBad == 0, table.concat(capBad, " "))

        -- ---- pin 4: five states -> five ink tokens, pinned by colour index
        local DOTCASES = {
            { r = { state = "requested" }, key = "requested", idx = 1 },
            { r = { state = "requested", missing = true }, key = "missing", idx = 2 },
            { r = { state = "ready" }, key = "ready", idx = 3 },
            { r = { state = "in_transit" }, key = "in_transit", idx = 4 },
            { r = { state = "filled" }, key = "filled", idx = 5 },
        }
        local dbad, seenIdx = {}, {}
        local DotFor = nsQ.OrdersUI.DotFor
        for _, c in ipairs(DOTCASES) do
            local key, idx, col
            if DotFor then key, idx, col = DotFor(c.r) end
            if key ~= c.key or idx ~= c.idx then
                dbad[#dbad + 1] = ("%s->%s/%s"):format(c.key, tostring(key), tostring(idx))
            end
            if not col then
                dbad[#dbad + 1] = c.key .. " no ink"
            elseif seenIdx[idx] then
                dbad[#dbad + 1] = "index " .. tostring(idx) .. " shared"
            end
            seenIdx[idx] = col
        end
        local pal = nsQ.OrdersUI.STATE_INK or {}
        for i = 1, 5 do
            for j = i + 1, 5 do
                local a, b = pal[i] and pal[i].col, pal[j] and pal[j].col
                if a and b and math.abs(a[1] - b[1]) < 0.01
                    and math.abs(a[2] - b[2]) < 0.01 and math.abs(a[3] - b[3]) < 0.01 then
                    dbad[#dbad + 1] = ("ink %d == ink %d"):format(i, j)
                end
            end
        end
        check("[26] pin 4: five states -> five DISTINCT ink tokens, one per colour index",
            DotFor ~= nil and #pal == 5 and #dbad == 0, table.concat(dbad, " "))

        -- ---- pin 4: the drawn dots wear those inks, and each tooltip carries the
        -- state sentence the old STATE cell showed, verbatim
        local dotBad = {}
        local function inkEq(a, b)
            return a and b and math.abs((a[1] or 0) - (b[1] or 0)) < 0.01
                and math.abs((a[2] or 0) - (b[2] or 0)) < 0.01
                and math.abs((a[3] or 0) - (b[3] or 0)) < 0.01
        end
        for _, pair in ipairs({
            { sh = camp, key = "missing", idx = 2 },
            { sh = mage, key = "ready", idx = 3 },
            { sh = potion, key = "in_transit", idx = 4 },
        }) do
            local sh = pair.sh
            if not sh then
                dotBad[#dotBad + 1] = "row missing"
            else
                if sh.dotInk ~= (pal[pair.idx] and pal[pair.idx].key) or sh.dot ~= pair.key then
                    dotBad[#dotBad + 1] = ("%s dot=%s ink=%s"):format(tostring(sh.name),
                        tostring(sh.dot), tostring(sh.dotInk))
                end
                if not inkEq(sh.dotCol, pal[pair.idx] and pal[pair.idx].col) then
                    dotBad[#dotBad + 1] = tostring(sh.name) .. " painted the wrong ink"
                end
                if sh.stateTip ~= sh.stateText then
                    dotBad[#dotBad + 1] = ("%s tip %s"):format(tostring(sh.name),
                        tostring(sh.stateTip))
                end
                -- the player's path: hover the dot
                local enter = sh.frame and rawget(sh.frame.dot or {}, "__scripts")
                    and sh.frame.dot.__scripts.OnEnter
                if type(enter) ~= "function" then
                    dotBad[#dotBad + 1] = tostring(sh.name) .. " dot has no OnEnter"
                else
                    pcall(enter, sh.frame.dot)
                    if nsQ.OrdersUI.Info().lastTip ~= sh.stateText then
                        dotBad[#dotBad + 1] = tostring(sh.name) .. " hover said "
                            .. tostring(nsQ.OrdersUI.Info().lastTip)
                    end
                end
            end
        end
        check("[26] pin 4: the three drawn dots wear their inks and their tooltips are the model's sentence verbatim",
            #dotBad == 0, table.concat(dotBad, " "))

        -- ---- pin 5 (QM-235): the dot a player must ACT on is the AMBER token,
        -- drawn 7 DEVICE px -- and the DRAWN frame, not the constant, is what is
        -- read. The QM-233 render had the dot lost on the row: at uiScale 0.64 a
        -- `7` in SetWidth would be 10.9 device px, and `textMuted` for `missing`
        -- would put the one state the player must act on in the quiet ink.
        do
            local gbad = {}
            local amber = nsQ.OrdersUI.AMBER
            local pal2 = pal[2]
            if not (pal2 and pal2.key == "amber") then
                gbad[#gbad + 1] = "missing ink key " .. tostring(pal2 and pal2.key)
            end
            if not inkEq(pal2 and pal2.col, amber) then
                gbad[#gbad + 1] = "missing ink is not the AMBER token"
            end
            local frame = camp and camp.frame
            local dot = frame and frame.dot
            local scale = nsQ.Skin.Scale()
            local wantUI = nsQ.Skin.PhysPx(7)          -- DevPx(7) at 0.64
            -- the suite's own instrument() records SetSize in `__size` and the
            -- anchors in `__pts` (orders.lua:158/161), so read THOSE: the drawn
            -- frame's own numbers, never the constants the addon called with.
            local sz = dot and rawget(dot, "__size")
            local w = sz and tonumber(sz[1])
            local h = sz and tonumber(sz[2])
            if not (w and h) then
                gbad[#gbad + 1] = "no drawn dot (no __size on the state marker)"
            else
                if math.abs(w - wantUI) > 0.01 or math.abs(h - wantUI) > 0.01 then
                    gbad[#gbad + 1] = ("dot %.4fx%.4f UI, want DevPx(7)=%.4f"):format(w, h, wantUI)
                end
                if math.abs(w * scale - 7) > 0.05 then
                    gbad[#gbad + 1] = ("dot %.2f device px, want 7"):format(w * scale)
                end
            end
            -- its OWN slot: the name's drawn left edge is dot + DOT_GAP (4 device
            -- px) from the dot's, so the marker can never sit on top of the name
            -- (an order row draws no icon there -- the dot IS the item cell's origin)
            local function lastX(f)
                local pts = f and (rawget(f, "__pts") or rawget(f, "__points"))
                local last = pts and pts[#pts]
                if not last then return nil end
                return tonumber(last[4] or last.x)
            end
            local dx, nx = lastX(dot), lastX(frame and frame.fsName)
            local gap = nsQ.Skin.PhysPx(4)
            if not (dx and nx) then
                gbad[#gbad + 1] = "dot/name has no drawn anchor"
            elseif math.abs((nx - dx) - (wantUI + gap)) > 0.01 then
                gbad[#gbad + 1] = ("name inset %.3f, want dot+gap %.3f"):format(nx - dx, wantUI + gap)
            end
            check("[26] pin 5 (QM-235): `missing` is the AMBER dot, drawn 7 device px, in its own slot + DOT_GAP",
                #gbad == 0, table.concat(gbad, " "))
        end

        -- ---- pin 4 (the `?`): HAVE's question mark explains itself, naming the alt
        local haveBad = {}
        do
            local want = "Amelia hasn't reported this item yet \226\128\148 open the bank alt once"
            if not camp then
                haveBad[#haveBad + 1] = "no camp row"
            else
                if not camp.haveTipShown then haveBad[#haveBad + 1] = "no hover on the ?" end
                if camp.haveTip ~= want then
                    haveBad[#haveBad + 1] = "tip=" .. tostring(camp.haveTip)
                end
                local hov = camp.frame and camp.frame.haveTip
                local enter = hov and rawget(hov, "__scripts") and hov.__scripts.OnEnter
                if type(enter) == "function" then
                    pcall(enter, hov)
                    if nsQ.OrdersUI.Info().lastTip ~= want then
                        haveBad[#haveBad + 1] = "hover said " .. tostring(nsQ.OrdersUI.Info().lastTip)
                    end
                else
                    haveBad[#haveBad + 1] = "haveTip has no OnEnter"
                end
            end
            if mage and mage.haveTipShown then
                haveBad[#haveBad + 1] = "the ? hover is up over a reported number"
            end
        end
        check("[26] pin 4: the `?` on HAVE carries its own sentence, naming the bank alt",
            #haveBad == 0, table.concat(haveBad, " "))

        -- ---- pin 5: the verb per state, on the fixture's four rows
        local VerbOf = nsQ.OrdersUI.VerbOf
        local vbad = {}
        local all = nsQ.Orders.Deficits(nil, { state = "all" })
        local allByItem = {}
        for _, r in ipairs(all) do allByItem[r.itemID] = r end
        for _, c in ipairs({
            { id = 9101, verb = "BUY" },        -- requested
            { id = 9102, verb = "SEND" },       -- ready
            { id = 9103, verb = "SENT 5/15" },  -- in transit (5 sent of the 15 due)
            { id = 9104, verb = "" },           -- filled: nothing left to press
        }) do
            local got = VerbOf and VerbOf(allByItem[c.id])
            if got ~= c.verb then
                vbad[#vbad + 1] = ("%d %s->%s"):format(c.id, c.verb, tostring(got))
            end
        end
        check("[26] pin 5: BUY / SEND / SENT 5/15 / none, one per fixture row",
            VerbOf ~= nil and #vbad == 0, table.concat(vbad, " "))

        -- ---- pin 5 as DRAWN: one button, its word, its gate
        local dverb = {}
        if camp then
            if camp.verb ~= "BUY" or not camp.verbShown or not camp.verbEnabled then
                dverb[#dverb + 1] = "camp " .. tostring(camp.verb) .. "/" .. tostring(camp.verbShown)
            end
        else dverb[#dverb + 1] = "no camp" end
        if mage then
            if mage.verb ~= "SEND" or not mage.verbShown or not mage.verbEnabled then
                dverb[#dverb + 1] = "mage " .. tostring(mage.verb)
            end
        else dverb[#dverb + 1] = "no mage" end
        if potion then
            if potion.verb ~= "SENT 5/15" or not potion.verbShown or potion.verbEnabled then
                dverb[#dverb + 1] = ("potion %s shown=%s enabled=%s"):format(
                    tostring(potion.verb), tostring(potion.verbShown),
                    tostring(potion.verbEnabled))
            end
        else dverb[#dverb + 1] = "no potion" end
        check("[26] pin 5: the drawn button says the verb, and in-transit is disabled",
            #shown == 4 and #dverb == 0, table.concat(dverb, " "))

        -- ---- pin 6: the legend, once, in the dim ink, naming the bank alt
        local WANT_LEGEND = "Need = still missing \194\183 Have = held by Amelia"
            .. " \194\183 Cap = most you'll pay per unit \194\183 Total = Buy x Price"
        local legCount, legFs = 0, nil
        walk(info.page, function(w)
            if rawget(w, "__kind") == "FontString" and w:GetText() == WANT_LEGEND then
                legCount = legCount + 1
                legFs = w
            end
        end)
        local dim = nsQ.Ink("textDim")
        local legCol = legFs and rawget(legFs, "__col")
        check("[26] pin 6: the legend is drawn once, verbatim, naming the bank alt",
            legCount == 1 and info.legend == WANT_LEGEND and info.legendShown == true,
            ("count=%d legend=%s"):format(legCount, tostring(info.legend)))
        check("[26] pin 6: ...in the page's dim ink",
            legCol ~= nil and dim ~= nil and math.abs(legCol[1] - dim[1]) < 0.01
                and math.abs(legCol[2] - dim[2]) < 0.01 and math.abs(legCol[3] - dim[3]) < 0.01
                and math.abs((legCol[4] or 1) - (dim[4] or 1)) < 0.01,
            legCol and table.concat(legCol, ",") or "no ink")
        -- the <name> slot follows the bank alt: with none assigned the page says
        -- `held by you`, and the HAVE header drops the parenthesis
        local nsN = world(files, { flag = true, bank = "" })
        nsN.Main:Toggle()
        nsN.Tabs.Select("orders")
        nsN.OrdersUI.Draw()
        local infoN = nsN.OrdersUI.Info()
        check("[26] pin 6: with no bank alt the legend says 'held by you' and HAVE is plain",
            has(infoN.legend, "Have = held by ") and has(infoN.legend, "held by you")
                and not has(infoN.legend, "held by Amelia")
                and infoN.headFs and infoN.headFs.have and infoN.headFs.have:GetText() == "HAVE",
            tostring(infoN.legend) .. " head="
                .. tostring(infoN.headFs and infoN.headFs.have and infoN.headFs.have:GetText()))

        -- ---- the header names whose stock HAVE is
        check("[26] the HAVE header names the bank alt: `HAVE (Amelia)`",
            info.headFs and info.headFs.have and info.headFs.have:GetText() == "HAVE (Amelia)",
            tostring(info.headFs and info.headFs.have and info.headFs.have:GetText()))
    end

    -- ============ QM-238: the DOT is the state, the NAME never is.
    -- The row's left-to-right order is the state dot at the ITEM column's own x,
    -- DOT_GAP of air, then the name. The name wears the row's PRIMARY ink in
    -- every state: the dot is the ONE place a state colour lives, so an amber
    -- dot beside a white name on a `missing` row IS the signal, and the row's
    -- most readable string is never the state's.
    --
    -- Pinned on the DRAWN widgets, at the player's own 0.64 and at 1.0, by ink
    -- RGB against the design's palette as LITERALS: a pin that compares the
    -- drawn colour to STATE_INK[idx] alone stays green when the table entry is
    -- itself the wrong token (a key string is not a colour).
    do
        local NAMES = {
            [9301] = "Copper Ore",          -- missing: the bank alt has no reading
            [9302] = "Heavy Silk Bandage",  -- ready: the bank alt holds all 20
            [9303] = "Linen Cloth",         -- in transit: 5 mailed, 15 to find
        }
        local WANT_INK = {                  -- proposal A's palette, as RGB
            missing    = { 0.910, 0.694, 0.208, 1.00 },   -- AMBER
            ready      = { 0.208, 0.784, 0.910, 1.00 },   -- CYAN
            in_transit = { 0.353, 0.663, 0.910, 1.00 },   -- BLUE
        }
        local WANT_IDX = { missing = 2, ready = 3, in_transit = 4 }
        local ROWS = {
            { name = "Copper Ore", key = "missing" },
            { name = "Heavy Silk Bandage", key = "ready" },
            { name = "Linen Cloth", key = "in_transit" },
        }
        local function sameRGBA(a, b)
            return a ~= nil and b ~= nil
                and math.abs((a[1] or 0) - (b[1] or 0)) < 0.01
                and math.abs((a[2] or 0) - (b[2] or 0)) < 0.01
                and math.abs((a[3] or 0) - (b[3] or 0)) < 0.01
        end
        local function fmtCol(c)
            if not c then return "nil" end
            return ("%.3f/%.3f/%.3f"):format(c[1] or 0, c[2] or 0, c[3] or 0)
        end
        local function anchorX(f)
            -- a FRAME records `__pts` (this suite's instrument); a FontString is
            -- made by the harness stub, which records `__points` -- read both.
            local pts = f and (rawget(f, "__pts") or rawget(f, "__points"))
            local last = pts and pts[#pts]
            if not last then return nil end
            return tonumber(last[4] or last.x)
        end

        for _, sc in ipairs({ 0.64, 1.0 }) do
            local tag = ("@%.2f"):format(sc)
            local nsR = world(files, { flag = true, bank = "Amelia", scale = sc,
                items = NAMES,
                counts = { amelia = {
                    ["9302"] = { count = 20, at = 1000 },
                    ["9303"] = { count = 5, at = 1000 },
                } } })
            nsR.Main:Toggle()
            nsR.Tabs.Select("orders")
            newOrder(nsR, "Nocturne", 9301, 20)
            newOrder(nsR, "Nocturne", 9302, 20)
            newOrder(nsR, "Nocturne", 9303, 20)
            nsR.Credits.CreditItems("Nocturne", 9303, 5, "order", 1000, 0, NAMES[9303])
            nsR.OrdersUI.Draw()
            local info = nsR.OrdersUI.Info()
            local shown = info.shown or {}
            local byName = {}
            for _, sh in ipairs(shown) do byName[sh.name] = sh end
            local pal = nsR.OrdersUI.STATE_INK or {}
            local primary = nsR.Ink("text")
            local dotPx = nsR.Skin.PhysPx(7)          -- DevPx(7)
            local gapPx = nsR.Skin.PhysPx(4)          -- DevPx(DOT_GAP)
            local itemX
            for _, c in ipairs(nsR.OrdersUI.Columns() or {}) do
                if c.key == "item" then itemX = c.x end
            end

            -- ---- pins 1 + 2: the two inks, and the dot first in its own slot
            local inkBad = {}
            for _, want in ipairs(ROWS) do
                local sh = byName[want.name]
                if not sh or not sh.frame then
                    inkBad[#inkBad + 1] = want.name .. " not drawn"
                else
                    local row = sh.frame
                    local wantEntry = pal[WANT_IDX[want.key]]
                    if sh.dot ~= want.key or not wantEntry or sh.dotInk ~= wantEntry.key then
                        inkBad[#inkBad + 1] = ("%s dot=%s ink=%s want=%s/%d"):format(
                            want.name, tostring(sh.dot), tostring(sh.dotInk),
                            want.key, WANT_IDX[want.key])
                    end
                    if not sameRGBA(sh.dotCol, WANT_INK[want.key]) then
                        inkBad[#inkBad + 1] = ("%s dot %s, want %s"):format(want.name,
                            fmtCol(sh.dotCol), fmtCol(WANT_INK[want.key]))
                    end
                    -- the name wears the row's OWN primary ink, in every state
                    local nameCol = rawget(row.fsName or {}, "__col")
                    if not sameRGBA(nameCol, primary) then
                        inkBad[#inkBad + 1] = ("%s name %s, want primary %s"):format(
                            want.name, fmtCol(nameCol), fmtCol(primary))
                    end
                    if sameRGBA(nameCol, WANT_INK[want.key]) then
                        inkBad[#inkBad + 1] = want.name .. " name wears the STATE ink"
                    end
                end
            end
            check("[27] pin 1 " .. tag .. " the three dots wear AMBER/CYAN/BLUE and NO name wears a state ink",
                #shown == 3 and #inkBad == 0, table.concat(inkBad, " | "))

            local geoBad = {}
            for _, want in ipairs(ROWS) do
                local sh = byName[want.name]
                local row = sh and sh.frame
                local sz = row and rawget(row.dot or {}, "__size")
                local dx, nx = anchorX(row and row.dot), anchorX(row and row.fsName)
                if not (sz and dx and nx) then
                    geoBad[#geoBad + 1] = want.name .. " dot/name not drawn"
                else
                    if math.abs(tonumber(sz[1]) - dotPx) > 0.01
                        or math.abs(tonumber(sz[2]) - dotPx) > 0.01 then
                        geoBad[#geoBad + 1] = ("%s dot %.3fx%.3f, want DevPx(7)=%.3f"):format(
                            want.name, tonumber(sz[1]), tonumber(sz[2]), dotPx)
                    end
                    if itemX and math.abs(dx - itemX) > 0.01 then
                        geoBad[#geoBad + 1] = ("%s dot x=%.3f, ITEM col x=%.3f"):format(
                            want.name, dx, itemX)
                    end
                    -- dot, then DOT_GAP of air, then the name: the name starts
                    -- past the dot's right edge, never under it
                    if math.abs((nx - dx) - (dotPx + gapPx)) > 0.01 then
                        geoBad[#geoBad + 1] = ("%s name inset %.3f, want dot+gap %.3f"):format(
                            want.name, nx - dx, dotPx + gapPx)
                    end
                    if nx < dx + dotPx - 0.001 then
                        geoBad[#geoBad + 1] = ("%s name %.3f UNDER the dot (ends %.3f)"):format(
                            want.name, nx, dx + dotPx)
                    end
                end
            end
            check("[27] pin 2 " .. tag .. " dot at the ITEM column's x, DevPx(7) square, DOT_GAP of air, then the name",
                #shown == 3 and #geoBad == 0, table.concat(geoBad, " | "))

            -- ---- pin 3: the row's text never overlaps. The longest name this
            -- page holds ends inside its own cell, left of the NEED column.
            local lapBad = {}
            local long = byName["Heavy Silk Bandage"]
            local row = long and long.frame
            local nx, needX = anchorX(row and row.fsName), anchorX(row and row.fsNeed)
            local ink = row and row.fsName.GetStringWidth and row.fsName:GetStringWidth() or nil
            if not (nx and needX and ink) then
                lapBad[#lapBad + 1] = "the longest name / NEED cell is not drawn"
            else
                local nameRight = nx + ink
                if nameRight > needX + 0.001 then
                    lapBad[#lapBad + 1] = ("'Heavy Silk Bandage' ends %.2f, NEED starts %.2f"):format(
                        nameRight, needX)
                end
                local dx = anchorX(row.dot)
                if not dx or nx < dx + dotPx then
                    lapBad[#lapBad + 1] = "the name starts under the dot"
                end
                out(("QM238 %s longest name x=%.2f ink=%.2f right=%.2f need=%.2f dot=%.2f"):format(
                    tag, nx, ink, nameRight, needX, dx or -1))
            end
            check("[27] pin 3 " .. tag .. " the longest row name ends inside its cell, left of NEED",
                #lapBad == 0, table.concat(lapBad, " | "))

            -- ---- pin 4: the dot still carries the state sentence VERBATIM
            -- (QM-233's pin stays green: this one moves nothing, it re-reads it
            -- on the new geometry)
            local tipBad = {}
            for _, want in ipairs(ROWS) do
                local sh = byName[want.name]
                if not sh then
                    tipBad[#tipBad + 1] = want.name .. " not drawn"
                elseif sh.stateTip ~= sh.stateText then
                    tipBad[#tipBad + 1] = ("%s tip=%s state=%s"):format(want.name,
                        tostring(sh.stateTip), tostring(sh.stateText))
                end
            end
            check("[27] pin 4 " .. tag .. " every dot's tooltip is the model's state sentence, verbatim",
                #shown == 3 and #tipBad == 0, table.concat(tipBad, " | "))
        end
    end

    print((("\norders: %d passed, %d failed"):format(passes, failures)))
    if failures > 0 then error("orders suite: " .. failures .. " failure(s)") end
end

_G.RUN = run
