-- stockux.lua -- QM-177 evidence: the STOCK page (UI/Stock.lua).
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN,
-- so it runs on its own:
--
--   cd tools/harness && node run.js <addonDir> harness.lua stockux.lua
--
-- Blocks:
--   [1]  wiring: ns.StockUI loaded, the page builds inside the window, the
--        STOCK tab exists and shows it.
--   [2]  (a) the toon selector: every character EXCEPT the bank alt, one at a
--        time; the bank alt is refused by name; < / > step and wrap.
--   [3]  (b) the rows + a floor edit through the PLAYER path (row click ->
--        editor -> SET): it writes the EXISTING per-character rule and the
--        shortfall re-queries (pinned before/after). Only HIS OWN floors are
--        rows: an everyone-floor alone draws nothing (pinned here).
--   [4]  (c) clearing his rule REMOVES the row -- there is no everyone-floor
--        fallback -- and the everyone-floor setting itself is untouched.
--   [4b] the editor's REMOVE chip through the PLAYER path: his hold goes, the
--        row goes even when everyone needs the item too, and the order/recipe
--        fields plus the other toon's rule survive.
--   [5]  (d) the timing chip: all four states from the Midas numbers, the two
--        boundaries, and "no data" even when Auctionator has a price.
--   [6]  (e) a 0-floor item is addable through the + ITEM search, and removable.
--   [7]  (f) the bank alt's BUY band IS the shortfall query's own answer.
--   [8]  /fac debug: the `ui toons=` line under `stock:`, byte-identical twice.
--   [9]  geometry: the popups are DIALOG and above the page, inside it, with no
--        overlapping chips and no text box overrunning its column.
--   [10] no skin: the page still builds and draws.
--   [11] QM-188: a row hover at uiScale 0.64 AND 1.0 -- the item, the full
--        timing sentence (label + both Midas numbers + the 0.8/1.2 rule) and one
--        line per character (hold, his own floor, the pass's need, selected, the
--        bank alt labelled), with the pre-QM-188 pool geometry unchanged.
--   [12] QM-188: an unreadable holding is `?` on the row and `hold ?` in every
--        character's line -- never 0.
--   [13] QM-195: a toon the API ANSWERED for with NO record of the item holds
--        ZERO -- `have 0` / `short +20` / `hold 0` -- while the same world with
--        the API throwing still says `?`.

unpack = unpack or table.unpack

local out = print
local DOT = "\194\183"   -- the page's separator, once, so a pin reads like the drawn line
-- The pool's first row top and pitch as they stand BEFORE QM-188 (HEAD_TOP 8 +
-- 74 header, ROW_H 38 + ROW_GAP 2): a regression pin, so "the hover added
-- words" cannot also have moved the rows.
local ROWS_TOP = 82
local ROW_PITCH = 40
local failures, passes = 0, 0
local function check(name, cond, detail)
    if cond then
        passes = passes + 1
        out("PASS  " .. name)
    else
        failures = failures + 1
        out("FAIL  " .. name .. (detail ~= nil and ("  :: " .. tostring(detail)) or ""))
    end
end

local function has(text, needle)
    return type(text) == "string" and text:find(needle, 1, true) ~= nil
end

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

local frames = {}

--- Wrap CreateFrame BEFORE the load so every frame is visible to the suite, and
--- record what the strict stub forgets: size, anchors, mouse, frame level.
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
        local ct = w.CreateTexture
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
            t.SetHeight = function(s, hh) rawset(s, "__h", hh) end
            return t
        end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetHeight = function(s, hh) rawset(s, "__h", hh) end
        w.EnableMouse = function(s, v) rawset(s, "__mouse", v ~= false) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        return w
    end)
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

local chat = {}
local CHARS = { "Nocturne", "Brinwen", "Amelia", "Coppegate" }

-- The market, in the card's own numbers: Linen Cloth 2s 45c now / 3s 10c fair
-- (245 < 310 x 0.8 = 248 -> a discount), Copper Ore 13s / 10s (wait), Silverleaf
-- flat (normal). Light Leather is deliberately absent (no data).
local MIDAS = {
    fair = { ["2589"] = 310, ["2770"] = 1000, ["765"] = 1000 },
    current = { ["2589"] = 245, ["2770"] = 1300, ["765"] = 1000 },
}

-- What each toon holds, per item (bags + bank + mail in the real API; the
-- fixture answers `bags`, which is what HeldFrom sums).
local HELD = {
    Nocturne = { [2589] = 20 },
    Brinwen = { [2589] = 12, [2770] = 5, [765] = 25, [2318] = 10, [3322] = 1 },
    Amelia = { [2589] = 25 },
    Coppegate = { [2589] = 40 },
}

