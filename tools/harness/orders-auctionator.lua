-- orders-auctionator.lua -- QM-081 evidence: the ORDERS tab writes ONE
-- Auctionator shopping list (`Facteur orders`, Logic/Auctionator.lua).
--
-- Run after harness.lua (it replaces RUN, so it runs on its own):
--   cd tools/harness && node run.js <addonDir> harness.lua orders-auctionator.lua
--
-- What is pinned, section by section:
--   [1] acceptance 1: three open orders over TWO distinct items -> exactly one
--       list named `Facteur orders`, two entries, sorted, and every list the
--       player already had is byte-identical (same records, same order, same
--       items, same isTemporary).
--   [2] acceptance 2: re-running the sync changes NOTHING (idempotent: same
--       records in the same order) and a 4th item lands in its sorted place at
--       the end of the list.
--   [3] acceptance 3: cancelling an order drops its item; cancelling every order
--       removes our list entirely and leaves the player's lists alone.
--   [4] acceptance 4: AUCTIONATOR_SHOPPING_LISTS nil at load -> the sync creates
--       the table and writes one list, no error (the load-order case).
--   [5] acceptance 5: Auctionator absent -> the button is disabled and says
--       `Auctionator not installed`, the sync writes NOTHING (the table is not
--       even created) and the missing-api count does not move.
--   [6] acceptance 6: the copy button yields `Facteur orders^item1^item2`, and
--       Auctionator's documented batch format parses it back to the same list.
--   [7] acceptance 7: an item the client cannot name yet is NOT written; it is
--       reported as `name pending`, and GET_ITEM_INFO_RECEIVED resolves it.
--   [8] the flag: with flags.orders off the module writes nothing at all.
--   [9] fail closed: a saved table that is not { name, items } -> nothing is
--       written, nothing is touched, and the refusal names the record.
--  [10] the UI: label, the honesty sentence, and the EventBus refresh.
--
-- Mutants this suite is written to kill (tools/harness/mutate-orders-auctionator.py):
--   A  the sync deletes or edits ANOTHER list (the record is found by position,
--      not by our name)
--   B  duplicates accumulate per sync (always insert, never reuse ours)
--   C  the unresolved item written as `item:<id>` (a name that cannot match)
--   D  quantity expressed by repeating the name (five identical rows to buy)
--   E  an error (or a write) when Auctionator is missing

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
    _G.AUCTIONATOR_SHOPPING_LISTS = nil
end

local frames = {}
local chat = {}
local clipped = {}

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
        return w
    end)
end

