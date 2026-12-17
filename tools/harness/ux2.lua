-- ux2.lua -- QM-009 evidence: multi-select, the bulk bar, ns.ApplyVerdict and
-- drag-and-drop of UI/Main.lua. Run AFTER harness.lua (strict widget/API stub);
-- it replaces RUN, so it runs on its own:
--
--   node run.js <addonDir> harness.lua ux2.lua
--
-- Every scenario loads the addon into a fresh namespace over a fake bag world.
-- CreateFrame is wrapped (after the addon files load) so the suite can read what
-- the strict stub does not keep: vertex colours, sizes, anchors, strata, drag
-- registration. The suite drives the real handlers (OnMouseDown/OnMouseUp on a
-- row, OnClick on a bulk button, OnDragStart/OnDragStop, OnKeyDown on the
-- window) with the cursor, the modifier keys, the combat flag and the "what is
-- under the mouse" answer stubbed, and reads what was drawn and what
-- Judge:SetOverride was asked to do. It never greps the source.

unpack = unpack or table.unpack

local out = print           -- harness.lua's print; scenarios capture _G.print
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

local function has(text, needle) return type(text) == "string" and text:find(needle, 1, true) ~= nil end

local DOT = "\194\183"

-- ----------------------------------------------------------------- the world
local baseline = {}
for k in pairs(_G) do baseline[k] = true end
local originals = {}

-- A stub entry replaced for one scenario. A dotted name walks the stub table,
-- so a suite plants C_Item.GetItemInfo instead of a bare global the client does
-- not have (wow_api_diff: bare GetItemInfo is NOT AVAILABLE on Forever).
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

local ITEMS = {
    -- QM-034: this keep row used to be a quest item the old Settings switch
    -- revealed. Quest items are never drawn now, so it is a bound trinket that
    -- lands on the same keep row at the same index (the quest rule lives in
    -- qm016.lua). Sorts before "Soulbound Plate", like the old name did.
    [1234] = { name = "Battered Trinket", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 4, bind = 1 },
    [3322] = { name = "Soulbound Plate", classID = 4, sub = 4, ilvl = 40, q = 4, sell = 90, bind = 1,
        equip = "INVTYPE_CHEST" },
    [2318] = { name = "Light Leather", classID = 7, sub = 6, ilvl = 1, q = 1, sell = 2 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
    [2771] = { name = "Tin Ore", classID = 7, sub = 7, ilvl = 1, q = 3, sell = 1 },
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 6 },
    -- QM-200: one 32-stack of the field report's item (Mageweave Bandage), so
    -- the menu's floor note has the player's own numbers to print (32 held, 20
    -- floor, 12 above it).
    [8544] = { name = "Mageweave Bandage", classID = 0, sub = 0, ilvl = 1, q = 1, sell = 1, stack = 32 },
    -- QM-200: the mailbox is a gate the cap pass honours. Same numbers as the
    -- field report's stack, soulbound, so the menu label has a reachable case
    -- where the floor would mail 12 and the rule cannot.
    [8545] = { name = "Soulbound Bandage", classID = 0, sub = 0, ilvl = 1, q = 1, sell = 1,
        stack = 32, bind = 1 },
    [7001] = { name = "Tattered Rag", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 40 },
}
-- A bank alt's bag: 60 ores, every one a different item.
for i = 1, 60 do
    ITEMS[40000 + i] = { name = ("Ore of Test %02d"):format(i), classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 }
end

local pickups = 0           -- C_Container.PickupContainerItem calls (a drag must make none)
-- QM-204: a slot may be a bare item id, or a table `{ id, count, bound }` so one
-- fixture can hold two stacks of the SAME id whose bind state or size differs
-- (the bag plumbing answered "bound" from the ITEMS table, per item id, which
-- cannot express a bound sibling next to an unbound stack).
local function slotAt(contents, bag, slot)
    local e = (contents[bag] or {})[slot]
    if type(e) == "table" then return e.id, e.count, e.bound end
    return e, nil, nil
end
local function installBags(contents)
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
    end
    override("C_Container", {
        GetContainerNumSlots = function(bag) return #(contents[bag] or {}) end,
        GetContainerItemLink = function(bag, slot)
            local id = slotAt(contents, bag, slot)
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            local id, count, bound = slotAt(contents, bag, slot)
            if not id then return nil end
            local it = ITEMS[id]
            if bound == nil then bound = it.bind == 1 end
            return { itemID = id, stackCount = count or it.stack or 1, quality = it.q,
                isBound = bound == true, hasNoValue = it.sell == 0,
                questID = (it.classID == 12) and 1 or nil }
        end,
        PickupContainerItem = function() pickups = pickups + 1 return nil end,
    })
    override("C_Item.GetItemInfo", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it.name, link(id), it.q, it.ilvl, 1, "x", "x", it.stack or 1, it.equip or "",
            "icon", it.sell, it.classID, it.sub, it.bind or 0, 0, 0, false
    end)
    override("C_Item.GetItemInfoInstant", function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, "x", "x", it.equip or "", "icon", it.classID, it.sub
    end)
    -- QM-016: a warrior with empty slots -- the fixture's bound plate is then a
    -- real upgrade, so the keep rows these selection tests index still exist.
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
end

local function installPrices()
    override("Auctionator", InstallAuctionator({ prices = { ["2589"] = 50000 } }))
end

local function eight() return { [0] = { 1234, 3322, 2318, 2770, 2771, 2589, 2589, 7001 } } end
local function sixty()
    local bag = {}
    for i = 1, 60 do bag[i] = 40000 + i end
    return { [0] = bag }
end

