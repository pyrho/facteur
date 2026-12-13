-- ux4.lua -- QM-020c evidence: the per-item floor's UI ("Everyone needs at
-- least...") -- the menu entry, the prompt, the row hint, the Settings list, the
-- /fac debug line and (QM-098) the LOW STOCK notice.
--
-- RETIRED by QM-199 (2026-12-10). The player retired the account-wide
-- "Everyone needs" floor (ns.db.minPerToon): "it overcomplicates the logic and
-- even the UX". Every block this file drew aimed at that model:
--
--   [1]..[6]   the menu entry, the prompt, Enter / blank / bad value / Esc
--   [7]        the row hint "everyone needs N . short: A, B"
--   [8], [17]  the Settings list, its Clear buttons and its scroll window
--   [9], [10], [11], [12]  the prompt frame, its glyphs, typing, no-Skin
--   [13], [15], [19]  the LOW STOCK notice, its tooltip and its band
--   [14]       the footer band that only moved because of that notice
--
-- The BEHAVIOUR is gone, not unproven: this file pins the RETIREMENT -- no menu
-- entry, no prompt frame, no hint, no Settings section, no LOW STOCK strip, no
-- `minimums` debug line -- AND that the page and the window still build with
-- their surviving controls in exactly the places they had. An old save that
-- still carries minPerToon changes nothing on screen.
-- tools/harness/mutate-qm199.py breaks these pins on purpose.
--
-- Run AFTER harness.lua (it uses that strict widget/API stub); it replaces RUN:
--
--   node run.js <addonDir> harness.lua ux4.lua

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
    [2318] = { name = "Light Leather", classID = 7, sub = 6, ilvl = 1, q = 1, sell = 2 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 6 },
    [7001] = { name = "Tattered Rag", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 40 },
    -- QM-101: the player's own fixture (4 stacks of 5) and a quest item, so a
    -- blocked floor can be proven for `quest` as well as `override`/`bound`.
    [1710] = { name = "Greater Healing Potion", classID = 0, sub = 1, ilvl = 5, q = 1, sell = 5, stack = 5 },
    [7002] = { name = "A Sealed Missive", classID = 12, sub = 0, ilvl = 1, q = 1, sell = 0 },
    -- QM-106: two BOUND fixtures whose bindType differs, so the blocked-floor
    -- hint is proven to carry the ITEM's word: 7010 is bindType 1 (the client
    -- prints BoP for it), 7011 is a bound BoE (bindType 2 -> Soulbound). Both
    -- class 15 / not equippable, so the row reason IS the bind word ("BoP" /
    -- "Soulbound") and not an Upgrade or vendor sentence.
    [7010] = { name = "Bonded Sigil", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 25, bind = 1 },
    [7011] = { name = "Old Chestplate", classID = 15, sub = 0, ilvl = 1, q = 1, sell = 25, bind = 2 },
}

local function installBags(contents)
    -- QM-101: a slot is an item id, or `{ id = <id>, bound = true }` for the
    -- soulbound fixture the blocked-floor rule needs.
    local function slotOf(bag, slot)
        local v = (contents[bag] or {})[slot]
        if type(v) == "table" then return v.id, v.bound == true end
        return v, false
    end
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
    end
    override("C_Container", {
        GetContainerNumSlots = function(bag) return #(contents[bag] or {}) end,
        GetContainerItemLink = function(bag, slot)
            local id = slotOf(bag, slot)
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            local id, bound = slotOf(bag, slot)
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.stack or 1, quality = it.q,
                isBound = bound, hasNoValue = it.sell == 0 }
        end,
        PickupContainerItem = function() return nil end,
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
    override("UnitClass", function() return "Warrior", "WARRIOR" end)
    override("GetInventorySlotInfo", function(name) return 5, name end)
    override("GetInventoryItemLink", function() return nil end)
end

--- Syndicator's read-only API, the way qm020a plants it (before the load: the
--- addon caches its availability probe).
local function person(name, bags)
    return { character = name, realmNormalized = "Test", className = "PALADIN",
        race = "Human", sex = 2, bags = bags or 0, bank = 0, mail = 0,
        equipped = 0, auctions = 0, void = 0 }
end
local function plantSyndicator(rows, chars)
    override("Syndicator", { API = {
        -- QM-098: `rows` may be a function(itemID) -> rows, for a fixture whose
        -- stock differs per item; a table answers every item alike (as before).
        GetInventoryInfoByItemID = function(itemID)
            return { characters = type(rows) == "function" and rows(itemID) or rows, guilds = {} }
        end,
        GetAllCharacters = function() return chars end,
        IsReady = function() return true end,
    } })