-- QM-086: ONE load funnel (harness.lua's LoadFile). It names a file that
-- throws OR that loads and defines no module, and marks the run failed; the
-- fallback keeps the same contract for a suite run without harness.lua.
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

local ARROW = 2515           -- Sharp Arrow (declared below)
local CLOTH = 2589           -- Linen Cloth (harness fixture)
local HERB = 765             -- Silverleaf (harness fixture)
local UNKNOWN = 99999        -- nothing in the client's item cache

--- The client's item cache: the harness's own items plus Sharp Arrow at a 200
--- stack. `opts.named` adds an id the cache answers only after the event.
local function withArrows(files, opts)
    local real = _G.C_Item and _G.C_Item.GetItemInfo
    override("C_Item.GetItemInfo", function(id)
        id = tonumber(id)
        if id == ARROW then
            return "Sharp Arrow", "|cff9d9d9d|Hitem:2515::::::::::|h[Sharp Arrow]|h|r",
                1, 1, 1, "Projectile", "Arrow", 200, "", "icon", 1, 6, 3, 0, 0, 0, false, ""
        end
        if opts and opts.named then
            for _, pair in ipairs(opts.named) do
                if id == pair[1] then return pair[2], nil, 1, 1, 1, "Misc", "Junk", 1, "", "icon" end
            end
        end
        return real(id)
    end)
end

--- An Auctionator-shaped EventBus, straight off its source
--- (Source/Utilities/EventBusMixin.lua): Fire ERRORS for an unregistered source,
--- so a notify path that forgot RegisterSource fails here exactly as it would in
--- the client. `fired` records what a listener would have seen.
local function Bus()
    local bus = { sources = {}, fired = {} }
    function bus:RegisterSource(src, name) self.sources[src] = name end
    function bus:UnregisterSource(src) self.sources[src] = nil end
    function bus:Fire(src, event, arg)
        if self.sources[src] == nil then
            error("All sources must be registered (" .. tostring(event) .. ")", 0)
        end
        self.fired[#self.fired + 1] = { event = event, arg = arg }
    end
    return bus
end

--- One world. `opts`:
---   flag    ns.db.flags.orders before the load (nil = off)
---   stock   ns.db.stock rows (the orders)
---   lists   AUCTIONATOR_SHOPPING_LISTS as saved (nil = never written)
---   auc     Auctionator's globals are present ("loaded")
---   exists  the client knows the addon but its globals are not up yet
---   named   { {id, name}, ... } the item cache can answer
---   bank    the bank alt (default Coppegate)
local function world(files, opts)
    opts = opts or {}
    reset()
    frames = {}
    chat = {}
    clipped = {}
    instrument()
    override("C_ChatInfo", { Print = function(t) chat[#chat + 1] = tostring(t) end })
    override("CopyToClipboard", function(text) clipped[#clipped + 1] = tostring(text); return true end)
    withArrows(files, opts)

    if opts.exists then
        override("C_AddOns", {
            DoesAddOnExist = function(name) return name == "Auctionator" end,
            IsAddOnLoaded = function(name) return false end,
            GetAddOnMetadata = function(name, key)
                if name == "Auctionator" and key == "Version" then return "357" end
                return nil
            end,
        })
    end
    if opts.auc then
        local bus = Bus()
        override("AUCTIONATOR_SHOPPING_LISTS", opts.lists)
        _G.Auctionator = {
            Shopping = {
                Events = {
                    ListMetaChange = "shopping list meta change",
                    ListItemChange = "shopping list item change",
                },
            },
            EventBus = bus,
        }
        _G.__bus = bus
    end

    local db = { flags = opts.flag and { orders = true } or nil }
    if opts.stock then db.stock = opts.stock end
    _G.FacteurDB = db

    local ns = loadFresh(files)
    ns.db.roles = { bank = opts.bank or "Coppegate" }
    ns.db.known = { Nocturne = true, Coppegate = true }
    return ns
end

-- ------------------------------------------------------------------ readers
local function kids(w) return rawget(w, "__children") or {} end
local function walk(w, fn)
    fn(w)
    for _, k in ipairs(kids(w)) do walk(k, fn) end
end
local function findButton(root, pred)
    local found
    walk(root, function(w)
        if not found and rawget(w, "__kind") == "Button" and pred(w) then found = w end
    end)
    return found
end
local function labelOf(w)
    return w.label and w.label.GetText and w.label:GetText()
end
local function aucButton(ns)
    local page = ns.OrdersUI.Frame()
    if not page then return nil end
    return findButton(page, function(w)
        local t = labelOf(w)
        return type(t) == "string" and t:lower():sub(1, 11) == "auctionator"
    end)
end

--- Every list as SAVED, one string: order, names, items, isTemporary. Two equal
--- strings = the player's saved table is byte-identical.
local function Serialize(lists)
    if type(lists) ~= "table" then return "<none>" end
    local parts = {}
    for i = 1, #lists do
        local rec = lists[i]
        local items = {}
        local recItems = type(rec) == "table" and rec.items or nil
        if type(recItems) == "table" then
            for j = 1, #recItems do items[j] = tostring(recItems[j]) end
        end
        parts[#parts + 1] = ("%s{%s}[%s]%s"):format(
            tostring(type(rec) == "table" and rec.name or rec),
            tostring(type(recItems) == "table" and #recItems or "-"),
            table.concat(items, ","),
            tostring(type(rec) == "table" and rec.isTemporary))
    end
    return table.concat(parts, "|")
end

--- Our record as a reader of the SAVED table sees it, or nil.
local function Ours(lists)
    if type(lists) ~= "table" then return nil end
    for i = 1, #lists do
        if type(lists[i]) == "table" and lists[i].name == "Facteur orders" then return lists[i], i end
    end
    return nil
end
local function Items(lists)
    local rec = Ours(lists)
    if not rec then return {} end
    return rec.items
end
--- How many records carry our name: 1 is the invariant, 2+ is the duplicate bug.
local function CountOurs(lists)
    local n = 0
    if type(lists) ~= "table" then return n end
    for i = 1, #lists do
        if type(lists[i]) == "table" and lists[i].name == "Facteur orders" then n = n + 1 end
    end
    return n
end
local function Joined(items) return table.concat(items or {}, "^") end

--- The player's pre-existing lists: two, deliberately unsorted on the items so a
--- rewrite would show.
local function fixtureLists()
    return {
        { name = "My mats", items = { "Silverleaf", "Copper Ore" }, isTemporary = false },
        { name = "Zeta", items = { "Linen Cloth" }, isTemporary = false },
    }
end

--- Auctionator.Shopping.Lists.BatchImportFromString's own behaviour, as
--- installed (Source/Shopping/ImportExport.lua): the first field is the list
--- name, every other field one item.
local function ImportBatch(text)
    text = tostring(text or "")
    local name, rest = text:match("^([^%^]*)(.*)$")
    local items = {}
    for item in (rest or ""):gmatch("%^([^%^]*)") do items[#items + 1] = item end
    return name, items
end

local function order(ns, toon, item, qty)
    return ns.Orders.Add(toon or "Nocturne", item, qty)
end

-- ===========================================================================
local function run(files)
    -- ============================================ [1] acceptance 1: one list
    do
        local before = fixtureLists()
        local ns = world(files, { flag = true, auc = true, exists = true, lists = before })
        ns.Main:Toggle()
        local snapshot = Serialize(_G.AUCTIONATOR_SHOPPING_LISTS)

        order(ns, "Nocturne", ARROW, 500)
        order(ns, "Nocturne", CLOTH, 10)
        order(ns, "Coppegate", ARROW, 200)        -- same item, another toon

        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[1] the saved table is an array of records",
            type(lists) == "table" and #lists == 3, type(lists) == "table" and #lists)
        local ours, at = Ours(lists)
        check("[1] exactly ONE list is named 'Facteur orders'", ours ~= nil, tostring(ours))
        check("[1] ...and it is the only one we own",
            type(ours) == "table" and #Items(lists) == 2, Joined(Items(lists)))
        check("[1] two DISTINCT items, one entry each (three orders)",
            Joined(Items(lists)) == "Linen Cloth^Sharp Arrow", Joined(Items(lists)))
        check("[1] ...sorted by name (Auctionator's own rule)",
            Items(lists)[1] == "Linen Cloth" and Items(lists)[2] == "Sharp Arrow")
        check("[1] the record sits at its sorted position (before 'My mats')", at == 1, at)
        check("[1] ...and is a permanent list (Auctionator prunes temporary ones)",
            ours and ours.isTemporary == false, ours and tostring(ours.isTemporary))

        -- the player's lists: byte-identical (records, order, items, temporary)
        local mine = Serialize(lists)
        local others = mine:gsub("Facteur orders{[^}]*}%[[^%]]*%][^|]*|", "", 1)
        check("[1] the player's other lists are byte-identical",
            others == snapshot, others .. " vs " .. snapshot)
    end

    -- ================================= [2] acceptance 2: idempotent + sorted
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        order(ns, "Nocturne", CLOTH, 10)
        order(ns, "Nocturne", ARROW, 500)
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        local once = Serialize(lists)
        local info = ns.ShopList.Info()
        local writesBefore = info.writes

        local r2 = ns.ShopList.Sync()
        local r3 = ns.ShopList.Sync()
        check("[2] a second sync changes nothing (same records, same order)",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == once,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[2] ...and reports no write", r2.wrote == false and r3.wrote == false,
            tostring(r2.wrote) .. "/" .. tostring(r3.wrote))
        check("[2] ...and neither does the write counter move",
            ns.ShopList.Info().writes == writesBefore,
            ns.ShopList.Info().writes .. " vs " .. writesBefore)
        check("[2] still ONE list after three syncs", #_G.AUCTIONATOR_SHOPPING_LISTS == 3,
            #_G.AUCTIONATOR_SHOPPING_LISTS)
        check("[2] exactly one record named 'Facteur orders' (no duplicates per sync)",
            CountOurs(_G.AUCTIONATOR_SHOPPING_LISTS) == 1,
            CountOurs(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[2] still two entries", #Items(_G.AUCTIONATOR_SHOPPING_LISTS) == 2,
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))

        -- a 4th item sorts to the END of the list
        order(ns, "Nocturne", HERB, 100)
        local items = Items(_G.AUCTIONATOR_SHOPPING_LISTS)
        check("[2] the 4th item is appended at the end of the sorted set",
            #items == 3 and items[3] == "Silverleaf", Joined(items))
        check("[2] ...and the whole list is still sorted",
            Joined(items) == "Linen Cloth^Sharp Arrow^Silverleaf", Joined(items))
    end

    -- ========================================== [3] acceptance 3: cancel
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        order(ns, "Nocturne", ARROW, 500)
        order(ns, "Nocturne", CLOTH, 10)
        order(ns, "Nocturne", HERB, 100)
        check("[3] three items are listed", #Items(_G.AUCTIONATOR_SHOPPING_LISTS) == 3,
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))

        ns.Orders.Cancel("Nocturne", CLOTH)
        check("[3] a cancelled order's item leaves the list",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)) == "Sharp Arrow^Silverleaf",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))
        check("[3] ...and only that item leaves", #Items(_G.AUCTIONATOR_SHOPPING_LISTS) == 2)

        ns.Orders.Cancel("Nocturne", ARROW)
        ns.Orders.Cancel("Nocturne", HERB)
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[3] with no open order the list is GONE", Ours(lists) == nil,
            Serialize(lists))
        check("[3] ...and the player's lists remain, byte-identical",
            Serialize(lists) == Serialize(fixtureLists()), Serialize(lists))
    end

    -- ========== [3] a bag reading that FILLS an order is an order change too
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        order(ns, "Nocturne", ARROW, 500)
        check("[3] the item is listed while the order is open",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)) == "Sharp Arrow",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))
        -- the destination logs in with the whole order in its bags: Observe is
        -- what turns "requested" into "filled", and it must refresh the list
        ns.Orders.Observe({ { entry = { itemID = ARROW, count = 500 } } }, "Nocturne", 1000)
        local row = ns.Orders.Deficits(nil, { state = "all" })[1]
        check("[3] the reading fills the order", row and row.state == "filled",
            row and row.state)
        check("[3] ...and a filled order leaves the list (no click involved)",
            Ours(_G.AUCTIONATOR_SHOPPING_LISTS) == nil, Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
    end

    -- ====================== [4] acceptance 4: the table does not exist yet
    do
        -- Auctionator is installed but has not initialised its saved variables
        -- (the load-order case the card calls out): no globals, no table.
        local ns = world(files, { flag = true, exists = true, lists = nil })
        check("[4] the saved table starts nil", _G.AUCTIONATOR_SHOPPING_LISTS == nil)
        ns.Main:Toggle()
        local ok, err = pcall(order, ns, "Nocturne", ARROW, 500)
        check("[4] adding an order does not error", ok, err)
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[4] the sync CREATES the saved table", type(lists) == "table", type(lists))
        check("[4] ...with one list named 'Facteur orders'",
            type(lists) == "table" and #lists == 1 and lists[1].name == "Facteur orders",
            Serialize(lists))
        check("[4] ...holding the one item", Joined(Items(lists)) == "Sharp Arrow", Joined(Items(lists)))
        check("[4] no error reached the client", ns.CallStats().errors == 0, ns.CallStats().errors)
    end

    -- ============================ [5] acceptance 5: Auctionator is absent
    do
        local ns = world(files, { flag = true, lists = nil })
        ns.Main:Toggle()
        local missingBefore = ns.CallStats().missing
        local ok, err = pcall(order, ns, "Nocturne", ARROW, 500)
        check("[5] adding an order does not error without Auctionator", ok, err)
        check("[5] the sync wrote nothing", _G.AUCTIONATOR_SHOPPING_LISTS == nil,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[5] ...and created no table for an addon that is not installed",
            rawget(_G, "AUCTIONATOR_SHOPPING_LISTS") == nil)

        local info = ns.OrdersUI.Info()
        check("[5] the button is DISABLED", info.aucEnabled == false, tostring(info.aucEnabled))
        check("[5] ...and says 'Auctionator not installed'",
            info.auc == "Auctionator not installed", tostring(info.auc))

        -- the player's click on the disabled button does nothing at all
        local btn = aucButton(ns)
        local clicked = btn and pcall(btn.Click, btn)
        check("[5] clicking the disabled button is a no-op",
            clicked and _G.AUCTIONATOR_SHOPPING_LISTS == nil and #clipped == 0,
            tostring(#clipped))
        check("[5] the missing-api count did not move",
            ns.CallStats().missing == missingBefore,
            ns.CallStats().missing .. " vs " .. missingBefore)
        check("[5] no error was recorded either", ns.CallStats().errors == 0, ns.CallStats().errors)
    end

    -- ===================== [6] acceptance 6: the copyable batch string
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        order(ns, "Nocturne", ARROW, 500)
        order(ns, "Nocturne", CLOTH, 10)
        local text = ns.ShopList.String()
        check("[6] the string is 'Facteur orders^item^item' in sorted order",
            text == "Facteur orders^Linen Cloth^Sharp Arrow", text)

        -- Auctionator's own parser takes it back to the same list
        local name, items = ImportBatch(text)
        check("[6] their batch parser reads the list name", name == "Facteur orders", name)
        check("[6] ...and the same items, in the same order",
            Joined(items) == Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)),
            Joined(items))

        -- the player path: the header button SHOWS it selected (2026-12-05: the real client refused the
        -- addon's CopyToClipboard -- ADDON_ACTION_FORBIDDEN -- so the player presses Ctrl+C)
        local btn = aucButton(ns)
        check("[6] the AUCTIONATOR button exists", type(btn) == "table")
        local okClick, errClick = pcall(btn.Click, btn)
        local info = ns.OrdersUI.Info()
        check("[6] clicking it opens the copy popup", okClick and info.copy == true,
            tostring(errClick) .. " :: copy=" .. tostring(info.copy))
        check("[6] ...holding exactly the batch string", info.copyText == text, tostring(info.copyText))
        local focused, highlighted
        walk(ns.OrdersUI.Frame(), function(w)
            if rawget(w, "__kind") == "EditBox" and w:GetText() == text then
                focused, highlighted = w:HasFocus(), rawget(w, "__highlighted")
            end
        end)
        check("[6] ...focused, with THAT text selected (Ctrl+C takes it)",
            focused == true and highlighted == text, tostring(focused) .. " :: " .. tostring(highlighted))
        check("[6] ...and the restricted clipboard call is NEVER made", #clipped == 0, tostring(#clipped))
        check("[6] ...and the chat line says it is selected for Ctrl+C, not that it copied",
            has(chat[#chat], "Ctrl+C") and not has(chat[#chat], "copied"), chat[#chat])

        -- a refusing client changes nothing: the call is not made, so there is nothing to refuse
        override("CopyToClipboard", function() error("ADDON_ACTION_FORBIDDEN", 0) end)
        local okAgain = pcall(btn.Click, btn)
        check("[6] ...a clipboard that THROWS cannot break the click either", okAgain and ns.OrdersUI.Info().copy == true)

        -- typing into the box puts the list back, selected: it is a text to take, not a field to edit
        local boxW
        walk(ns.OrdersUI.Frame(), function(w)
            if rawget(w, "__kind") == "EditBox" and w:GetText() == text then boxW = w end
        end)
        if boxW then
            boxW:SetText("garbage")
            local cb = rawget(boxW, "__scripts").OnTextChanged
            if cb then pcall(cb, boxW, true) end
            check("[6] ...typing into it restores the list", boxW:GetText() == text, boxW:GetText())
        else
            check("[6] ...typing into it restores the list", false, "no copy box found")
        end

        -- closing it, and the + ORDER popup taking the corner, both clear the copy popup
        ns.OrdersUI.CopyClose()
        check("[6] ...CLOSE hides it", ns.OrdersUI.Info().copy == false)
        pcall(btn.Click, btn)
        ns.OrdersUI.AddOpen()
        check("[6] ...opening + ORDER closes it (they share the corner)",
            ns.OrdersUI.Info().copy == false and ns.OrdersUI.Info().add == true)
        ns.OrdersUI.AddClose()

        -- /fac orders list prints the same string
        local slash = _G.SlashCmdList and _G.SlashCmdList["FACTEUR"]
        check("[6] /fac is bound", type(slash) == "function")
        if type(slash) == "function" then
            local said = #chat
            pcall(slash, "orders list")
            local printed
            for i = said + 1, #chat do
                if has(chat[i], "Facteur orders^") then printed = chat[i] end
            end
            check("[6] /fac orders list prints the same string",
                printed ~= nil and has(printed, text), printed)
        end

        -- nothing open (LAST in this block: it cancels the orders the checks above read): no popup,
        -- and the honest sentence -- not "copied", not a clipboard excuse
        for _, r in ipairs({ { "Nocturne", ARROW }, { "Nocturne", CLOTH } }) do
            pcall(ns.Orders.Cancel, r[1], r[2])
        end
        local before = #chat
        pcall(btn.Click, btn)
        check("[6] ...with no open order there is no popup", ns.OrdersUI.Info().copy == false)
        check("[6] ...and it says so",
            #chat > before and has(chat[#chat], "no open orders"), tostring(chat[#chat]))
    end

    -- ==================== [7] acceptance 7: a name the client cannot answer
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        order(ns, "Nocturne", ARROW, 500)
        order(ns, "Nocturne", UNKNOWN, 3)
        local lists = _G.AUCTIONATOR_SHOPPING_LISTS
        check("[7] the unresolved item is NOT written into the list",
            Joined(Items(lists)) == "Sharp Arrow", Joined(Items(lists)))
        check("[7] ...no 'item:<id>' row anywhere in the saved table",
            not has(Serialize(lists), "item:"), Serialize(lists))
        local info = ns.ShopList.Info()
        check("[7] the module reports it as pending",
            #info.pending == 1 and info.pending[1] == UNKNOWN, #info.pending)
        ns.OrdersUI.Draw()
        local ui = ns.OrdersUI.Info()
        check("[7] the button says '1 name pending'", has(ui.auc, "1 name pending"), ui.auc)

        -- the client learns the name: GET_ITEM_INFO_RECEIVED must retry
        local previousInfo = _G.C_Item.GetItemInfo
        override("C_Item.GetItemInfo", function(id)
            if tonumber(id) == UNKNOWN then
                return "Mystery Relic", nil, 1, 1, 1, "Misc", "Junk", 1, "", "icon"
            end
            return previousInfo(id)
        end)
        local hook = _G.FacteurOrdersAuctionator
        check("[7] the sync hook frame is registered", type(hook) == "table")
        local onEvent = hook and hook.__scripts and hook.__scripts.OnEvent
        check("[7] ...with an OnEvent handler", type(onEvent) == "function")
        pcall(onEvent, hook, "GET_ITEM_INFO_RECEIVED", UNKNOWN, true)
        check("[7] the event resolves the row: it is written with its real name",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)) == "Mystery Relic^Sharp Arrow",
            Joined(Items(_G.AUCTIONATOR_SHOPPING_LISTS)))
        check("[7] ...and nothing is pending any more",
            #ns.ShopList.Info().pending == 0, #ns.ShopList.Info().pending)

        -- an event for an item we do not care about must not touch the list
        local before = Serialize(_G.AUCTIONATOR_SHOPPING_LISTS)
        pcall(onEvent, hook, "GET_ITEM_INFO_RECEIVED", 424242, true)
        check("[7] an unrelated item's event leaves the list alone",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == before)
    end

    -- ===================================== [8] the flag: off = nothing
    do
        local before = Serialize(fixtureLists())
        local ns = world(files, { flag = nil, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        ns.db.stock = { nocturne = { [tostring(ARROW)] = { order = 500, toon = "Nocturne" } } }
        local report = ns.ShopList.Sync()
        check("[8] with the flag off the sync answers 'orders off'",
            report and report.why == "orders off", report and report.why)
        check("[8] ...and writes nothing at all",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == before, Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[8] ...and the write counter stays 0", ns.ShopList.Info().writes == 0,
            ns.ShopList.Info().writes)
    end

    -- ================================ [9] a shape we do not understand
    do
        local weird = { { name = "Weird", items = "not a list" } }
        local before = Serialize(weird)
        local ns = world(files, { flag = true, auc = true, exists = true, lists = weird })
        ns.Main:Toggle()
        order(ns, "Nocturne", ARROW, 500)
        check("[9] an unknown record shape writes NOTHING",
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS) == before,
            Serialize(_G.AUCTIONATOR_SHOPPING_LISTS))
        check("[9] ...the refusal is counted", ns.ShopList.Info().fails >= 1,
            ns.ShopList.Info().fails)
        check("[9] ...and it names the record",
            has(ns.ShopList.Info().why, "record #1"), ns.ShopList.Info().why)
        check("[9] no partial list was created", Ours(_G.AUCTIONATOR_SHOPPING_LISTS) == nil)
        -- the refusal is not silent: the player gets ONE line, not one per scan
        local said = 0
        for _, line in ipairs(chat) do
            if has(line, "nothing was saved") then said = said + 1 end
        end
        check("[9] ...and the player is told once", said == 1, said)
    end

    -- ============================== [10] the UI and the EventBus refresh
    do
        local ns = world(files, { flag = true, auc = true, exists = true, lists = fixtureLists() })
        ns.Main:Toggle()
        ns.Tabs.Select("orders")
        order(ns, "Nocturne", ARROW, 500)
        order(ns, "Nocturne", CLOTH, 10)
        ns.OrdersUI.Draw()
        local ui = ns.OrdersUI.Info()
        check("[10] the button reads 'AUCTIONATOR · 2 items'",
            ui.auc == "AUCTIONATOR \194\183 2 items", ui.auc)
        check("[10] ...and is enabled", ui.aucEnabled == true, tostring(ui.aucEnabled))
        check("[10] the honesty sentence names the limit",
            has(ns.ShopList.TIP, "names only") and has(ns.ShopList.TIP, "counts stay here"),
            ns.ShopList.TIP)
        local btn = aucButton(ns)
        check("[10] the tooltip draws without error",
            btn and ns.OrdersUI.AuctionatorTip(btn) == true)

        -- Auctionator's open Shopping tab refreshes off its EventBus
        local bus = _G.__bus
        check("[10] an item change and a meta change were fired",
            #bus.fired >= 2
            and bus.fired[1].event == "shopping list item change"
            and bus.fired[2].event == "shopping list meta change",
            #bus.fired)
        check("[10] ...both naming our list",
            bus.fired[1].arg == "Facteur orders" and bus.fired[2].arg == "Facteur orders",
            tostring(bus.fired[1].arg))
        check("[10] ...and our event source was released again",
            next(bus.sources) == nil)

        -- the label follows the model on the same draw
        ns.Orders.Cancel("Nocturne", CLOTH)
        ns.OrdersUI.Draw()
        check("[10] a cancel drops the count on the next draw",
            ns.OrdersUI.Info().auc == "AUCTIONATOR \194\183 1 item",
            ns.OrdersUI.Info().auc)
    end

    print(("\norders-auctionator: %d passed, %d failed"):format(passes, failures))
    if failures > 0 then error("orders-auctionator suite: " .. failures .. " failure(s)") end
end

_G.RUN = run