--- One fresh addon, instrumented, nothing built yet.
local function world(files, opts)
    opts = opts or {}
    reset()
    frames = {}
    chat = {}
    instrument()
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = tostring(t) end })
    local held = opts.held or HELD
    local chars = opts.chars or CHARS
    override("Syndicator", { API = {
        GetAllCharacters = function()
            local list = {}
            for _, n in ipairs(chars) do list[#list + 1] = n .. "-Forever" end
            return list
        end,
        GetByCharacterFullName = function()
            local bags = {}
            for _, n in ipairs(chars) do
                if held[n] then
                    for id, count in pairs(held[n]) do
                        bags[#bags + 1] = { itemID = id, itemCount = count }
                    end
                end
            end
            return { bags = { [0] = bags } }
        end,
        GetInventoryInfoByItemID = function(itemID)
            local id = tonumber(itemID)
            -- QM-203: how many times the page asked, per item -- a hover must
            -- cost ONE call (the answer already carries every character).
            if opts.count then
                opts.count.n = (opts.count.n or 0) + 1
                opts.count.items = opts.count.items or {}
                opts.count.items[id] = (opts.count.items[id] or 0) + 1
            end
            -- QM-188: a fixture can make ONE item unreadable (README: "don't
            -- know" is a real state, and `?` must not become 0).
            if opts.throwOn and opts.throwOn[id] then
                error("syndicator: no answer for " .. tostring(id))
            end
            local rows = {}
            for _, n in ipairs(chars) do
                -- QM-203: `records` hands the API's real per-item shape
                -- (bags/bank/mail) so a fixture can split 32/1/0, or leave a
                -- field out to mean "the API did not answer for it".
                local rec = opts.records and opts.records[n] and opts.records[n][id]
                local count = held[n] and held[n][id]
                if type(rec) == "table" then
                    rows[#rows + 1] = { character = n, bags = rec.bags,
                        bank = rec.bank, mail = rec.mail }
                elseif count then
                    -- the API's per-item record names the character WITHOUT the
                    -- realm (`character`), while GetAllCharacters is "Name-Realm"
                    rows[#rows + 1] = { character = n, bags = count,
                        bank = 0, mail = 0 }
                end
            end
            return { characters = rows, guilds = {} }
        end,
        IsReady = function() return true end,
    } })
    if opts.midas ~= false then _G.InstallMidas(opts.midas or MIDAS) end
    if opts.auctionator then
        -- the fixture RETURNS the stub; the global is the caller's to set
        _G.Auctionator = _G.InstallAuctionator(opts.auctionator)
    end
    if opts.player then
        override("UnitName", function() return opts.player, nil end)
    end
    -- QM-188: the page is measured at a stated uiScale (Skin reads
    -- C_CVar.GetCVar("uiScale") first), so a pin can say "the same lines at 0.64
    -- and at 1.0" instead of assuming the player's preference.
    if opts.scale then
        override("C_CVar", { GetCVar = function(name)
            if name == "uiScale" then return tostring(opts.scale) end
        end })
    end
    local db = { minPerToon = opts.minPerToon, stock = opts.stock }
    if db.minPerToon == nil and opts.floors ~= false then db.minPerToon = { [2589] = 20 } end
    if db.stock == nil and opts.stock ~= false then
        db.stock = { brinwen = {
            ["2770"] = { hold = 20 }, ["765"] = { hold = 20 }, ["2318"] = { hold = 20 },
        } }
    end
    _G.FacteurDB = db
    local ns = loadFresh(files)
    ns.db.roles = { bank = opts.bank or "Coppegate" }
    ns.db.known = opts.known
        or { Nocturne = true, Brinwen = true, Amelia = true, Coppegate = true }
    ns.Synd.Invalidate()
    return ns
end

-- ------------------------------------------------------------------ readers
local function kids(w) return rawget(w, "__children") or {} end
local function walk(w, fn)
    fn(w)
    for _, k in ipairs(kids(w)) do walk(k, fn) end
end
local function page() return _G.FacteurStock end
local function win() return _G.FacteurFrame end
local function click(btn, ...)
    if type(btn) ~= "table" or type(btn.__scripts) ~= "table"
        or type(btn.__scripts.OnClick) ~= "function" then
        return false, "no OnClick"
    end
    return pcall(btn.__scripts.OnClick, btn, ...)
end
local function fire(w, ev, ...)
    local cb = type(rawget(w, "__scripts")) == "table" and rawget(w, "__scripts")[ev] or nil
    if type(cb) ~= "function" then return false, "no " .. tostring(ev) end
    return pcall(cb, w, ...)
end
local function texts(frame, acc)
    acc = acc or {}
    for _, kid in ipairs(kids(frame)) do
        if rawget(kid, "__kind") == "FontString" then acc[#acc + 1] = kid:GetText() end
        texts(kid, acc)
    end
    return acc
end
local function findText(frame, needle)
    for _, t in ipairs(texts(frame)) do
        if type(t) == "string" and t:find(needle, 1, true) then return t end
    end
end
local function findButton(root, pred)
    local found
    walk(root, function(w)
        if not found and rawget(w, "__kind") == "Button" and pred(w) then found = w end
    end)
    return found
end
local function byLabel(root, text)
    return findButton(root, function(w)
        local t = w.label and type(w.label.GetText) == "function" and w.label:GetText()
        return t == text
    end)
end
--- QM-188: drive the row's REAL OnEnter and read the lines it hands the
--- GameTooltip (the ux4 `hoverTip` pattern: replace AddLine with a capture).
local function hoverTip(row)
    local tips = {}
    _G.GameTooltip.AddLine = function(_, line) tips[#tips + 1] = line end
    local ok = fire(row, "OnEnter")
    _G.GameTooltip.AddLine = nil
    return tips, ok
end

local function rectOf(w)
    local size = rawget(w, "__size") or {}
    local pt = (rawget(w, "__pts") or {})[1]
    if not pt then return nil end
    return { left = tonumber(pt[4]) or 0, top = -(tonumber(pt[5]) or 0),
        w = tonumber(size[1]), h = tonumber(size[2]) }
end
local function overlaps(a, b)
    if not a or not b or not a.w or not b.w then return false end
    return a.left < b.left + b.w and b.left < a.left + a.w
end

--- The drawn rows, by item id (the page's own S.rows through a redraw).
local function drawn(ns)
    local map = {}
    local ok, rows = pcall(ns.StockUI.Rows, ns.StockUI.Selected())
    if ok and type(rows) == "table" then
        for _, r in ipairs(rows) do map[r.id] = r end
    end
    return map
end

-- ===========================================================================
local function run(files)

    -- ================================================= [1] wiring + the tab
    do
        local ns = world(files)
        check("[1] ns.StockUI loaded with its entry points",
            type(ns.StockUI) == "table"
            and type(ns.StockUI.BuildPage) == "function"
            and type(ns.StockUI.Draw) == "function"
            and type(ns.StockUI.Timing) == "function"
            and type(ns.StockUI.Rows) == "function",
            type(ns.StockUI))
        check("[1] the tab bar lists STOCK before SETTINGS",
            ns.Tabs.KEYS[1] == "items" and ns.Tabs.KEYS[2] == "stock"
            and ns.Tabs.KEYS[3] == "settings", table.concat(ns.Tabs.KEYS, ","))
        ns.Main:Toggle()
        local ok, err = ns.Tabs.Select("stock")
        check("[1] selecting STOCK builds the page inside the window and shows it",
            ok == true and page() ~= nil and page():IsShown() == true, err)
        check("[1] ...and it is the only page up",
            (function()
                local n = 0
                for _, key in ipairs(ns.Tabs.KEYS) do
                    if ns.Tabs.Info().shown[key] then n = n + 1 end
                end
                return n
            end)() == 1)
        check("[1] the page is a child of FacteurFrame, not a second window",
            page() ~= nil and rawget(page(), "__parent") == win())
    end

    -- ================================================= [2] (a) the selector
    do
        local ns = world(files)
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        local names = {}
        for _, t in ipairs(ns.StockUI.Toons()) do names[#names + 1] = t.name end
        local list = table.concat(names, ",")
        local bankShown = false
        for _, n in ipairs(names) do if n == "Coppegate" then bankShown = true end end
        check("[2] the selector excludes the bank alt",
            #names == 3 and not bankShown and names[1] == "Nocturne", list)
        check("[2] ...and every other character is there",
            has(list, "Brinwen") and has(list, "Amelia"), list)
        check("[2] the bank alt cannot be selected by name",
            ns.StockUI.Select("Coppegate") == false
            and ns.StockUI.Selected() ~= "Coppegate", tostring(ns.StockUI.Selected()))
        check("[2] one toon at a time: selecting Brinwen shows exactly his name",
            ns.StockUI.Select("Brinwen") == true
            and ns.StockUI.Selected() == "Brinwen"
            and findText(page(), "Brinwen") ~= nil, tostring(ns.StockUI.Selected()))
        ns.StockUI.Step(-1)
        check("[2] < / > step to the next character and wrap",
            ns.StockUI.Selected() == "Amelia", tostring(ns.StockUI.Selected()))
        ns.StockUI.Step(1)
        check("[2] ...stepping back returns to Brinwen",
            ns.StockUI.Selected() == "Brinwen", tostring(ns.StockUI.Selected()))
        ns.StockUI.Select("Nocturne")
        ns.StockUI.Step(-1)
        check("[2] ...and a step off the first wraps to the last",
            ns.StockUI.Selected() == "Brinwen", tostring(ns.StockUI.Selected()))
    end

    -- ================================================= [3] (b) rows + edit
    do
        local ns = world(files)
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.Select("Brinwen")
        local map = drawn(ns)
        check("[3] one row per item HE keeps a floor of, with his stock and the shortfall",
            map[2770] and map[2770].floor == 20 and map[2770].held == 5
            and map[2770].short == 15 and map[2770].override == true
            and map[765] and map[765].floor == 20 and map[765].short == 0
            and map[2318] and map[2318].short == 10,
            ("2770=%s/%s 765=%s 2318=%s"):format(
                tostring(map[2770] and map[2770].held), tostring(map[2770] and map[2770].floor),
                tostring(map[765] and map[765].short),
                tostring(map[2318] and map[2318].short)))
        check("[3] an everyone-floor alone is NOT a row (2589 needs 20 for everyone, he keeps 12)",
            map[2589] == nil and ns.db.minPerToon[2589] == 20
            and #ns.StockUI.FlooredIDs("Brinwen") == 3,
            ("row=%s minPerToon=%s ids=%d"):format(type(map[2589]),
                tostring(ns.db.minPerToon[2589]), #ns.StockUI.FlooredIDs("Brinwen")))
        check("[3] the row says his stock and the shortfall on screen",
            findText(page(), "have 5") ~= nil and findText(page(), "+15") ~= nil,
            tostring(findText(page(), "have 5") or "none") .. " / "
            .. tostring(findText(page(), "+15") or "none"))
        -- the PLAYER path: click the row, type a floor, press SET
        local row = findButton(page(), function(w) return rawget(w, "__id") == 2770 end)
        check("[3] clicking his item's row opens the editor", row ~= nil
            and select(1, click(row)) == true and _G.FacteurStockEdit:IsShown() == true)
        local edit = _G.FacteurStockEdit
        check("[3] ...with HIS own floor in the box", edit.box:GetText() == "20",
            tostring(edit.box:GetText()))
        edit.box:SetText("30")
        ns.StockUI.EditSubmit()
        local stored = ns.db.stock.brinwen and ns.db.stock.brinwen["2770"]
        check("[3] a per-toon edit writes the EXISTING per-character rule",
            type(stored) == "table" and stored.hold == 30
            and ns.db.minPerToon[2589] == 20,
            ("stock=%s minPerToon=%s"):format(
                type(stored) == "table" and tostring(stored.hold) or type(stored),
                tostring(ns.db.minPerToon[2589])))
        local after = drawn(ns)
        check("[3] ...and the shortfall re-queries in place (30 - 5 = +25, not +15)",
            after[2770] and after[2770].short == 25 and after[2770].override == true,
            tostring(after[2770] and after[2770].short))
    end

    -- ================================================= [4] (c) clearing
    do
        local ns = world(files)
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.Select("Brinwen")
        ns.StockUI.SetFloor("Brinwen", 2770, 35)
        local before = drawn(ns)
        check("[4] his own rule is the row's floor (35 -> +30 short)",
            ns.db.stock.brinwen["2770"].hold == 35 and before[2770].short == 30,
            tostring(ns.db.stock.brinwen["2770"].hold))
        ns.StockUI.ClearFloor("Brinwen", 2770)
        local after = drawn(ns)
        check("[4] clearing his rule REMOVES the row -- there is no everyone-floor fallback",
            after[2770] == nil and ns.db.stock.brinwen["2770"] == nil,
            ("row=%s saved=%s"):format(type(after[2770]), type(ns.db.stock.brinwen["2770"])))
        check("[4] ...the everyone-floor is untouched and floors nobody a STOCKS row",
            ns.db.minPerToon[2589] == 20 and after[2589] == nil
            and #ns.StockUI.FlooredIDs("Amelia") == 0,
            ("minPerToon=%s row=%s amelia ids=%d"):format(tostring(ns.db.minPerToon[2589]),
                type(after[2589]), #ns.StockUI.FlooredIDs("Amelia")))
        check("[4] ...and his other rows are still there",
            after[765] ~= nil and after[2318] ~= nil)
    end

    -- ================================================= [4b] REMOVE, the button
    do
        -- both he and "everyone" want 20 of 2770; his row also carries an order
        -- and a recipe link, and another toon keeps his own rule for it.
        local ns = world(files, {
            minPerToon = { [2589] = 20, [2770] = 20 },
            stock = {
                brinwen = {
                    ["2770"] = { hold = 20, order = 5, recipe = "item:12345" },
                    ["765"] = { hold = 20 },
                },
                amelia = { ["2770"] = { hold = 7 } },
            },
        })
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.Select("Brinwen")
        local map = drawn(ns)
        check("[4b] the item he floors is a row; an everyone-only item is not",
            map[2770] ~= nil and map[2770].floor == 20 and map[2589] == nil,
            ("2770=%s floor=%s 2589=%s"):format(type(map[2770]),
                tostring(map[2770] and map[2770].floor), type(map[2589])))
        local row = findButton(page(), function(w) return rawget(w, "__id") == 2770 end)
        check("[4b] clicking his row opens the editor",
            row ~= nil and select(1, click(row)) == true
            and _G.FacteurStockEdit:IsShown() == true)
        local edit = _G.FacteurStockEdit
        local remove = byLabel(edit, "REMOVE")
        check("[4b] the editor carries a discoverable REMOVE that names its scope",
            remove ~= nil and findText(edit, "REMOVE drops HIS floor") ~= nil,
            tostring(remove and "REMOVE" or "no REMOVE chip"))
        -- the PLAYER path: the REMOVE chip
        check("[4b] REMOVE clears HIS floor and closes the editor",
            select(1, click(remove)) == true and edit:IsShown() ~= true)
        local saved = ns.db.stock.brinwen["2770"]
        check("[4b] ...his personal hold is gone, the order and recipe fields survive",
            type(saved) == "table" and saved.hold == nil and saved.order == 5
            and saved.recipe == "item:12345",
            ("hold=%s order=%s recipe=%s"):format(tostring(saved and saved.hold),
                tostring(saved and saved.order), tostring(saved and saved.recipe)))
        check("[4b] ...the row is gone even though everyone needs 20 of it",
            drawn(ns)[2770] == nil and ns.db.minPerToon[2770] == 20,
            ("row=%s minPerToon=%s"):format(type(drawn(ns)[2770]),
                tostring(ns.db.minPerToon[2770])))
        ns.StockUI.Draw()
        check("[4b] ...and it does not come back on the next draw",
            drawn(ns)[2770] == nil, type(drawn(ns)[2770]))
        check("[4b] ...the other toon's rule and the everyone-floor are untouched",
            ns.db.stock.amelia["2770"].hold == 7 and ns.db.minPerToon[2589] == 20,
            ("amelia=%s everyone(2589)=%s"):format(
                tostring(ns.db.stock.amelia["2770"].hold), tostring(ns.db.minPerToon[2589])))
        check("[4b] ...his other row is still there, and the page says what it did",
            drawn(ns)[765] ~= nil and chat[#chat] ~= nil
            and has(chat[#chat], "removed") and has(chat[#chat], "Brinwen")
            and has(chat[#chat], "Everyone needs stays in SETTINGS"),
            tostring(chat[#chat]))
    end

    -- ================================================= [5] (d) the chip
    do
        -- every one of the four states needs a row, and a row is HIS floor
        local ns = world(files, { stock = { brinwen = {
            ["2589"] = { hold = 20 }, ["2770"] = { hold = 20 },
            ["765"] = { hold = 20 }, ["2318"] = { hold = 20 },
        } } })
        local T = ns.StockUI.Timing
        local function key(f, c) return T(f, c).key end
        check("[5] the chip reads Midas's two numbers: all four states",
            key(310, 245) == "up" and T(310, 245).label == "stock up"
            and key(1000, 1300) == "wait" and T(1000, 1300).label == "wait"
            and key(1000, 1000) == "normal" and T(1000, 1000).label == "normal"
            and key(nil, nil) == "nodata" and T(nil, nil).label == "no data",
            ("up=%s wait=%s normal=%s nodata=%s"):format(
                key(310, 245), key(1000, 1300), key(1000, 1000), tostring(key(nil, nil))))
        check("[5] the thresholds are strict at 0.8 / 1.2 (248 is normal, 1201 waits)",
            key(310, 247) == "up" and key(310, 248) == "normal"
            and key(1000, 1200) == "normal" and key(1000, 1201) == "wait",
            ("247=%s 248=%s 1200=%s 1201=%s"):format(
                key(310, 247), key(310, 248), key(1000, 1200), key(1000, 1201)))
        local text = ns.StockUI.ChipText(310, 245)
        check("[5] a priced chip still shows both numbers",
            text == "stock up \194\183 now 2s 45c \194\183 fair 3s 10c", tostring(text))
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.Select("Brinwen")
        local map = drawn(ns)
        check("[5] the page's rows carry the four states from the Midas fixture",
            map[2589].chip == "up" and map[2770].chip == "wait"
            and map[765].chip == "normal" and map[2318].chip == "nodata",
            ("2589=%s 2770=%s 765=%s 2318=%s"):format(
                tostring(map[2589].chip), tostring(map[2770].chip),
                tostring(map[765].chip), tostring(map[2318].chip)))
        check("[5] ...and the numbers are drawn under the chip",
            findText(page(), "now 2s 45c") ~= nil
            and findText(page(), "fair 3s 10c") ~= nil,
            tostring(findText(page(), "now 2s 45c")))

        -- ---- QM-188: the FULL timing sentence and the hover -----------------
        local M = ns.Prices.Money
        check("[5] the timing sentence names both numbers AND the 0.8 rule",
            ns.StockUI.TimingSentence(310, 245) ==
                ("stock up %s now %s %s fair %s %s rule: now < 0.8 x fair")
                    :format(DOT, M(245), DOT, M(310), DOT),
            tostring(ns.StockUI.TimingSentence(310, 245)))
        check("[5] ...the `wait` state states the over-the-odds threshold",
            ns.StockUI.TimingSentence(1000, 1300) ==
                ("wait %s now %s %s fair %s %s rule: now > 1.2 x fair")
                    :format(DOT, M(1300), DOT, M(1000), DOT),
            tostring(ns.StockUI.TimingSentence(1000, 1300)))
        check("[5] ...the `normal` state states the 0.8..1.2 band it fell inside",
            ns.StockUI.TimingSentence(1000, 1000) ==
                ("normal %s now %s %s fair %s %s rule: 0.8 <= now / fair <= 1.2")
                    :format(DOT, M(1000), DOT, M(1000), DOT),
            tostring(ns.StockUI.TimingSentence(1000, 1000)))
        check("[5] ...`no data` with no pair at all says `no Midas price`",
            ns.StockUI.TimingSentence(nil, nil) == "no data " .. DOT .. " no Midas price",
            tostring(ns.StockUI.TimingSentence(nil, nil)))
        check("[5] ...`no data` with half a pair names the half that is missing",
            ns.StockUI.TimingSentence(310, nil) ==
                ("no data %s fair %s %s now missing"):format(DOT, M(310), DOT)
            and ns.StockUI.TimingSentence(nil, 245) ==
                ("no data %s now %s %s fair missing"):format(DOT, M(245), DOT),
            tostring(ns.StockUI.TimingSentence(310, nil)) .. " / "
            .. tostring(ns.StockUI.TimingSentence(nil, 245)))
        -- the PLAYER path: hover the Linen Cloth row (the page draws Brinwen)
        local lrow = findButton(page(), function(w) return rawget(w, "__id") == 2589 end)
        local tips, okHover = hoverTip(lrow)
        check("[5] a row hover opens on the item and the full timing sentence",
            lrow ~= nil and okHover == true and tips[1] == "Linen Cloth"
            and tips[2] == ns.StockUI.TimingSentence(310, 245),
            table.concat(tips, " / "))
        check("[5] ...then one line per character: the split, his OWN floor, selected",
            #tips == 7 and tips[3] == ("characters %s hold %s own floor"):format(DOT, DOT)
            and has(table.concat(tips, "\n"), "\nNocturne bags 20 " .. DOT .. " bank 0 "
                .. DOT .. " mail 0 " .. DOT .. " floor -")
            and has(table.concat(tips, "\n"), "\nAmelia bags 25 " .. DOT .. " bank 0 "
                .. DOT .. " mail 0 " .. DOT .. " floor -")
            -- QM-199: no `needs` segment -- the everyone-floor it came from is
            -- retired, and UI.RosterNeeds degrades to no entry (never invents one).
            and has(table.concat(tips, "\n"), "\nBrinwen bags 12 " .. DOT .. " bank 0 "
                .. DOT .. " mail 0 " .. DOT .. " floor 20 " .. DOT .. " selected")
            and not has(table.concat(tips, "\n"), "\nBrinwen bags 12 " .. DOT .. " floor 20 "
                .. DOT .. " needs")
            and has(table.concat(tips, "\n"), "\nCoppegate (bank) hold 40 " .. DOT .. " floor -"),
            table.concat(tips, " / "))
        check("[5] ...and the hover did not cost the row its OnClick editor path",
            lrow ~= nil and type(lrow.__scripts.OnClick) == "function"
            and type(lrow.__scripts.OnEnter) == "function"
            and type(lrow.__scripts.OnLeave) == "function",
            tostring(lrow and type(lrow.__scripts.OnClick)))
    end

    -- ================================================= [5b] Midas silent
    do
        -- Auctionator KNOWS Linen Cloth; the chip still refuses to quote it,
        -- because a chip is Midas's opinion or nothing.
        local ns = world(files, { midas = false, auctionator = { prices = { ["2589"] = 500 } },
            stock = { brinwen = { ["2589"] = { hold = 20 } } } })
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.Select("Brinwen")
        local map = drawn(ns)
        local quote = ns.Prices.Quote(2589)
        check("[5] Midas silent -> `no data`, even though Auctionator has a price",
            map[2589].chip == "nodata" and type(quote) == "table"
            and tonumber(quote.unit) == 500,
            ("chip=%s quote=%s"):format(tostring(map[2589].chip), tostring(quote and quote.unit)))
        ns.StockUI.Timing = ns.StockUI.Timing
        check("[5] ...and one number alone is still `no data`",
            ns.Prices and ns.StockUI.Timing(310, nil).key == "nodata",
            tostring(ns.StockUI.Timing(310, nil).key))
        -- QM-188: the hover states the ABSENCE of a Midas pair. Auctionator
        -- knows this item; its number may never wear Midas's badge.
        local lrow = findButton(page(), function(w) return rawget(w, "__id") == 2589 end)
        local tips, okHover = hoverTip(lrow)
        check("[5] the hover says `no Midas price`, never an Auctionator number",
            okHover == true and tips[2] == "no data " .. DOT .. " no Midas price"
            and not has(table.concat(tips, " | "), "5s"),
            table.concat(tips, " / "))
    end

    -- ================================================= [6] (e) + ITEM search
    do
        local ns = world(files)
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.Select("Brinwen")
        check("[6] the item starts with no floor at all",
            drawn(ns)[3322] == nil and ns.Orders.Hold("Brinwen", 3322) == nil)
        ns.StockUI.AddOpen()
        local pop = _G.FacteurStockAdd
        check("[6] + ITEM opens the search popup for the selected toon",
            pop ~= nil and pop:IsShown() == true and pop.toon == "Brinwen")
        pop.box:Insert("soul")
        local hits = ns.StockUI.SearchChanged(pop.box)
        check("[6] typing a name lists the index's own rows",
            hits >= 1 and pop.resultRows[1]:IsShown() == true
            and pop.resultRows[1].fsName:GetText() == "Soulbound Plate",
            tostring(hits) .. " " .. tostring(pop.resultRows[1].fsName:GetText()))
        click(pop.resultRows[1])
        check("[6] clicking a row picks the item's ID, not its text",
            pop.picked == 3322, tostring(pop.picked))
        pop.qty:SetText("15")
        check("[6] ADD writes the per-toon floor", ns.StockUI.AddSubmit() == true
            and ns.db.stock.brinwen["3322"] and ns.db.stock.brinwen["3322"].hold == 15,
            type(ns.db.stock.brinwen["3322"]))
        local map = drawn(ns)
        check("[6] a 0-floor item is addable via the search",
            map[3322] ~= nil and map[3322].floor == 15
            and map[3322].held == 1 and map[3322].short == 14,
            ("row=%s floor=%s short=%s"):format(type(map[3322]),
                tostring(map[3322] and map[3322].floor), tostring(map[3322] and map[3322].short)))
        ns.StockUI.ClearFloor("Brinwen", 3322)
        check("[6] ...and removable (the row and the saved rule both go)",
            drawn(ns)[3322] == nil and ns.db.stock.brinwen["3322"] == nil,
            type(ns.db.stock.brinwen["3322"]))
        check("[6] a bad quantity writes nothing",
            ns.StockUI.AddFloor("Brinwen", 3322, 0) == false
            and ns.db.stock.brinwen["3322"] == nil)
    end

    -- ================================================= [7] (f) the BUY band
    do
        -- the bank alt IS the playing toon here: his own view answers "what
        -- should I BUY", from B.List -- the shortfall query itself.
        local ns = world(files, {
            bank = "Nocturne",
            chars = { "Nocturne", "Brinwen", "Amelia" },
            held = { Nocturne = { [2589] = 20 }, Brinwen = { [2589] = 12 },
                Amelia = { [2589] = 25 } },
            known = { Nocturne = true, Brinwen = true, Amelia = true },
            -- QM-199: the shortfall is the PER-TOON book: Brinwen wants 15 and
            -- holds 12 -> 3 to buy. The old `minPerToon` key below is the save's
            -- leftover and is NOT read (a 20 there would answer 8, not 3).
            stock = { brinwen = { ["2589"] = { hold = 15, toon = "Brinwen" } } },
            minPerToon = { [2589] = 20 },
        })
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        local buy = ns.StockUI.BuyLine()
        check("[7] on the bank alt the bottom band answers the shortfall query",
            type(buy) == "table" and buy.units == 3 and buy.cost == 735,
            type(buy) == "table" and ("units=%s cost=%s"):format(buy.units, buy.cost) or type(buy))
        local rows = ns.Buy.List()
        local units, cost = 0, 0
        for _, r in ipairs(rows) do
            local w = tonumber(r.want) or 0
            if w > 0 then
                units = units + w
                if type(r.line) == "table" and tonumber(r.line.unit) then
                    cost = cost + w * tonumber(r.line.unit)
                end
            end
        end
        check("[7] the bottom cost line is the shortfall query's own answer",
            buy and units == buy.units and cost == buy.cost,
            ("query units=%s cost=%s vs band units=%s cost=%s"):format(
                units, cost, buy and buy.units or "?", buy and buy.cost or "?"))
        check("[7] ...and it is drawn in the card's words",
            findText(page(), "BUY \194\183 3 units short \194\183 est. 7s 35c") ~= nil,
            tostring(findText(page(), "BUY")))
    end

    -- ================================================= [7b] not the bank alt
    do
        local ns = world(files)
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        local buy, why = ns.StockUI.BuyLine()
        check("[7] off the bank alt the band says whose list it is",
            buy == nil and why == "not the bank alt"
            and findText(page(), "BUY list is the bank alt's") ~= nil,
            tostring(why))
    end

    -- ================================================= [8] the debug line
    do
        local ns = world(files)
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.Select("Brinwen")
        local first = ns.Debug.Build()
        local second = ns.Debug.Build()
        local labels = select(2, first:gsub("\nstock%s*:", ""))
        check("[8] /fac debug keeps ONE `stock:` label and adds the page's `ui` line",
            labels == 1 and has(first, "ui toons=3 selected=Brinwen"),
            tostring(labels) .. " " .. tostring(first:match("ui toons[^\n]*")))
        check("[8] ...per toon: floors, shortfall and the four chip tallies",
            has(first, "Brinwen floors=3 short=2 units=25 up=0 wait=1 normal=1 nodata=1"),
            tostring(first:match("ui toons[^\n]*")))
        check("[8] ...and the dump is byte-identical twice", first == second,
            (function()
                local function lines(t)
                    local out2 = {}
                    for l in (t .. "\n"):gmatch("([^\n]*)\n") do out2[#out2 + 1] = l end
                    return out2
                end
                local a, b = lines(first), lines(second)
                for i = 1, math.max(#a, #b) do
                    if a[i] ~= b[i] then
                        return "line " .. i .. ": " .. tostring(a[i]) .. " VS " .. tostring(b[i])
                    end
                end
                return "length " .. #first .. " vs " .. #second
            end)())
    end

    -- ================================================= [9] geometry
    do
        local ns = world(files)
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.AddOpen()
        local pg = page()
        local edit, add = _G.FacteurStockEdit, _G.FacteurStockAdd
        local pgLevel = pg:GetFrameLevel() or 1
        check("[9] both popups are DIALOG and above the page",
            edit:GetFrameStrata() == "DIALOG" and add:GetFrameStrata() == "DIALOG"
            and (edit:GetFrameLevel() or 0) > pgLevel and (add:GetFrameLevel() or 0) > pgLevel,
            ("edit=%s/%s add=%s/%s page=%s"):format(
                tostring(edit:GetFrameStrata()), tostring(edit:GetFrameLevel()),
                tostring(add:GetFrameStrata()), tostring(add:GetFrameLevel()), tostring(pgLevel)))
        local pw, ph = 618, 497
        local ok, why = true, nil
        for _, pop in ipairs({ edit, add }) do
            local sz = rawget(pop, "__size") or {}
            local pt = (rawget(pop, "__pts") or {})[1]
            local left, top = tonumber(pt[4]) or 0, -(tonumber(pt[5]) or 0)
            if left < 0 or top < 0 or left + sz[1] > pw or top + sz[2] > ph then
                ok, why = false, ("%dx%d at %d,%d"):format(sz[1] or 0, sz[2] or 0, left, top)
            end
        end
        check("[9] ...and contained by the page", ok, why)
        local set = byLabel(edit, "SET")
        local keep = byLabel(edit, "KEEP 12") or byLabel(edit, "KEEP ?")
        local remove = byLabel(edit, "REMOVE")
        local rects = { rectOf(set), rectOf(keep), rectOf(remove) }
        local crossing
        for i = 1, #rects do
            for j = i + 1, #rects do
                if overlaps(rects[i], rects[j]) then crossing = ("%d/%d"):format(i, j) end
            end
        end
        check("[9] the editor's SET / KEEP / REMOVE chips do not overlap",
            set and keep and remove and crossing == nil, crossing)
        local overrun
        for i = 1, 8 do
            local row = ns.StockUI.Frame() and findButton(pg, function(w)
                return rawget(w, "__index") == i
            end) or nil
            if row and row:IsShown() and row.fsNums then
                local ink = row.fsNums:GetStringWidth() or 0
                local span = row.fsNums:GetWidth() or 0
                if ink > span + 0.001 then overrun = ("row %d: %.1f > %.1f"):format(i, ink, span) end
            end
        end
        check("[9] no row's numbers line overruns its own box", overrun == nil, overrun)
    end

    -- ================================================= [10] no skin
    do
        local ns = world(files)
        ns.Skin = nil
        local ok, err = pcall(ns.Main.Toggle, ns.Main)
        check("[10] without ns.Skin the window and the STOCK page still build",
            ok and win() ~= nil and page() ~= nil, err)
        local okSel = ns.Tabs.Select("stock")
        check("[10] ...the tab still switches and the rows still compute",
            okSel == true and page():IsShown() == true
            and #ns.StockUI.Toons() == 3, tostring(okSel))
    end

    -- ================================================= [11] QM-188 both scales
    do
        for _, scale in ipairs({ 0.64, 1.0 }) do
            local tag = ("%.2f"):format(scale)
            local ns = world(files, { scale = scale, stock = { brinwen = {
                ["2589"] = { hold = 20 }, ["2770"] = { hold = 20 },
                ["765"] = { hold = 20 }, ["2318"] = { hold = 20 } } } })
            ns.Main:Toggle()
            ns.Tabs.Select("stock")
            ns.StockUI.Select("Brinwen")
            local row = findButton(page(), function(w) return rawget(w, "__id") == 2589 end)
            local tips, okHover = hoverTip(row)
            local join = table.concat(tips, "\n")
            check("[11] at uiScale " .. tag .. " the hover is the same sentence and the same roster",
                okHover == true and #tips == 7
                and tips[2] == ("stock up %s now 2s 45c %s fair 3s 10c %s rule: now < 0.8 x fair")
                    :format(DOT, DOT, DOT)
                and has(join, "\nNocturne bags 20 " .. DOT .. " bank 0 " .. DOT .. " mail 0 "
                    .. DOT .. " floor -")
                and has(join, "\nAmelia bags 25 " .. DOT .. " bank 0 " .. DOT .. " mail 0 "
                    .. DOT .. " floor -")
                and has(join, "\nBrinwen bags 12 " .. DOT .. " bank 0 " .. DOT .. " mail 0 "
                    .. DOT .. " floor 20 " .. DOT .. " selected")
                and not has(join, "\nBrinwen bags 12 " .. DOT .. " floor 20 " .. DOT .. " needs")
                and has(join, "\nCoppegate (bank) hold 40 " .. DOT .. " floor -"),
                join)
            -- the hover added words, not layout: the pool keeps 8 rows of
            -- 594x38, every DRAWN row keeps its pre-QM-188 top, and the meta
            -- line keeps ONE whole physical pixel size and still fits its box
            local sz = row and rawget(row, "__size") or {}
            local pool, drawn, placed = 0, 0, true
            local last
            for i = 1, 8 do
                local hit = findButton(page(), function(w) return rawget(w, "__index") == i end)
                local h = hit and (rawget(hit, "__size") or {})[2]
                if h == 38 then pool = pool + 1 end
            end
            for _, rec in ipairs(ns.StockUI.Rows(ns.StockUI.Selected()) or {}) do
                drawn = drawn + 1
                local hit = findButton(page(), function(w) return rawget(w, "__id") == rec.id end)
                local pt = hit and (rawget(hit, "__pts") or {})[1] or nil
                if not pt or tonumber(pt[5]) ~= -(ROWS_TOP + (drawn - 1) * ROW_PITCH) then
                    placed = false
                end
                last = tostring(pt and pt[5])
            end
            local px = row and rawget(row.fsNums, "__qmPx") or nil
            local ink = row and (row.fsNums:GetStringWidth() or 0) or 0
            local span = row and (row.fsNums:GetWidth() or 0) or 0
            check("[11] ...and the row and its numbers line are unchanged at uiScale " .. tag,
                sz[1] == 594 and sz[2] == 38 and pool == 8 and drawn == 4 and placed
                and px == 7 and ink <= span,
                ("%sx%s pool=%d drawn=%d placed=%s last=%s px=%s ink=%.1f span=%s"):format(
                    tostring(sz[1]), tostring(sz[2]), pool, drawn, tostring(placed), tostring(last),
                    tostring(px), ink, tostring(span)))
        end
    end

    -- ================================================= [12] QM-188 unreadable
    do
        local ns = world(files, { throwOn = { [2770] = true } })
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.Select("Brinwen")
        local map = drawn(ns)
        check("[12] an unreadable holding is `?` on the row, never 0",
            map[2770] ~= nil and map[2770].held == nil and map[2770].short == nil
            and findText(page(), "have ?") ~= nil,
            ("held=%s short=%s"):format(tostring(map[2770] and map[2770].held),
                tostring(map[2770] and map[2770].short)))
        local row = findButton(page(), function(w) return rawget(w, "__id") == 2770 end)
        local tips = hoverTip(row)
        local join = table.concat(tips, "\n")
        check("[12] ...and every character's line says `hold ?`, never `hold 0`",
            has(join, "\nNocturne hold ? " .. DOT .. " floor -")
            and has(join, "\nAmelia hold ? " .. DOT .. " floor -")
            and has(join, "\nBrinwen hold ? " .. DOT .. " floor 20 " .. DOT .. " selected")
            and has(join, "\nCoppegate (bank) hold ? " .. DOT .. " floor -")
            and not has(join, "hold 0"),
            join)
    end

    -- ================================================= [13] QM-195 zero vs ?
    -- The field report (0.29.32): Brinwen had a STOCK floor of 20 Clamlette
    -- Surprise (16971) and the row read `have ?` / `short ?` although
    -- Syndicator had ANSWERED -- its `characters` list simply has no Brinwen
    -- record for that item (Amelia's 20 of it IS in the list). That is a real 0,
    -- and the block proves BOTH facts side by side from ONE world builder: the
    -- same fixture with the API throwing still answers `?`.
    do
        local CLAM = 16971
        local held = {
            Nocturne = { [2589] = 20 },
            Brinwen = { [2589] = 12 },
            Amelia = { [2589] = 25, [16971] = 20 },
            Coppegate = { [2589] = 40 },
        }
        local function playerWorld(opts)
            local o = opts or {}
            o.held = held
            o.floors = false                       -- the STOCK page needs no everyone-floor
            o.stock = { brinwen = { ["16971"] = { hold = 20 }, ["2589"] = { hold = 12 } } }
            local ns = world(files, o)
            ns.Main:Toggle()
            ns.Tabs.Select("stock")
            ns.StockUI.Select("Brinwen")
            return ns
        end
        local ns = playerWorld()
        local map = drawn(ns)
        local row = findButton(page(), function(w) return rawget(w, "__id") == CLAM end)
        local have = row and row.fsHave and row.fsHave:GetText() or nil
        local short = row and row.fsShort and row.fsShort:GetText() or nil
        check("[13] the API answered without a Brinwen record: `have 0`, not `have ?`",
            map[CLAM] ~= nil and map[CLAM].held == 0 and map[CLAM].short == 20
            and have == "have 0" and short == "+20",
            ("held=%s short=%s have=%s drawn=%s"):format(
                tostring(map[CLAM] and map[CLAM].held),
                tostring(map[CLAM] and map[CLAM].short), tostring(have), tostring(short)))
        local heldRow = findButton(page(), function(w) return rawget(w, "__id") == 2589 end)
        local heldShort = heldRow and heldRow.fsShort and heldRow.fsShort:GetText() or nil
        check("[13] ...a floor at his hold stays `ok` (2589: 12 of 12, no invented shortfall)",
            map[2589] ~= nil and map[2589].held == 12 and map[2589].short == 0
            and heldShort == "ok",
            ("held=%s short=%s drawn=%s"):format(tostring(map[2589] and map[2589].held),
                tostring(map[2589] and map[2589].short), tostring(heldShort)))
        local join = table.concat(hoverTip(row), "\n")
        check("[13] ...and every character's line says 0 in every field, never `?`",
            has(join, "\nBrinwen bags 0 " .. DOT .. " bank 0 " .. DOT .. " mail 0 "
                .. DOT .. " floor 20 " .. DOT .. " selected")
            and has(join, "\nNocturne bags 0 " .. DOT .. " bank 0 " .. DOT .. " mail 0 "
                .. DOT .. " floor -")
            and has(join, "\nAmelia bags 20 " .. DOT .. " bank 0 " .. DOT .. " mail 0 "
                .. DOT .. " floor -")
            and has(join, "\nCoppegate (bank) hold 0 " .. DOT .. " floor -")
            and not has(join, "hold ?"), join)
        local dump = ns.Debug.Build()
        check("[13] /fac debug counts the zero as the shortfall (Brinwen floors=2 short=1 units=20)",
            has(dump, "Brinwen floors=2 short=1 units=20"),
            tostring(dump:match("ui toons[^\n]*")))

        -- The SAME world, the API throwing: this is the "cannot say" fact, and
        -- it must keep `?` on the row and on every line.
        local blind = playerWorld({ throwOn = { [16971] = true } })
        local bmap = drawn(blind)
        check("[13] the API THREW: the same row is `have ?` / `short ?`, never 0",
            bmap[CLAM] ~= nil and bmap[CLAM].held == nil and bmap[CLAM].short == nil
            and findText(page(), "have ?") ~= nil,
            ("held=%s short=%s"):format(tostring(bmap[CLAM] and bmap[CLAM].held),
                tostring(bmap[CLAM] and bmap[CLAM].short)))
        local brow = findButton(page(), function(w) return rawget(w, "__id") == CLAM end)
        local bjoin = table.concat(hoverTip(brow), "\n")
        check("[13] ...and the throw keeps `hold ?` on every line (it is not an answer)",
            has(bjoin, "\nBrinwen hold ? " .. DOT .. " floor 20 " .. DOT .. " selected")
            and has(bjoin, "\nCoppegate (bank) hold ? " .. DOT .. " floor -")
            and not has(bjoin, "hold 0"), bjoin)
    end

    -- ================================================= [14] QM-203 the split
    -- The field report (2026-12-10): the STOCK hover said one number, 33, while
    -- only 32 of Brinwen's units were in his BAGS and the surplus mail moves bag
    -- units only -- the bank's 1 and the mail pile's 0 were inside the sum, so a
    -- correct behaviour looked like a bug. The line now prints the three fields
    -- separately and NEVER their sum, per field `?` when the API did not answer.
    do
        local DOTL = DOT
        local records = {
            Nocturne = { [2589] = { bags = 20, bank = 0, mail = 0 } },
            Brinwen = { [2589] = { bags = 32, bank = 1, mail = 0 } },
            -- Amelia: the API answered for bags and bank, and never for mail
            Amelia = { [2589] = { bags = 25, bank = 3 } },
            -- the bank alt's own numbers, for the line that keeps `hold N`
            Coppegate = { [2589] = { bags = 7, bank = 900, mail = 0 } },
        }
        local count = { n = 0, items = {} }
        local ns = world(files, { count = count, records = records, floors = false,
            stock = { brinwen = { ["2589"] = { hold = 20 } } } })
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.Select("Brinwen")
        local row = findButton(page(), function(w) return rawget(w, "__id") == 2589 end)
        -- drawing the rows above asked the API too: the hover starts from zero
        count.n, count.items = 0, {}
        local tips = hoverTip(row)
        local join = table.concat(tips, "\n")
        local function lineOf(who)
            for _, one in ipairs(tips) do
                if type(one) == "string" and one:sub(1, #who + 1) == who .. " " then
                    return one
                end
            end
            return nil
        end
        local brinwen, amelia, coppegate = lineOf("Brinwen"), lineOf("Amelia"), lineOf("Coppegate")
        check("[14] the hover's bags field is the bag count (32)", has(brinwen, "bags 32"), tostring(brinwen))
        check("[14] ...its bank field is the bank (1)", has(brinwen, " bank 1 "), tostring(brinwen))
        check("[14] ...its mail field is the mail pile (0)", has(brinwen, " mail 0 "), tostring(brinwen))
        check("[14] ...so Brinwen's line is the split, in the page's own DOT style",
            brinwen == ("Brinwen bags 32 %s bank 1 %s mail 0 %s floor 20 %s selected")
                :format(DOTL, DOTL, DOTL, DOTL), tostring(brinwen))
        check("[14] ...and the three are never summed into one number",
            not has(join, "33") and not has(brinwen, "hold"), join)
        check("[14] an unanswered field prints `?` for that field ONLY (Amelia: mail)",
            amelia == ("Amelia bags 25 %s bank 3 %s mail ? %s floor -")
                :format(DOTL, DOTL, DOTL), tostring(amelia))
        check("[14] ...and the numbers it DID read are still on the line",
            has(amelia, "bags 25") and has(amelia, " bank 3 "), tostring(amelia))
        check("[14] the bank alt's line keeps its single `hold N` (bags 7 + bank 900 + mail 0)",
            coppegate == ("Coppegate (bank) hold 907 %s floor -"):format(DOTL),
            tostring(coppegate))
        check("[14] ONE GetInventoryInfoByItemID call answers the whole hover",
            count.n == 1 and count.items[2589] == 1 and count.items[2589] ~= 4,
            ("calls=%s for 2589=%s"):format(tostring(count.n), tostring(count.items[2589])))
        hoverTip(row)
        check("[14] ...and a second hover asks again exactly once (never per toon)",
            count.n == 2 and count.items[2589] == 2,
            ("calls=%s for 2589=%s"):format(tostring(count.n), tostring(count.items[2589])))

        -- The blind world: no answer at all -> today's line, byte for byte.
        local blind = world(files, { records = records, floors = false,
            throwOn = { [2589] = true },
            stock = { brinwen = { ["2589"] = { hold = 20 } } } })
        blind.Main:Toggle()
        blind.Tabs.Select("stock")
        blind.StockUI.Select("Brinwen")
        local brow = findButton(page(), function(w) return rawget(w, "__id") == 2589 end)
        local btips = hoverTip(brow)
        local bjoin = table.concat(btips, "\n")
        check("[14] no answer at all falls back to today's line byte for byte",
            has(bjoin, "\nBrinwen hold ? " .. DOTL .. " floor 20 " .. DOTL .. " selected")
            and has(bjoin, "\nCoppegate (bank) hold ? " .. DOTL .. " floor -")
            and not has(bjoin, "bags"), bjoin)
    end

    -- ====================================== [15] QM-214: the + ITEM popup grid
    do
        -- ---- the STATIC half: the builder states no position of its own
        local code
        for _, f in ipairs(files) do
            if f.name:find("UI/Stock.lua", 1, true) then code = f.code end
        end
        local s = code and code:find("local function BuildAdd(page)", 1, true)
        local e = s and code:find("\nend\n", s, true)
        local builder = (s and e) and code:sub(s, e) or ""
        builder = builder:gsub("%-%-[^\n]*", "")   -- prose cannot hide a hit
        local old = { ["-10"] = true, ["-28"] = true, ["-139"] = true,
            ["126"] = true, ["190"] = true }
        local hits = {}
        for num in builder:gmatch("%-?%d+%.?%d*") do
            if old[num] then hits[#hits + 1] = num end
        end
        check("[15] the builder keeps no hand-computed offset (all five old literals gone)",
            #builder > 500 and #hits == 0,
            (#builder) .. " chars of builder, hits=" .. table.concat(hits, ","))

        -- ---- the runtime half: ONE grid, and the height IS the content
        -- The pool is Syndicator's HeldIDs (the fixture's HELD), so a fourth
        -- name carrying the query's letters is added: Copper Band (4444) makes
        -- `er` four matches instead of three.
        local held = {}
        for toon, book in pairs(HELD) do
            local copy = {}
            for id, n in pairs(book) do copy[id] = n end
            held[toon] = copy
        end
        held.Brinwen[4444] = 2
        local ns = world(files, { held = held })
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.Select("Brinwen")
        ns.StockUI.AddOpen()
        local pop = _G.FacteurStockAdd
        local pg = page()
        -- AddLayout REPLACES pop.grid on every pass, so the checks read the
        -- live table (a captured one would answer for the build-time state).
        local function G() return pop.grid or {} end
        check("[15] the popup states ONE grid (pad 12 / gap 8 / field 20 / row 20 / btn 22 / 340 wide)",
            G().pad == 12 and G().gap == 8 and G().field == 20 and G().row == 20
            and G().btn == 22 and G().w == 340 and G().rule == 1,
            ("pad=%s gap=%s field=%s row=%s btn=%s w=%s rule=%s"):format(
                tostring(G().pad), tostring(G().gap), tostring(G().field),
                tostring(G().row), tostring(G().btn), tostring(G().w), tostring(G().rule)))

        -- The formula is stated HERE, from the pinned numbers and the title's
        -- own line box (Skin's type-scale rule) -- never read back off the
        -- popup, so a fixed backdrop cannot pass by agreeing with itself.
        local function want(rows)
            local skin = ns.Skin
            local line = math.ceil(skin.PhysPx(skin.PX.title) - 1e-9)
            local flags = select(3, pop.title:GetFont())
            local outline = (type(flags) == "string" and flags:find("OUTLINE", 1, true))
                and skin.PhysPx(2) or 0
            return 12 + (line + outline) + 1 + 8 + 20 + 8 + rows * 20 + 8 + 22 + 12
        end

        local h0 = pop:GetHeight()
        check("[15] an empty search is exactly its content tall -- no dead band",
            h0 ~= nil and math.abs(h0 - want(0)) <= 2,
            ("h=%s want=%s"):format(tostring(h0), tostring(want(0))))
        check("[15] ...and the footer's bottom IS the popup's height less POP_PAD",
            G().footerBottom ~= nil and h0 ~= nil and math.abs(G().footerBottom - (h0 - 12)) <= 1,
            ("footer=%s h=%s"):format(tostring(G().footerBottom), tostring(h0)))

        pop.box:Insert("er")   -- Light Leather / Silverleaf / Copper Ore / Copper Band
        local found = ns.StockUI.SearchChanged(pop.box)
        local names = {}
        for i = 1, found do names[i] = pop.resultRows[i].fsName:GetText() end
        check("[15] four matches fill the block (control)", found == 4,
            tostring(found) .. " = " .. table.concat(names, " / "))
        local h4 = pop:GetHeight()
        check("[15] four results grow the popup by exactly four rows",
            h4 ~= nil and math.abs(h4 - want(4)) <= 2,
            ("h=%s want=%s"):format(tostring(h4), tostring(want(4))))
        check("[15] ...and the block stops POP_GAP above the footer",
            math.abs((G().footerBottom - 22 - 8) - (rectOf(pop.resultRows[4]).top + 20)) <= 1,
            ("rowBottom=%s footerTop=%s"):format(
                tostring(rectOf(pop.resultRows[4]).top + 20), tostring(G().footerBottom - 22)))

        -- ---- the footer is ONE grid: three columns, one set of numbers
        local qty, add, close = rectOf(pop.qty), rectOf(pop.add), rectOf(pop.close)
        local function right(r) return r.left + r.w end
        check("[15] the footer columns are pinned (qty right 192 / ADD right 260 / CLOSE right 328)",
            right(qty) == 192 and right(add) == 260 and right(close) == 328,
            ("qty=%s add=%s close=%s"):format(right(qty), right(add), right(close)))
        check("[15] ...the group's right edge IS POP_W - POP_PAD",
            right(close) == 340 - 12 and close.left == 268, tostring(right(close)))
        check("[15] ...ADD and CLOSE are the same size (60 x 22) and share the footer's line",
            add.w == 60 and add.h == 22 and close.w == 60 and close.h == 22
            and qty.top == add.top and add.top == close.top and qty.h == 22,
            ("add=%sx%s close=%sx%s"):format(tostring(add.w), tostring(add.h),
                tostring(close.w), tostring(close.h)))

        -- ---- a click is VISIBLE, and ADD knows about it
        local row2 = pop.resultRows[2]
        check("[15] row 2 is a real result before the click (control)",
            row2 ~= nil and row2:IsShown() == true and row2.__id ~= nil,
            row2 and tostring(row2.__id))
        local id2, name2 = row2 and row2.__id, row2 and row2.__name
        click(row2)
        check("[15] a click shows the picked row with THAT item's name and id",
            pop.pickRow:IsShown() == true and pop.pickName:GetText() == name2
            and pop.pickId:GetText() == ("<" .. tostring(id2) .. ">"),
            tostring(pop.pickName:GetText()) .. " / " .. tostring(pop.pickId:GetText()))
        check("[15] ...the search line and the whole result block are gone",
            pop.box:IsShown() == false and G().rows == 0
            and pop.resultRows[1]:IsShown() == false)
        check("[15] ...and ADD is enabled", pop.add:IsEnabled() == true)
        local hp = pop:GetHeight()
        check("[15] ...and the popup shrinks back to the one slot",
            hp ~= nil and math.abs(hp - want(0)) <= 2,
            ("h=%s want=%s"):format(tostring(hp), tostring(want(0))))

        -- ---- the keyboard survives the PICKED state. PickResult HIDES the field
        -- and clears its focus, so the popup must answer ESCAPE / ENTER itself --
        -- the Escape pin below only exercises the SEARCH state and cannot see
        -- this one.
        fire(pop, "OnKeyDown", "ESCAPE")
        check("[15] Escape closes the popup from the PICKED state (popup key path)",
            pop:IsShown() == false)
        ns.StockUI.AddOpen()
        pop.box:Insert("er")
        ns.StockUI.SearchChanged(pop.box)
        click(pop.resultRows[2])
        local keyId = pop.picked
        local wrote, wroteToon, wroteId = 0, nil, nil
        local realFloorKey = ns.StockUI.AddFloor
        ns.StockUI.AddFloor = function(toon, id)
            wrote = wrote + 1
            wroteToon, wroteId = toon, id
            return true
        end
        fire(pop, "OnKeyDown", "ENTER")
        ns.StockUI.AddFloor = realFloorKey
        check("[15] Enter submits from the PICKED state (ADD's own write path)",
            keyId ~= nil and wrote == 1 and wroteId == keyId and wroteToon == "Brinwen"
            and pop:IsShown() == false,
            ("id=%s wrote=%s to=%s"):format(tostring(keyId), tostring(wroteId), tostring(wroteToon)))

        -- ...and the field keeps priority while it is typing (one Enter, one write)
        ns.StockUI.AddOpen()
        pop.box:Insert("er")
        ns.StockUI.SearchChanged(pop.box)
        pop.box:SetFocus()
        local submits = 0
        local realSubmit = ns.StockUI.AddSubmit
        ns.StockUI.AddSubmit = function(...)
            submits = submits + 1
            return realSubmit(...)
        end
        fire(pop, "OnKeyDown", "ENTER")
        ns.StockUI.AddSubmit = realSubmit
        pop.box:ClearFocus()
        check("[15] ...and the popup stands down while the field has focus (no double submit)",
            submits == 0 and pop:IsShown() == true, tostring(submits))

        click(pop.resultRows[2])
        click(pop.pickClear)
        check("[15] the x ghost goes back to searching: field back, pick gone",
            pop.box:IsShown() == true and pop.pickRow:IsShown() == false and pop.picked == nil)
        check("[15] ...and ADD is disabled again", pop.add:IsEnabled() == false)

        -- ---- nothing picked: the refusal is named BEFORE the press
        ns.StockUI.AddClose()
        ns.StockUI.AddOpen()
        local tips = hoverTip(pop.add)
        check("[15] nothing picked: ADD's tooltip says `pick an item first`",
            #tips == 1 and tips[1] == "pick an item first", table.concat(tips, " | "))
        local okAdd, whyAdd = ns.StockUI.AddSubmit()
        check("[15] ...and the press refuses with the same words",
            okAdd == false and whyAdd == "pick an item first",
            tostring(okAdd) .. " / " .. tostring(whyAdd))
        local calls = 0
        local realFloor = ns.StockUI.AddFloor
        ns.StockUI.AddFloor = function(...)
            calls = calls + 1
            return realFloor(...)
        end
        fire(pop.qty, "OnEnterPressed")
        check("[15] Enter in the qty field writes nothing (AddFloor never called)",
            calls == 0 and ns.db.stock.brinwen["3322"] == nil, tostring(calls))
        ns.StockUI.AddFloor = realFloor

        -- ---- the power path: a TYPED id is a ready ADD, and the tooltip says so
        pop.box:Insert("3322")
        ns.StockUI.SearchChanged(pop.box)
        check("[15] a typed item id enables ADD without a click",
            pop.add:IsEnabled() == true)
        local tipsReady = hoverTip(pop.add)
        check("[15] ...and its tooltip names the item it would write",
            #tipsReady == 1 and tipsReady[1]:find("add a floor for ", 1, true) == 1,
            table.concat(tipsReady, " | "))
        pop.box:SetText("")
        ns.StockUI.SearchChanged(pop.box)
        check("[15] ...and an emptied field disables it again", pop.add:IsEnabled() == false)

        -- ---- a typed NAME is a ready ADD too (round 1 shipped it disabled while
        -- the press wrote): the tooltip names the query and Enter resolves it.
        pop.box:SetText("Soulbound Plate")
        ns.StockUI.SearchChanged(pop.box)
        check("[15] a typed item NAME enables ADD (the press resolves it)",
            pop.add:IsEnabled() == true and #(pop.results or {}) == 1,
            tostring(pop.add:IsEnabled()) .. " / rows=" .. tostring(#(pop.results or {})))
        local tipsName = hoverTip(pop.add)
        check("[15] ...and its tooltip names the query it would resolve",
            #tipsName == 1 and tipsName[1] == "add a floor for Soulbound Plate",
            table.concat(tipsName, " | "))
        local nameCalls, nameId = 0, nil
        local realFloorName = ns.StockUI.AddFloor
        ns.StockUI.AddFloor = function(_, id)
            nameCalls = nameCalls + 1
            nameId = id
            return true
        end
        fire(pop.box, "OnEnterPressed")
        ns.StockUI.AddFloor = realFloorName
        check("[15] ...and Enter resolves the NAME and submits (Enter IS ADD)",
            nameCalls == 1 and nameId == 3322 and pop:IsShown() == false,
            ("calls=%s id=%s"):format(tostring(nameCalls), tostring(nameId)))
        ns.StockUI.AddOpen()   -- an open, empty popup for the player's Enter path

        -- ---- Enter still submits, and the write is the same one
        pop.box:Insert("soul")
        ns.StockUI.SearchChanged(pop.box)
        check("[15] a result row says what he holds (`have 1` for Soulbound Plate)",
            pop.resultRows[1].fsHave:GetText() == "have 1",
            tostring(pop.resultRows[1].fsHave:GetText()))
        click(pop.resultRows[1])
        fire(pop.box, "OnEnterPressed")
        local rec = ns.db.stock.brinwen["3322"]
        check("[15] Enter in the search field still submits, and AddFloor's write is untouched",
            rec ~= nil and rec.hold == 20 and pop:IsShown() == false,
            ("rec=%s shown=%s"):format(type(rec), tostring(pop:IsShown())))

        -- ---- the popover's two exits
        ns.StockUI.AddOpen()
        check("[15] + ITEM reopens after the add", pop:IsShown() == true)
        fire(pop.box, "OnEscapePressed")
        check("[15] Escape still closes the popup, and the page stays up",
            pop:IsShown() == false and pg:IsShown() == true)
        ns.StockUI.AddOpen()
        check("[15] ...the outside-click catcher is up with it",
            pop.catcher ~= nil and pop.catcher:IsShown() == true)
        fire(pop.catcher, "OnMouseDown")
        check("[15] a click outside closes the popup", pop:IsShown() == false)

        -- ---- the page's own door is untouched
        local door = byLabel(pg, "+ ITEM")
        click(door)
        check("[15] the page's + ITEM button still opens the popup",
            door ~= nil and pop:IsShown() == true)

        -- ---- the popup never hangs past the page's bottom edge
        pop.box:Insert("er")
        ns.StockUI.SearchChanged(pop.box)
        ns.StockUI.Relayout(pg, 620, 560)
        local pt = (rawget(pop, "__pts") or {})[1]
        local top = -(tonumber(pt and pt[5]) or 0)
        local bottom = top + (pop:GetHeight() or 0)
        check("[15] in a 620x560 page the popup ends at least POP_PAD above the bottom",
            bottom <= 560 - 12, ("top=%s bottom=%s"):format(top, bottom))
        ns.StockUI.Relayout(pg, 620, 240)
        local pt2 = (rawget(pop, "__pts") or {})[1]
        local top2 = -(tonumber(pt2 and pt2[5]) or 0)
        local bottom2 = top2 + (pop:GetHeight() or 0)
        check("[15] a page too short moves the popup UP instead of cutting it off",
            top2 < 62 and bottom2 <= 240 - 12,
            ("top=%s bottom=%s"):format(top2, bottom2))
    end

    -- ================== [15] QM-218: the summary line starts at the page's edge
    -- The template's own FontString default is CENTER, so this line drew ~70 px
    -- indented while the SAME summary on ORDERS and the ITEMS summary start at
    -- the page's left edge -- switching tabs shifted the numbers sideways. The
    -- check pins the justification AND the anchor, because either one alone
    -- leaves the indent reproducible.
    do
        local ns = world(files)
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        local p = page()
        local hdr
        walk(p, function(w)
            if rawget(w, "__kind") == "FontString" then
                local t = w:GetText()
                if type(t) == "string" and t:find("per-toon floors", 1, true) then hdr = w end
            end
        end)
        local pt = nil
        if hdr then
            local arr = rawget(hdr, "__pts") or rawget(hdr, "__points") or {}
            local a = arr[1]
            if a then
                if a[1] ~= nil then pt = { [4] = tonumber(a[4]) or 0 }
                else pt = { [4] = tonumber(a.x) or 0 } end
            end
        end
        check("[15] the STOCK summary is LEFT-justified at the page's own left edge",
            hdr ~= nil and rawget(hdr, "__justifyH") == "LEFT" and pt and tonumber(pt[4]) == 12,
            ("justifyH=%s x=%s"):format(tostring(hdr and rawget(hdr, "__justifyH")),
                tostring(pt and pt[4])))
    end

    -- ============================ [16] QM-227: the footer wraps and its box is reserved
    -- The player saw the footer sentence cut mid-word at the panel's minimum
    -- width ("...blank or REMOVE drops", QM-225 evidence). QM-227 wraps it at
    -- the LIVE width and reserves the MEASURED box in the row window, so the
    -- second line can never sit on the last row. The footer's own bottom inset
    -- came down from 16 to 8 in round 2: a 22-unit box at the player's 0.64 put
    -- its top 4 units inside the BUY line (see (5)). Two fixtures: the panel's
    -- minimum width at the live page height (the whole sentence, no clip), and
    -- a two-line footer on a shorter page, where the reserved box decides
    -- whether the 8th row may be drawn at all. NOTE: both are STRESS fixtures
    -- below the real floor -- the window's minimum is 620x560, i.e. a 594-unit
    -- table on a 497-tall page; a 240-wide table and a 430-tall page cannot
    -- happen on screen and exist only to drive the wrap and the reserve.
    do
        local function anchor(w)
            local p = ((rawget(w, "__pts") or rawget(w, "__points") or {})[1])
            if type(p) ~= "table" then return nil end
            local point = p[1] or p.pt
            local y = tonumber(p[5] or p.y) or 0
            return point, y
        end
        local SENT = "click a row to set his floor " .. DOT
            .. " hover for the timing rule and every character's stock " .. DOT
            .. " blank or REMOVE drops it"
        local EIGHT = { [2589] = { hold = 10 }, [2770] = { hold = 10 }, [765] = { hold = 10 },
            [2318] = { hold = 10 }, [3322] = { hold = 10 }, [4976] = { hold = 10 },
            [3333] = { hold = 10 }, [4444] = { hold = 10 } }
        local ns = world(files, { scale = 0.64, stock = { brinwen = EIGHT } })
        ns.Main:Toggle()
        ns.Tabs.Select("stock")
        ns.StockUI.Select("Brinwen")
        local p = page()
        local function footerFS()
            local found
            walk(p, function(w)
                if not found and rawget(w, "__kind") == "FontString" then
                    local t = w:GetText()
                    if type(t) == "string" and t:find("click a row to set his floor", 1, true) then
                        found = w
                    end
                end
            end)
            return found
        end
        local function drawnRow(i)
            local row = findButton(p, function(w) return rawget(w, "__index") == i end)
            if not row then return nil end
            local _, y = anchor(row)
            if y == nil then return nil end
            local top = -y
            return top + (tonumber((rawget(row, "__size") or {})[2]) or 38)
        end

        -- (1) the panel's MINIMUM WIDTH, at the live page height: the sentence
        -- is drawn whole, wrapped, and no line overruns the table
        ns.StockUI.Relayout(p, 240 + 2 * 12, ns.Tabs.PAGE_H)
        local fs = footerFS()
        local w1 = ns.StockUI.Window()
        local drawnText = fs and fs:GetText() or ""
        check("[16] the footer draws the WHOLE sentence, wording unchanged",
            fs ~= nil and (drawnText:gsub("\n", " ")) == SENT, drawnText)
        check("[16] ...broken into the 4 lines its box reserved (explicit breaks)",
            select(2, drawnText:gsub("\n", "")) == 3, drawnText)
        check("[16] ...wrapped at the table's 240-unit floor: every line fits",
            w1.tableW == 240 and w1.footerFits == true and w1.footerLines == 4
                and w1.footerInk <= 240 + 0.001,
            ("tableW=%s lines=%s widest=%.1f fits=%s box=%.1f"):format(tostring(w1.tableW),
                tostring(w1.footerLines), tonumber(w1.footerInk) or -1,
                tostring(w1.footerFits), tonumber(w1.footerBox) or -1))
        -- (footerFits is a single-word guard -- by construction the limit is
        -- width-2, so only a word wider than the line can fail it. The anti-clip
        -- evidence is the widest-ink number above and the render, not `fits`.)
        check("[16] ...and the box is the measured 4 x 11 physical-pixel lines",
            math.abs((w1.footerBox or 0) - 44) < 1e-6, tostring(w1.footerBox))
        check("[16] the footer keeps its own BOTTOMLEFT (12, 8) anchor",
            fs ~= nil and select(1, anchor(fs)) == "BOTTOMLEFT" and select(2, anchor(fs)) == 8,
            fs and ("%s,%s"):format(tostring(select(1, anchor(fs))), tostring(select(2, anchor(fs)))))
        -- (2) the row window reserved that box: its bottom is the footer's top
        -- less one gap, and the last DRAWN row still stands above it
        local top = ns.Tabs.PAGE_H - 8 - (w1.footerBox or 0)
        check("[16] the row window's bottom is the footer's top less the 4-unit gap",
            math.abs((w1.footerTop or -1) - top) < 1e-6
                and math.abs((w1.height or -1) - (top - 4 - 82)) < 1e-6,
            ("footerTop=%s want=%s height=%s"):format(tostring(w1.footerTop),
                tostring(top), tostring(w1.height)))
        local last1 = drawnRow(w1.drawn or 0)
        check("[16] ...so at the minimum width the last row clears the footer",
            last1 ~= nil and last1 <= (w1.footerTop or 0) - 4 + 1e-6,
            ("last=%s footerTop=%s"):format(tostring(last1), tostring(w1.footerTop)))

        -- (3) the LIVE 594-unit width: the sentence is two lines, broken at its
        -- own "·" separator. A pure word-greedy wrap of a sentence that
        -- overflows by a hair pushes ONE word ("it") alone onto line 2 -- a
        -- cosmetic leftover of its own (QM-227 evidence, after/page-stock.png).
        ns.StockUI.Relayout(p, 594 + 2 * 12, ns.Tabs.PAGE_H)
        local fs3 = footerFS()
        local w3 = ns.StockUI.Window()
        local t3 = (fs3 and fs3:GetText()) or ""
        local first3, second3 = t3:match("^(.-)\n(.*)$")
        check("[16] at the live width the sentence breaks at its own separators",
            w3.footerLines == 2 and w3.footerFits == true
                and first3 ~= nil and first3:sub(-#DOT) == DOT
                and second3 == "blank or REMOVE drops it",
            ("lines=%s text=%q"):format(tostring(w3.footerLines), t3))

        -- (4) a TWO-LINE footer on a page short enough that 8 rows no longer
        -- fit: the reserved box is what hides the 8th row
        ns.StockUI.Relayout(p, 500 + 2 * 12, 430)
        local w2 = ns.StockUI.Window()
        check("[16] a two-line footer reserves 22 units at a 500-unit table",
            w2.footerLines == 2 and math.abs((w2.footerBox or 0) - 22) < 1e-6,
            ("lines=%s box=%s"):format(tostring(w2.footerLines), tostring(w2.footerBox)))
        check("[16] ...and on a 430-tall page that is 7 rows, not 8",
            w2.fit == 7 and w2.drawn == 7,
            ("fit=%s drawn=%s footerTop=%s"):format(tostring(w2.fit), tostring(w2.drawn),
                tostring(w2.footerTop)))
        local last2 = drawnRow(w2.drawn or 0)
        check("[16] ...the 7th row's bottom clears the footer's top",
            last2 ~= nil and last2 <= (w2.footerTop or 0) - 4 + 1e-6,
            ("last=%s footerTop=%s"):format(tostring(last2), tostring(w2.footerTop)))
        local eighth = findButton(p, function(w) return rawget(w, "__index") == 8 end)
        check("[16] ...and the 8th row is not drawn (it would sit under the footer)",
            eighth ~= nil and eighth:IsShown() == false,
            tostring(eighth and eighth:IsShown()))
        -- the buyer line above keeps its own place and rules
        local buy
        walk(p, function(w)
            if not buy and rawget(w, "__kind") == "FontString" then
                local t = w:GetText()
                if type(t) == "string" and t:find("BUY list is the bank alt's", 1, true) then buy = w end
            end
        end)
        check("[16] the buyer line above keeps its BOTTOMLEFT (12, 34) place",
            buy ~= nil and select(1, anchor(buy)) == "BOTTOMLEFT" and select(2, anchor(buy)) == 34,
            buy and ("%s,%s"):format(tostring(select(1, anchor(buy))), tostring(select(2, anchor(buy)))))

        -- (5) ROUND 2: the wrapped footer's TOP must never reach the BUY line's
        -- box. The box is SCALE-DEPENDENT (2 x 11 UI at 0.64, 2 x 7 at 1.0), and
        -- with the old 16-unit inset its top sat at 16 + 22 = 38 -- four units
        -- INSIDE BUY's box, anchored at 34 -- at the player's own scale only
        -- (at 1.0 it was 30 and clear). No check compared the two, and the
        -- render is what caught it. The inset is 8 now; pin the arithmetic at
        -- BOTH scales so neither can drift back into the other. (The emulator's
        -- width model folds uiScale into the glyph metrics, so at 1.0 the
        -- fixture measures the sentence on ONE line -- that scale pins the
        -- one-line clearance, 0.64 pins the two-line box; the real client's
        -- GetStringWidth is scale-free and would wrap to 2 lines at both.)
        for _, sc in ipairs({ 0.64, 1.0 }) do
            local nsx = world(files, { scale = sc, stock = { brinwen = EIGHT } })
            nsx.Main:Toggle()
            nsx.Tabs.Select("stock")
            nsx.StockUI.Select("Brinwen")
            local px1 = page()
            nsx.StockUI.Relayout(px1, 594 + 2 * 12, nsx.Tabs.PAGE_H)
            local wx = nsx.StockUI.Window()
            local buyY
            walk(px1, function(w)
                if buyY == nil and rawget(w, "__kind") == "FontString" then
                    local t = w:GetText()
                    if type(t) == "string" and t:find("BUY list is the bank alt's", 1, true) then
                        buyY = select(2, anchor(w))
                    end
                end
            end)
            check(("[16] at uiScale %.2f the BUY line's box clears the wrapped footer"):format(sc),
                buyY ~= nil and wx.footerTop ~= nil
                    and (wx.footerTop + 1e-6) >= ((nsx.Tabs.PAGE_H - buyY) + 4),
                ("buy=%s footerTop=%s box=%s lines=%s"):format(tostring(buyY),
                    tostring(wx.footerTop), tostring(wx.footerBox), tostring(wx.footerLines)))
        end
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("stockux failures: " .. failures) end
end

_G.RUN = run