end

-- --------------------------------------------------------------- instrument
local created
local function instrument()
    created = {}
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        created[#created + 1] = w
        -- QM-030: the caret check needs where each hairline was PLACED (both
        -- poses) and that both were turned, so points and rotations are kept
        -- here the way ux1's own instrument() keeps them.
        local ct = w.CreateTexture
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            t.SetPoint = function(s, ...)
                local pts = rawget(s, "__pts") or {}
                pts[#pts + 1] = { ... }
                rawset(s, "__pts", pts)
            end
            t.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
            return t
        end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
        w.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
        -- QM-098: the hint line is a FontString and its bottom edge is read from
        -- the anchors it was given, so strings record their points too; and the
        -- mouse state is recorded, so a notice's EnableMouse(false) can be seen.
        local cfs = w.CreateFontString
        w.CreateFontString = function(self, ...)
            local fs = cfs(self, ...)
            fs.SetPoint = function(s, ...)
                local pts = rawget(s, "__pts") or {}
                pts[#pts + 1] = { ... }
                rawset(s, "__pts", pts)
            end
            fs.ClearAllPoints = function(s) rawset(s, "__pts", {}) end
            return fs
        end
        w.EnableMouse = function(s, on) rawset(s, "__mouseOn", on and true or false) end
        return w
    end)
end

local function kids(w) return rawget(w, "__children") or {} end
local function text(fs) return fs and fs.GetText and fs:GetText() or nil end

local function shownRows()
    local list = {}
    for _, k in ipairs(kids(_G.FacteurScrollContent)) do
        if rawget(k, "__shown") and rawget(k, "__entry") ~= nil then list[#list + 1] = k end
    end
    return list
end
local function rowFor(name)
    for _, r in ipairs(shownRows()) do
        if has(text(r.label), name) then return r end
    end
end

local chat = {}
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
    for _, line in ipairs(chat) do
        if has(line, needle) then n = n + 1 end
    end
    return n
end

--- QM-030: a stand-in for EllesmereUI's public skin API. Registering captures
--- the callback; the test fires it the way PLAYER_LOGIN does, with a skin whose
--- CloseButton draws its own glyph texture (that is what the real
--- WSkin.CloseButton does: atlas "uitools-icon-close" on the button).
local euiSkin
local function plantEui()
    override("EllesmereUI", {
        RegisterSkin = function(name, fn)
            euiSkin = fn
            return true
        end,
    })
end

local function openWindow(files, contents, opts)
    opts = opts or {}
    reset()
    override("InCombatLockdown", function() return false end)
    override("GetCurrentKeyBoardFocus", function() return nil end)
    installBags(contents)
    -- QM-098: the player's uiScale, planted before the load (Skin reads it once),
    -- the way ctafit does: C_CVar.GetCVar, there is no bare GetCVar on 16001.
    if opts.scale then
        override("C_CVar", { GetCVar = function(name)
            if name == "uiScale" then return tostring(opts.scale) end
        end })
    end
    if opts.synd then plantSyndicator(opts.synd.rows, opts.synd.chars) end
    if opts.eui then plantEui() end
    local ns = loadFresh(files)
    -- QM-101: the blocked-floor fixture stands AT the mailbox as the bank alt,
    -- so the toon you are on is named; every Judge pass caches it on first use.
    if opts.me then ns.PlayerName = function() return opts.me end end
    for key, toon in pairs(opts.roles or {}) do ns.Alts:Set(key, toon) end
    instrument()
    capture()
    ns.Main:Toggle()
    OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
    return ns
end

local function without(files, name)
    local list = {}
    for _, f in ipairs(files) do
        if f.name ~= name then list[#list + 1] = f end
    end
    return list
end

--- The row-menu button with this label (the menu is opened by a right click).
local function menuButton(row, label)
    row.__scripts.OnMouseUp(row, "RightButton")
    local labels, found = {}, nil
    for _, kid in ipairs(kids(_G.FacteurMenu)) do
        if kid.__kind == "Button" and rawget(kid, "__shown") and kid.label then
            labels[#labels + 1] = kid.label:GetText()
            if kid.label:GetText() == label then found = kid end
        end
    end
    return found, labels
end

--- A button's label: custom buttons keep a .label fontstring, the template
--- ones (UIPanelButtonTemplate) answer GetText.
local function btnText(w)
    if w.GetText then
        local t = w:GetText()
        if t ~= nil then return t end
    end
    return w.label and w.label.GetText and w.label:GetText() or nil
end

local function press(box, key)
    -- A handler that was never set must read as "nothing happened" (so a
    -- check FAILs by name), not as a nil-call crash of the whole suite.
    local h = box.__scripts[key]
    if h then h(box) end
end

local function walk(w, fn)
    fn(w)
    for _, k in ipairs(kids(w)) do walk(k, fn) end
end

local function settingsRows()
    local rows = {}
    walk(_G.FacteurSettings, function(w)
        if rawget(w, "clear") and rawget(w, "count") then rows[#rows + 1] = w end
    end)
    return rows
end
local function settingsText()
    local t = {}
    walk(_G.FacteurSettings, function(w)
        if rawget(w, "__kind") == "FontString" then t[#t + 1] = { fs = w, text = w:GetText() } end
    end)
    return t
end
local function textShown(needle)
    for _, t in ipairs(settingsText()) do
        if has(t.text, needle) and rawget(t.fs, "__shown") then return true end
    end
    return false
end
--- A fontstring whose text IS exactly this. Not a shown-check: the stub hides
--- every child of the page when Build ends and never re-shows it, so only the
--- parts the addon shows by hand (rows, empty line) carry a meaningful flag.
local function textExact(want)
    for _, t in ipairs(settingsText()) do
        if t.text == want then return true end
    end
    return false
end
local function buttonShown(label)
    local found
    walk(_G.FacteurSettings, function(w)
        if rawget(w, "__kind") == "Button" and btnText(w) == label and rawget(w, "__shown") then
            found = w
        end
    end)
    return found
end

local ROLES = { bank = "Coppergate" }
local BAGS = { [0] = { 2318, 2770, 2589, 7001 } }

-- Where a widget's edges sit, read from the anchors the stub recorded (`__pts`)
-- and the heights the addon set -- nothing is re-derived from the addon's own
-- constants.
local function ptsOf(w) return rawget(w, "__pts") or {} end

--- A page control by its label, SHOWN or not: the stub hides every child of a
--- page when Build ends (see textExact), so only the parts the addon shows by
--- hand carry a meaningful `__shown` flag.
local function pageButton(label)
    local found
    walk(_G.FacteurSettings, function(w)
        if rawget(w, "__kind") == "Button" and btnText(w) == label then found = w end
    end)
    return found
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ================================================== 1 the menu entry
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        local leather = rowFor("Light Leather")
        local keepBtn, labels = menuButton(leather, "Keep N here...")
        check("[1] the row menu still offers 'Keep N here...'", keepBtn ~= nil,
            table.concat(labels, "|"))
        check("[1] ...and offers NO 'Everyone needs at least...'",
            not has(table.concat(labels, "|"), "Everyone needs"),
            table.concat(labels, "|"))
        local _, ore = menuButton(rowFor("Copper Ore"), "Everyone needs at least...")
        check("[1] a second row's menu has no floor entry either",
            not has(table.concat(ore, "|"), "Everyone needs"), table.concat(ore, "|"))
    end

    -- ================================================== 2 the prompt is gone
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        check("[2] no floor prompt frame is ever built",
            _G.FacteurMinPrompt == nil and _G.FacteurMinCountBox == nil,
            tostring(_G.FacteurMinPrompt))
        check("[2] Main has no floor entry points",
            rawget(ns.Main, "OpenMinPrompt") == nil and rawget(ns.Main, "BuildMinPrompt") == nil
            and rawget(ns.Main, "ApplyMinPrompt") == nil and rawget(ns.Main, "FloorHint") == nil,
            tostring(rawget(ns.Main, "OpenMinPrompt")))
        check("[2] ...and Judge has no floor storage or status left",
            rawget(ns.Judge, "SetMinimum") == nil and rawget(ns.Judge, "Minimum") == nil
            and rawget(ns.Judge, "ClearMinimum") == nil and rawget(ns.Judge, "FloorStatus") == nil)
    end

    -- ================================================== 3 the Settings page
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        ns.Settings:Open()
        check("[3] the page has no 'Everyone needs' title", not textExact("Everyone needs"))
        check("[3] ...no floor list, rail or thumb",
            _G.FacteurFloorList == nil and _G.FacteurFloorRail == nil
            and _G.FacteurFloorThumb == nil,
            tostring(_G.FacteurFloorList))
        check("[3] ...and no 'Clear all' button",
            pageButton("Clear all") == nil, tostring(pageButton("Clear all")))
        check("[3] the page still builds its surviving controls",
            pageButton("Clear classifications") ~= nil and _G.FacteurTooltipToggle ~= nil
            and _G.FacteurOrdersToggle ~= nil,
            tostring(pageButton("Clear classifications")))
    end

    -- ================================================== 4 the row hint
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        ns.db.minPerToon = { [2318] = 20 }
        ns.Main.Refresh()
        local r = rowFor("Light Leather")
        check("[4] an old floor writes no hint on the row",
            r ~= nil and not has(r.__hint, "everyone needs"), r and tostring(r.__hint))
        check("[4] ...and the reason column never carries it",
            r ~= nil and not has(text(r.reason), "everyone needs"),
            r and tostring(text(r.reason)))
    end

    -- ================================================== 5 the footer band
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        check("[5] the LOW STOCK strip is gone",
            rawget(ns.Main, "lowStrip") == nil and rawget(ns.Main, "lowText") == nil
            and rawget(ns.Main, "SyncLowStock") == nil
            and rawget(ns.Main, "LowStockText") == nil
            and rawget(ns.Main, "LowStockLines") == nil
            and rawget(ns.Main, "BuildLowStrip") == nil,
            tostring(rawget(ns.Main, "lowStrip")))
        check("[5] ...and the layout record has no lowStock field",
            ns.Main.LayoutInfo() ~= nil and ns.Main.LayoutInfo().lowStock == nil)
        local win, hint = _G.FacteurFrame, nil
        -- QM-247: the row hint is items content -- it hangs on the items page now.
        for _, k in ipairs(kids(_G.FacteurItemsPage)) do
            if rawget(k, "__kind") == "FontString"
                and has(rawget(k, "__text"), "Click a row to select") then hint = k end
        end
        local y = hint and ptsOf(hint)[1] and tonumber(ptsOf(hint)[1][5])
        -- FOOT_H is 56 in UI/Main.lua and the hint adds 9 above it. Before the
        -- retirement this read 56 + LOW STOCK height + 9 whenever the notice had
        -- anything to say; the band is now never taller than the footer.
        check("[5] the hint line sits 9 units above the plain 56-unit footer band (y = 65)",
            y == 65, tostring(y))
    end

    -- ================================================== 6 /fac debug
    do
        local ns = openWindow(files, BAGS, { roles = ROLES,
            synd = { chars = { "Brinwen-Test" }, rows = function()
                return { person("Brinwen", 0) }
            end } })
        ns.db.minPerToon = { [2589] = 8 }
        local dump = ns.Debug.Build()
        check("[6] the dump has no `minimums` line", not has(dump, "minimums   :"),
            (dump:match("minimums   : ([^\n]*)") or "?"))
        check("[6] the `stock` line reads the per-toon demand", has(dump, "stock      : none short"),
            (dump:match("stock      : ([^\n]*)") or "?"))
        check("[6] ...and the retired floor appears ONCE, as the save note only",
            select(2, dump:gsub("Everyone needs", "")) == 1
            and has(dump, "save: 1 old \"Everyone needs\" floor ignored")
            and not has(dump, "minPerToon"),
            (dump:match("save: ([^\n]*)") or "no save note"))
        ns.db.stock = { brinwen = { ["2589"] = { hold = 20, toon = "Brinwen" } } }
        dump = ns.Debug.Build()
        check("[6] a per-toon hold short by 20 reads `stock : 1 short (2589 -20)`",
            has(dump, "stock      : 1 short (2589 -20)"),
            (dump:match("stock      : ([^\n]*)") or "?"))
    end

    -- ================================================== 7 nothing moved
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        ns.Settings:Open()
        local tip, ord = _G.FacteurTooltipToggle, _G.FacteurOrdersToggle
        check("[7] the item-tooltip switch keeps its gold-column place (x 330, y 282)",
            tip ~= nil and ptsOf(tip)[1] ~= nil and ptsOf(tip)[1][2] == 330
            and ptsOf(tip)[1][3] == -282,
            tip and tostring(ptsOf(tip)[1] and ptsOf(tip)[1][2]) .. "/"
                .. tostring(ptsOf(tip)[1] and ptsOf(tip)[1][3]))
        check("[7] the Orders switch keeps its top at 396",
            ord ~= nil and ptsOf(ord)[1] ~= nil and ptsOf(ord)[1][3] == -396,
            ord and tostring(ptsOf(ord)[1] and ptsOf(ord)[1][3]))
        check("[7] the window still builds (a page with a real height)",
            rawget(_G.FacteurSettings, "__h") ~= nil and ns.Main.LayoutInfo() ~= nil,
            tostring(rawget(_G.FacteurSettings, "__h")))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("ux4 failures: " .. failures) end
end

_G.RUN = run