-- --------------------------------------------------------------- instrument
-- What the stub widgets do not keep: colour, alpha, size, anchors, strata,
-- drag registration, keyboard propagation, creators.
local created, early
local function instrument()
    created = {}
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        created[#created + 1] = w
        local ct = w.CreateTexture
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            -- QM-211: WHICH file a texture draws is the difference between the
            -- Facteur mark and a generated circle, so record the path (the stub
            -- used to swallow SetTexture).
            t.SetTexture = function(s, path) rawset(s, "__tex", path) end
            t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
            t.SetHeight = function(s, hh) rawset(s, "__h", hh) end
            t.SetWidth = function(s, ww) rawset(s, "__w", ww) end
            return t
        end
        w.CreateFontString = (function(cfs)
            return function(self, ...)
                local fs = cfs(self, ...)
                fs.SetPoint = function(s, ...)
                    local pts = rawget(s, "__pts") or {}
                    pts[#pts + 1] = { ... }
                    rawset(s, "__pts", pts)
                end
                fs.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
                return fs
            end
        end)(w.CreateFontString)
        w.SetAlpha = function(s, a) rawset(s, "__alpha", a) end
        w.GetAlpha = function(s) return rawget(s, "__alpha") or 1 end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetHeight = function(s, hh) rawset(s, "__h", hh) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        w.SetFrameStrata = function(s, v) rawset(s, "__strata", v) end
        w.RegisterForDrag = function(s, ...) rawset(s, "__drag", table.concat({ ... }, ",")) end
        -- QM-226: a movable frame is what the client's own StartMoving needs, and
        -- `__moving` (set by the stub's StartMoving, cleared by StopMovingOrSizing)
        -- is the behavioural half: the mark followed the cursor, then stopped.
        w.SetMovable = function(s, v) rawset(s, "__movable", v and true or false) end
        w.SetPropagateKeyboardInput = function(s, v) rawset(s, "__prop", v) end
        w.EnableKeyboard = function(s, v) rawset(s, "__kb", v) end
        return w
    end)
end

local function kids(w) return rawget(w, "__children") or {} end
local function text(fs) return fs and fs:GetText() or nil end

local function yOf(w)
    local pts = rawget(w, "__pts")
    local p = pts and pts[#pts]
    return p and -(p[5] or 0) or nil
end
local function shown(pred)
    local list = {}
    for _, k in ipairs(kids(_G.FacteurScrollContent)) do
        if rawget(k, "__shown") and pred(k) then list[#list + 1] = k end
    end
    table.sort(list, function(a, b) return (yOf(a) or 0) < (yOf(b) or 0) end)
    return list
end
local function shownRows() return shown(function(k) return rawget(k, "__entry") ~= nil end) end
local function shownHeaders() return shown(function(k) return rawget(k, "__key") ~= nil end) end
local function rowFor(name, nth)
    local n = 0
    for _, r in ipairs(shownRows()) do
        if has(text(r.label), name) then
            n = n + 1
            if n == (nth or 1) then return r end
        end
    end
end
local function headerFor(key)
    for _, h in ipairs(shownHeaders()) do
        if rawget(h, "__key") == key then return h end
    end
end
local function idOf(row) return row.__entry and row.__entry.itemID end

local function sectionKeys(ns)
    local info = ns.Main.LayoutInfo()
    local parts = {}
    for _, s in ipairs(info and info.sections or {}) do
        parts[#parts + 1] = s.key .. "=" .. s.count .. (s.collapsed and "(folded)" or "")
    end
    return table.concat(parts, " ")
end

--- "1234,2318,..." of a list of ids, sorted: the way a set is compared.
local function setOf(list)
    local t = {}
    for _, id in ipairs(list) do t[#t + 1] = id end
    table.sort(t, function(a, b) return tostring(a) < tostring(b) end)
    return table.concat(t, ",")
end
local function selSet(ns) return setOf(ns.Main.SelectedIDs()) end
local function idsOfRows(rows, from, to)
    local t, seen = {}, {}
    for i = from, to do
        local id = rows[i] and idOf(rows[i])
        if id and not seen[id] then seen[id] = true t[#t + 1] = id end
    end
    return setOf(t)
end

--- A row paints "selected" when its wash and all four border edges are up.
local function painted(row)
    if not (row.selBg and row.selBorder) then return false end
    if not rawget(row.selBg, "__shown") then return false end
    for _, e in ipairs(row.selBorder) do
        if not rawget(e, "__shown") then return false end
    end
    return true
end
local function paintedSet(ns)
    local t = {}
    for _, r in ipairs(shownRows()) do
        if painted(r) then t[#t + 1] = idOf(r) end
    end
    local seen, uniq = {}, {}
    for _, id in ipairs(t) do
        if not seen[id] then seen[id] = true uniq[#uniq + 1] = id end
    end
    return setOf(uniq)
end

-- --------------------------------------------------------------- the player
local cur = { x = 300, y = 300 }
local mods = { shift = false, ctrl = false, alt = false }
local combat = false
local foci = nil               -- what the mouse is over; nil = nothing
local legacyFocus = false      -- answer through GetMouseFocus instead of GetMouseFoci
local mouseDown            -- nil = IsMouseButtonDown undefined; else its answer
local kbFocus              -- what GetCurrentKeyBoardFocus() answers

local function openWindow(files, contents, roles, withPrices, scale)
    reset()
    combat, foci, legacyFocus, mouseDown, kbFocus = false, nil, false, nil, nil
    mods.shift, mods.ctrl, mods.alt = false, false, false
    cur.x, cur.y = 300, 300
    pickups = 0
    override("IsShiftKeyDown", function() return mods.shift end)
    override("IsControlKeyDown", function() return mods.ctrl end)
    override("IsAltKeyDown", function() return mods.alt end)
    override("GetCursorPosition", function() return cur.x, cur.y end)
    override("InCombatLockdown", function() return combat end)
    override("GetCurrentKeyBoardFocus", function() return kbFocus end)
    override("GetMouseFoci", function() return foci and { foci } or {} end)
    -- QM-211: a fixture may plant the player's uiScale BEFORE the addon loads
    -- (Skin.Scale reads C_CVar.GetCVar and caches per load). nil = the stub's
    -- own answer, 1.
    if scale then
        override("C_CVar", { GetCVar = function(name)
            if name == "uiScale" then return tostring(scale) end
            return nil
        end })
    end
    installBags(contents)
    if withPrices then installPrices() end
    early = {}
    local base0 = _G.CreateFrame
    override("CreateFrame", function(...)
        local w = base0(...)
        early[#early + 1] = w
        return w
    end)
    local ns = loadFresh(files)
    for key, toon in pairs(roles or {}) do ns.Alts:Set(key, toon) end
    -- QM-034: quest items are never drawn (qm016.lua pins that rule); the
    -- fixture's keep row is a bound trinket so the row order is unchanged.
    -- QM-023: a material has no automatic profession route any more, so this
    -- fixture's three MAIL rows come from an explicit player classification.
    -- Same ids as before (leather -> Zephyrine, the two ores -> Brigid), so the
    -- sections, the row order and every selection index stay what they were.
    ns.Judge:SetOverride(2318, "mail", "Zephyrine")   -- Light Leather
    ns.Judge:SetOverride(2770, "mail", "Brigid")      -- Copper Ore
    ns.Judge:SetOverride(2771, "mail", "Brigid")      -- Tin Ore
    instrument()
    ns.Main:Toggle()
    OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
    return ns
end

local function useLegacyFocus()
    legacyFocus = true
    override("GetMouseFoci", nil)
    override("GetMouseFocus", function() return foci end)
end

local function fireEvent(name)
    for _, f in ipairs(early) do
        local h = rawget(f, "__scripts") and f.__scripts.OnEvent
        if h then pcall(h, f, name) end
    end
end

local function setCombat(on)
    combat = on
    fireEvent(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
end

local function setBounds(win, l, r, b, t)
    win.GetLeft = function() return l end
    win.GetRight = function() return r end
    win.GetBottom = function() return b end
    win.GetTop = function() return t end
end

-- ------------------------------------------------------------------- gestures
local function press(row, x, y)
    if x then cur.x, cur.y = x, y end
    row.__scripts.OnMouseDown(row, "LeftButton")
end
local function release(row) row.__scripts.OnMouseUp(row, "LeftButton") end
local function clickRow(row, m)
    mods.shift, mods.ctrl = (m == "shift"), (m == "ctrl")
    press(row)
    release(row)
    mods.shift, mods.ctrl = false, false
end
local function clickHeader(h, m)
    mods.shift, mods.ctrl = (m == "shift"), (m == "ctrl")
    h.__scripts.OnClick(h)
    mods.shift, mods.ctrl = false, false
end
local function ctrlA(win)
    mods.ctrl = true
    win.__scripts.OnKeyDown(win, "A")
    mods.ctrl = false
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    local chat
    local function capture()
        chat = {}
        override("print", function(...)
            local parts = {}
            for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
            chat[#chat + 1] = table.concat(parts, " ")
        end)
    end
    local function said(needle)
        local n = 0
        for _, line in ipairs(chat or {}) do
            if has(line, needle) then n = n + 1 end
        end
        return n
    end
    local ROLES = { bank = "Coppergate" }

    --- Spy on the three things every path funnels through.
    local function spy(ns)
        local s = { set = {}, refresh = 0, applied = {} }
        local realSet = ns.Judge.SetOverride
        ns.Judge.SetOverride = function(self, id, verdict, to)
            s.set[#s.set + 1] = { id = id, verdict = verdict, to = to }
            return realSet(self, id, verdict, to)
        end
        local realRefresh = ns.Main.Refresh
        ns.Main.Refresh = function(...) s.refresh = s.refresh + 1 return realRefresh(...) end
        local realApply = ns.ApplyVerdict
        ns.ApplyVerdict = function(ids, verdict, to, label)
            s.applied[#s.applied + 1] = { n = #(ids or {}), ids = setOf(ids or {}), verdict = verdict, to = to }
            return realApply(ids, verdict, to, label)
        end
        function s.reset() s.set, s.refresh, s.applied = {}, 0, {} end
        function s.setIds()
            local t = {}
            for _, c in ipairs(s.set) do t[#t + 1] = c.id end
            return setOf(t)
        end
        return s
    end

    -- ========================================================= 1 ApplyVerdict
    do
        local ns = openWindow(files, eight(), ROLES, true)
        local s = spy(ns)
        -- QM-023: the fixture's three mail rows are player classifications (see
        -- openWindow); this block COUNTS overrides, so it starts from none. The
        -- batch below re-creates the mail rows it needs.
        ns.db.overrides = {}
        capture()
        local n = ns.ApplyVerdict({ 2589, 2770, 2771 }, "mail", "Coppergate")
        check("[1] 3 itemIDs -> SetOverride called 3 times", #s.set == 3, #s.set)
        check("[1] ...once per id, with the verdict and the target",
            s.setIds() == "2589,2770,2771" and s.set[1].verdict == "mail" and s.set[1].to == "Coppergate"
            and s.set[3].to == "Coppergate")
        check("[1] ...and exactly one Refresh() at the end", s.refresh == 1, s.refresh)
        check("[1] ...one chat line, the card's wording", #chat == 1 and has(chat[1], "3 items -> Bank to Coppergate"),
            table.concat(chat, " / "))
        check("[1] returns how many took it", n == 3, n)
        check("[1] the overrides are really stored", ns.db.overrides[2589].verdict == "mail"
            and ns.db.overrides[2770].to == "Coppergate" and ns.Judge:OverrideCount() == 3, ns.Judge:OverrideCount())
        -- QM-017: 3 itemIDs make 3 rows (the two Linen stacks are one group).
        -- QM-091: the priced Linen is also a mail row now (it rides the bank
        -- alt), so the three re-classified items join it under the one header.
        check("[1] the redraw put them in the new section", sectionKeys(ns) == "stay=2 mail:Coppergate=4 vendor=1",
            sectionKeys(ns))

        s.reset() capture()
        local okE, rE = pcall(ns.ApplyVerdict, {}, "vendor")
        local okN, rN = pcall(ns.ApplyVerdict, nil, "vendor")
        check("[1] an empty list does nothing and does not error",
            okE and okN and rE == 0 and rN == 0 and #s.set == 0 and s.refresh == 0 and #chat == 0,
            tostring(rE) .. "/" .. #s.set .. "/" .. s.refresh .. "/" .. #chat)

        s.reset() capture()
        ns.ApplyVerdict({ 7001, 7001, 1234 }, "vendor")
        check("[1] the same id twice is set once", #s.set == 2 and s.setIds() == "1234,7001", #s.set)
        check("[1] non-mail wording: '2 items -> vendor'", said("2 items -> vendor") == 1, table.concat(chat, " / "))

        s.reset() capture()
        ns.ApplyVerdict({ 2589 }, "auction", nil, "Linen Cloth")
        check("[1] one item with a label keeps the old chip line", said("Linen Cloth -> BANK") == 1,
            table.concat(chat, " / "))

        s.reset() capture()
        local nBad = ns.ApplyVerdict({ 2589, 2770 }, "mail", "Nocturne")
        check("[1] mailing to the toon you are on is refused for every item, nothing redrawn",
            nBad == 0 and s.refresh == 0 and said("that's you") == 1, table.concat(chat, " / "))
        s.reset() capture()
        local nPart = ns.ApplyVerdict({ 2589, "bogus" }, "vendor")
        check("[1] a partly refused batch applies the good ones and says what was refused",
            nPart == 1 and s.refresh == 1 and said("1 item -> vendor (1 refused: no item)") == 1,
            table.concat(chat, " / "))
    end

    -- ====================================== 1b the AH bulk button (QM-091)
    do
        -- The bulk bar applies a VERDICT, never a section: on a regular toon the
        -- row it writes to "auction" is drawn under the bank alt's Mail header
        -- and still reads AH on its own chip.
        local ns = openWindow(files, eight(), ROLES, true)
        local s = spy(ns)
        ns.db.overrides = {}
        capture()
        clickRow(rowFor("Tattered Rag"))
        ns.Main.bulkButtons.auction.__scripts.OnClick(ns.Main.bulkButtons.auction)
        check("[1b] the AH bulk button writes the verdict 'auction'",
            #s.applied == 1 and s.applied[1].verdict == "auction" and s.applied[1].to == nil
            and ns.db.overrides[7001] and ns.db.overrides[7001].verdict == "auction",
            #s.applied .. "/" .. tostring(s.applied[1] and s.applied[1].verdict))
        check("[1b] ...and the row it wrote rides the Mail header with its own AH chip",
            sectionKeys(ns) == "stay=2 mail:Coppergate=5"
            and text(rowFor("Tattered Rag").chip.label) == "|cff6bd999BANK|r",
            sectionKeys(ns) .. " / " .. tostring(text(rowFor("Tattered Rag").chip.label)))
    end

    -- ============================================================ 2 selection
    do
        local ns = openWindow(files, eight(), ROLES, true)
        local win = _G.FacteurFrame
        local rows = shownRows()
        -- QM-017: the two Linen stacks are one grouped row, so 7 rows for 8
        -- stacks.
        check("[2] the window draws the 7 rows (8 stacks, Linen is two)", #rows == 7, #rows)
        check("[2] every row is registered for LeftButton drags", rows[1].__drag == "LeftButton" and rows[7].__drag == "LeftButton",
            tostring(rows[1].__drag))
        check("[2] nothing is selected at the start", selSet(ns) == "" and paintedSet(ns) == "")

        clickRow(rows[2])
        check("[2] a plain click selects that row", selSet(ns) == tostring(idOf(rows[2])), selSet(ns))
        check("[2] ...and paints it: wash + four border edges", painted(rows[2]) and not painted(rows[1])
            and not painted(rows[3]), paintedSet(ns))
        local sb = rows[2].selBg.__vc
        -- QM-115: a selected row is a BLACK overlay at .25 (darker than its stripe),
        -- no longer a white wash.
        check("[2] the wash is a dark overlay (black @.25), not a solid fill and not a white wash",
            sb and sb[1] == 0 and sb[2] == 0 and sb[3] == 0 and math.abs(sb[4] - 0.25) < 1e-6,
            sb and table.concat({ sb[1], sb[2], sb[3], sb[4] }, ","))
        local e1 = rows[2].selBorder[1]
        local e3 = rows[2].selBorder[3]
        -- QM-013: the accent is a skin token now (UI/Skin.lua); read it rather
        -- than pinning the pre-skin literal.
        local accent = (ns.Skin and ns.Skin.T and ns.Skin.T.accent) or { 0.310, 0.545, 0.741, 0.90 }
        check("[2] the border is 1px in the accent colour", e1.__h == 1 and e3.__w == 1
            and math.abs(e1.__vc[1] - accent[1]) < 0.01 and math.abs(e1.__vc[3] - accent[3]) < 0.01 and e1.__vc[4] > 0.5,
            tostring(e1.__h) .. "/" .. tostring(e3.__w))

        clickRow(rows[4])
        check("[2] a plain click on another row clears the first", selSet(ns) == tostring(idOf(rows[4]))
            and paintedSet(ns) == tostring(idOf(rows[4])), selSet(ns))

        -- shift = add the range from the last clicked row
        clickRow(rows[2])
        clickRow(rows[5], "shift")
        check("[2] shift-click adds the range from the last clicked row",
            selSet(ns) == idsOfRows(rows, 2, 5), selSet(ns) .. " vs " .. idsOfRows(rows, 2, 5))
        check("[2] ...and paints all of it", paintedSet(ns) == idsOfRows(rows, 2, 5), paintedSet(ns))
        clickRow(rows[7], "shift")
        check("[2] a second shift-click adds the range from the last clicked row (row 5) on to the last",
            selSet(ns) == idsOfRows(rows, 2, 7), selSet(ns) .. " vs " .. idsOfRows(rows, 2, 7))

        -- ctrl = toggle
        clickRow(rows[1])
        clickRow(rows[3], "ctrl")
        check("[2] ctrl-click adds a row without clearing", selSet(ns) == idsOfRows({ rows[1], rows[3] }, 1, 2),
            selSet(ns))
        clickRow(rows[3], "ctrl")
        check("[2] ctrl-click on a selected row removes just that one", selSet(ns) == tostring(idOf(rows[1])),
            selSet(ns))
        clickRow(rows[1], "ctrl")
        check("[2] ctrl-click on the last selected row leaves nothing selected", selSet(ns) == "" and paintedSet(ns) == "")

        -- by itemID: the grouped Linen row is one item for selection too
        clickRow(rows[6])
        check("[2] selection is by itemID: the grouped Linen row is one selected item",
            paintedSet(ns) == tostring(idOf(rows[6])) and #ns.Main.SelectedIDs() == 1, paintedSet(ns))

        -- the bag bar follows
        check("[2] the layout info carries the selected count", ns.Main.LayoutInfo().selected == 1,
            tostring(ns.Main.LayoutInfo().selected))
    end

    -- survive a Refresh: pooled rows do not carry the selection around
    do
        local bag = eight()
        local ns = openWindow(files, bag, ROLES, true)
        local rows = shownRows()
        clickRow(rows[2])                 -- Soulbound Plate 3322
        clickRow(rows[3], "ctrl")         -- Copper Ore 2770
        clickRow(rows[4], "ctrl")         -- Tin Ore 2771
        check("[2] three selected before the refresh", selSet(ns) == "2770,2771,3322", selSet(ns))
        table.remove(bag[0], 5)            -- Tin Ore leaves the bags
        ns.Main.Refresh()
        check("[2] Refresh() drops the item that is gone and keeps the rest selected",
            selSet(ns) == "2770,3322", selSet(ns))
        check("[2] the pooled rows paint by item, not by position: only those two rows",
            paintedSet(ns) == "2770,3322" and #shownRows() == 6, paintedSet(ns))
        check("[2] the bulk bar count followed", has(text(ns.Main.bulkBar and (function()
            for _, k in ipairs(kids(ns.Main.bulkBar)) do
                if rawget(k, "__kind") == "FontString" and has(text(k), "selected") then return k end
            end
        end)()), "2 selected"))
        -- a plain Refresh with the same bags changes nothing
        ns.Main.Refresh()
        check("[2] a second Refresh keeps it too", selSet(ns) == "2770,3322", selSet(ns))
    end

    -- header shift-click, Ctrl+A, filter, fold, mute, close
    do
        local ns = openWindow(files, eight(), ROLES, true)
        local win = _G.FacteurFrame
        local ids = {}
        local hB = headerFor("mail:Brigid")
        clickHeader(hB, "shift")
        check("[2] shift-click on a section header selects that whole section",
            selSet(ns) == "2770,2771" and paintedSet(ns) == "2770,2771", selSet(ns))
        check("[2] ...and does not fold it", not ns.Main.LayoutInfo().sections[2].collapsed)
        clickHeader(headerFor("vendor"), "shift")
        check("[2] shift-click on another header replaces it with that section", selSet(ns) == "7001", selSet(ns))
        clickHeader(headerFor("vendor"))
        check("[2] a plain header click still folds, and keeps the selection",
            ns.Main.LayoutInfo().sections[5].collapsed == true and selSet(ns) == "7001", selSet(ns))
        clickHeader(headerFor("vendor"))

        ctrlA(win)
        check("[2] Ctrl+A selects every visible row (7 items)", selSet(ns) == "1234,2318,2589,2770,2771,3322,7001",
            selSet(ns))
        check("[2] ...and swallows the key so nothing else sees it", win.__prop == false, tostring(win.__prop))
        win.__scripts.OnKeyDown(win, "B")
        check("[2] any other key passes straight through", win.__prop == true, tostring(win.__prop))
        win.__scripts.OnKeyUp(win, "B")

        ns.Main.ClearSelection()
        local box = _G.FacteurFilterBox
        box:SetText("ore")
        box.__scripts.OnTextChanged(box, true)
        ctrlA(win)
        check("[2] with the filter on, Ctrl+A takes only the rows that pass it", selSet(ns) == "2770,2771", selSet(ns))
        box:SetText("copper")
        box.__scripts.OnTextChanged(box, true)
        check("[2] narrowing the filter drops the selected rows it now hides", selSet(ns) == "2770", selSet(ns))
        box:SetText("")
        box.__scripts.OnTextChanged(box, true)
        check("[2] clearing the filter does not bring them back", selSet(ns) == "2770" and #shownRows() == 7, selSet(ns))

        -- typing in the box: Ctrl+A belongs to the box
        ns.Main.ClearSelection()
        kbFocus = box
        ctrlA(win)
        check("[2] Ctrl+A while the filter box has the keyboard selects no rows", selSet(ns) == "", selSet(ns))
        check("[2] ...and lets the key through to the box", win.__prop == true, tostring(win.__prop))
        kbFocus = nil

        -- muted rows are dimmed and never part of Ctrl+A
        local chips = ns.Main.filterChips
        chips.mail.__scripts.OnClick(chips.mail, "LeftButton")
        ctrlA(win)
        -- QM-256: the BANK chip mutes the whole route (mail + auction), so every
        -- outgoing row is out of the sweep, not only the Linen pair.
        check("[2] Ctrl+A leaves out every muted row (the whole BANK route)", selSet(ns) == "1234,3322,7001",
            selSet(ns))
        -- a shift-range does not sweep in muted rows it only passes over (its two ends always count)
        chips.vendor.__scripts.OnClick(chips.vendor, "LeftButton")      -- the rag joins Linen under Muted
        clickRow(rowFor("Copper Ore"))
        clickRow(rowFor("Tattered Rag"), "shift")
        check("[2] a shift-range takes its two ends and nothing it only passes over",
            selSet(ns) == "2770,7001", selSet(ns))
        chips.vendor.__scripts.OnClick(chips.vendor, "LeftButton")
        chips.mail.__scripts.OnClick(chips.mail, "LeftButton")

        -- folded sections are not visible: Ctrl+A skips them
        clickHeader(headerFor("stay"))
        ctrlA(win)
        check("[2] Ctrl+A leaves out the rows of a folded section", selSet(ns) == "2318,2589,2770,2771,7001", selSet(ns))
        clickHeader(headerFor("stay"))

        -- closing the window forgets the selection
        ctrlA(win)
        win:Hide()
        check("[2] closing the window clears the selection", selSet(ns) == "", selSet(ns))
        win:Show()
        OpenEverySection(ns)        -- QM-088: a re-open is folded again except LOOK
        check("[2] reopened: no row painted, no bar", paintedSet(ns) == "" and not ns.Main.bulkBar:IsShown())
    end

    -- ============================================================ 3 bulk bar
    do
        local ns = openWindow(files, eight(), ROLES, true)
        -- QM-031: the "Mail to..." candidates are the bank alt plus the names
        -- the player has used; the profession role boxes that used to fill this
        -- list are gone, so the fixture records the two names it needs the way a
        -- player does (a name typed once is remembered).
        ns.db.known = ns.db.known or {}
        ns.db.known["Brigid"] = true
        ns.db.known["Zephyrine"] = true
        local bar = ns.Main.bulkBar
        local b = ns.Main.bulkButtons
        local s = spy(ns)
        local rows = shownRows()
        local function barLabel()
            for _, k in ipairs(kids(bar)) do
                if rawget(k, "__kind") == "FontString" and has(text(k), "selected") then return text(k) end
            end
        end
        local scrollBottom = function()
            local pts = rawget(_G.FacteurScrollFrame, "__pts") or {}
            local p = pts[#pts]
            return p and p[5]
        end
        check("[3] no selection: the bulk bar is hidden", bar:IsShown() == false)
        local lowBefore = scrollBottom()
        clickRow(rows[3])
        check("[3] one selected: the bar appears", bar:IsShown() == true)
        check("[3] ...reading '1 selected ->'", barLabel() == "1 selected ->", tostring(barLabel()))
        check("[3] the list gives up the room: its bottom edge moves up by the bar's height",
            scrollBottom() ~= nil and lowBefore ~= nil and scrollBottom() - lowBefore == 34,
            tostring(lowBefore) .. " -> " .. tostring(scrollBottom()))
        local barPt = rawget(bar, "__pts") and bar.__pts[1]
        -- QM-017: the bulk bar is 34px now (padding pass), still on the footer.
        check("[3] the bar sits directly above the 56px footer buttons", barPt and barPt[1] == "BOTTOMLEFT"
            and barPt[5] == 56 and bar.__h == 34, barPt and (barPt[1] .. "/" .. tostring(barPt[5])) or "no point")
        clickRow(rows[4], "shift")
        check("[3] two selected: '2 selected ->'", barLabel() == "2 selected ->", tostring(barLabel()))
        check("[3] the bar has Stay, Bank to v, Sell, Vendor and Clear (the second STAY write is gone)",
            b.keep and b.mail and b.auction and b.vendor and b.clear and b.look == nil
            and text(b.keep.label) == "Stay" and text(b.mail.label) == "Bank to v" and text(b.auction.label) == "Sell"
            and text(b.vendor.label) == "Vendor" and text(b.clear.label) == "Clear")

        -- each button -> ApplyVerdict with its verdict
        -- QM-256: four writes on the bar -- the LOOK button is gone (STAY is the
        -- "nothing happens" write).
        local expect = { { "keep", "keep" }, { "auction", "auction" }, { "vendor", "vendor" } }
        for _, e in ipairs(expect) do
            s.reset()
            local btn = b[e[1]]
            btn.__scripts.OnClick(btn)
            check("[3] [" .. text(btn.label) .. "] calls ApplyVerdict once with verdict '" .. e[2] .. "' on the selection",
                #s.applied == 1 and s.applied[1].verdict == e[2] and s.applied[1].to == nil
                and s.applied[1].ids == "2770,2771" and #s.set == 2 and s.set[1].verdict == e[2],
                #s.applied .. "/" .. tostring(s.applied[1] and s.applied[1].verdict))
        end
        check("[3] the selection survives the move (the items are still in the list)", selSet(ns) == "2770,2771",
            selSet(ns))

        -- Mail to v: a dropdown of the configured toons, never the current one
        -- QM-031: "configured toons" is the bank alt plus remembered names now;
        -- naming the toon we are playing as a remembered name proves he is
        -- still kept out of the list.
        ns.db.known = ns.db.known or {}
        ns.db.known["Nocturne"] = true            -- the toon we are playing
        s.reset() capture()
        local menu0 = _G.FacteurBulkMailMenu
        b.mail.__scripts.OnClick(b.mail)
        local menu = _G.FacteurBulkMailMenu
        local labels = {}
        for _, r in ipairs(kids(menu)) do
            if rawget(r, "__kind") == "Button" and rawget(r, "__shown") then labels[#labels + 1] = text(r.label) end
        end
        check("[3] 'Mail to v' opens a menu and applies nothing yet", menu and menu:IsShown() and #s.applied == 0 and menu0 == nil)
        table.sort(labels)
        check("[3] the menu lists the configured toons, bank marked, and never the toon you are on",
            table.concat(labels, "|") == "Brigid|Coppergate (bank)|Zephyrine", table.concat(labels, "|"))
        local brigidRow
        for _, r in ipairs(kids(menu)) do
            if rawget(r, "__kind") == "Button" and text(r.label) == "Brigid" then brigidRow = r end
        end
        brigidRow.__scripts.OnClick(brigidRow)
        check("[3] picking a toon calls ApplyVerdict('mail', that toon) on the whole selection",
            #s.applied == 1 and s.applied[1].verdict == "mail" and s.applied[1].to == "Brigid"
            and s.applied[1].ids == "2770,2771" and #s.set == 2 and s.set[2].to == "Brigid", #s.applied)
        check("[3] ...one line in chat: '2 items -> mail to Brigid'", said("2 items -> Send to Brigid") == 1,
            table.concat(chat, " / "))
        check("[3] ...and the menu closes", menu:IsShown() == false)

        -- Clear
        b.clear.__scripts.OnClick(b.clear)
        check("[3] Clear empties the selection and hides the bar", selSet(ns) == "" and bar:IsShown() == false
            and paintedSet(ns) == "")
        check("[3] ...and the list gets its room back", scrollBottom() == lowBefore, tostring(scrollBottom()))
    end

    -- Mail with no configured toon: disabled, with a reason
    do
        local ns = openWindow(files, eight(), {}, true)
        local b = ns.Main.bulkButtons
        local s = spy(ns)
        capture()
        local tips = {}
        _G.GameTooltip.AddLine = function(self, line) tips[#tips + 1] = line end
        local rows = shownRows()
        check("[3] with no role set the window still builds (every row sits in Keep/AH/Vendor/Look)", #rows == 7, #rows)
        clickRow(rows[1])
        check("[3] no configured role: 'Mail to v' is disabled", b.mail:IsEnabled() == false and b.keep:IsEnabled() == true)
        b.mail.__scripts.OnEnter(b.mail)
        local reason = table.concat(tips, " / ")
        check("[3] ...and says why on hover", has(reason, "No mail target configured"), reason)
        s.reset()
        b.mail.__scripts.OnClick(b.mail)
        check("[3] clicking it does nothing: no menu, no override", #s.set == 0 and #s.applied == 0
            and (_G.FacteurBulkMailMenu == nil or not _G.FacteurBulkMailMenu:IsShown()))
        _G.GameTooltip.AddLine = nil
        ns.Alts:Set("bank", "Coppergate")
        ns.Main.Refresh()
        check("[3] set a bank alt and the same button turns on", b.mail:IsEnabled() == true)

        -- a drop on the disabled Mail button explains itself instead of doing nothing
        ns.Alts:Set("bank", nil)
        ns.Main.Refresh()
        local dragWin = _G.FacteurFrame
        setBounds(dragWin, 100, 720, 100, 660)
        local r = rowFor("Copper Ore")
        clickRow(r)
        press(r, 300, 300)
        cur.x, cur.y = 340, 300
        r.__scripts.OnDragStart(r)
        foci = b.mail
        s.reset() capture()
        r.__scripts.OnDragStop(r)
        check("[3] dropping on 'Mail to v' with no toon set applies nothing and says why",
            #s.set == 0 and said("No mail toon is set") == 1, #s.set .. " / " .. table.concat(chat, " | "))
    end

    -- ================================================================ 4 drag
    local function dragSetup()
        local ns = openWindow(files, eight(), ROLES, true)
        local win = _G.FacteurFrame
        setBounds(win, 100, 720, 100, 660)
        return ns, win
    end

    do
        local ns, win = dragSetup()
        local s = spy(ns)
        local rows = shownRows()
        clickRow(rows[3]) clickRow(rows[5], "shift")         -- Copper Ore .. Linen Cloth (3 items)
        local sel3 = selSet(ns)
        -- QM-091 re-pin: the bank alt's Mail header now sits between the ore and
        -- the vendor rows, so the same 3-row range is Copper, Tin, Linen.
        check("[4] setup: three rows selected", sel3 == "2589,2770,2771", sel3)
        capture()

        -- drag starts after the cursor has moved
        press(rows[4], 300, 300)
        cur.x, cur.y = 320, 304
        rows[4].__scripts.OnDragStart(rows[4])
        local g = ns.Main.DragGhost()
        check("[4] OnDragStart on a selected row builds one ghost, 180x22, TOOLTIP strata, parented to UIParent",
            g and g:IsShown() and g.__size and g.__size[1] == 180 and g.__size[2] == 22 and g.__strata == "TOOLTIP"
            and rawget(g, "__parent") == _G.UIParent, g and tostring(g.__strata))
        check("[4] the ghost says how many are travelling", g and has(text(g.label), "Move 3 items"), g and text(g.label))
        check("[4] the selection is untouched by the drag start", selSet(ns) == sel3)
        local gp = g.__pts and g.__pts[#g.__pts]
        check("[4] the ghost sits at the cursor", gp and gp[4] == 332 and gp[5] == 304, gp and (gp[4] .. "," .. gp[5]))
        cur.x, cur.y = 410, 380
        g.__scripts.OnUpdate(g)
        gp = g.__pts[#g.__pts]
        check("[4] ...and follows it in OnUpdate", gp[4] == 422 and gp[5] == 380, gp[4] .. "," .. gp[5])

        -- drop on a section header
        foci = headerFor("vendor")
        s.reset()
        rows[4].__scripts.OnDragStop(rows[4])
        check("[4] OnDragStop over the Vendor header applies 'vendor' to the whole selection",
            #s.applied == 1 and s.applied[1].verdict == "vendor" and s.applied[1].ids == sel3 and #s.set == 3
            and s.refresh == 1, #s.applied .. "/" .. #s.set .. "/" .. s.refresh)
        check("[4] ...they moved in one step (Vendor holds the 3 + the rag)", has(sectionKeys(ns), "vendor=4"),
            sectionKeys(ns))
        check("[4] ...the ghost is gone", g:IsShown() == false)
        check("[4] ...one chat line", said("3 items -> vendor") == 1, table.concat(chat, " / "))
        check("[4] ...the selection is kept", selSet(ns) == sel3, selSet(ns))
        check("[4] ...nothing was picked up like a bag item", pickups == 0, pickups)
        check("[4] ...and /fac debug's drop line says what happened", has(ns.Main.DropInfo(), "3 moved -> vendor via header vendor"),
            ns.Main.DropInfo())
        -- the mouse-up that follows a drag is not a click
        release(rows[4])
        check("[4] the mouse-up after a drop is not a click: selection unchanged", selSet(ns) == sel3, selSet(ns))
    end

    do
        -- ... and the other order (mouse-up first, then the drag stop)
        local ns, win = dragSetup()
        local s = spy(ns)
        local rows = shownRows()
        clickRow(rows[3]) clickRow(rows[5], "shift")
        local sel3 = selSet(ns)
        press(rows[4], 300, 300)
        cur.x, cur.y = 330, 300
        rows[4].__scripts.OnDragStart(rows[4])
        foci = headerFor("mail:Coppergate")
        s.reset()
        release(rows[4])
        rows[4].__scripts.OnDragStop(rows[4])
        -- QM-091: a drop on the merged header writes MAIL to that toon -- never
        -- "auction" -- because the section's verdict is its ACTION.
        check("[4] mouse-up before drag-stop: applied exactly once, selection kept",
            #s.applied == 1 and s.applied[1].verdict == "mail" and s.applied[1].to == "Coppergate"
            and s.applied[1].ids == sel3 and selSet(ns) == sel3,
            #s.applied .. "/" .. selSet(ns) .. " " .. tostring(s.applied[1] and s.applied[1].verdict))
    end

    do
        local ns, win = dragSetup()
        local s = spy(ns)
        local rows = shownRows()
        clickRow(rows[3]) clickRow(rows[4], "shift")
        local sel2 = selSet(ns)

        -- drop on nothing
        press(rows[3], 300, 300)
        cur.x, cur.y = 360, 300
        rows[3].__scripts.OnDragStart(rows[3])
        local g = ns.Main.DragGhost()
        foci = nil
        s.reset()
        rows[3].__scripts.OnDragStop(rows[3])
        check("[4] OnDragStop with nothing under the mouse applies nothing", #s.set == 0 and #s.applied == 0 and s.refresh == 0,
            #s.set)
        check("[4] ...the ghost hides and the selection is kept", g:IsShown() == false and selSet(ns) == sel2, selSet(ns))
        check("[4] ...and the debug line says why", has(ns.Main.DropInfo(), "no target"), ns.Main.DropInfo())

        -- drop on something that is not a header or a bulk button (a row, a random frame)
        press(rows[3], 300, 300)
        cur.x, cur.y = 360, 300
        rows[3].__scripts.OnDragStart(rows[3])
        foci = rows[6]
        rows[3].__scripts.OnDragStop(rows[3])
        check("[4] dropping on another row applies nothing", #s.set == 0 and selSet(ns) == sel2,
            #s.set .. " / " .. selSet(ns) .. " :: " .. ns.Main.DropInfo())
        press(rows[3], 300, 300)
        cur.x, cur.y = 360, 300
        rows[3].__scripts.OnDragStart(rows[3])
        foci = _G.FacteurFilterBox
        rows[3].__scripts.OnDragStop(rows[3])
        check("[4] dropping on the filter box applies nothing", #s.set == 0 and selSet(ns) == sel2,
            #s.set .. " / " .. selSet(ns) .. " :: " .. ns.Main.DropInfo())

        -- the Muted header is not a destination
        local chips = ns.Main.filterChips
        chips.vendor.__scripts.OnClick(chips.vendor, "LeftButton")      -- the rag goes under Muted
        local mutedHeader = headerFor("muted")

        local r3 = rowFor("Copper Ore")
        press(r3, 300, 300)
        cur.x, cur.y = 360, 300
        r3.__scripts.OnDragStart(r3)
        foci = mutedHeader
        s.reset()
        r3.__scripts.OnDragStop(r3)
        check("[4] the Muted header takes nothing", mutedHeader ~= nil and #s.set == 0,
            tostring(mutedHeader) .. " / " .. #s.set .. " :: " .. ns.Main.DropInfo())
        chips.vendor.__scripts.OnClick(chips.vendor, "LeftButton")
    end

    do
        local ns, win = dragSetup()
        local s = spy(ns)
        -- QM-031: several mail candidates on purpose -- the bank alt plus two
        -- remembered names -- so the Mail button has to ask instead of guessing.
        ns.db.known = ns.db.known or {}
        ns.db.known["Brigid"] = true
        ns.db.known["Zephyrine"] = true
        clickRow(rowFor("Copper Ore"))
        local one = selSet(ns)
        check("[4] setup: Copper Ore alone is selected", one == "2770", one)

        --- Press on Copper Ore (wherever it is drawn now), pull 40px, start, hover `focus`, release.
        local function drag(focus)
            local r = rowFor("Copper Ore")
            press(r, 300, 300)
            cur.x, cur.y = 340, 300
            r.__scripts.OnDragStart(r)
            foci = focus
            s.reset()
            r.__scripts.OnDragStop(r)
            release(r)
        end

        -- a bulk-bar button is a drop target; so is anything inside a header
        drag(ns.Main.bulkButtons.vendor)
        check("[4] dropping on a bulk-bar button applies that verdict", #s.applied == 1 and s.applied[1].verdict == "vendor"
            and s.applied[1].ids == one, #s.applied .. " :: " .. ns.Main.DropInfo())

        drag(headerFor("mail:Coppergate").chip)
        check("[4] dropping on the chip inside the merged header counts as the header and mails to its toon",
            #s.applied == 1 and s.applied[1].verdict == "mail" and s.applied[1].to == "Coppergate",
            #s.applied .. " :: " .. ns.Main.DropInfo())

        -- a mail header carries its toon
        drag(headerFor("mail:Zephyrine"))
        check("[4] dropping on 'Mail to Zephyrine' mails to Zephyrine", #s.applied == 1 and s.applied[1].verdict == "mail"
            and s.applied[1].to == "Zephyrine", #s.applied .. "/" .. tostring(s.applied[1] and s.applied[1].to))

        -- the Mail button needs a toon: several candidates open the menu, selection kept
        drag(ns.Main.bulkButtons.mail)
        check("[4] dropping on 'Mail to v' with 3 toons opens the menu instead of guessing",
            #s.set == 0 and _G.FacteurBulkMailMenu and _G.FacteurBulkMailMenu:IsShown() and selSet(ns) == one,
            #s.set .. " / " .. selSet(ns) .. " :: " .. ns.Main.DropInfo())
        if _G.FacteurBulkMailMenu then _G.FacteurBulkMailMenu:Hide() end

        -- the legacy call the card names
        useLegacyFocus()
        drag(headerFor("vendor"))
        check("[4] with only GetMouseFocus() available (the card's call) the drop still resolves",
            #s.applied == 1 and s.applied[1].verdict == "vendor", #s.applied .. " :: " .. ns.Main.DropInfo())
    end

    do
        -- one candidate: the Mail button is unambiguous. QM-031: the bank alt is
        -- the only role, and no remembered names are in play here.
        local ns, win = dragSetup()
        local s = spy(ns)
        local rows = shownRows()
        ns.db.known = {}
        clickRow(shownRows()[1])
        local r = shownRows()[1]
        press(r, 300, 300)
        cur.x, cur.y = 340, 300
        r.__scripts.OnDragStart(r)
        foci = ns.Main.bulkButtons.mail
        s.reset()
        r.__scripts.OnDragStop(r)
        check("[4] dropping on 'Mail to v' with a single toon mails to that toon",
            #s.applied == 1 and s.applied[1].verdict == "mail" and s.applied[1].to == "Coppergate",
            #s.applied .. "/" .. tostring(s.applied[1] and s.applied[1].to))
    end

    do
        -- a drag from a row outside the selection selects it first
        local ns, win = dragSetup()
        local s = spy(ns)
        local rows = shownRows()
        clickRow(rows[3]) clickRow(rows[4], "shift")
        press(rows[7], 300, 300)
        cur.x, cur.y = 340, 300
        rows[7].__scripts.OnDragStart(rows[7])
        local g = ns.Main.DragGhost()
        check("[4] dragging a row that is not selected selects just that row first", selSet(ns) == tostring(idOf(rows[7]))
            and g:IsShown() and has(text(g.label), "Tattered Rag"), selSet(ns) .. " / " .. tostring(g and text(g.label)))
        -- QM-256: KEEP and LOOK are one STAY section (key `stay`).
        foci = headerFor("stay")
        s.reset()
        rows[7].__scripts.OnDragStop(rows[7])
        check("[4] ...and the drop moves only that item", #s.set == 1 and s.set[1].id == 7001 and s.set[1].verdict == "keep",
            #s.set)
    end

    do
        -- cancel when the cursor leaves the window
        local ns, win = dragSetup()
        local s = spy(ns)
        local rows = shownRows()
        clickRow(rows[3])
        local one = selSet(ns)
        press(rows[3], 300, 300)
        cur.x, cur.y = 340, 300
        rows[3].__scripts.OnDragStart(rows[3])
        local g = ns.Main.DragGhost()
        cur.x, cur.y = 40, 300                     -- left of the window (left edge is 100)
        g.__scripts.OnUpdate(g)
        check("[4] the cursor leaving the window cancels the drag: ghost hidden", g:IsShown() == false)
        cur.x, cur.y = 400, 300                     -- back in, over a header, and release
        foci = headerFor("vendor")
        s.reset()
        rows[3].__scripts.OnDragStop(rows[3])
        check("[4] ...and a release back inside can no longer fire", #s.set == 0 and selSet(ns) == one, #s.set)
        check("[4] ...the debug line says the cursor left", has(ns.Main.DropInfo(), "cursor left the window"),
            ns.Main.DropInfo())

        -- released outside without an OnUpdate in between
        press(rows[3], 300, 300)
        cur.x, cur.y = 340, 300
        rows[3].__scripts.OnDragStart(rows[3])
        cur.x, cur.y = 800, 300                     -- right of the window (right edge 720)
        foci = headerFor("vendor")
        s.reset()
        rows[3].__scripts.OnDragStop(rows[3])
        check("[4] a drag that starts on a row and ends outside the window fires nothing", #s.set == 0
            and ns.Main.DragGhost():IsShown() == false and selSet(ns) == one, #s.set)
        check("[4] ...the debug line says released outside", has(ns.Main.DropInfo(), "released outside"), ns.Main.DropInfo())
        cur.x, cur.y = 400, 700                     -- above the window (top edge 660)
        press(rows[3], 300, 300)
        cur.x, cur.y = 340, 300
        rows[3].__scripts.OnDragStart(rows[3])
        cur.x, cur.y = 400, 700
        rows[3].__scripts.OnDragStop(rows[3])
        check("[4] ...above the window too", #s.set == 0)
    end

    do
        -- 4px: a short press is a click; the drag starts only after 4px
        local ns, win = dragSetup()
        local s = spy(ns)
        local rows = shownRows()
        clickRow(rows[3])
        local one = selSet(ns)

        -- under 4px, released: a click (ctrl-click toggles ONCE)
        mods.ctrl = true
        press(rows[4], 300, 300)
        cur.x, cur.y = 302, 301
        rows[4].__scripts.OnDragStart(rows[4])
        local g = ns.Main.DragGhost()
        check("[4] under 4px: no ghost yet", g == nil or g:IsShown() == false)
        rows[4].__scripts.OnDragStop(rows[4])
        release(rows[4])
        mods.ctrl = false
        check("[4] a released drag with <4px movement is a click: ctrl toggled the row on, exactly once, no ghost",
            selSet(ns) == setOf({ idOf(rows[3]), idOf(rows[4]) }) and (g == nil or g:IsShown() == false) and #s.set == 0,
            selSet(ns))

        -- under 4px, mouse-up before drag-stop: still one click
        mods.ctrl = true
        press(rows[4], 300, 300)
        cur.x, cur.y = 301, 300
        rows[4].__scripts.OnDragStart(rows[4])
        release(rows[4])
        rows[4].__scripts.OnDragStop(rows[4])
        mods.ctrl = false
        check("[4] ...and the other event order is one click too (ctrl toggled it back off)",
            selSet(ns) == one, selSet(ns))

        -- under 4px, then the cursor moves on: the drag starts once it crosses 4px
        press(rows[3], 300, 300)
        cur.x, cur.y = 301, 300
        rows[3].__scripts.OnDragStart(rows[3])
        -- QM-226: the watcher hangs off UIParent now, because it must also tick
        -- while the collapse mark is up (the window is hidden then). Find it by
        -- identity; the old parent scan stays as the fallback.
        local watcher = ns.Main and ns.Main.dragWatcher
        if type(watcher) ~= "table" then
            for _, f in ipairs(created) do
                if rawget(f, "__parent") == win and f.__scripts.OnUpdate and rawget(f, "__shown") then watcher = f end
            end
        end
        check("[4] a watcher waits for the 4px",
            type(watcher) == "table" and rawget(watcher, "__shown") == true
            and (g == nil or not g:IsShown()), tostring(watcher))
        cur.x, cur.y = 303, 302
        watcher.__scripts.OnUpdate(watcher)
        g = ns.Main.DragGhost()
        check("[4] still under 4px: still no ghost", g == nil or g:IsShown() == false)
        cur.x, cur.y = 309, 300
        watcher.__scripts.OnUpdate(watcher)
        g = ns.Main.DragGhost()
        check("[4] past 4px the drag starts", g ~= nil and g:IsShown() == true)
        -- QM-256: the STAY header is keyed `stay` (KEEP + LOOK folded).
        foci = headerFor("stay")
        s.reset()
        rows[3].__scripts.OnDragStop(rows[3])
        check("[4] ...and drops normally", #s.set == 1 and s.set[1].verdict == "keep", #s.set)

        -- the chip is a click control: no drag starts on it, and its click still works
        local c = rows[5].chip
        -- QM-091: read the id BEFORE the click -- the click re-sections the item
        -- and the repaint puts a DIFFERENT item in this pooled widget.
        local chipID = idOf(rows[5])
        check("[4] the chip has no drag handlers", c.__scripts.OnDragStart == nil and c.__scripts.OnDragStop == nil
            and c.__drag == nil)
        s.reset()
        c.__scripts.OnClick(c, "LeftButton")
        check("[4] ...and a chip click still moves its own item", #s.set == 1 and s.set[1].id == chipID,
            #s.set .. " wrote " .. tostring(s.set[1] and s.set[1].id) .. " for chip " .. tostring(chipID))
    end

    do
        -- the mouse button released while the engine never sent a drag stop
        local ns, win = dragSetup()
        local s = spy(ns)
        local rows = shownRows()
        clickRow(rows[3])
        press(rows[3], 300, 300)
        cur.x, cur.y = 340, 300
        rows[3].__scripts.OnDragStart(rows[3])
        local g = ns.Main.DragGhost()
        foci = headerFor("vendor")
        override("IsMouseButtonDown", function() return true end)
        g.__scripts.OnUpdate(g)
        check("[4] button still down: the drag carries on", g:IsShown() == true and #s.set == 0)
        override("IsMouseButtonDown", function() return false end)
        s.reset()
        g.__scripts.OnUpdate(g)
        check("[4] button up but no OnDragStop (the row was rebuilt mid-drag): the drop is still settled, once",
            #s.applied == 1 and s.applied[1].verdict == "vendor" and g:IsShown() == false, #s.applied)
        rows[3].__scripts.OnDragStop(rows[3])
        release(rows[3])
        check("[4] ...a late OnDragStop and mouse-up change nothing", #s.applied == 1 and selSet(ns) == "2770", #s.applied)
    end

    -- ========================================================== 5 in combat
    do
        local ns, win = dragSetup()
        local s = spy(ns)
        local rows = shownRows()
        clickRow(rows[3]) clickRow(rows[4], "shift")
        local sel = selSet(ns)
        local okAll, err = pcall(function()
            setCombat(true)
            local b = ns.Main.bulkButtons
            -- QM-256: the bulk bar is Stay · Bank to v · Sell · Vendor · Clear --
            -- there is no "look" button any more (STAY is the do-nothing write).
            local allOff = true
            for _, k in ipairs({ "keep", "mail", "auction", "vendor", "clear" }) do
                if b[k]:IsEnabled() ~= false then allOff = false end
            end
            check("[5] in combat: every bulk button is disabled", allOff)
            s.reset()
            for _, k in ipairs({ "keep", "mail", "auction", "vendor" }) do
                b[k].__scripts.OnClick(b[k])
            end
            check("[5] ...and a click that gets through anyway changes nothing", #s.set == 0 and #s.applied == 0, #s.set)
            local tips = {}
            _G.GameTooltip.AddLine = function(self, line) tips[#tips + 1] = line end
            b.vendor.__scripts.OnEnter(b.vendor)
            check("[5] ...the tooltip says why", has(table.concat(tips, " / "), "Disabled in combat"), table.concat(tips, " / "))
            _G.GameTooltip.AddLine = nil

            local chipRow = rows[5]
            check("[5] in combat: the verdict chips are disabled", chipRow.chip:IsEnabled() == false)
            chipRow.chip.__scripts.OnClick(chipRow.chip, "LeftButton")
            ns.Main.ClickChip(chipRow, false)
            ns.Main.ClickChip(chipRow, true)
            check("[5] ...chip cycling does nothing (click, shift-click, direct call)", #s.set == 0, #s.set)

            -- menu items too
            rows[3].__scripts.OnMouseUp(rows[3], "RightButton")
            local menu = _G.FacteurMenu
            for _, r in ipairs(menu and kids(menu) or {}) do
                if rawget(r, "__kind") == "Button" and r.__scripts.OnClick then pcall(r.__scripts.OnClick, r) end
            end
            check("[5] ...and so do the right-click menu choices", #s.set == 0, #s.set)

            -- drag
            press(rows[3], 300, 300)
            cur.x, cur.y = 360, 300
            rows[3].__scripts.OnDragStart(rows[3])
            local g = ns.Main.DragGhost()
            foci = headerFor("vendor")
            rows[3].__scripts.OnDragStop(rows[3])
            check("[5] a drag cannot start in combat, and a stray stop applies nothing",
                (g == nil or g:IsShown() == false) and #s.set == 0, #s.set)

            -- a drag in flight when combat starts
            setCombat(false)
            press(rows[3], 300, 300)
            cur.x, cur.y = 360, 300
            rows[3].__scripts.OnDragStart(rows[3])
            g = ns.Main.DragGhost()
            check("[5] out of combat the same drag starts", g and g:IsShown() == true)
            setCombat(true)
            check("[5] combat starting cancels a drag in flight", g:IsShown() == false)
            rows[3].__scripts.OnDragStop(rows[3])
            check("[5] ...and its stop applies nothing", #s.set == 0, #s.set)

            -- selecting is harmless in combat
            clickRow(rows[6])
            check("[5] clicking a row to select still works in combat", selSet(ns) == tostring(idOf(rows[6])), selSet(ns))

            setCombat(false)
            check("[5] out of combat the buttons are back", b.keep:IsEnabled() == true and b.mail:IsEnabled() == true
                and rows[5].chip:IsEnabled() == true)
            s.reset()
            b.vendor.__scripts.OnClick(b.vendor)
            check("[5] ...and work", #s.applied == 1 and s.applied[1].verdict == "vendor", #s.applied)
        end)
        check("[5] nothing in combat threw", okAll, err)
    end

    -- =========================================================== 6 hint + debug
    do
        local ns, win = dragSetup()
        -- QM-023: this block counts the overrides a drop writes, so the fixture's
        -- three player-classified mail rows are cleared first (openWindow).
        ns.db.overrides = {}
        local want = "Click a row to select " .. DOT .. " shift = range " .. DOT .. " drag onto a group to move"
        local hint, old
        -- QM-247: the row hint lives on the items page with the rows it describes.
        for _, k in ipairs(kids(_G.FacteurItemsPage)) do
            if rawget(k, "__kind") == "FontString" then
                local t = text(k)
                if t == want then hint = k end
                if has(t, "/fac mail") or has(t, "/fs") or has(t, "Click a chip") then old = t end
            end
        end
        check("[6] the hint under the list is the card's line", hint ~= nil)
        check("[6] ...and the old '/fac mail - /fs' hint is gone", old == nil, old)
        local pt = hint and hint.__pts
        check("[6] ...one line, anchored above the footer buttons (56px + 9)", hint and pt
            and pt[1][1] == "BOTTOMLEFT" and pt[1][5] == 56 + 9,
            pt and (tostring(pt[1][1]) .. "/" .. tostring(pt[1][5])))

        local rows = shownRows()
        clickRow(rows[3]) clickRow(rows[4], "shift")
        local t = ns.Debug.Build()
        check("[6] /fac debug shows the selection count and the last drop", has(t, "selected=2 drop=none"),
            t:match("folded=[^\n]*"))
        press(rows[3], 300, 300)
        cur.x, cur.y = 360, 300
        rows[3].__scripts.OnDragStart(rows[3])
        foci = headerFor("vendor")
        rows[3].__scripts.OnDragStop(rows[3])
        t = ns.Debug.Build()
        check("[6] ...and after a drop says what it did", has(t, "drop=2 moved -> vendor via header vendor"),
            t:match("folded=[^\n]*"))
        check("[6] ...with the override count the card asks for",
            has(t, "overrides  : 2 (first 12:") or has(t, "overrides") and has(t, "2 (first"), t:match("overrides[^\n]*"))
    end

    -- ================================================== 7 the card's 60-item bag
    do
        local ns = openWindow(files, sixty(), ROLES, true)
        -- QM-023: 60 items and 60 overrides expected -- start from the fixture's
        -- three player-classified mail rows cleared (their items are not in this bag).
        ns.db.overrides = {}
        local win = _G.FacteurFrame
        local s = spy(ns)
        capture()
        ctrlA(win)
        check("[7] a bank alt's 60 items: Ctrl+A selects all 60", #ns.Main.SelectedIDs() == 60, #ns.Main.SelectedIDs())
        check("[7] ...the bar reads '60 selected ->'", (function()
            for _, k in ipairs(kids(ns.Main.bulkBar)) do
                if rawget(k, "__kind") == "FontString" and text(k) == "60 selected ->" then return true end
            end
        end)())
        s.reset()
        local v = ns.Main.bulkButtons.vendor
        v.__scripts.OnClick(v)
        check("[7] ONE click moves all 60: 60 overrides, one Refresh, one chat line",
            #s.set == 60 and s.refresh == 1 and said("60 items -> vendor") == 1 and #chat == 1
            and ns.Judge:OverrideCount() == 60, #s.set .. "/" .. s.refresh .. "/" .. #chat)
        check("[7] ...and the list now has one section", sectionKeys(ns) == "vendor=60", sectionKeys(ns))
    end

    -- ============================================ 8 QM-191 header MINIMIZE
    -- The header's "_" collapses the window; QM-211 added a floating mark that
    -- sits where the window was (block [10] pins that) and the ROUND MINIMAP
    -- BUTTON stays a second restore point -- its left-click is
    -- ns.Main:Toggle(). Pinned here: one builder for both header buttons (same
    -- face, size, anchor row, press shift), disjoint rects, the collapse hides
    -- the window AND its popups, the icon stays, the icon brings the window back
    -- to the same working set, combat queues instead of hiding, and no ESC
    -- entry is added (the client hides EVERY listed frame).
    do
        local ns = openWindow(files, eight(), ROLES, true)
        local win = _G.FacteurFrame
        local function headerButtons()
            local close, min
            for _, k in ipairs(kids(win)) do
                if rawget(k, "__kind") == "Button" and rawget(k, "__glyph") then
                    if rawget(k, "__glyph") == "X" then close = k
                    elseif rawget(k, "__glyph") == "_" then min = k end
                end
            end
            return close, min
        end
        local function glyphsOf(b)
            local fs, texts = 0, {}
            for _, k in ipairs(kids(b)) do
                if rawget(k, "__kind") == "FontString" then
                    fs = fs + 1
                    texts[#texts + 1] = tostring(rawget(k, "__text"))
                end
            end
            return fs, table.concat(texts, "|")
        end
        --- The colour a header mark actually wears: the X's FontString records
        --- SetTextColor's answer, a texture records SetVertexColor's.
        local function glyphColor(b)
            for _, k in ipairs(kids(b)) do
                if rawget(k, "__kind") == "FontString" then return rawget(k, "__col") end
            end
            return nil
        end
        local function sameColor(a, b)
            if type(a) ~= "table" or type(b) ~= "table" then return false end
            for i = 1, 4 do
                if math.abs((tonumber(a[i]) or 0) - (tonumber(b[i]) or 0)) > 1e-9 then return false end
            end
            return true
        end
        --- How much ink a mark lays down: rgb at its own alpha (the header's
        --- resting/hover pair differs in ALPHA on these tokens, not in rgb).
        local function bright(c)
            if type(c) ~= "table" then return -1 end
            local a = tonumber(c[4]) or 1
            return ((tonumber(c[1]) or 0) + (tonumber(c[2]) or 0) + (tonumber(c[3]) or 0)) * a
        end
        --- left/right edges resolved from the recorded TOPRIGHT anchor + size,
        --- never from the literals the code used: an anchor is not a corner.
        local function edges(b)
            local p = (rawget(b, "__pts") or {})[1]
            local sz = rawget(b, "__size")
            if not (p and sz) then return nil end
            local right = p[4]
            return right - sz[1], right, p[1], p[5]
        end

        local close, min = headerButtons()
        check("[8] the header carries the close X", close ~= nil)
        local minCount = 0
        for _, k in ipairs(kids(win)) do
            if rawget(k, "__glyph") == "_" then minCount = minCount + 1 end
        end
        check("[8] ...and exactly one MINIMIZE '_' beside it", min ~= nil and minCount == 1, minCount)
        if close and min then
            local cf, ct = glyphsOf(close)
            local mf, mt = glyphsOf(min)
            check("[8] one mark per control: the X carries one fontstring reading X",
                cf == 1 and ct == "X", cf .. ":" .. ct)
            -- QM-227: MINIMIZE draws a RULE now, not a text glyph. An
            -- underscore's ink sits at the font's underscore position -- below a
            -- capital's optical centre -- so at the player's scale the pair read
            -- as misaligned. One control, one mark: no glyph string, one white
            -- texture tinted from the label's own token.
            local rule = rawget(min, "rule")
            check("[8] ...and MINIMIZE draws ONE rule texture, no glyph string",
                mf == 0 and rule ~= nil
                    and rawget(rule, "__tex") == "Interface\\Buttons\\WHITE8X8",
                mf .. ":" .. mt .. " rule=" .. tostring(rule and rawget(rule, "__tex")))
            -- the rule's size is stated in DEVICE pixels, so the band's mark is
            -- the same weight at every scale (the band rule). 8 is the floor the
            -- card states: half a 24-unit button is only 7.7 px at 0.64.
            local rsz = rawget(rule, "__size")
            check("[8] ...whose width is at least 8 PHYSICAL px and 2 px thick",
                rsz ~= nil and (tonumber(rsz[1]) or 0) * (ns.Main.Scale() or 1) >= 8 - 1e-6
                    and math.abs((tonumber(rsz[2]) or 0) * (ns.Main.Scale() or 1) - 2) < 1e-6,
                rsz and ("%sx%s UI @%s"):format(tostring(rsz[1]), tostring(rsz[2]),
                    tostring(ns.Main.Scale())))
            -- the X keeps its glyph and the pair shares one tint: the hover paints
            -- BOTH from the same token, so one cannot brighten alone.
            local xc = glyphColor(close)
            local rc = rawget(rule, "__vc")
            check("[8] the rule wears the X label's own resting tint",
                xc ~= nil and rc ~= nil and sameColor(xc, rc),
                "x=" .. (xc and table.concat(xc, ",") or "nil") ..
                " rule=" .. (rc and table.concat(rc, ",") or "nil"))
            min.__scripts.OnEnter(min)
            local rh = rawget(rule, "__vc")
            close.__scripts.OnEnter(close)
            local xh = glyphColor(close)
            check("[8] ...and each hover brightens its own mark from the same token",
                xh ~= nil and rh ~= nil and sameColor(xh, rh)
                    and bright(rh) > bright(rc),
                "hover x=" .. (xh and table.concat(xh, ",") or "nil") ..
                " rule=" .. (rh and table.concat(rh, ",") or "nil"))
            min.__scripts.OnLeave(min)
            close.__scripts.OnLeave(close)
            local csz, msz = rawget(close, "__size"), rawget(min, "__size")
            check("[8] both header buttons are the close button's own size (24x24)",
                csz and msz and csz[1] == 24 and csz[2] == 24 and msz[1] == 24 and msz[2] == 24,
                msz and (tostring(msz[1]) .. "x" .. tostring(msz[2])))
            local cl, cr, cp, cy = edges(close)
            local ml, mr, mp, my = edges(min)
            check("[8] both anchor TOPRIGHT on the window, on the same row",
                cp == "TOPRIGHT" and mp == "TOPRIGHT" and cy == my,
                ("%s/%s y %s/%s"):format(tostring(cp), tostring(mp), tostring(cy), tostring(my)))
            check("[8] the two rects are DISJOINT (minimize ends left of the close)",
                cl and ml and mr < cl,
                ("min %s..%s close %s..%s"):format(tostring(ml), tostring(mr), tostring(cl), tostring(cr)))
            -- QM-218: the version chip lives LEFT of MINIMIZE, so it must END at
            -- or before MINIMIZE's left edge -- AND it must be anchored to
            -- MINIMIZE itself. It was anchored to the close box's LEFT, which
            -- put it straight over the MINIMIZE glyph; a check that only
            -- compared numbers (chip right = close.left - 8) read that as
            -- "left of minimize" and passed. Read the anchor's target.
            local chip = win and win.__qmVersionChip
            local cp2 = chip and (rawget(chip, "__pts") or {})[1]
            -- resolve the chip's right edge against the frame it is REALLY
            -- anchored to (the close box pre-fix, MINIMIZE after)
            local chipRelLeft = (cp2 and (cp2[2] == min and ml or cl)) or nil
            local chipRight = (cp2 and chipRelLeft) and (chipRelLeft + (tonumber(cp2[4]) or 0)) or nil
            check("[8] the version chip is anchored to MINIMIZE and clears it",
                chip ~= nil and cp2 ~= nil and cp2[1] == "RIGHT" and cp2[2] == min
                    and chipRight ~= nil and chipRight <= ml,
                ("chip %s -> %s x=%s (right %s) vs min left %s"):format(
                    tostring(cp2 and cp2[1]), tostring(cp2 and cp2[2] == min and "min" or "other"),
                    tostring(cp2 and cp2[4]), tostring(chipRight), tostring(ml)))
        end

        local mm = ns.MinimapButton and ns.MinimapButton()
        check("[8] the minimap icon survives the collapse as a SECOND restore point",
            mm ~= nil and mm:IsShown() == true)
        local escOnly = (#_G.UISpecialFrames == 1 and _G.UISpecialFrames[1] == "FacteurFrame")
        check("[8] UISpecialFrames still lists the window alone (no button, no icon)",
            escOnly, table.concat(_G.UISpecialFrames, ","))

        -- the working set a collapse must not lose: a selection, the row menu
        -- open, the tab it is on. (QM-199 retired the "Everyone needs" minimum
        -- prompt, so the menu is the popup this fixture drives.)
        local rows = shownRows()
        local row = rows[3]
        local selID = tostring(idOf(row))
        local tabBefore = ns.Tabs.Current()
        clickRow(row)
        row.__scripts.OnMouseUp(row, "RightButton")
        check("[8] (before minimizing: a row is selected and the row menu is up)",
            selSet(ns) == selID and _G.FacteurMenu ~= nil and _G.FacteurMenu:IsShown() == true,
            selSet(ns))

        local okMin, errMin = pcall(min.__scripts.OnClick, min)
        check("[8] clicking MINIMIZE hides the window and does not throw",
            okMin and win:IsShown() == false, errMin)
        check("[8] ...it takes the row menu with it", _G.FacteurMenu:IsShown() == false)
        check("[8] ...and the retired minimum prompt is not even a frame any more",
            _G.FacteurMinPrompt == nil, tostring(_G.FacteurMinPrompt))
        -- QM-247: IsVisible, not IsShown -- the client's IsShown is the frame's OWN
        -- flag (a hidden window does not clear its children's flags); "is it on
        -- screen" is IsVisible.
        check("[8] ...and the bulk bar (no popup survives the collapse)",
            ns.Main.bulkBar:IsVisible() == false)
        check("[8] the minimap icon is still there, still shown (nothing destroyed it)",
            mm ~= nil and mm:IsShown() == true and rawget(mm, "__parent") == Minimap,
            mm and tostring(rawget(mm, "__parent")))
        local dbg = ns.Debug.Build()
        check("[8] /fac debug tells 'collapsed' from 'the icon is gone' (main=hidden, minimap=yes)",
            has(dbg, "main=hidden") and has(dbg, "minimap=yes") and has(dbg, "esc=1"),
            dbg:match("frames[^\n]*"))

        -- the icon's LEFT-click is the restore
        mm.__scripts.OnClick(mm, "LeftButton")
        check("[8] the icon's LEFT-click brings the window back", win:IsShown() == true)
        check("[8] ...on the tab it was on", ns.Tabs.Current() == tabBefore, ns.Tabs.Current())
        check("[8] ...with the selection intact (a collapse is not a close)",
            selSet(ns) == selID, selSet(ns))
        check("[8] ...and no popup re-opened by itself",
            (_G.FacteurMenu == nil or _G.FacteurMenu:IsShown() == false))

        -- the X is still a CLOSE: it forgets the selection. The two buttons do
        -- different things -- that is why there are two.
        close.__scripts.OnClick(close)
        check("[8] the X still closes and clears the selection",
            win:IsShown() == false and selSet(ns) == "", selSet(ns))

        -- combat: the click queues, says so, and finishes on PLAYER_REGEN_ENABLED
        capture()
        win:Show()
        setCombat(true)
        min.__scripts.OnClick(min)
        check("[8] in combat MINIMIZE queues instead of touching the frame", win:IsShown() == true)
        check("[8] ...and says so in chat instead of doing nothing",
            said("the window minimizes when combat ends") == 1, table.concat(chat, " / "))
        setCombat(false)
        check("[8] PLAYER_REGEN_ENABLED finishes the queued hide", win:IsShown() == false)
        check("[8] ...and consumes the flag (nothing is left pending)",
            ns.Main.minimizePending ~= true)
    end

    -- =============================== 8b QM-227: the MINIMIZE RULE, both scales
    -- What this pins: the rule's CENTER sits 1 device px above the X label's
    -- CENTER at the player's 0.64 AND at 1.0, so a stray dy cannot lift it or
    -- drop it off the pair. It is an ANCHOR identity, not an ink measurement --
    -- both CENTER points are hard-coded, and the emulator draws WHITE8X8 as its
    -- magenta placeholder -- but it catches the drift the card exists to fix.
    -- WHY 1 px ABOVE: a label is centred on its LINE BOX, and a capital's ink
    -- ends at the baseline with the descent empty beneath it, so the ink centre
    -- sits ABOVE the box centre. Measured ink centroids on the evidence render
    -- (page-items.png, x 1586..1652): a centred rule sat 1.89 screen px BELOW
    -- the X's; one PhysPx of lift puts it 0.10 px off. The two scales are
    -- pinned separately: one offset that happened to fit 0.64 would be untested
    -- at 1.0, and the other way round.
    do
        local WANT = { ["0.64"] = 1, ["1.00"] = 1 }
        for _, scale in ipairs({ 0.64, 1.0 }) do
            local ns = openWindow(files, eight(), ROLES, false, scale)
            local win = _G.FacteurFrame
            local close, min
            for _, k in ipairs(kids(win)) do
                if rawget(k, "__kind") == "Button" and rawget(k, "__glyph") then
                    if rawget(k, "__glyph") == "X" then close = k
                    elseif rawget(k, "__glyph") == "_" then min = k end
                end
            end
            local tag = ("%.2f"):format(scale)
            local live = ns.Main.Scale()
            --- the CENTER anchor's y offset, from whichever shape the stub
            --- recorded (a list tuple for suite-instrumented widgets, a named
            --- table for the base stub's textures).
            local function centreOf(w)
                local p = ((rawget(w, "__pts") or rawget(w, "__points") or {})[1])
                if type(p) ~= "table" then return nil end
                return tonumber(p[5] or p.y) or 0
            end
            local xLabel = close and close.label
            local rule = min and rawget(min, "rule")
            local dx = xLabel and centreOf(xLabel) or nil
            local dr = rule and centreOf(rule) or nil
            local offset = (dr ~= nil and dx ~= nil) and (dr - dx) * live or nil
            check("[8b] at uiScale " .. tag .. " the rule anchors 1 px above the X label's centre",
                offset ~= nil and math.abs(offset - WANT[tag]) <= 0.05,
                ("scale=%s x=%s rule=%s offset=%.2f px (pinned %s)"):format(
                    tag, tostring(dx), tostring(dr), offset or 0, tostring(WANT[tag])))
            local rsz = rule and rawget(rule, "__size")
            check("[8b] ...and at " .. tag .. " it is still the 8+ px wide, 2 px rule",
                rsz ~= nil and (tonumber(rsz[1]) or 0) * live >= 8 - 1e-6
                    and math.abs((tonumber(rsz[2]) or 0) * live - 2) < 1e-6,
                rsz and ("%sx%s UI = %.2fx%.2f px"):format(tostring(rsz[1]), tostring(rsz[2]),
                    (tonumber(rsz[1]) or 0) * live, (tonumber(rsz[2]) or 0) * live))
        end
    end

    -- ================================================== 9 QM-200: the way out
    -- The player classified Mageweave Bandage `keep` because its automatic
    -- verdict was vendor. Where he set it, the entry that clears the call names
    -- what his toon's own STOCK floor is still doing -- "floor 20, mail 12 above
    -- it" -- and with no floor the label stays the plain one it always had.
    local function menuLabels(row)
        row.__scripts.OnMouseUp(row, "RightButton")
        local labels = {}
        for _, kid in ipairs(kids(_G.FacteurMenu)) do
            if rawget(kid, "__kind") == "Button" and rawget(kid, "__shown") and kid.label then
                labels[#labels + 1] = kid.label:GetText()
            end
        end
        return labels
    end
    local function hasLabel(labels, want)
        for _, l in ipairs(labels) do if l == want then return true end end
        return false
    end
    do
        -- (a) no floor for the item: byte-identical to 0.29.33's entry.
        local ns = openWindow(files, { [0] = { 8544 } }, { bank = "Amelia" })
        check("[9] the bandage is on screen", rowFor("Mageweave Bandage") ~= nil,
            sectionKeys(ns))
        check("[9] the player calls it keep", ns.Judge:SetOverride(8544, "keep") == true)
        check("[9] no floor: the entry to clear it reads plain 'Automatic again'",
            hasLabel(menuLabels(rowFor("Mageweave Bandage")), "Automatic again"),
            table.concat(menuLabels(rowFor("Mageweave Bandage")), " | "))
    end
    do
        -- (b) his own STOCK floor on the item: the same entry names the numbers.
        local ns = openWindow(files, { [0] = { 8544 } }, { bank = "Amelia" })
        -- the key Orders uses for the toon playing (harness UnitName answers one
        -- first name, so the book is that toon's own row)
        local meKey = ns.Orders.Key(ns.PlayerName())
        ns.db.stock = { [meKey] = { ["8544"] = { hold = 20, toon = ns.PlayerName() } } }
        check("[9] the floor is the one the menu read", ns.Orders.Row(ns.PlayerName(), 8544) ~= nil
            and tonumber(ns.Orders.Row(ns.PlayerName(), 8544).hold) == 20, meKey)
        check("[9] the player calls it keep", ns.Judge:SetOverride(8544, "keep") == true)
        local labels = menuLabels(rowFor("Mageweave Bandage"))
        check("[9] a floor: the entry names the floor and the surplus above it",
            hasLabel(labels, "Automatic again (floor 20, mail 12 above it)"),
            table.concat(labels, " | "))
        check("[9] ...and the plain label is gone (one entry, never two)",
            hasLabel(labels, "Automatic again") == false, table.concat(labels, " | "))
    end
    -- (c)-(f) the label says what the CAP will do, not what the floor could do.
    -- ApplyKeepCounts mails only where the call is `keep`, a bank alt exists,
    -- the playing toon is not that alt and the row can ride the mailbox. Those
    -- three states are one click from the field report's own case, and each of
    -- them must keep the plain label.
    do
        -- (c) a ROUTE override with the same floor: the row stays skipped (the
        -- vendor run sells it), so nothing mails.
        local ns = openWindow(files, { [0] = { 8544 } }, { bank = "Amelia" })
        local meKey = ns.Orders.Key(ns.PlayerName())
        ns.db.stock = { [meKey] = { ["8544"] = { hold = 20, toon = ns.PlayerName() } } }
        check("[9] the player calls it vendor", ns.Judge:SetOverride(8544, "vendor") == true)
        local labels = menuLabels(rowFor("Mageweave Bandage"))
        check("[9] a vendor call with a floor keeps the plain label (nothing mails)",
            hasLabel(labels, "Automatic again"), table.concat(labels, " | "))
        check("[9] ...and never names a floor the cap pass will not act on",
            hasLabel(labels, "Automatic again (floor 20, mail 12 above it)") == false,
            table.concat(labels, " | "))
    end
    do
        -- (d) keep + floor with NO bank alt: the pass returns before the loop.
        local ns = openWindow(files, { [0] = { 8544 } }, {})
        local meKey = ns.Orders.Key(ns.PlayerName())
        ns.db.stock = { [meKey] = { ["8544"] = { hold = 20, toon = ns.PlayerName() } } }
        check("[9] no bank alt: the floor is still there",
            ns.Alts:Bank() == nil and ns.Orders.Row(ns.PlayerName(), 8544) ~= nil, tostring(ns.Alts:Bank()))
        check("[9] the player calls it keep", ns.Judge:SetOverride(8544, "keep") == true)
        local labels = menuLabels(rowFor("Mageweave Bandage"))
        check("[9] keep + floor but no bank alt: plain label (no mail possible)",
            hasLabel(labels, "Automatic again"), table.concat(labels, " | "))
    end
    do
        -- (e) the playing toon IS the bank alt: the sink keeps the lot
        -- (ApplyKeepCounts sets ownForCap=nil), so the note must not print.
        local ns = openWindow(files, { [0] = { 8544 } }, { bank = "Amelia" })
        local meKey = ns.Orders.Key(ns.PlayerName())
        ns.db.stock = { [meKey] = { ["8544"] = { hold = 20, toon = ns.PlayerName() } } }
        check("[9] the player calls it keep", ns.Judge:SetOverride(8544, "keep") == true)
        ns.Alts:Set("bank", ns.PlayerName())
        check("[9] the bank alt is the toon playing", ns.SameToon(ns.Alts:Bank(), ns.PlayerName()) == true,
            tostring(ns.Alts:Bank()))
        local labels = menuLabels(rowFor("Mageweave Bandage"))
        check("[9] on the bank alt with a floor: plain label (the sink keeps the lot)",
            hasLabel(labels, "Automatic again"), table.concat(labels, " | "))
    end
    do
        -- (f) a soulbound row with the same floor and the same call: the
        -- mailbox gate wins the row, so nothing mails and the label is plain.
        local ns = openWindow(files, { [0] = { 8545 } }, { bank = "Amelia" })
        local meKey = ns.Orders.Key(ns.PlayerName())
        ns.db.stock = { [meKey] = { ["8545"] = { hold = 20, toon = ns.PlayerName() } } }
        check("[9] the soulbound row is on screen", rowFor("Soulbound Bandage") ~= nil, sectionKeys(ns))
        check("[9] the player calls the bound stack keep", ns.Judge:SetOverride(8545, "keep") == true)
        local labels = menuLabels(rowFor("Soulbound Bandage"))
        check("[9] a bound row with a floor: plain label (the mailbox refuses it)",
            hasLabel(labels, "Automatic again"), table.concat(labels, " | "))
    end

    do
        -- (g) QM-204: a BOUND SIBLING STACK of the same item. The cap pass skips
        -- the bound stack (SkipReason), so it is not "above the floor" and no
        -- letter carries it. The two stacks do not group -- the mailbox rule
        -- makes the bound one a keep row while the unbound one is a vendor row
        -- until the player classifies it -- so the pin opens the menu on the
        -- UNBOUND stack's own row (that is the row whose label the defect
        -- inflated) and asks what it promises.
        local ns = openWindow(files,
            { [0] = { { id = 8544, count = 12 }, { id = 8544, count = 20, bound = true } } },
            { bank = "Amelia" })
        local meKey = ns.Orders.Key(ns.PlayerName())
        ns.db.stock = { [meKey] = { ["8544"] = { hold = 20, toon = ns.PlayerName() } } }
        local function stackRow(bound)
            for _, r in ipairs(shownRows()) do
                local e = rawget(r, "__entry")
                if e and e.itemID == 8544 and (e.bound == true) == bound then return r end
            end
        end
        check("[9] the mixed fixture shows both stacks as their own rows",
            stackRow(true) ~= nil and stackRow(false) ~= nil, sectionKeys(ns))
        check("[9] the player calls the bandage keep", ns.Judge:SetOverride(8544, "keep") == true)
        local labels = menuLabels(stackRow(false))
        check("[9] a bound sibling stack does not count toward the floor's mail",
            hasLabel(labels, "Automatic again (floor 20, mail 0 above it)"),
            table.concat(labels, " | "))
        check("[9] ...and never promises the bound stack's 20 as mail",
            hasLabel(labels, "Automatic again (floor 20, mail 12 above it)") == false,
            table.concat(labels, " | "))
    end
    do
        -- (h) the mirrored all-unbound case stays exactly what it was: the same
        -- 12 + 20, both mailable, still promises the 12 above the floor.
        local ns = openWindow(files,
            { [0] = { { id = 8544, count = 12 }, { id = 8544, count = 20 } } },
            { bank = "Amelia" })
        local meKey = ns.Orders.Key(ns.PlayerName())
        ns.db.stock = { [meKey] = { ["8544"] = { hold = 20, toon = ns.PlayerName() } } }
        check("[9] the player calls the bandage keep", ns.Judge:SetOverride(8544, "keep") == true)
        local labels = menuLabels(rowFor("Mageweave Bandage"))
        check("[9] all-unbound 12 + 20 against floor 20 still promises mail 12",
            hasLabel(labels, "Automatic again (floor 20, mail 12 above it)"),
            table.concat(labels, " | "))
    end

    -- ================================ 10 QM-211 the floating collapse mark
    -- The header "_" collapses to a MARK THAT SITS WHERE THE WINDOW WAS (the
    -- player's decision, 2026-12-11), not only to the minimap ring: one button,
    -- built with the window, drawn with the ring's own texture, anchored to the
    -- window's top-left at the badge's rect, shown ONLY while the window is
    -- down, click = the QM-191 restore, right-click = settings, and no
    -- SavedVariable for any of it.
    --- A widget's first point, whichever shape recorded it: a frame made after
    --- instrument() carries positional `__pts`, a texture carries the base
    --- stub's keyed `__points`. Both answer point, relativeTo, relativePoint,
    --- x, y -- the anchor AS WRITTEN, which is the only honest way to resolve a
    --- rect (QM-069: an anchor is not a corner).
    local function firstPoint(w)
        local p = (rawget(w, "__pts") or {})[1]
        if p then return p[1], p[2], p[3], p[4], p[5] end
        p = (rawget(w, "__points") or {})[1]
        if p then return p.pt, p.rel, p.rpt, p.x, p.y end
        return nil
    end
    --- The centre of a CENTER-on-TOPLEFT anchor: (x, y) IS the centre, and the
    --- relative frame is returned so the caller can demand the SAME origin.
    local function centreOn(w)
        local pt, rel, rpt, x, y = firstPoint(w)
        if pt ~= "CENTER" or rpt ~= "TOPLEFT" or type(rel) ~= "table" then return nil end
        return tonumber(x) or 0, tonumber(y) or 0, rel
    end
    --- A canonical dump of a table tree: sorted keys, so two reads of the same
    --- saved state compare byte for byte (functions/volatile values would show
    --- up as a diff, which is the point).
    local function serialize(v, seen)
        local t = type(v)
        if t ~= "table" then return t .. ":" .. tostring(v) end
        seen = seen or {}
        if seen[v] then return "cycle" end
        seen[v] = true
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = tostring(k) end
        table.sort(keys)
        local parts = {}
        for _, k in ipairs(keys) do
            local raw = v[k]
            if raw == nil then
                for kk, vv in pairs(v) do if tostring(kk) == k then raw = vv break end end
            end
            parts[#parts + 1] = k .. "=" .. serialize(raw, seen)
        end
        seen[v] = nil
        return "{" .. table.concat(parts, ",") .. "}"
    end

    do
        local ns = openWindow(files, eight(), ROLES, true)
        local win = _G.FacteurFrame
        local btn = _G.FacteurCollapseButton
        local scale = ns.Main.Scale()
        check("[10] the floating collapse mark is built WITH the window, once", type(btn) == "table")
        check("[10] ...and is HIDDEN while the window is up (no mark at login/reload)",
            btn ~= nil and btn:IsShown() == false, btn and tostring(btn:IsShown()))

        -- (8) no new SavedVariables key: a plain /fac open/close cycle leaves the
        -- saved state byte-identical. The mark's place is derived from the
        -- window, so nothing about it is stored.
        local before = serialize(ns.db)
        ns.Main:Toggle()                       -- close
        check("[10] closing the window does not put a mark up (a close is not a collapse)",
            btn:IsShown() == false)
        ns.Main:Toggle()                       -- open again
        OpenEverySection(ns)                   -- a re-open is folded again except LOOK
        local after = serialize(ns.db)
        check("[10] a /fac open/close cycle leaves ns.db byte-identical (no new key)",
            before == after)

        -- (1) the art: the minimap button's OWN texture, not a generated circle.
        local mm = type(ns.MinimapButton) == "function" and ns.MinimapButton() or nil
        local mine, ring = nil, nil
        if btn and btn.icon then mine = rawget(btn.icon, "__tex") end
        if mm and mm.icon then ring = rawget(mm.icon, "__tex") end
        check("[10] the mark and the minimap button draw the SAME master (badge = 128, icon = 64)",
            mine ~= nil and ring ~= nil
            and mine == ns.MarkIcon and ring == ns.MinimapIcon
            and mine ~= ring,
            tostring(mine) .. " vs " .. tostring(ring))
        check("[10] ...which is the addon's shipped mark art, not a generated circle",
            type(mine) == "string" and mine:find("FacteurIcon128", 1, true) ~= nil
            and type(ring) == "string" and ring:find("FacteurIcon64", 1, true) ~= nil,
            tostring(mine) .. " / " .. tostring(ring))

        -- (1) sized through the pixel helpers: 28-32 PHYSICAL px, art 1:1.
        local sz = btn and rawget(btn, "__size")
        local phys = sz and tonumber(sz[1]) and sz[1] * scale
        check("[10] the mark is 28-32 PHYSICAL px (32 at uiScale 0.64)", phys ~= nil
            and phys >= 28 and phys <= 32, tostring(phys))
        local isz = btn and btn.icon and rawget(btn.icon, "__size")
        check("[10] ...and the mark art is drawn at the button's own size (source 128 >= draw)",
            isz ~= nil and sz ~= nil and isz[1] == sz[1] and isz[2] == sz[2],
            isz and (tostring(isz[1]) .. "x" .. tostring(isz[2])))

        -- (1) WHERE: its centre is the header badge's centre (the badge's own
        -- recorded anchor is the reference, never a constant re-derived here).
        local bx, by, brel = centreOn(btn)
        local hx, hy, href = centreOn(ns.Main.headerMark)
        check("[10] the mark and the header badge are anchored to the window's own corner",
            brel == win and href == win)
        local dist
        if bx and hx then
            dist = math.sqrt((bx - hx) * (bx - hx) + (by - hy) * (by - hy)) * scale
        end
        check("[10] its centre is within 4 PHYSICAL px of where the header badge is",
            dist ~= nil and dist <= 4,
            dist and ("%.2f px"):format(dist))

        -- (7) never behind the window: same strata, above the window's level;
        -- and it is hidden whenever the window is, so the window's own drag
        -- ghost (TOOLTIP, and only while a row drags inside the window) never
        -- shares the screen with it.
        local ws = win.GetFrameStrata and win:GetFrameStrata() or nil
        local bs = btn and btn.GetFrameStrata and btn:GetFrameStrata() or nil
        check("[10] the mark sits on the window's own strata, above the window's level",
            ws == "DIALOG" and bs == "DIALOG"
            and (btn:GetFrameLevel() or 0) > (win:GetFrameLevel() or 0),
            tostring(bs) .. "@" .. tostring(btn and btn:GetFrameLevel())
                .. " vs " .. tostring(ws) .. "@" .. tostring(win:GetFrameLevel()))
        check("[10] ...and is hidden whenever the window is (the drag ghost's screen)",
            win:IsShown() == true and btn:IsShown() == false)

        -- (1)+(2) the collapse: "_" hides, the mark appears, a click restores the
        -- SAME working set.
        local rows = shownRows()
        local row = rows[3]
        local selID = tostring(idOf(row))
        local tabBefore = ns.Tabs.Current()
        clickRow(row)
        local dbBeforeCollapse = serialize(ns.db)
        local min
        for _, k in ipairs(kids(win)) do
            if rawget(k, "__glyph") == "_" then min = k end
        end
        min.__scripts.OnClick(min)
        check("[10] '_' hides the window", win:IsShown() == false)
        check("[10] ...and puts the floating mark on screen", btn:IsShown() == true)
        check("[10] ...and marks the hide as a COLLAPSE", ns.Main.minimized == true)
        check("[10] ...and the collapse itself writes nothing to ns.db (no new key)",
            serialize(ns.db) == dbBeforeCollapse)
        local dbg = ns.Debug.Build()
        check("[10] /fac debug names the collapsed state (main=hidden, collapse=shown)",
            has(dbg, "main=hidden") and has(dbg, "collapse=shown"), dbg:match("frames[^\n]*"))

        btn.__scripts.OnClick(btn, "LeftButton")
        check("[10] clicking the mark reopens the window", win:IsShown() == true)
        check("[10] ...on the same tab", ns.Tabs.Current() == tabBefore, ns.Tabs.Current())
        check("[10] ...with the same selection (a collapse is not a close)",
            selSet(ns) == selID, selSet(ns))
        check("[10] ...hides the mark and clears Main.minimized",
            btn:IsShown() == false and ns.Main.minimized == false)
        local dbgBack = ns.Debug.Build()
        check("[10] ...and /fac debug says so (main=shown, collapse=hidden)",
            has(dbgBack, "main=shown") and has(dbgBack, "collapse=hidden"),
            dbgBack:match("frames[^\n]*"))

        -- (3) right-click: settings, the ring's own action. It opens the window
        -- on the SETTINGS page (that is what ns.Settings:Open does from the
        -- ring too) and never loses the working set.
        min.__scripts.OnClick(min)
        check("[10] (before right-clicking: collapsed again)", btn:IsShown() == true)
        btn.__scripts.OnClick(btn, "RightButton")
        check("[10] right-click opens settings", ns.Tabs.Current() == "settings",
            tostring(ns.Tabs.Current()))
        check("[10] ...and the mark goes away with the window's own open", btn:IsShown() == false)
        check("[10] ...keeping the selection (a settings visit is not a close)",
            selSet(ns) == selID, selSet(ns))

        -- (6) combat: the click queues, says so, and the mark appears only when
        -- the deferred collapse actually runs.
        ns.Tabs.Show(tabBefore)
        capture()
        setCombat(true)
        min.__scripts.OnClick(min)
        check("[10] in combat '_' shows NO mark yet and says why",
            win:IsShown() == true and btn:IsShown() == false
            and said("the window minimizes when combat ends") == 1,
            table.concat(chat, " / "))
        setCombat(false)
        check("[10] PLAYER_REGEN_ENABLED finishes it: window down, mark up",
            win:IsShown() == false and btn:IsShown() == true)

        -- (4) every OTHER open path hides it: the window's own OnShow is the one
        -- place, so the ring, /fac and the mailbox all get it for free.
        win:Show()
        check("[10] any other open (ring, /fac, mailbox) takes the mark down with it",
            win:IsShown() == true and btn:IsShown() == false)
    end

    -- (1)+(5) the same mark at the PLAYER's uiScale: 0.64 means 1 UI unit is
    -- 1.5625 device px, so a 32 px draw is 50 UI units -- and a literal 32-unit
    -- SetSize (the failure this pins) is 20 px on his screen.
    do
        local ns = openWindow(files, eight(), ROLES, false, 0.64)
        local win = _G.FacteurFrame
        local btn = _G.FacteurCollapseButton
        local scale = ns.Main.Scale()
        check("[10] the fixture runs at the player's uiScale 0.64", math.abs(scale - 0.64) < 1e-6,
            tostring(scale))
        local sz = btn and rawget(btn, "__size")
        local phys = sz and tonumber(sz[1]) and sz[1] * scale
        check("[10] at 0.64 the draw is still 32 PHYSICAL px", phys ~= nil
            and math.abs(phys - 32) <= 1, tostring(phys))
        local bx, by, brel = centreOn(btn)
        local hx, hy, href = centreOn(ns.Main.headerMark)
        local dist
        if bx and hx then
            dist = math.sqrt((bx - hx) * (bx - hx) + (by - hy) * (by - hy)) * scale
        end
        check("[10] ...and its centre is still the badge's centre (within 4 physical px)",
            brel == win and href == win and dist ~= nil and dist <= 4,
            dist and ("%.2f px"):format(dist))
        check("[10] a fresh window at 0.64 has no mark on screen",
            btn ~= nil and btn:IsShown() == false)
    end

    -- ================================ 11 QM-226 the mark drags, remembers, clamps
    -- The player's ask (2026-12-11): "make the collapse Facteur icon movable by
    -- dragging it". The mark keeps ONE gesture model with the rows -- press,
    -- DRAG_PX (4) or it was a click, suppressClick -- so a 2 px nudge still
    -- restores the window and a 4 px move never does. A drop writes ONE key
    -- (`ns.db.collapsePos`, a bare { point, x, y }, the PanelPos shape) and the
    -- next show puts the mark back there, clamped inside the screen. With no
    -- saved spot the geometry is QM-211's, unchanged.
    --- The mark's whole screen rect in UI units, resolved from the ONE anchor
    --- pair it carries (a CENTER-on-TOPLEFT point names a centre, a corner-to-
    --- corner point names that corner). `sw`/`sh` are the fixture screen.
    local function markRect(b, sw, sh)
        local pt, rel, rpt, x, y = firstPoint(b)
        local sz = rawget(b, "__size")
        local w = sz and tonumber(sz[1]) or nil
        if not (pt and w) then return nil end
        x, y = tonumber(x) or 0, tonumber(y) or 0
        local left, bottom
        if pt == "CENTER" then
            left, bottom = sw / 2 + x - w / 2, sh / 2 + y - w / 2
        elseif pt == "TOPLEFT" then
            left, bottom = x, sh - w + y
        elseif pt == "TOPRIGHT" then
            left, bottom = sw - w + x, sh - w + y
        elseif pt == "BOTTOMLEFT" then
            left, bottom = x, y
        elseif pt == "BOTTOMRIGHT" then
            left, bottom = sw - w + x, y
        else
            return nil
        end
        return { point = pt, left = left, bottom = bottom, right = left + w,
                 top = bottom + w, size = w }
    end

    do
        local ns = openWindow(files, eight(), ROLES, true)
        local win = _G.FacteurFrame
        local btn = _G.FacteurCollapseButton
        local SW, SH = _G.STUB_SCREEN_W, _G.STUB_SCREEN_H
        local min
        for _, k in ipairs(kids(win)) do
            if rawget(k, "__glyph") == "_" then min = k end
        end
        local pose = ns.Main.headerMarkPose
        --- A deep copy of the save, so the cycle's diff compares VALUES: the live
        --- table is mutated in place by the drop.
        local function snapshot(v)
            if type(v) ~= "table" then return v end
            local c = {}
            for k, vv in pairs(v) do c[k] = snapshot(vv) end
            return c
        end

        check("[11] the mark is a DRAG target (LeftButton) and a movable frame",
            rawget(btn, "__drag") == "LeftButton" and rawget(btn, "__movable") == true,
            tostring(rawget(btn, "__drag")) .. " / " .. tostring(rawget(btn, "__movable")))

        -- (5) no saved spot: QM-211's geometry, byte for byte.
        check("[11] with no saved spot the mark keeps QM-211's anchor",
            ns.db.collapsePos == nil and firstPoint(btn) ~= nil)
        min.__scripts.OnClick(min)
        local bx, by, brel = centreOn(btn)
        check("[11] (5) no collapsePos: CENTER on the window's badge, the old numbers",
            ns.db.collapsePos == nil and brel == win
            and bx == pose.left + pose.px / 2 and by == pose.top - pose.px / 2,
            ("%s/%s/%s x=%s y=%s"):format(tostring(brel == win), tostring(bx), tostring(by),
                tostring(pose.left), tostring(pose.top)))

        -- (1) 2 px is a CLICK: the window restores and the spot does not move.
        local anchorBefore = { firstPoint(btn) }
        local dbBefore = serialize(ns.db)
        press(btn, 300, 300)
        cur.x, cur.y = 302, 300
        btn.__scripts.OnDragStart(btn)
        release(btn)
        btn.__scripts.OnClick(btn, "LeftButton")
        local anchorAfter = { firstPoint(btn) }
        check("[11] (1) a 2 px press restores the window and moves nothing",
            win:IsShown() == true and btn:IsShown() == false
            and anchorBefore[1] == anchorAfter[1] and anchorBefore[4] == anchorAfter[4]
            and anchorBefore[5] == anchorAfter[5],
            ("shown=%s pt=%s x=%s y=%s"):format(tostring(win:IsShown()),
                tostring(anchorAfter[1]), tostring(anchorAfter[4]), tostring(anchorAfter[5])))
        -- (6) the same press must leave the SAVE alone: the write belongs to the
        -- DROP, never to the press or to any per-gesture path.
        check("[11] (6) a press that never drops writes nothing to the save",
            serialize(ns.db) == dbBefore,
            ("db changed: %s"):format(tostring(serialize(ns.db) ~= dbBefore)))

        -- (2) >4 px is a DRAG: the mark moves, the window does NOT open, and the
        -- drop writes the new spot.
        min.__scripts.OnClick(min)
        local winAnchorBefore = { firstPoint(win) }
        local dbCycle = snapshot(ns.db)
        press(btn, 300, 300)
        cur.x, cur.y = 900, 600
        btn.__scripts.OnDragStart(btn)
        local movingMidDrag = rawget(btn, "__moving") == true
        btn.__scripts.OnDragStop(btn)
        btn.__scripts.OnClick(btn, "LeftButton")     -- the engine's release, if any
        local saved = ns.db.collapsePos
        local sz = markRect(btn, SW, SH)
        local winAnchorAfter = { firstPoint(win) }
        check("[11] (2) a >4 px press drops the mark and never opens the window",
            win:IsShown() == false and btn:IsShown() == true,
            ("win=%s btn=%s"):format(tostring(win:IsShown()), tostring(btn and btn:IsShown())))
        check("[11] (2) ...the move is the client's own StartMoving, stopped on the drop",
            movingMidDrag and rawget(btn, "__moving") == false,
            ("mid=%s after=%s"):format(tostring(movingMidDrag), tostring(rawget(btn, "__moving"))))
        check("[11] (2) ...and the drop wrote ONE PanelPos record: TOPRIGHT -364 -104",
            type(saved) == "table" and saved.point == "TOPRIGHT"
            and saved.x == -364 and saved.y == -104,
            type(saved) == "table"
                and ("%s %s %s"):format(tostring(saved.point), tostring(saved.x), tostring(saved.y))
                or tostring(saved))
        check("[11] (2) ...anchored on the same corner as the save (no re-derive)",
            sz ~= nil and sz.point == "TOPRIGHT" and sz.left == 884 and sz.bottom == 584,
            sz and ("%s left=%s bottom=%s"):format(sz.point, sz.left, sz.bottom))
        check("[11] (2) dragging never moves the window",
            winAnchorBefore[1] ~= nil and winAnchorBefore[1] == winAnchorAfter[1]
            and winAnchorBefore[4] == winAnchorAfter[4]
            and winAnchorBefore[5] == winAnchorAfter[5],
            ("anchor %s:%s/%s -> %s:%s/%s"):format(tostring(winAnchorBefore[1]),
                tostring(winAnchorBefore[4]), tostring(winAnchorBefore[5]),
                tostring(winAnchorAfter[1]), tostring(winAnchorAfter[4]),
                tostring(winAnchorAfter[5])))

        -- (6) the whole cycle leaves every OTHER key byte-identical: a plain
        -- open/close writes nothing, and the only new key in the save is the
        -- mark's own spot. A save on the press (or per frame) fails here -- the
        -- snapshot below is taken BEFORE the drag, so any earlier write shows.
        btn.__scripts.OnClick(btn, "LeftButton")     -- restore
        min.__scripts.OnClick(min)                   -- collapse again
        local added, changed, removed = {}, {}, {}
        for k, v in pairs(ns.db) do
            local key = tostring(k)
            local had, hadV
            for kk, vv in pairs(dbCycle) do
                if tostring(kk) == key then had, hadV = true, vv end
            end
            if not had then
                added[#added + 1] = key
            elseif serialize(hadV) ~= serialize(v) then
                changed[#changed + 1] = key
            end
        end
        for k in pairs(dbCycle) do
            local key, gone = tostring(k), true
            for kk in pairs(ns.db) do if tostring(kk) == key then gone = false end end
            if gone then removed[#removed + 1] = key end
        end
        table.sort(added) table.sort(changed) table.sort(removed)
        check("[11] (6) the cycle adds exactly ONE key (collapsePos), changes and removes none",
            #added == 1 and added[1] == "collapsePos" and #changed == 0 and #removed == 0
            and type(ns.db.collapsePos) == "table"
            and ns.db.collapsePos.point == "TOPRIGHT",
            ("added=[%s] changed=[%s] removed=[%s]"):format(table.concat(added, ","),
                table.concat(changed, ","), table.concat(removed, ",")))
    end

    -- (3)+(4) the SAVE is read back on the next collapse -- a fresh session's
    -- restored table, before any drag -- and a spot that no longer fits the
    -- screen is clamped instead of lost.
    do
        local ns = openWindow(files, eight(), ROLES, true)
        local win = _G.FacteurFrame
        local btn = _G.FacteurCollapseButton
        local min
        for _, k in ipairs(kids(win)) do
            if rawget(k, "__glyph") == "_" then min = k end
        end
        -- (3) a spot from the previous session wins over the window's corner.
        ns.db.collapsePos = { point = "BOTTOMLEFT", x = 120, y = 90 }
        min.__scripts.OnClick(min)
        local pt, rel, rpt, x, y = firstPoint(btn)
        check("[11] (3) a saved spot is restored on the next collapse, not the window's corner",
            btn:IsShown() == true and pt == "BOTTOMLEFT" and rel == _G.UIParent
            and rpt == "BOTTOMLEFT" and x == 120 and y == 90,
            ("%s %s/%s %s %s"):format(tostring(pt), tostring(rel == _G.UIParent), tostring(rpt),
                tostring(x), tostring(y)))
    end

    do
        local ns = openWindow(files, eight(), ROLES, true)
        local win = _G.FacteurFrame
        local btn = _G.FacteurCollapseButton
        local SW, SH = _G.STUB_SCREEN_W, _G.STUB_SCREEN_H
        local min
        for _, k in ipairs(kids(win)) do
            if rawget(k, "__glyph") == "_" then min = k end
        end
        -- (4) a spot saved against a WIDER screen: left 5000 / top 4000 down is
        -- off this one in both axes. The clamp keeps the corner and pulls the
        -- rect inside: left 1280-32 = 1248, bottom 0 (top 32).
        ns.db.collapsePos = { point = "TOPLEFT", x = 5000, y = -4000 }
        min.__scripts.OnClick(min)
        local pt, rel, rpt, x, y = firstPoint(btn)
        local r = markRect(btn, SW, SH)
        check("[11] (4) an off-screen saved spot is clamped inside the screen",
            pt == "TOPLEFT" and rpt == "TOPLEFT" and x == 1248 and y == -688
            and r ~= nil and r.left == 1248 and r.right == 1280
            and r.bottom == 0 and r.top == 32,
            ("%s %s %s rect=%s/%s..%s/%s"):format(tostring(pt), tostring(x), tostring(y),
                tostring(r and r.left), tostring(r and r.bottom),
                tostring(r and r.right), tostring(r and r.top)))
        check("[11] (4) ...and the clamp says it fired (one place for the numbers)",
            type(ns.Main.collapseClamped) == "table"
            and ns.Main.collapseClamped.x == 1248 and ns.Main.collapseClamped.y == -688,
            type(ns.Main.collapseClamped) == "table"
                and ("%s %s"):format(tostring(ns.Main.collapseClamped.x),
                    tostring(ns.Main.collapseClamped.y)) or tostring(ns.Main.collapseClamped))
    end

    do
        -- A hand-edited table is a no-op with a reason, never a blank screen:
        -- the mark falls back to QM-211's anchor on the window's badge.
        local ns = openWindow(files, eight(), ROLES, true)
        local win = _G.FacteurFrame
        local btn = _G.FacteurCollapseButton
        local min
        for _, k in ipairs(kids(win)) do
            if rawget(k, "__glyph") == "_" then min = k end
        end
        ns.db.collapsePos = { point = "NOWHERE", x = 1, y = 1 }
        min.__scripts.OnClick(min)
        local bx, by, brel = centreOn(btn)
        local pose = ns.Main.headerMarkPose
        check("[11] an unusable saved record falls back to the window's badge (no blank mark)",
            brel == win and bx == pose.left + pose.px / 2
            and by == pose.top - pose.px / 2,
            ("%s x=%s y=%s"):format(tostring(brel == win), tostring(bx), tostring(by)))
    end

    do
        -- The promotion path, which is the one the REAL client needs: the engine
        -- can deliver OnDragStart before the cursor has moved 4 px, and the same
        -- watcher that serves the rows has to promote the press later -- while
        -- the mark is up, i.e. while the WINDOW is hidden. A watcher parented to
        -- the window would never tick there.
        local ns = openWindow(files, eight(), ROLES, true)
        local win = _G.FacteurFrame
        local btn = _G.FacteurCollapseButton
        local min
        for _, k in ipairs(kids(win)) do
            if rawget(k, "__glyph") == "_" then min = k end
        end
        min.__scripts.OnClick(min)
        local watcher = ns.Main.dragWatcher
        local wparent = type(watcher) == "table"
            and (rawget(watcher, "__parent")
                 or (type(watcher.GetParent) == "function" and watcher:GetParent())) or nil
        check("[11] (2) the drag watcher lives OUTSIDE the window (it must tick while the mark is up)",
            type(watcher) == "table" and wparent == _G.UIParent and wparent ~= win,
            tostring(wparent) .. " vs win")
        press(btn, 300, 300)
        btn.__scripts.OnDragStart(btn)          -- delivered before the cursor moved
        check("[11] (2) OnDragStart under 4 px is PENDING: nothing moves yet",
            win:IsShown() == false and rawget(btn, "__moving") ~= true
            and btn:IsShown() == true)
        cur.x, cur.y = 306, 300                 -- now past DRAG_PX
        watcher.__scripts.OnUpdate(watcher)
        check("[11] (2) ...and the watcher promotes it to a real drag at 4 px",
            rawget(btn, "__moving") == true)
        btn.__scripts.OnDragStop(btn)
        check("[11] (2) ...which settles on the drop like any other drag",
            rawget(btn, "__moving") == false and win:IsShown() == false
            and type(ns.db.collapsePos) == "table")
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("ux2 failures: " .. failures) end
end

_G.RUN = run
