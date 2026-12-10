-- ux4.lua -- QM-020c evidence: the per-item floor's UI ("Everyone needs at least...").
-- Run AFTER harness.lua (strict widget/API stub); it replaces RUN, so it runs alone:
--
--   node run.js <addonDir> harness.lua ux4.lua
--
-- One block each:
--   [1] the row menu offers "Everyone needs at least..." right after "Keep N here..."
--       and it opens FacteurMinPrompt for THAT row's item
--   [2] the prompt prefills with the current floor (empty when there is none)
--   [3] Enter stores (Judge:Minimum reads it back), chats, closes
--   [4] blank / 0 clears the floor and chats
--   [5] a bad value is refused with a chat line, writes nothing, prompt stays up
--   [6] Esc closes without writing
--   [7] the row hint: "everyone needs N" (+ " . short: A, B" with Syndicator),
--       the verdict reason column untouched, no hint on a row without a floor
--   [8] Settings: the "Everyone needs" section lists every floor, a per-row
--       Clear and Clear all work, the empty state says so, a missing item
--       name falls back to "item <id>"
--   [9] the prompt is NOT in UISpecialFrames; hiding the window hides it
--  [10] the whole thing still works with UI/Skin.lua not loaded
--  [11] QM-020f: Ctrl+A while the floor prompt is up does not select the rows
--       (also in [7]: the hint names at most 3 characters; in [8]: QM-109 moved
--       the "one floor past the rows" edge to six floors, the rail's appearance).
--  [12] QM-030: one control, one glyph -- every close button (settings page,
--       gold graph, diagnostics menu, debug dump) exposes ONE "X" fontstring
--       and NO texture glyph, and its click still closes the window; the same
--       holds when an EllesmereUI-style skin paints the button (the skin's own
--       glyph then replaces ours, ours hides). Skin.Caret puts exactly TWO
--       textures on a header, both turned, with no third mark, and the open and
--       folded poses place the two arms on opposite sides of the apex.
--  [13] QM-098: LOW STOCK. One pass (Judge.StockPass) feeds the notice above the
--       footer, the shortfall column in Settings and /fac debug's `stock` line:
--       1 item / 2 items, UNITS not items, exactly-enough is not low, Syndicator
--       off is `unknown` (never 0 short), an unfloored item never appears, the
--       notice is not a click target, clearing the floor removes the line.
--  [14] QM-098: at 0.5 / 0.64 / 0.75 / 1.0 the strip fits its own text, sits on
--       the footer's top edge, hint / list / bulk bar move up by exactly its
--       height, the footer's children do not move, nothing low = today's edges.
--  [16] QM-101: a floor every row of which the pass skips (your keep, a bound
--       item, a quest item) is BLOCKED, not short: the row hint, the Settings
--       column and /fac debug read the one Judge.FloorStatus fact, name no
--       toon, and a mixed item (one bound stack + one free) is not blocked.
--  [17] QM-109: the "Everyone needs" list is a window of FIVE whole rows over
--       the name-sorted floors: the mouse wheel and the rail's thumb move it a
--       row at a time, both ends silent, a clear after a scroll re-clamps with
--       no stale slot, the header counts the list, the shortfall column follows
--       the scrolled rows, nothing below the section moves, no box in a row
--       overlaps another at uiScale 1.0 and 0.7.
--
-- Every check reads what a widget drew or what Judge stored after driving the
-- real handler (OnEnterPressed, OnEscapePressed, OnClick, OnMouseUp).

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

-- ------------------------------------------------------------ QM-098 fixture
-- The account's stock of each item: the bank alt Thessaly holds `held[id]`, the
-- three toons the floor is for (Amelia, Brinwen, Demetrius) hold nothing, the
-- toon you are on is Nocturne. A floor of 20 therefore asks 3 x 20 = 60 of the
-- account, and the bank alt's units are what it has on hand (Synd.Stock counts
-- the bank alt; Synd.Short, the roster, does not).
local STOCK_CHARS = { "Amelia-Test", "Brinwen-Test", "Demetrius-Test", "Nocturne-Test",
    "Thessaly-Test" }
local function stockWorld(files, held, opts)
    opts = opts or {}
    held = held or {}
    -- QM-129: `opts.rows` (a function(itemID) -> character records) replaces the
    -- default "every short toon at 0, the bank alt holds `held[id]`" answer, for
    -- a fixture whose toons are stocked differently from one another.
    local rows = opts.rows or function(id)
        return { person("Brinwen", 0), person("Amelia", 0), person("Demetrius", 0),
            person("Thessaly", held[id] or 0) }
    end
    local ns = openWindow(files, BAGS, { roles = { bank = "Thessaly" }, scale = opts.scale,
        synd = { chars = STOCK_CHARS, rows = rows } })
    for id, n in pairs(opts.floors or {}) do ns.Judge:SetMinimum(id, n) end
    ns.Main.Refresh()
    return ns
end
--- QM-129: a Syndicator answer where every short toon already holds `n` units
--- and the bank alt holds none -- nothing to route, nothing missing.
local function evenlyHeld(n)
    return function()
        return { person("Brinwen", n), person("Amelia", n), person("Demetrius", n),
            person("Thessaly", n) }
    end
end

--- The settings row of this item name (the page redrawn from saved state first).
local function floorRow(ns, name)
    ns.Settings:Open()
    for _, row in ipairs(settingsRows()) do
        if rawget(row, "__shown") and text(row.name) == name then return row end
    end
end
--- What the shortfall column shows on a row: its text when it is shown, else nil.
local function shortOf(row)
    if not row or not rawget(row.short, "__shown") then return nil end
    local t = text(row.short)
    return (t ~= nil and t ~= "") and t or nil
end
--- The lines the row's tooltip draws on hover.
local function hoverTip(row)
    local tips = {}
    _G.GameTooltip.AddLine = function(_, line) tips[#tips + 1] = line end
    row.__scripts.OnEnter(row)
    _G.GameTooltip.AddLine = nil
    return tips
end

--- QM-187: the lines the LOW STOCK notice draws on hover, captured at the same
--- source (GameTooltip.AddLine), plus whether the tooltip was UP while they were
--- drawn. OnLeave then runs, so the caller can assert it puts the tooltip away.
local function stripTip(strip)
    local tips = {}
    local saved = rawget(_G.GameTooltip, "AddLine")
    _G.GameTooltip.AddLine = function(_, line) tips[#tips + 1] = line end
    strip.__scripts.OnEnter(strip)
    local up = _G.GameTooltip:IsShown()
    if strip.__scripts.OnLeave then strip.__scripts.OnLeave(strip) end
    if saved then rawset(_G.GameTooltip, "AddLine", saved)
    else rawset(_G.GameTooltip, "AddLine", nil) end
    return tips, up
end

-- Where a widget's edges sit, in UI units measured UP from the window's bottom
-- edge, read from the anchors the stub recorded (`__pts`) and the heights the
-- addon set -- nothing is re-derived from the addon's constants.
local function ptsOf(w) return rawget(w, "__pts") or {} end
local function edgeY(w, side, win)
    if w == win then return side == "bottom" and 0 or rawget(win, "__h") end
    local hgt = rawget(w, "__h")
    if hgt == nil and rawget(w, "__kind") == "FontString" then hgt = w:GetHeight() end
    local function anchored(prefix)
        for _, p in ipairs(ptsOf(w)) do
            if p[1]:sub(1, #prefix) == prefix and type(p[2]) == "table" then
                local rel = p[3]:sub(1, 3) == "TOP" and "top" or "bottom"
                return edgeY(p[2], rel, win) + (tonumber(p[5]) or 0)
            end
        end
    end
    if side == "bottom" then
        local b = anchored("BOTTOM")
        if b then return b end
        local t = anchored("TOP")
        return t and hgt and (t - hgt) or nil
    end
    local t = anchored("TOP")
    if t then return t end
    local b = anchored("BOTTOM")
    return b and hgt and (b + hgt) or nil
end

--- Everything [14] reads off one built window.
local function measure(ns)
    local win = _G.FacteurFrame
    local m = { ns = ns, win = win, strip = ns.Main.lowStrip, fs = ns.Main.lowText,
        scroll = _G.FacteurScrollFrame, bulk = ns.Main.bulkBar }
    m.footer = ptsOf(m.strip)[1] and ptsOf(m.strip)[1][2]
    for _, k in ipairs(kids(win)) do
        if rawget(k, "__kind") == "FontString" and has(rawget(k, "__text"), "Click a row to select") then
            m.hint = k
        end
    end
    m.fb, m.ft = edgeY(m.footer, "bottom", win), edgeY(m.footer, "top", win)
    m.sb, m.st = edgeY(m.strip, "bottom", win), edgeY(m.strip, "top", win)
    m.hintB, m.scrollB = edgeY(m.hint, "bottom", win), edgeY(m.scroll, "bottom", win)
    m.bulkB, m.bulkT = edgeY(m.bulk, "bottom", win), edgeY(m.bulk, "top", win)
    for _, k in ipairs(kids(m.footer)) do
        if rawget(k, "__primary") then m.mail = k end
        if rawget(k, "__qmGhost") then m.refresh = k end
        if rawget(k, "__name") == "FacteurFooterNote" then m.note = k end
    end
    return m
end
--- One widget's anchors as a string, the relative frame named (the footer, a
--- button, the window), so two windows can be compared point for point.
local function pointSig(m, w)
    local parts = {}
    for _, p in ipairs(ptsOf(w)) do
        local rel = (p[2] == m.footer and "footer") or (p[2] == m.mail and "mail")
            or (p[2] == m.refresh and "refresh") or (p[2] == m.win and "window") or "?"
        parts[#parts + 1] = table.concat({ tostring(p[1]), rel, tostring(p[3]), tostring(p[4]),
            tostring(p[5]) }, ",")
    end
    return table.concat(parts, ";") .. "|h=" .. tostring(rawget(w, "__h"))
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ================================================== 1 the menu entry
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        local leather = rowFor("Light Leather")
        local btn, labels = menuButton(leather, "Everyone needs at least...")
        check("[1] the row menu offers 'Everyone needs at least...'", btn ~= nil, table.concat(labels, "|"))
        local keepAt, minAt
        for i, l in ipairs(labels) do
            if l == "Keep N here..." then keepAt = i end
            if l == "Everyone needs at least..." then minAt = i end
        end
        check("[1] ...right after 'Keep N here...'", keepAt and minAt == keepAt + 1,
            tostring(keepAt) .. "/" .. tostring(minAt))
        check("[1] no prompt exists before the click", _G.FacteurMinPrompt == nil)
        btn:Click()
        local p = _G.FacteurMinPrompt
        check("[1] clicking it opens FacteurMinPrompt", p ~= nil and p:IsShown() == true)
        check("[1] ...for that row's item (Light Leather 2318)", p and p.__entry and p.__entry.itemID == 2318,
            p and p.__entry and tostring(p.__entry.itemID))
        local ore = rowFor("Copper Ore")
        local btn2 = menuButton(ore, "Everyone needs at least...")
        btn2:Click()
        check("[1] another row retargets it (Copper Ore 2770)", p.__entry.itemID == 2770, tostring(p.__entry.itemID))
        check("[1] the keep prompt is not open at the same time",
            _G.FacteurKeepPrompt == nil or _G.FacteurKeepPrompt:IsShown() == false)
        check("[1] the prompt has its own edit box", _G.FacteurMinCountBox ~= nil
            and _G.FacteurMinCountBox == p.box)
    end

    -- ================================================== 2 prefill
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        local leather = rowFor("Light Leather")
        menuButton(leather, "Everyone needs at least..."):Click()
        local p = _G.FacteurMinPrompt
        check("[2] no floor yet: the box is empty", p.box:GetText() == "", tostring(p.box:GetText()))
        p:Hide()
        ns.Judge:SetMinimum(2318, 20)
        leather = rowFor("Light Leather")
        menuButton(leather, "Everyone needs at least..."):Click()
        check("[2] a stored floor prefills the box (20)", p.box:GetText() == "20", tostring(p.box:GetText()))
        local ore = rowFor("Copper Ore")
        menuButton(ore, "Everyone needs at least..."):Click()
        check("[2] another item's prompt does not inherit it", p.box:GetText() == "", tostring(p.box:GetText()))
    end

    -- ================================================== 3 Enter stores
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        local leather = rowFor("Light Leather")
        menuButton(leather, "Everyone needs at least..."):Click()
        local p = _G.FacteurMinPrompt
        capture()
        p.box:SetText("15")
        press(p.box, "OnEnterPressed")
        check("[3] Enter stores the floor: Judge:Minimum(2318) == 15", ns.Judge:Minimum(2318) == 15,
            tostring(ns.Judge:Minimum(2318)))
        check("[3] chat: 'everyone needs 15 of Light Leather'", said("everyone needs 15 of Light Leather") == 1,
            table.concat(chat, " / "))
        check("[3] the prompt closes", p:IsShown() == false)
        check("[3] nothing else was stored (one floor)", ns.Judge:MinimumCount() == 1, ns.Judge:MinimumCount())
        -- The window redrew: the row now carries the hint.
        check("[3] the list redrew with the new hint", has(rowFor("Light Leather").__hint, "everyone needs 15"),
            tostring(rowFor("Light Leather").__hint))
        -- The Set button does the same.
        menuButton(rowFor("Copper Ore"), "Everyone needs at least..."):Click()
        p.box:SetText("  8 ")
        local setBtn
        for _, k in ipairs(kids(p)) do
            if k.__kind == "Button" and btnText(k) == "Set" then setBtn = k end
        end
        check("[3] a Set button exists", setBtn ~= nil)
        if setBtn then setBtn:Click() end
        check("[3] Set stores too, spaces trimmed (Copper Ore = 8)", ns.Judge:Minimum(2770) == 8,
            tostring(ns.Judge:Minimum(2770)))
    end

    -- ================================================== 4 blank clears
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        ns.Judge:SetMinimum(2318, 15)
        ns.Judge:SetMinimum(2770, 4)
        menuButton(rowFor("Light Leather"), "Everyone needs at least..."):Click()
        local p = _G.FacteurMinPrompt
        capture()
        p.box:SetText("")
        press(p.box, "OnEnterPressed")
        check("[4] blank + Enter clears the floor", ns.Judge:Minimum(2318) == nil, tostring(ns.Judge:Minimum(2318)))
        check("[4] chat: 'minimum cleared for Light Leather'", said("minimum cleared for Light Leather") == 1,
            table.concat(chat, " / "))
        check("[4] the other item's floor is untouched", ns.Judge:Minimum(2770) == 4)
        check("[4] the prompt closes", p:IsShown() == false)
        menuButton(rowFor("Copper Ore"), "Everyone needs at least..."):Click()
        capture()
        p.box:SetText("0")
        press(p.box, "OnEnterPressed")
        check("[4] 0 clears as well", ns.Judge:Minimum(2770) == nil and said("minimum cleared for Copper Ore") == 1,
            tostring(ns.Judge:Minimum(2770)) .. " / " .. table.concat(chat, " / "))
    end

    -- ================================================== 5 bad value
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        ns.Judge:SetMinimum(2318, 20)
        menuButton(rowFor("Light Leather"), "Everyone needs at least..."):Click()
        local p = _G.FacteurMinPrompt
        for _, bad in ipairs({ "abc", "1.5", "-3", "2x" }) do
            capture()
            p.box:SetText(bad)
            press(p.box, "OnEnterPressed")
            check(("[5] '%s' is refused: the floor stays 20"):format(bad), ns.Judge:Minimum(2318) == 20,
                tostring(ns.Judge:Minimum(2318)))
            check(("[5] '%s': a chat line says so, no success line"):format(bad),
                said("couldn't read") == 1 and said("everyone needs") == 0 and said("minimum cleared") == 0,
                table.concat(chat, " / "))
            check(("[5] '%s': the prompt stays open"):format(bad), p:IsShown() == true)
        end
        check("[5] still exactly one floor", ns.Judge:MinimumCount() == 1, ns.Judge:MinimumCount())
        p.box:SetText("12")
        press(p.box, "OnEnterPressed")
        check("[5] fixing the value in the same prompt then works", ns.Judge:Minimum(2318) == 12 and not p:IsShown())
    end

    -- ================================================== 6 Esc
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        ns.Judge:SetMinimum(2318, 20)
        menuButton(rowFor("Light Leather"), "Everyone needs at least..."):Click()
        local p = _G.FacteurMinPrompt
        capture()
        p.box:SetText("99")
        press(p.box, "OnEscapePressed")
        check("[6] Esc closes the prompt", p:IsShown() == false)
        check("[6] ...and writes nothing (floor still 20)", ns.Judge:Minimum(2318) == 20, tostring(ns.Judge:Minimum(2318)))
        check("[6] ...and says nothing", #chat == 0, table.concat(chat, " / "))
        menuButton(rowFor("Copper Ore"), "Everyone needs at least..."):Click()
        p.box:SetText("5")
        press(p.box, "OnEscapePressed")
        check("[6] Esc on an empty floor stores nothing", ns.Judge:Minimum(2770) == nil and ns.Judge:MinimumCount() == 1)
    end

    -- ================================================== 7 the row hint
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        local before = rowFor("Light Leather")
        local reasonBefore = text(before.reason)
        check("[7] no floor: no 'everyone needs' hint", not has(before.__hint, "everyone needs"), tostring(before.__hint))
        ns.Judge:SetMinimum(2318, 20)
        ns.Main.Refresh()
        local r = rowFor("Light Leather")
        check("[7] a floor: the hint line reads 'everyone needs 20'", r.__hint == "everyone needs 20", tostring(r.__hint))
        check("[7] ...and is on screen", r.hint:GetText() == "everyone needs 20" and rawget(r.hint, "__shown") == true)
        check("[7] the verdict reason column never carries it", not has(text(r.reason), "everyone needs")
            and text(r.reason) == (r.__reason and tostring(r.__reason):sub(1, 36)), tostring(text(r.reason)))
        check("[7] a row without a floor keeps no such hint", not has(rowFor("Copper Ore").__hint, "everyone needs"),
            tostring(rowFor("Copper Ore").__hint))
        ns.Judge:ClearMinimum(2318)
        ns.Main.Refresh()
        check("[7] clearing the floor removes the hint", not has(rowFor("Light Leather").__hint, "everyone needs"),
            tostring(rowFor("Light Leather").__hint))
    end
    do
        -- With Syndicator: who is short, biggest shortfall first. Coppergate
        -- (the bank alt) holds plenty, Amelia 5, Brinwen has no record (0).
        local ns = openWindow(files, BAGS, { roles = ROLES, synd = {
            rows = { person("Amelia", 5), person("Coppergate", 50) },
            chars = { "Amelia-Test", "Brinwen-Test", "Coppergate-Test" } } })
        ns.Judge:SetMinimum(2318, 20)
        ns.Main.Refresh()
        local r = rowFor("Light Leather")
        check("[7] with Syndicator the hint names who is short",
            r.__hint == "everyone needs 20 " .. DOT .. " short: Brinwen, Amelia", tostring(r.__hint))
        check("[7] ...a toon at or over the floor is not named", not has(r.__hint, "Coppergate"))
        ns.Judge:SetMinimum(2318, 100)
        ns.Main.Refresh()
        r = rowFor("Light Leather")
        check("[7] a bigger floor still reads", has(r.__hint, "everyone needs 100 " .. DOT .. " short: Brinwen, Amelia"),
            tostring(r.__hint))
        check("[7] the reason column still has no hint in it", not has(text(r.reason), "short:"), tostring(text(r.reason)))
    end
    do
        -- Four toons short: a long line is clipped at 46 characters + "...".
        local ns = openWindow(files, BAGS, { roles = ROLES, synd = {
            rows = { person("Amelia", 5), person("Coppergate", 50) },
            chars = { "Amelia-Test", "Brinwen-Test", "Coppergate-Test", "Demetrius-Test", "Nocturne-Test" } } })
        ns.Judge:SetMinimum(2318, 20)
        ns.Main.Refresh()
        local r = rowFor("Light Leather")
        -- QM-095: the clip is the row's name column (UI/Main.lua LABEL_W = 289 UI
        -- units), MEASURED -- not a character count, and not a tail that the old
        -- 46-char budget cut before the row could. At this suite's uiScale 1.0 the
        -- four-toon sentence fits the column whole. QM-096 owns the names in it.
        local hw = r.hint:GetStringWidth()
        check("[7] a long hint is fitted to the row's name column, not to a character count",
            hw > 0 and hw <= 289 and has(r.__hint, "everyone needs 20")
            and has(r.__hint, DOT .. " short: ") and not has(r.__hint, "...")
            and #r.__hint > 48,
            hw .. " in 289 (" .. #r.__hint .. " chars): " .. tostring(r.__hint))
    end

    do
        -- QM-020f: the row hint names at most THREE characters and counts the
        -- rest (C4: the cap moved to four). The 46-character clip above hides
        -- the cut, so read the unclipped line Main.FloorHint builds.
        local ns = openWindow(files, BAGS, { roles = ROLES, synd = {
            rows = { person("Amelia", 5), person("Coppergate", 50) },
            chars = { "Amelia-Test", "Brinwen-Test", "Coppergate-Test", "Demetrius-Test",
                "Nocturne-Test", "Thessaly-Test" } } })
        ns.Judge:SetMinimum(2318, 20)
        -- QM-096: the harness's player is Nocturne, and the roster no longer
        -- names the toon you are on -- so the fifth short name is Thessaly now.
        check("[7] four short: the unclipped hint names three and counts the fourth",
            ns.Main.FloorHint(2318) == "everyone needs 20 " .. DOT .. " short: Brinwen, Demetrius, Thessaly +1",
            tostring(ns.Main.FloorHint(2318)))
        local ns3 = openWindow(files, BAGS, { roles = ROLES, synd = {
            rows = { person("Amelia", 5), person("Coppergate", 50) },
            chars = { "Amelia-Test", "Brinwen-Test", "Coppergate-Test", "Demetrius-Test" } } })
        ns3.Judge:SetMinimum(2318, 20)
        check("[7] exactly three short: all three named, no '+N' tail",
            ns3.Main.FloorHint(2318) == "everyone needs 20 " .. DOT .. " short: Brinwen, Demetrius, Amelia",
            tostring(ns3.Main.FloorHint(2318)))
    end

    do
        -- QM-096: the player's report -- "'Everyone needs' should not include the
        -- Bank Alt." He is the SINK for unclaimed surplus (Judge routes it
        -- there), never a character who needs stock. Same fixture as the tooltip
        -- and /fac debug blocks: bank alt Amelia Bankerson holds 0, Brinwen 15
        -- (short 5), Nocturne exactly the floor of 20.
        local ns = openWindow(files, BAGS, { roles = { bank = "Amelia Bankerson" }, synd = {
            rows = { person("Amelia Bankerson", 0), person("Brinwen", 15), person("Nocturne", 20) },
            chars = { "Amelia Bankerson-Test", "Brinwen-Test", "Nocturne-Test" } } })
        ns.Judge:SetMinimum(2318, 20)
        ns.Main.Refresh()
        local r = rowFor("Light Leather")
        check("[7] QM-096: the row hint names the short toon, not the bank alt",
            r.__hint == "everyone needs 20 " .. DOT .. " short: Brinwen", tostring(r.__hint))
        check("[7] QM-096: ...the bank alt's name is nowhere in it",
            not has(r.__hint, "Amelia"), tostring(r.__hint))
        check("[7] QM-096: ...and the drawn widget carries the same line",
            r.hint:GetText() == "everyone needs 20 " .. DOT .. " short: Brinwen",
            tostring(r.hint:GetText()))
        check("[7] QM-096: ...a toon at exactly the floor is still absent",
            not has(r.__hint, "Nocturne"), tostring(r.__hint))
    end

    do
        -- QM-020b's own `floorHint` (set when a floored STACK is mailed away)
        -- is the more specific line: it wins over the generic floor hint.
        -- Linen Cloth is a 6-stack; a floor of 2 mails 4, so the scan sets it.
        local ns = openWindow(files, { [0] = { 2589 } }, { roles = ROLES })
        ns.Judge:SetMinimum(2589, 2)
        ns.Main.Refresh()
        -- QM-021: the stack is now TWO rows (the 2 that stay, the 4 that go);
        -- the Judge's hint rides the MAIL row.
        local function mailRow(name)
            for _, row in ipairs(shownRows()) do
                if has(text(row.label), name) and rawget(row, "__verdict") == "mail" then return row end
            end
        end
        local r = mailRow("Linen Cloth")
        check("[7] Syndicator off + surplus: the Judge's 'nobody checked' line shows",
            r and has(r.__hint, "everyone needs 2 (nobody checked"), r and tostring(r.__hint))
        check("[7] ...not the generic 'everyone needs 2' on its own", r and r.__hint ~= "everyone needs 2")
        check("[7] ...and the reason column is still the Judge's", r and not has(text(r.reason), "nobody checked"),
            r and tostring(text(r.reason)))
        local ns2 = openWindow(files, { [0] = { 2589 } }, { roles = ROLES, synd = {
            rows = { person("Amelia", 50), person("Coppergate", 50) },
            chars = { "Amelia-Test", "Coppergate-Test" } } })
        ns2.Judge:SetMinimum(2589, 2)
        ns2.Main.Refresh()
        r = mailRow("Linen Cloth")
        check("[7] nobody short: the Judge's 'everyone has 2 - surplus to the bank' shows",
            r and r.__hint == "everyone has 2 - surplus to the bank", r and tostring(r.__hint))
    end

    -- ================================================== 8 settings list
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        ns.Settings:Open()
        check("[8] the Settings page has the section title", textExact("Everyone needs"))
        check("[8] empty: the page says none are set", textShown("none set"))
        check("[8] empty: no Clear all button", buttonShown("Clear all") == nil)
        check("[8] empty: no rows drawn", (function()
            for _, row in ipairs(settingsRows()) do if rawget(row, "__shown") then return false end end
            return true
        end)())

        ns.Judge:SetMinimum(2318, 20)
        ns.Judge:SetMinimum(2770, 4)
        ns.Judge:SetMinimum(99999, 7)
        ns.Settings:Open()
        local rows = settingsRows()
        local drawn = {}
        for _, row in ipairs(rows) do
            if rawget(row, "__shown") then
                drawn[#drawn + 1] = (text(row.name) or "?") .. "=" .. (text(row.count) or "?")
            end
        end
        check("[8] three floors: three rows, by name, count shown",
            table.concat(drawn, "|") == "Copper Ore=at least 4|item 99999=at least 7|Light Leather=at least 20",
            table.concat(drawn, "|"))
        check("[8] the unknown item falls back to 'item 99999'", has(table.concat(drawn, "|"), "item 99999"))
        check("[8] the empty line is gone", not textShown("none set"))
        check("[8] Clear all is offered", buttonShown("Clear all") ~= nil)

        -- Clear on the Light Leather row.
        local target
        for _, row in ipairs(rows) do
            if rawget(row, "__shown") and text(row.name) == "Light Leather" then target = row end
        end
        capture()
        target.clear.__scripts.OnClick(target.clear)
        check("[8] a row's Clear removes that floor", ns.Judge:Minimum(2318) == nil, tostring(ns.Judge:Minimum(2318)))
        check("[8] ...and only that one", ns.Judge:Minimum(2770) == 4 and ns.Judge:Minimum(99999) == 7
            and ns.Judge:MinimumCount() == 2)
        check("[8] ...chat: 'minimum cleared for Light Leather'", said("minimum cleared for Light Leather") == 1,
            table.concat(chat, " / "))
        local left = {}
        for _, row in ipairs(settingsRows()) do
            if rawget(row, "__shown") then left[#left + 1] = text(row.name) end
        end
        check("[8] the list redrew without it", table.concat(left, "|") == "Copper Ore|item 99999",
            table.concat(left, "|"))
        check("[8] the /fac row's hint went with it", not has((rowFor("Light Leather") or {}).__hint, "everyone needs"))

        -- Clear all.
        capture()
        local all = buttonShown("Clear all")
        all.__scripts.OnClick(all)
        check("[8] Clear all removes every floor", ns.Judge:MinimumCount() == 0, ns.Judge:MinimumCount())
        check("[8] ...chat: 'all minimums cleared'", said("all minimums cleared") == 1, table.concat(chat, " / "))
        check("[8] ...the empty line is back", textShown("none set"))
        check("[8] ...and Clear all is gone", buttonShown("Clear all") == nil)

        -- More floors than the list shows. QM-109: the old "+N more - clear one to
        -- see the next" sentence encoded a defect (a list that exists to be READ
        -- told the player to delete things to read the rest). It is gone: five
        -- rows are drawn, the rail appears past five, the header says how many.
        -- (QM-020f's edge, one floor past the rows, is now one past FIVE.)
        local function drawnCount()
            local n = 0
            for _, row in ipairs(settingsRows()) do
                if rawget(row, "__shown") then n = n + 1 end
            end
            return n
        end
        local function railUp()
            return _G.FacteurFloorRail ~= nil and rawget(_G.FacteurFloorRail, "__shown") == true
        end
        for i = 1, 4 do ns.Judge:SetMinimum(2318 + i, i) end
        ns.Settings:Open()
        check("[8] four floors: four rows, the header says " .. DOT .. " 4, no sentence about more",
            drawnCount() == 4 and textExact(DOT .. " 4") and not textShown("more"), tostring(drawnCount()))
        check("[8] ...and no rail (the list fits)", not railUp())
        for i = 1, 4 do ns.Judge:ClearMinimum(2318 + i) end
        ns.Settings:Open()
        check("[8] ...cleared again: no rows and the header says " .. DOT .. " 0",
            drawnCount() == 0 and textExact(DOT .. " 0") and not textShown("more -"), tostring(drawnCount()))
        for i = 1, 5 do ns.Judge:SetMinimum(2318 + i, i) end
        ns.Settings:Open()
        check("[8] five floors (exactly the window): five rows, no rail, no sentence",
            drawnCount() == 5 and not railUp() and not textShown("more"), tostring(drawnCount()))
        ns.Judge:SetMinimum(2324, 6)
        ns.Settings:Open()
        check("[8] six floors (one past the window): five rows and the rail is up",
            drawnCount() == 5 and railUp() and textExact(DOT .. " 6"), tostring(drawnCount()))
        -- Reopening the page redraws from saved state, not from what it drew last.
        ns.Judge:ClearMinimum(2319)
        ns.Judge:ClearMinimum(2320)
        ns.Judge:ClearMinimum(2321)
        ns.Settings:Open()
        check("[8] reopening the page redraws (three floors: three rows, the rail gone)",
            drawnCount() == 3 and not railUp() and textExact(DOT .. " 3"), tostring(drawnCount()))
    end

    -- ================================================== 9 UISpecialFrames
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        menuButton(rowFor("Light Leather"), "Everyone needs at least..."):Click()
        local p = _G.FacteurMinPrompt
        local esc = {}
        for _, n in ipairs(UISpecialFrames) do esc[n] = true end
        check("[9] FacteurMinPrompt is NOT in UISpecialFrames", esc["FacteurMinPrompt"] == nil)
        check("[9] the window still is (ESC closes it)", esc["FacteurFrame"] == true)
        check("[9] no popup is registered at all",
            esc["FacteurMenu"] == nil and esc["FacteurKeepPrompt"] == nil
            and esc["FacteurBulkMailMenu"] == nil and esc["FacteurMinPrompt"] == nil)
        check("[9] the prompt is a descendant of the window",
            (function()
                local q, hops = rawget(p, "__parent"), 0
                while q and hops < 20 do
                    if q == _G.FacteurFrame then return true end
                    q, hops = rawget(q, "__parent"), hops + 1
                end
                return false
            end)())
        check("[9] the prompt is open before the window closes", p:IsShown() == true)
        -- Run the window's own OnHide WITHOUT the stub's child cascade (a real
        -- client keeps a hidden parent's children flagged shown, so the prompt
        -- would reappear with the window unless OnHide hid it by hand).
        local win = _G.FacteurFrame
        win.__scripts.OnHide(win)
        check("[9] the window's OnHide hides the prompt itself", p:IsShown() == false)
    end

    -- ================================================== 11 typing in the prompt
    -- QM-020f: Ctrl+A in the floor prompt is the player selecting the text in
    -- the box, not "select every row" (C7: the prompt dropped out of the
    -- window's `typing` test). With GetCurrentKeyBoardFocus nil, the prompt
    -- being SHOWN is the only thing that tells the window to keep out.
    do
        local ns = openWindow(files, BAGS, { roles = ROLES })
        local win = _G.FacteurFrame
        win.SetPropagateKeyboardInput = function(s, v) rawset(s, "__prop", v) end
        local ctrl = false
        override("IsControlKeyDown", function() return ctrl end)
        local function ctrlA()
            ctrl = true
            win.__scripts.OnKeyDown(win, "A")
            ctrl = false
        end
        local function selected() return #ns.Main.SelectedIDs() end

        ctrlA()
        check("[11] control: Ctrl+A with no prompt selects every visible row (4)", selected() == 4, selected())
        check("[11] ...and swallows the key", win.__prop == false, tostring(win.__prop))
        ns.Main.ClearSelection()

        menuButton(rowFor("Light Leather"), "Everyone needs at least...") :Click()
        local p = _G.FacteurMinPrompt
        check("[11] the floor prompt is up", p ~= nil and p:IsShown() == true)
        ctrlA()
        check("[11] Ctrl+A with the floor prompt up selects nothing", selected() == 0, selected())
        check("[11] ...and lets the key through to the box", win.__prop == true, tostring(win.__prop))

        p:Hide()
        ctrlA()
        check("[11] prompt closed again: Ctrl+A selects the rows once more", selected() == 4, selected())
    end

    -- ================================================== 10 no Skin
    do
        local bare = without(files, "UI/Skin.lua")
        check("[10] the fixture really drops the skin file", #bare == #files - 1)
        local ns = openWindow(bare, BAGS, { roles = ROLES })
        check("[10] ns.Skin is absent", ns.Skin == nil)
        check("[10] the window still builds and shows", _G.FacteurFrame
            and _G.FacteurFrame:IsShown() == true and #shownRows() == 4, #shownRows())
        local btn = menuButton(rowFor("Light Leather"), "Everyone needs at least...")
        check("[10] the menu entry is there without the skin", btn ~= nil)
        btn:Click()
        local p = _G.FacteurMinPrompt
        capture()
        p.box:SetText("9")
        press(p.box, "OnEnterPressed")
        check("[10] Enter stores without the skin", ns.Judge:Minimum(2318) == 9)
        check("[10] the row hint draws without the skin", rowFor("Light Leather").__hint == "everyone needs 9",
            tostring(rowFor("Light Leather").__hint))
        ns.Settings:Open()
        check("[10] Settings builds without the skin and has the section", _G.FacteurSettings ~= nil
            and textExact("Everyone needs"), tostring(_G.FacteurSettings))
        -- QM-031: one role box (the bank alt) is all the who-is-who is, with or
        -- without the skin layer; a profession box must not come back.
        check("[10] QM-031: the bank-alt box is there without the skin",
            _G["FacteurRole_bank"] ~= nil and _G["FacteurRole_tailoring"] == nil,
            tostring(_G["FacteurRole_bank"]))
        local names = {}
        for _, row in ipairs(settingsRows()) do
            if rawget(row, "__shown") then names[#names + 1] = text(row.name) end
        end
        check("[10] ...and lists the floor", table.concat(names, "|") == "Light Leather", table.concat(names, "|"))
    end

    -- ================================================== 12 one glyph per control
    -- QM-030: the player reported two X's on every close button and a third
    -- mark in every section caret. Count REGIONS; do not look at them.
    local function closeOf(parent)
        local found
        walk(parent, function(w)
            if rawget(w, "__qmClose") then found = w end
        end)
        return found
    end
    --- The glyphs the button actually carries: how many "X" fontstrings, how
    --- many textures, and the skin-owns-it tag Eui sets when it steps our text
    --- aside. (A FontString's own shown flag is useless here: the stub hides
    --- every child of a window the page hides at build time and never re-shows.)
    local function glyphs(btn)
        local fs, tex = 0, 0
        if not btn then return fs, tex, nil end
        for _, k in ipairs(kids(btn)) do
            if rawget(k, "__kind") == "FontString" and rawget(k, "__text") == "X" then
                fs = fs + 1
            elseif rawget(k, "__kind") == "Texture" then
                tex = tex + 1
            end
        end
        return fs, tex, rawget(btn, "__qmSkinGlyph")
    end
    local function checkClose(tag, parent, window)
        local btn = closeOf(parent)
        check(tag .. ": a close button exists", btn ~= nil)
        if not btn then return end
        local fs, tex, skinned = glyphs(btn)
        check(tag .. ": exactly one X fontstring, no texture glyph, our X owns it",
            fs == 1 and tex == 0 and skinned == nil,
            ("fontstrings=%d textures=%d skinned=%s"):format(fs, tex, tostring(skinned)))
        check(tag .. ": the button itself carries no text (one glyph, not two)",
            rawget(btn, "__text") == "", tostring(rawget(btn, "__text")))
        local ok, err = pcall(btn.__scripts.OnClick, btn)
        check(tag .. ": its click still closes the window", ok and window:IsShown() == false, err)
    end

    do
        local ns = openWindow(files, BAGS, { roles = ROLES })

        ns.Settings:Open()
        -- QM-032: the settings page and the gold graph are PAGES of the /fac window:
        -- neither carries a close button of its own any more (the window's X and
        -- Escape own navigation), so there is nothing on them to double.
        check("[12] the settings page has no close button of its own (QM-032: the window's X closes it)",
            closeOf(_G.FacteurSettings) == nil)
        -- QM-176: the GOLD page retired with the gold history.
        check("[12] the retired GOLD page does not exist (no close button to double)",
            _G.FacteurGoldGraph == nil and ns.Tabs.Select("gold") == false)
        check("[12] ...positive control: the helper still finds a close button where one exists (the diagnostics menu)",
            (function()
                ns.DebugMenu.Popup(nil)
                local found = closeOf(_G.FacteurDebugMenu)
                _G.FacteurDebugMenu:Hide()
                return found ~= nil
            end)())
        check("[12] ...and closing the window takes the settings page with it",
            (function()
                _G.FacteurFrame:Hide()
                return _G.FacteurSettings:IsShown() == false
                    and ns.Tabs.Current() == "items"
            end)())

        check("[12] ...positive control: the window still opens on its own door",
            ns.Main.Toggle and (function() ns.Main:Toggle(); return _G.FacteurFrame:IsShown() == true end)())
        ns.DebugMenu.Popup(nil)
        check("[12] the diagnostics menu opens", _G.FacteurDebugMenu ~= nil
            and _G.FacteurDebugMenu:IsShown() == true)
        checkClose("[12] diagnostics menu", _G.FacteurDebugMenu, _G.FacteurDebugMenu)

        ns.Debug.Show("qm030 probe")
        check("[12] the debug dump opens", _G.FacteurDebug ~= nil
            and _G.FacteurDebug:IsShown() == true)
        checkClose("[12] debug dump", _G.FacteurDebug, _G.FacteurDebug)

        -- The caret: two hairlines and nothing else, two states that mirror.
        local probe = CreateFrame("Frame", "QM030CaretProbe", UIParent)
        local before = #kids(probe)
        local c = ns.Skin.Caret(probe)
        check("[12] Skin.Caret draws exactly two textures on the header (was three)",
            c ~= nil and #kids(probe) - before == 2 and #c.arms == 2, #kids(probe) - before)
        check("[12] ...both hairlines turned 45 degrees",
            c and c.arms[1].__rot ~= nil and math.abs(math.abs(c.arms[1].__rot) - math.pi / 4) < 0.01
            and c.arms[2].__rot ~= nil and math.abs(math.abs(c.arms[2].__rot) - math.pi / 4) < 0.01,
            c and tostring(c.arms[1].__rot) .. "/" .. tostring(c.arms[2].__rot))
        check("[12] ...and no third mark in the apex", c and c.dart == nil, c and tostring(c.dart))
        local function pt(t) local p = rawget(t, "__pts") or {} return p[#p] end
        local o1, o2 = pt(c.arms[1]), pt(c.arms[2])
        c:SetOpen(false)
        local f1, f2 = pt(c.arms[1]), pt(c.arms[2])
        check("[12] open: the two arms sit level, opposite sides of the apex",
            o1 ~= nil and o2 ~= nil and o1[5] == o2[5] and o1[4] ~= o2[4],
            o1 and o2 and (tostring(o1[4]) .. "," .. tostring(o1[5]) .. " / "
                .. tostring(o2[4]) .. "," .. tostring(o2[5])))
        check("[12] folded: the two arms stack, opposite sides of the apex",
            f1 ~= nil and f2 ~= nil and f1[4] == f2[4] and f1[5] ~= f2[5],
            f1 and f2 and (tostring(f1[4]) .. "," .. tostring(f1[5]) .. " / "
                .. tostring(f2[4]) .. "," .. tostring(f2[5])))
        check("[12] folding moves the glyph (the poses really differ)",
            o1 ~= nil and f1 ~= nil and (o1[4] ~= f1[4] or o1[5] ~= f1[5]),
            o1 and f1 and (tostring(o1[4]) .. "," .. tostring(o1[5]) .. " -> "
                .. tostring(f1[4]) .. "," .. tostring(f1[5])))
    end

    -- The EllesmereUI half: its house close skin draws its OWN X texture
    -- (WSkin.CloseButton -> atlas "uitools-icon-close"), so ours must step
    -- aside instead of stacking -- still exactly one glyph on the button.
    do
        local ns = openWindow(files, BAGS, { roles = ROLES, eui = true })
        check("[12] (EUI fixture: the addon registered a skin callback)", type(euiSkin) == "function")
        ns.DebugMenu.Popup(nil)
        local btn = closeOf(_G.FacteurDebugMenu)
        local fs, tex, skinned = glyphs(btn)
        check("[12] EUI present, skin not painted yet: our X is the only glyph (on the diagnostics menu, QM-032)",
            btn ~= nil and fs == 1 and tex == 0 and skinned == nil,
            ("fontstrings=%d textures=%d skinned=%s"):format(fs, tex, tostring(skinned)))
        if type(euiSkin) == "function" then
            euiSkin({ CloseButton = function(frame) frame:CreateTexture(nil, "OVERLAY") end })
        end
        local fs2, tex2, skinned2 = glyphs(btn)
        check("[12] skin painted: the house glyph replaces ours (one texture, our X stepped aside)",
            fs2 == 1 and tex2 == 1 and skinned2 == true,
            ("fontstrings=%d textures=%d skinned=%s"):format(fs2, tex2, tostring(skinned2)))
        check("[12] ...and the button still closes the menu", (function()
            local ok, err = pcall(btn.__scripts.OnClick, btn)
            return ok and _G.FacteurDebugMenu:IsShown() == false, err
        end)())
    end

    -- ================================================== 13 QM-098: low stock
    -- "Inform the user that some 'keep in stock' items are in low stock." One
    -- pass (Judge.StockPass) feeds three surfaces -- the notice above the
    -- footer, the shortfall column in Settings, the /fac debug `stock` line --
    -- and every check below reads the SAME fixture through all three.
    do
        local LOW1 = "LOW STOCK " .. DOT .. " 1 item " .. DOT .. " 54 short"
        local LOW2 = "LOW STOCK " .. DOT .. " 2 items " .. DOT .. " 82 short"
        -- Light Leather: floor 20 x three short toons = demand 60. The bank alt
        -- holds 26, but 20 of them are its own floor: only the 6 above it can be
        -- mailed, so the account can route 6 of the 60 -> 54 short (QM-129: the
        -- whole-account 26 used to be compared with the demand, which said
        -- "none low" while the short toons had nothing to receive).
        local held = { [2318] = 26 }
        local ns = stockWorld(files, held, { floors = { [2318] = 20 } })
        local pass = ns.Judge.StockPass()
        local win = ns.Main.LayoutInfo()
        check("[13] 1: the window says " .. LOW1, win.lowStock == LOW1, tostring(win.lowStock))
        check("[13] 1: ...and the strip draws that very sentence",
            ns.Main.lowText:GetText() == LOW1 and ns.Main.lowStrip:IsShown() == true,
            tostring(ns.Main.lowText:GetText()))
        check("[13] 1: the pass answers missing == 54 (UNITS, one computation)",
            pass.missing == 54 and pass.low == 1 and pass.unknown == 0 and pass.total == 1,
            ("missing=%s low=%s unknown=%s total=%s"):format(tostring(pass.missing),
                tostring(pass.low), tostring(pass.unknown), tostring(pass.total)))
        local item = pass.byID[2318]
        check("[13] 1: ...the item: floor 20, on hand 26, 6 routable, demand 60, missing 54",
            item and item.floor == 20 and item.onHand == 26 and item.routable == 6
            and item.demand == 60 and item.missing == 54 and item.low == true,
            item and ("%s/%s/%s/%s/%s"):format(tostring(item.floor), tostring(item.onHand),
                tostring(item.routable), tostring(item.demand), tostring(item.missing)))
        check("[13] 1: Judge.Stock(2318) is that same entry", ns.Judge.Stock(2318) == item)
        check("[13] 1: the window hands its pass to the layout record (no second one)",
            win.stock == pass)
        local row = floorRow(ns, "Light Leather")
        check("[13] 1: the settings row shows -54", shortOf(row) == "-54", tostring(shortOf(row)))
        local tips = hoverTip(row)
        check("[13] 1: ...and its tooltip says on hand 26 " .. DOT .. " 6 spare " .. DOT .. " everyone needs 60",
            tips[2] == "on hand 26 " .. DOT .. " 6 spare " .. DOT .. " everyone needs 60",
            table.concat(tips, " / "))
        local dump = ns.Debug.Build()
        check("[13] 1: /fac debug says stock      : 1 low (2318 -54)",
            has(dump, "\nstock      : 1 low (2318 -54)\n"), (dump:match("stock      : ([^\n]*)") or "?"))
        check("[13] 1: ...right after the minimums line, before scan",
            (dump:find("\nminimums   :", 1, true) or 0) < (dump:find("\nstock      :", 1, true) or 0)
            and (dump:find("\nstock      :", 1, true) or 0) < (dump:find("\nscan       :", 1, true) or 1))

        -- 2: a second item that is in NO bag (the floor is the point). 52 on the
        -- bank alt routes 32 over its own floor -> 28 short.
        held[2592] = 52
        ns.Judge:SetMinimum(2592, 20)
        ns.Main.Refresh()
        win = ns.Main.LayoutInfo()
        check("[13] 2: two low items -> " .. LOW2, win.lowStock == LOW2, tostring(win.lowStock))
        check("[13] 2: the 'items' count is the number of low ITEMS and the next number UNITS",
            ns.Judge.StockPass().low == 2 and ns.Judge.StockPass().missing == 82,
            ("low=%s missing=%s"):format(tostring(ns.Judge.StockPass().low),
                tostring(ns.Judge.StockPass().missing)))
        dump = ns.Debug.Build()
        check("[13] 2: /fac debug says stock      : 2 low (2318 -54, 2592 -28)",
            has(dump, "\nstock      : 2 low (2318 -54, 2592 -28)\n"),
            (dump:match("stock      : ([^\n]*)") or "?"))
        check("[13] 2: the second row shows -28 (item 2592 is in no bag)",
            shortOf(floorRow(ns, "item 2592")) == "-28", tostring(shortOf(floorRow(ns, "item 2592"))))

        -- 5: an item with NO floor never appears, whatever it holds in the bags
        -- (Copper Ore is in the bags) or nowhere (5555).
        local drawn = {}
        for _, r in ipairs(settingsRows()) do
            if rawget(r, "__shown") then drawn[#drawn + 1] = text(r.name) end
        end
        check("[13] 5: an unfloored item is in no pass entry, no row, no dump line",
            ns.Judge.Stock(2770) == nil and ns.Judge.Stock(5555) == nil
            and ns.Judge.StockPass().byID[2770] == nil and #ns.Judge.StockPass().items == 2
            and not has(table.concat(drawn, "|"), "Copper Ore")
            and not has(dump:match("stock      : ([^\n]*)") or "", "2770")
            and not has(dump:match("stock      : ([^\n]*)") or "", "5555"),
            table.concat(drawn, "|"))

        -- 3: every short toon holding its own floor is NOT low: there is nothing
        -- left to route, so nothing is missing (QM-129 -- the old rule called
        -- this fine only because 60 sat somewhere on the account).
        local stocked = stockWorld(files, nil, { floors = { [2318] = 20, [2592] = 20 },
            rows = evenlyHeld(20) })
        win = stocked.Main.LayoutInfo()
        check("[13] 3: every short toon at its own floor -> no window line", win.lowStock == nil,
            tostring(win.lowStock))
        check("[13] 3: ...the strip is hidden and says nothing",
            stocked.Main.lowStrip:IsShown() == false and stocked.Main.lowText:GetText() == "")
        check("[13] 3: ...no settings column", shortOf(floorRow(stocked, "Light Leather")) == nil
            and shortOf(floorRow(stocked, "item 2592")) == nil)
        check("[13] 3: ...and the debug line says none low",
            has(stocked.Debug.Build(), "\nstock      : none low\n"),
            (stocked.Debug.Build():match("stock      : ([^\n]*)") or "?"))
        check("[13] 3: ...the pass still KNOWS both items (fine is not unknown)",
            stocked.Judge.Stock(2318) ~= nil and stocked.Judge.Stock(2318).low == false
            and stocked.Judge.Stock(2318).routable == 0
            and stocked.Judge.StockPass().unknown == 0)

        -- 4: Syndicator off. "Don't know" is `unknown`, never `0 short`.
        override("Syndicator", nil)
        stocked.Synd.Invalidate()
        stocked.Main.Refresh()
        win = stocked.Main.LayoutInfo()
        check("[13] 4: Syndicator off -> no window line", win.lowStock == nil, tostring(win.lowStock))
        check("[13] 4: ...no settings column", shortOf(floorRow(stocked, "Light Leather")) == nil
            and shortOf(floorRow(stocked, "item 2592")) == nil)
        dump = stocked.Debug.Build()
        -- (the stock LINE is what is read for "0 short": the verdict lines of the
        -- dump legitimately say "N short of what's needed" for other reasons)
        check("[13] 4: ...the dump says unknown, never 0 short",
            has(dump, "\nstock      : unknown (syndicator off, 2 floored)\n")
            and not has(dump:match("stock      : ([^\n]*)") or "", "0 short")
            and not has(dump:match("stock      : ([^\n]*)") or "", " low"),
            (dump:match("stock      : ([^\n]*)") or "?"))
        local offPass = stocked.Judge.StockPass()
        check("[13] 4: ...the pass counts the two floors it could not answer",
            offPass.unknown == 2 and offPass.total == 2 and offPass.low == 0
            and offPass.why == "syndicator off" and stocked.Judge.Stock(2318) == nil,
            ("unknown=%s total=%s low=%s why=%s"):format(tostring(offPass.unknown),
                tostring(offPass.total), tostring(offPass.low), tostring(offPass.why)))
        tips = hoverTip(floorRow(stocked, "Light Leather"))
        check("[13] 4: ...and the row's tooltip says on hand unknown (syndicator off)",
            tips[2] == "on hand unknown (syndicator off)", table.concat(tips, " / "))
    end

    do
        -- 6: the notice is a notice, but it ANSWERS A HOVER (QM-187): the per-item
        -- detail behind its sentence, built from the SAME pass the sentence was.
        local ns = stockWorld(files, { [2318] = 26 }, { floors = { [2318] = 20 } })
        local strip, fs = ns.Main.lowStrip, ns.Main.lowText
        local stripScripts, fsScripts = 0, 0
        for _ in pairs(strip.__scripts) do stripScripts = stripScripts + 1 end
        for _ in pairs(fs.__scripts) do fsScripts = fsScripts + 1 end
        check("[13] 6: the strip is shown and its mouse is ON (a hover target)",
            strip:IsShown() == true and rawget(strip, "__mouseOn") == true,
            tostring(rawget(strip, "__mouseOn")))
        check("[13] 6: ...exactly OnEnter/OnLeave on the strip, no OnClick, nothing on the text",
            stripScripts == 2 and strip.__scripts.OnEnter ~= nil
            and strip.__scripts.OnLeave ~= nil and strip.__scripts.OnClick == nil
            and fsScripts == 0, ("strip=%d fs=%d"):format(stripScripts, fsScripts))
        check("[13] 6: ...and it is not a Button", rawget(strip, "__kind") == "Frame",
            tostring(rawget(strip, "__kind")))

        -- the hover itself: head == the drawn sentence, one detail line per low
        -- item, its roster as name +need pairs; OnLeave puts the tooltip away.
        local tips, up = stripTip(strip)
        check("[13] 6: the hover's head is the SAME sentence the strip draws",
            tips[1] == ns.Main.lowText:GetText(), table.concat(tips, " / "))
        check("[13] 6: ...then the item's floor, on hand, routable and missing",
            tips[2] == "Light Leather " .. DOT .. " floor 20 " .. DOT .. " on hand 26 " .. DOT
                .. " 6 routable " .. DOT .. " 54 missing", tostring(tips[2]))
        check("[13] 6: ...and the short roster as name +need pairs",
            tips[3] == "needs Amelia +20, Brinwen +20, Demetrius +20", tostring(tips[3]))
        check("[13] 6: ...the tooltip is up on hover and OnLeave hides it",
            up == true and _G.GameTooltip:IsShown() == false,
            ("up=%s after=%s"):format(tostring(up), tostring(_G.GameTooltip:IsShown())))

        -- 7: clearing the floor (the Settings row's own Clear) removes the line.
        local row = floorRow(ns, "Light Leather")
        check("[13] 7: before the clear: the line and the column are there",
            ns.Main.LayoutInfo().lowStock ~= nil and shortOf(row) == "-54")
        row.clear.__scripts.OnClick(row.clear)
        check("[13] 7: clearing the floor removes the window line",
            ns.Main.LayoutInfo().lowStock == nil and ns.Main.lowStrip:IsShown() == false,
            tostring(ns.Main.LayoutInfo().lowStock))
        check("[13] 7: ...the column and the dump line follow it",
            #settingsRows() >= 1 and shortOf(floorRow(ns, "Light Leather")) == nil
            and has(ns.Debug.Build(), "\nstock      : none low\n"))
        -- ...and the API path (not the settings button) does the same.
        ns.Judge:SetMinimum(2318, 20)
        ns.Main.Refresh()
        check("[13] 7: a floor set again brings it back", ns.Main.LayoutInfo().lowStock ~= nil,
            tostring(ns.Main.LayoutInfo().lowStock))
        ns.Judge:ClearMinimum(2318)
        ns.Main.Refresh()
        check("[13] 7: Judge:ClearMinimum removes it again", ns.Main.LayoutInfo().lowStock == nil)

        -- no Skin: the notice still builds and says the same thing.
        local bare = without(files, "UI/Skin.lua")
        local ns2 = stockWorld(bare, { [2318] = 26 }, { floors = { [2318] = 20 } })
        check("[13] 8: without UI/Skin.lua the notice still says it (and ns.Ink answers warn)",
            ns2.Skin == nil and ns2.Main.LayoutInfo().lowStock
            == "LOW STOCK " .. DOT .. " 1 item " .. DOT .. " 54 short"
            and ns2.Ink("warn")[1] == 0.94, tostring(ns2.Main.LayoutInfo().lowStock))
        check("[13] 8: ...with a real height from its own box (no skin: ceil(7/scale) + 2 + the pads)",
            (rawget(ns2.Main.lowStrip, "__h") or 0) > 9, tostring(rawget(ns2.Main.lowStrip, "__h")))
    end

    do
        -- 6b (QM-187): the cap, and the pass the SENTENCE used -- never a second
        -- Judge pass, so a hover can never quote numbers the strip does not show.
        local floors = {}
        for _, id in ipairs({ 2318, 2770, 765, 2589, 4976, 3322, 1234, 3333, 4444 }) do
            floors[id] = 20
        end
        local many = stockWorld(files, nil, { floors = floors })
        local mstrip = many.Main.lowStrip
        local mtips = stripTip(mstrip)
        local details = 0
        for _, line in ipairs(mtips) do if has(line, " missing") then details = details + 1 end end
        check("[13] 6: nine low items -> eight detail lines and a +1 tail",
            details == 8 and mtips[#mtips] == "+1 more low item",
            ("details=%d tail=%s"):format(details, tostring(mtips[#mtips])))
        -- a tenth floor, added WITHOUT a redraw: the memo is cleared but the
        -- strip still draws nine, so the hover must still quote nine.
        local drawn = many.Main.LayoutInfo().lowStock
        many.Judge:SetMinimum(7001, 20)
        local stuck = stripTip(mstrip)
        check("[13] 6: the hover reads the pass the sentence used, never a second Judge pass",
            stuck[1] == drawn and stuck[#stuck] == "+1 more low item",
            ("head=%s drawn=%s"):format(tostring(stuck[1]), tostring(drawn)))
    end

    do
        -- 6c (QM-187): what the hover says about a floor nobody could answer. One
        -- item reads, one read throws, so the pass is BOTH low and unknown: the
        -- detail line is there and the unknown line carries the dump's own why.
        local function rows(id)
            if id == 2770 then error("syndicator read failed") end
            return { person("Brinwen", 0), person("Amelia", 0), person("Demetrius", 0),
                person("Thessaly", 26) }
        end
        local mixed = openWindow(files, BAGS, { roles = { bank = "Thessaly" },
            synd = { chars = STOCK_CHARS, rows = rows } })
        mixed.Judge:SetMinimum(2318, 20)
        mixed.Judge:SetMinimum(2770, 20)
        mixed.Main.Refresh()
        local mtips = stripTip(mixed.Main.lowStrip)
        check("[13] 6: a floor Syndicator could not answer is named, never dropped",
            mtips[#mtips] == "unknown " .. DOT .. " 1 floored item (syndicator off)",
            table.concat(mtips, " / "))
    end

    -- ======================= 14 QM-098: the footer band fits its own line
    -- At every scale the player might run: the strip is tall enough for its own
    -- text, sits on the footer's top edge, and everything above the footer moves
    -- up by EXACTLY its height -- read from the rects the widgets drew, against
    -- the same window with nothing low (today's geometry), not from constants.
    for _, scale in ipairs({ 0.5, 0.64, 0.75, 1.0 }) do
        local tag = ("[14] scale %s"):format(scale)
        local bareWin = measure(stockWorld(files, {}, { scale = scale }))            -- no floors at all
        local fineWin = measure(stockWorld(files, nil, { scale = scale,   -- a floor, fully stocked:
            floors = { [2318] = 20 }, rows = evenlyHeld(20) }))            -- every toon at its floor
        local m = measure(stockWorld(files, { [2318] = 26 }, { scale = scale, floors = { [2318] = 20 } }))
        local px = m.fb                                  -- the footer's own inset from the window edge
        local H = rawget(m.strip, "__h")
        local skin = m.ns.Skin
        local box = skin.TextBox(m.fs, skin.PX.meta)

        check(tag .. ": the notice is up and says LOW STOCK",
            m.strip:IsShown() == true and has(m.fs:GetText(), "LOW STOCK"), tostring(m.fs:GetText()))
        check(tag .. ": the strip is at least as tall as its own text box (Skin.TextBox)",
            H ~= nil and H >= box, ("h=%s box=%s"):format(tostring(H), tostring(box)))
        check(tag .. ": its top sits above the footer's top edge, inside the window",
            m.st ~= nil and m.st > m.ft and m.st <= rawget(m.win, "__h")
            and math.abs(m.sb - m.ft) < 1e-9,
            ("strip %s..%s footer top %s window %s"):format(tostring(m.sb), tostring(m.st),
                tostring(m.ft), tostring(rawget(m.win, "__h"))))
        check(tag .. ": the hint line and the list end at or above the strip's top",
            m.hintB >= m.st - 1e-9 and m.scrollB >= m.st - 1e-9,
            ("hint %s scroll %s strip top %s"):format(tostring(m.hintB), tostring(m.scrollB),
                tostring(m.st)))
        check(tag .. ": the bulk bar sits on the strip (the same one-pixel overlap it has with the footer)",
            m.bulkB >= m.st - px - 1e-9 and m.bulkB <= m.st + 1e-9,
            ("bulk bottom %s strip top %s inset %s"):format(tostring(m.bulkB), tostring(m.st),
                tostring(px)))
        check(tag .. ": hint, list and bulk bar each moved up by EXACTLY the strip's height",
            math.abs(m.hintB - (bareWin.hintB + H)) < 1e-9
            and math.abs(m.scrollB - (bareWin.scrollB + H)) < 1e-9
            and math.abs(m.bulkB - (bareWin.bulkB + H)) < 1e-9,
            ("hint %s/%s scroll %s/%s bulk %s/%s +%s"):format(tostring(m.hintB), tostring(bareWin.hintB),
                tostring(m.scrollB), tostring(bareWin.scrollB), tostring(m.bulkB),
                tostring(bareWin.bulkB), tostring(H)))
        check(tag .. ": the footer keeps its height and its edges",
            rawget(m.footer, "__h") == rawget(bareWin.footer, "__h")
            and m.fb == bareWin.fb and m.ft == bareWin.ft,
            ("%s/%s"):format(tostring(rawget(m.footer, "__h")), tostring(rawget(bareWin.footer, "__h"))))
        check(tag .. ": the note and both buttons are exactly where they were (every point, every height)",
            m.note and m.mail and m.refresh and bareWin.note
            and pointSig(m, m.note) == pointSig(bareWin, bareWin.note)
            and pointSig(m, m.mail) == pointSig(bareWin, bareWin.mail)
            and pointSig(m, m.refresh) == pointSig(bareWin, bareWin.refresh),
            m.note and (pointSig(m, m.note) .. " vs " .. pointSig(bareWin, bareWin.note)))
        local function inside(w)
            local hgt = rawget(w, "__h")
            if hgt == nil then hgt = w:GetHeight() end
            local mid = (m.fb + m.ft) / 2           -- these are anchored LEFT/RIGHT, centred on the footer
            return mid - hgt / 2 >= m.fb - 1e-9 and mid + hgt / 2 <= m.ft + 1e-9
        end
        check(tag .. ": ...and all three sit inside the footer's own rect",
            m.note and m.mail and m.refresh and inside(m.note) and inside(m.mail) and inside(m.refresh))
        check(tag .. ": the note keeps its two anchors (the ghost at 12, the footer at -16)",
            m.note and #ptsOf(m.note) == 2
            and ptsOf(m.note)[1][1] == "LEFT" and ptsOf(m.note)[1][2] == m.refresh
            and ptsOf(m.note)[1][4] == 12
            and ptsOf(m.note)[2][1] == "RIGHT" and ptsOf(m.note)[2][2] == m.footer
            and ptsOf(m.note)[2][4] == -16)
        local _, size = m.fs:GetFont()
        local phys = (tonumber(size) or 0) * scale
        check(tag .. ": the notice's stated size x uiScale is a WHOLE number of pixels",
            size ~= nil and math.abs(phys - math.floor(phys + 0.5)) < 1e-6,
            ("size=%s x %s = %s"):format(tostring(size), tostring(scale), tostring(phys)))

        -- ...with the list's selection bar up as well: the bar owns the next
        -- band above the strip, and the hint and the list sit above THAT.
        local win = m.win
        win.SetPropagateKeyboardInput = function() end
        override("IsControlKeyDown", function() return true end)
        win.__scripts.OnKeyDown(win, "A")
        local sel = measure(m.ns)
        check(tag .. ": with rows selected the bulk bar is up, on the strip, and the hint and list sit above it",
            sel.bulk:IsShown() == true and math.abs(sel.bulkB - m.bulkB) < 1e-9
            and sel.hintB >= sel.bulkT - 1e-9 and sel.scrollB >= sel.bulkT - 1e-9,
            ("bar %s..%s hint %s scroll %s"):format(tostring(sel.bulkB), tostring(sel.bulkT),
                tostring(sel.hintB), tostring(sel.scrollB)))

        -- Nothing low: the strip is gone and today's geometry is back, exactly.
        check(tag .. ": nothing low (a floor that is fully stocked): the strip is hidden",
            fineWin.strip:IsShown() == false and fineWin.fs:GetText() == "")
        check(tag .. ": ...and the footer, hint, list and bulk bar are back at today's edges",
            fineWin.ft == bareWin.ft and fineWin.hintB == bareWin.hintB
            and fineWin.scrollB == bareWin.scrollB and fineWin.bulkB == bareWin.bulkB,
            ("%s/%s %s/%s %s/%s"):format(tostring(fineWin.hintB), tostring(bareWin.hintB),
                tostring(fineWin.scrollB), tostring(bareWin.scrollB),
                tostring(fineWin.bulkB), tostring(bareWin.bulkB)))
    end

    -- ================ 15 QM-098: what the stock numbers are MADE of
    -- [13]/[14] hold every short toon at ZERO and keep every unit in `bags`, so
    -- they cannot tell "demand = the sum of the SHORTFALLS" from "demand = the
    -- sum of the FLOORS", nor a Synd.Stock that forgets `bank` or `mail`. The
    -- expected numbers here are written out by hand and never derived from the
    -- addon.
    do
        local function rowsWorld(rowsFn)
            local ns = openWindow(files, BAGS, { roles = { bank = "Thessaly" },
                synd = { chars = STOCK_CHARS, rows = rowsFn } })
            ns.Judge:SetMinimum(2318, 20)
            ns.Main.Refresh()
            return ns
        end
        --- A Syndicator character row with every counted place spelled out.
        local function holds(name, bags, bank, mail)
            return { character = name, realmNormalized = "Test", className = "PALADIN",
                race = "Human", sex = 2, bags = bags, bank = bank, mail = mail,
                equipped = 0, auctions = 0, void = 0 }
        end

        -- A: a short toon already holds some. Floor 20: Brinwen holds 13 (needs
        -- 7), Amelia 0 (20), Demetrius 0 (20) -> demand 7 + 20 + 20 = 47. The
        -- account holds 13 (Brinwen) + 4 (Thessaly) = 17 -- Brinwen's 13 is a
        -- unit on hand like any other -- but QM-129: none of them can be ROUTED
        -- (Brinwen is short, Thessaly's 4 are under its floor), so all 47 are
        -- missing. (Summing the FLOOR instead of the shortfall would demand 60.)
        local ns = rowsWorld(function()
            return { holds("Brinwen", 13, 0, 0), holds("Amelia", 0, 0, 0),
                holds("Demetrius", 0, 0, 0), holds("Thessaly", 4, 0, 0) }
        end)
        local pass = ns.Judge.StockPass()
        local item = pass.items[1]
        check("[15] A: partially held: demand is the sum of SHORTFALLS (47), not of floors (60)",
            item ~= nil and item.demand == 47, item and tostring(item.demand))
        check("[15] A: ...on hand 17 (every record counts), 0 routable, missing 47",
            item ~= nil and item.onHand == 17 and item.routable == 0 and item.missing == 47
            and item.low == true and pass.missing == 47 and pass.low == 1,
            item and ("onHand=%s routable=%s missing=%s pass.missing=%s"):format(
                tostring(item.onHand), tostring(item.routable), tostring(item.missing),
                tostring(pass.missing)))
        check("[15] A: the window says LOW STOCK " .. DOT .. " 1 item " .. DOT .. " 47 short",
            ns.Main.LayoutInfo().lowStock == "LOW STOCK " .. DOT .. " 1 item " .. DOT .. " 47 short",
            tostring(ns.Main.LayoutInfo().lowStock))
        local row = floorRow(ns, "Light Leather")
        check("[15] A: the settings row shows -47", shortOf(row) == "-47", tostring(shortOf(row)))
        local tips = hoverTip(row)
        check("[15] A: ...its tooltip says on hand 17 " .. DOT .. " 0 spare " .. DOT .. " everyone needs 47",
            tips[2] == "on hand 17 " .. DOT .. " 0 spare " .. DOT .. " everyone needs 47",
            table.concat(tips, " / "))
        check("[15] A: /fac debug says stock      : 1 low (2318 -47)",
            has(ns.Debug.Build(), "\nstock      : 1 low (2318 -47)\n"),
            (ns.Debug.Build():match("stock      : ([^\n]*)") or "?"))

        -- B: the bank alt's units are in the bank, and mail on the way counts.
        -- Thessaly holds 26 in the BANK (bags 0), the toon you are on has 8 in
        -- MAIL (it is not on the short roster, so demand stays 3 x 20 = 60):
        -- on hand 26 + 8 = 34. QM-129: only 6 of them can be ROUTED (the bank
        -- keeps its own 20, the 8 in mail are under the player's floor too), so
        -- the account is 54 short.
        ns = rowsWorld(function()
            return { holds("Brinwen", 0, 0, 0), holds("Amelia", 0, 0, 0),
                holds("Demetrius", 0, 0, 0), holds("Thessaly", 0, 26, 0),
                holds("Nocturne", 0, 0, 8) }
        end)
        pass = ns.Judge.StockPass()
        item = pass.byID[2318]
        check("[15] B: units in the bank and in mail are on hand (26 + 8 = 34)",
            item ~= nil and item.onHand == 34, item and tostring(item.onHand))
        check("[15] B: ...against a demand of 60: 6 routable, missing 54",
            item ~= nil and item.demand == 60 and item.routable == 6 and item.missing == 54
            and pass.missing == 54,
            item and ("demand=%s routable=%s missing=%s"):format(tostring(item.demand),
                tostring(item.routable), tostring(item.missing)))
        check("[15] B: the window says LOW STOCK " .. DOT .. " 1 item " .. DOT .. " 54 short",
            ns.Main.LayoutInfo().lowStock == "LOW STOCK " .. DOT .. " 1 item " .. DOT .. " 54 short",
            tostring(ns.Main.LayoutInfo().lowStock))
        row = floorRow(ns, "Light Leather")
        check("[15] B: the settings row shows -54", shortOf(row) == "-54", tostring(shortOf(row)))
        check("[15] B: /fac debug says stock      : 1 low (2318 -54)",
            has(ns.Debug.Build(), "\nstock      : 1 low (2318 -54)\n"),
            (ns.Debug.Build():match("stock      : ([^\n]*)") or "?"))
    end

    -- ================ 19 QM-129: the pass counts what can be ROUTED, not what
    -- the account happens to hold. The player's report (0.29.4, on the bank alt):
    -- "the bank alt only has 10, but Brinwen requires 20", and the Dump said
    -- `stock : none low`. The pass compared the WHOLE account (26: Nocturne 16 +
    -- the bank 10) with the short toons' demand (24) and called it stocked. A
    -- unit in Nocturne's own bags cannot fill Brinwen's floor, and the bank alt's
    -- units under its OWN floor are not spare either. Every number below is
    -- written out by hand; none of it is read back off the addon's own helper.
    do
        local LEATHER = 2318
        local function holds(name, bags, bank, mail)
            return { character = name, realmNormalized = "Test", className = "PALADIN",
                race = "Human", sex = 2, bags = bags or 0, bank = bank or 0,
                mail = mail or 0, equipped = 0, auctions = 0, void = 0 }
        end
        --- A world with ONE floored item (LEATHER) unless `floors` says otherwise.
        local function routed(chars, rows, me, bankAlt, floors)
            local ns = openWindow(files, BAGS, {
                me = me, roles = { bank = bankAlt },
                synd = { chars = chars, rows = rows } })
            if type(floors) == "number" then floors = { [LEATHER] = floors } end
            for id, n in pairs(floors or { [LEATHER] = 20 }) do ns.Judge:SetMinimum(id, n) end
            ns.Main.Refresh()
            return ns
        end
        local row

        -- 1: the player's own case, seen from the bank alt. Brinwen 0 of 20
        -- (needs 20), Nocturne 16 (needs 4) -> demand 24; the bank alt holds 10,
        -- all of it under the bank's own 20-floor -> routable 0.
        local ns = routed({ "Amelia-Test", "Brinwen-Test", "Nocturne-Test" }, function()
            return { holds("Amelia", 10), holds("Brinwen", 0), holds("Nocturne", 16) }
        end, "Amelia", "Amelia", 20)
        local pass = ns.Judge.StockPass()
        local item = pass.byID[LEATHER]
        check("[19] 1: the player's case is LOW: Brinwen +20 and Nocturne +4 = demand 24",
            item ~= nil and item.demand == 24 and item.low == true,
            item and ("demand=%s low=%s"):format(tostring(item.demand), tostring(item.low)))
        check("[19] 1: ...on hand stays 26 (the whole account, the Dump's number)",
            item ~= nil and item.onHand == 26, item and tostring(item.onHand))
        check("[19] 1: ...but 0 routable: nobody's surplus can reach a short toon",
            item ~= nil and item.routable == 0, item and tostring(item.routable))
        check("[19] 1: ...so missing is 24 units (not the door-to-door 26 - 24 - 2)",
            item ~= nil and item.missing == 24 and pass.missing == 24 and pass.low == 1
            and pass.unknown == 0,
            ("missing=%s pass.missing=%s low=%s unknown=%s"):format(tostring(item and item.missing),
                tostring(pass.missing), tostring(pass.low), tostring(pass.unknown)))
        check("[19] 1: the window says LOW STOCK " .. DOT .. " 1 item " .. DOT .. " 24 short",
            ns.Main.LayoutInfo().lowStock == "LOW STOCK " .. DOT .. " 1 item " .. DOT .. " 24 short",
            tostring(ns.Main.LayoutInfo().lowStock))
        row = floorRow(ns, "Light Leather")
        check("[19] 1: ...the settings column shows -24", shortOf(row) == "-24", tostring(shortOf(row)))
        check("[19] 1: /fac debug says stock      : 1 low (2318 -24)",
            has(ns.Debug.Build(), "\nstock      : 1 low (2318 -24)\n"),
            (ns.Debug.Build():match("stock      : ([^\n]*)") or "?"))

        -- 2: the same bags at floor 5. Brinwen 0 of 5 (needs 5), Nocturne 16 is
        -- stocked and is therefore a SOURCE: 16 - 5 = 11, plus the bank's 10 - 5
        -- = 5 -> 16 routable against a demand of 5 -> not low.
        ns.Judge:SetMinimum(LEATHER, 5)
        ns.Main.Refresh()
        pass = ns.Judge.StockPass()
        item = pass.byID[LEATHER]
        check("[19] 2: floor 5: demand 5, 11 + 5 = 16 routable -> not low",
            item ~= nil and item.demand == 5 and item.routable == 16 and item.low == false
            and item.missing == 0,
            item and ("demand=%s routable=%s missing=%s low=%s"):format(
                tostring(item.demand), tostring(item.routable), tostring(item.missing),
                tostring(item.low)))
        check("[19] 2: ...and the Dump says none low",
            has(ns.Debug.Build(), "\nstock      : none low\n"),
            (ns.Debug.Build():match("stock      : ([^\n]*)") or "?"))

        -- 3: the bank alt itself short (10 of 20) while Brinwen holds 0: the
        -- bank is the sink, never a recipient, so its own 10 are NOT routable
        -- and the account is 20 short.
        local bankShort = routed({ "Amelia-Test", "Brinwen-Test" }, function()
            return { holds("Amelia", 10), holds("Brinwen", 0) }
        end, "Amelia", "Amelia", 20)
        item = bankShort.Judge.StockPass().byID[LEATHER]
        check("[19] 3: the bank alt short of its own floor: routable 0, missing 20, low",
            item ~= nil and item.routable == 0 and item.demand == 20 and item.missing == 20
            and item.low == true,
            item and ("routable=%s demand=%s missing=%s"):format(tostring(item.routable),
                tostring(item.demand), tostring(item.missing)))

        -- 4: the boundary. 40 on the bank alt vs one toon needing 20: the 20
        -- above the bank's floor fill the floor EXACTLY (not low); 60 leaves 20
        -- spare, which is `missing == 0`, never a negative hole.
        local pot = { [LEATHER] = 40 }
        local exact = routed({ "Amelia-Test", "Brinwen-Test" }, function()
            return { holds("Amelia", pot[LEATHER]), holds("Brinwen", 0) }
        end, "Amelia", "Amelia", 20)
        item = exact.Judge.StockPass().byID[LEATHER]
        check("[19] 4: routable exactly equal to the demand is NOT low",
            item ~= nil and item.routable == 20 and item.demand == 20 and item.missing == 0
            and item.low == false,
            item and ("routable=%s demand=%s low=%s"):format(tostring(item.routable),
                tostring(item.demand), tostring(item.low)))
        pot[LEATHER] = 60
        exact.Judge:SetMinimum(LEATHER, 20)
        exact.Main.Refresh()
        item = exact.Judge.StockPass().byID[LEATHER]
        check("[19] 4: ...and a surplus never makes `missing` negative (40 spare, still 0)",
            item ~= nil and item.routable == 40 and item.missing == 0 and item.low == false,
            item and ("routable=%s missing=%s"):format(tostring(item.routable),
                tostring(item.missing)))

        -- 5: mail counts, for the holder that receives it. Demetrius is the
        -- toon you are on, Nocturne has 28 in MAIL and is therefore above its
        -- floor: 28 - 20 = 8 routable against Brinwen's 20 -> 12 short.
        local mailed = routed({ "Amelia-Test", "Brinwen-Test", "Nocturne-Test" }, function()
            return { holds("Amelia", 0), holds("Brinwen", 0), holds("Nocturne", 0, 0, 28) }
        end, "Demetrius", "Amelia", 20)
        item = mailed.Judge.StockPass().byID[LEATHER]
        check("[19] 5: an incoming mail pile is stock like any other: 28 on hand, 8 routable",
            item ~= nil and item.onHand == 28 and item.routable == 8 and item.demand == 20
            and item.missing == 12,
            item and ("onHand=%s routable=%s missing=%s"):format(tostring(item.onHand),
                tostring(item.routable), tostring(item.missing)))

        -- 6: a holder Syndicator has no record for contributes 0 and does NOT
        -- make the item unknown (the ITEM was answered; one toon was not seen).
        local blind = routed({ "Brinwen-Test", "Thessaly-Test" }, function()
            return { holds("Brinwen", 0) }             -- no Thessaly record at all
        end, "Demetrius", "Thessaly", 20)
        pass = blind.Judge.StockPass()
        item = pass.byID[LEATHER]
        check("[19] 6: an unknown record contributes 0 and the item stays KNOWN",
            item ~= nil and item.routable == 0 and item.missing == 20 and pass.unknown == 0,
            item and ("routable=%s unknown=%s"):format(tostring(item.routable),
                tostring(pass.unknown)))

        -- 7: one floored item answered low, one nobody could answer: the Dump's
        -- third shape, `N low (...) unknown=N`.
        local partial = routed({ "Amelia-Test", "Brinwen-Test" }, function(id)
            if id == 2592 then return nil end
            return { holds("Amelia", 10), holds("Brinwen", 0) }
        end, "Amelia", "Amelia", { [2318] = 20, [2592] = 20 })
        pass = partial.Judge.StockPass()
        check("[19] 7: an unanswerable floor is unknown, the answered one is low",
            pass.unknown == 1 and pass.total == 2 and pass.low == 1 and pass.missing == 20,
            ("unknown=%s total=%s low=%s missing=%s"):format(tostring(pass.unknown),
                tostring(pass.total), tostring(pass.low), tostring(pass.missing)))
        check("[19] 7: /fac debug says stock      : 1 low (2318 -20) unknown=1",
            has(partial.Debug.Build(), "\nstock      : 1 low (2318 -20) unknown=1\n"),
            (partial.Debug.Build():match("stock      : ([^\n]*)") or "?"))

        -- 8: the rule itself, on the helper -- including the no-floor branch,
        -- which no StockPass fixture can reach (an item in the pass always has
        -- a floor > 0): a holder with no floor routes everything it holds.
        local share = partial.Judge.RoutableShare
        check("[19] 8: a surplus above the floor is routable, a shortfall is 0 (never negative)",
            share(26, 20) == 6 and share(20, 20) == 0 and share(4, 20) == 0,
            ("%s/%s/%s"):format(tostring(share(26, 20)), tostring(share(20, 20)),
                tostring(share(4, 20))))
        check("[19] 8: no floor (or a floor of 0) routes everything held; nothing held routes 0",
            share(7, nil) == 7 and share(7, 0) == 7 and share(0, 20) == 0
            and share(nil, 20) == 0,
            ("%s/%s/%s"):format(tostring(share(7, nil)), tostring(share(7, 0)),
                tostring(share(0, 20))))
    end

    -- ================ 16 QM-101: a floor nobody can fill is not a shortfall
    -- The player's report (0.27.4, at the mailbox as the bank alt): 4 stacks of
    -- Greater Healing Potion with a `keep` override, floor 5 -- the window said
    -- "short: Brinwen +5, Nocturne +1" while Fill carried nothing, because
    -- SkipReason hands every override-blocked row to the skip bucket. One fact
    -- (Judge.FloorStatus) now feeds the row hint, the Settings column and
    -- /fac debug, and a blocked floor never names a toon.
    do
        local POT, FLOOR = 1710, 5
        local function potWorld(opts)
            opts = opts or {}
            local ns2 = openWindow(files, { [0] = opts.bags or { POT, POT, POT, POT } }, {
                me = "Amelia Bankerson",
                roles = { bank = "Amelia Bankerson" },
                synd = {
                    chars = { "Amelia Bankerson-Test", "Brinwen Stonecursed-Test",
                        "Nocturne Shadowglide-Test" },
                    rows = function()
                        return { person("Amelia Bankerson", 0),
                            person("Brinwen Stonecursed", 0),
                            person("Nocturne Shadowglide", 4) }
                    end,
                } })
            ns2.Judge:SetMinimum(POT, FLOOR)
            if opts.keep ~= false then ns2.Judge:SetOverride(POT, "keep") end
            ns2.Main.Refresh()
            return ns2
        end
        local HINT_BLOCKED = "everyone needs 5 " .. DOT .. " your keep holds it"

        local ns = potWorld()
        local st = ns.Judge.FloorStatus(POT)
        check("[16] the floor knows its every row is held by the player's keep",
            st ~= nil and st.floor == FLOOR and st.blocked == "override",
            st and tostring(st.blocked))
        check("[16] ...and the roster it WOULD have printed is still there",
            type(st) == "table" and st.short and #st.short == 2
            and st.short[1].name == "Brinwen Stonecursed" and st.short[1].short == 5
            and st.short[2].name == "Nocturne Shadowglide" and st.short[2].short == 1,
            type(st) == "table" and st.short and #st.short)
        check("[16] the pass counted 4 skipped rows, all player overrides",
            ns.Judge.skipped.override == 4 and ns.Judge.skipped.total == 4,
            ns.Judge.skipped.override .. "/" .. ns.Judge.skipped.total)

        local r = rowFor("Greater Healing Potion")
        -- (the row's group tail -- "20 total in 4 stacks" -- rides after it)
        check("[16] the row hint says the keep holds it -- and names nobody",
            r ~= nil and has(r.__hint, HINT_BLOCKED)
            and not has(r.__hint, "Brinwen") and not has(r.__hint, "Nocturne"),
            r and tostring(r.__hint))
        check("[16] the Settings column says held, not a shortfall",
            shortOf(floorRow(ns, "Greater Healing Potion")) == "held",
            tostring(shortOf(floorRow(ns, "Greater Healing Potion"))))
        local dump = ns.Debug.Build()
        local minLine = dump:match("minimums   : ([^\n]*)") or "?"
        check("[16] /fac debug: the item reads (blocked: override) and the header counts 1",
            has(minLine, "Greater Healing Potion x5: (blocked: override)")
            and has(minLine, "blocked=1") and not has(minLine, "short Brinwen"),
            minLine)

        -- ...and Fill's own reason names the blocker instead of "nothing to mail"
        -- (mailbox open: that is the state his /fac debug was taken in).
        _G.MailFrame = CreateFrame("Frame", "MailFrame", UIParent)
        _G.MailFrame:Show()
        _G.SendMailNameEditBox = CreateFrame("EditBox", "SendMailNameEditBox", UIParent)
        dump = ns.Debug.Build()
        check("[16] Fill's reason names the blocker, not an empty bag",
            has(dump, "canFill=false reason=ok, but the floor is blocked (override)"),
            (dump:match("mail       : ([^\n]*)") or "?"))

        -- 2: the same bag with the override cleared -- the old list returns and
        -- Fill really carries the units (the fix must not disable the path).
        ns.Judge:ClearOverride(POT)
        ns.Main.Refresh()
        st = ns.Judge.FloorStatus(POT)
        r = rowFor("Greater Healing Potion")
        check("[16] override cleared: not blocked, the short list is back",
            st ~= nil and st.blocked == nil and r ~= nil
            and has(r.__hint, "everyone needs 5 " .. DOT .. " short: Brinwen, Nocturne"),
            r and tostring(r.__hint))
        local to, items = ns.Judge:FirstDelivery()
        check("[16] ...and Fill carries the units again",
            type(to) == "string" and ns.SameToon(to, "Brinwen") and items ~= nil
            and #items > 0, tostring(to) .. "/" .. tostring(items and #items))

        -- 3: bound and quest floors are blocked too; a mixed item is not (its
        -- free rows still carry the floor).
        local function kindsWorld(slots, floors)
            local ns3 = openWindow(files, { [0] = slots }, {
                me = "Amelia Bankerson",
                roles = { bank = "Amelia Bankerson" },
                synd = { chars = { "Amelia Bankerson-Test", "Brinwen Stonecursed-Test" },
                    rows = function()
                        return { person("Amelia Bankerson", 0), person("Brinwen Stonecursed", 0) }
                    end } })
            for id, n in pairs(floors) do ns3.Judge:SetMinimum(id, n) end
            ns3.Main.Refresh()
            return ns3
        end
        -- QM-106: the blocked hint's bind word is the ITEM's, never a static
        -- table's. 7010 binds on pickup (bindType 1) -> the row says BoP and
        -- the hint under it must say BoP too. 7011 is a bound BoE (bindType 2)
        -- -> both say Soulbound. Same floor, same blocker, different item.
        local bop = kindsWorld({ { id = 7010, bound = true } }, { [7010] = 20 })
        st = bop.Judge.FloorStatus(7010)
        local bopRow = rowFor("Bonded Sigil")
        check("[16] a fully bound BoP floor is blocked: bound",
            st ~= nil and st.blocked == "bound", st and tostring(st.blocked))
        check("[16] ...the row says BoP (the client's word for bindType 1)",
            bopRow ~= nil and bopRow.__reason == "BoP",
            bopRow and tostring(bopRow.__reason))
        check("[16] ...and the hint carries the SAME word: BoP",
            bop.Main.FloorHint(7010) == "everyone needs 20 " .. DOT .. " BoP",
            tostring(bop.Main.FloorHint(7010)))
        check("[16] ...and the Settings column says blocked",
            shortOf(floorRow(bop, "Bonded Sigil")) == "blocked",
            tostring(shortOf(floorRow(bop, "Bonded Sigil"))))

        local boe = kindsWorld({ { id = 7011, bound = true } }, { [7011] = 20 })
        st = boe.Judge.FloorStatus(7011)
        local boeRow = rowFor("Old Chestplate")
        check("[16] a bound BoE floor says Soulbound on the row AND the hint",
            st ~= nil and st.blocked == "bound" and st.blockedWord == "Soulbound"
            and boeRow ~= nil and boeRow.__reason == "Soulbound"
            and boe.Main.FloorHint(7011) == "everyone needs 20 " .. DOT .. " Soulbound",
            (tostring(st and st.blocked) .. "/" .. tostring(st and st.blockedWord)
                .. " / " .. tostring(boeRow and boeRow.__reason)
                .. " / " .. tostring(boe.Main.FloorHint(7011))))

        local quest = kindsWorld({ 7002 }, { [7002] = 20 })
        st = quest.Judge.FloorStatus(7002)
        local qline = quest.Debug.Build():match("minimums   : ([^\n]*)") or "?"
        check("[16] a quest-item floor is blocked: quest, on all three surfaces",
            st ~= nil and st.blocked == "quest"
            and quest.Main.FloorHint(7002) == "everyone needs 20 " .. DOT .. " a quest item"
            and shortOf(floorRow(quest, "A Sealed Missive")) == "blocked"
            and has(qline, "A Sealed Missive x20: (blocked: quest)") and has(qline, "blocked=1"),
            (tostring(st and st.blocked) .. " / " .. tostring(quest.Main.FloorHint(7002))
                .. " / " .. qline))

        local mixed = kindsWorld({ { id = 2318, bound = true }, 2318 }, { [2318] = 20 })
        st = mixed.Judge.FloorStatus(2318)
        check("[16] a mixed item is NOT blocked: the free row still carries the floor",
            st ~= nil and st.blocked == nil
            and mixed.Judge.skipped.bound == 1 and mixed.Judge.skipped.total == 1,
            st and tostring(st.blocked) .. " skipped=" .. mixed.Judge.skipped.total)
        check("[16] ...so its hint still names the short toon",
            mixed.Main.FloorHint(2318) == "everyone needs 20 " .. DOT .. " short: Brinwen",
            tostring(mixed.Main.FloorHint(2318)))

        -- 5: no floor -> everything is exactly what it was.
        ns.Judge:ClearMinimum(POT)
        ns.Main.Refresh()
        check("[16] no floor: no hint, no block, no blocked count",
            ns.Judge.FloorStatus(POT) == nil and ns.Main.FloorHint(POT) == nil
            and not has(ns.Debug.Build():match("minimums   : ([^\n]*)") or "", "blocked="),
            tostring(ns.Main.FloorHint(POT)))
    end

    -- ===================== 17 QM-109: the "Everyone needs" list scrolls
    -- Twelve floors, five visible rows. Every number below is MEASURED off what
    -- the stub recorded (anchors in `__pts`, sizes in `__w`/`__h`, what the
    -- handlers drew); the wheel is driven through the real OnMouseWheel script,
    -- never through the addon's own helper. Item ids 3001..3012 are in no fixture
    -- table, so each reads "item 30NN" and the name sort is the id sort.
    do
        local V = 5
        local function floorsWorld(n, scale)
            local ns = openWindow(files, BAGS, { roles = ROLES, scale = scale })
            for i = 1, n do ns.Judge:SetMinimum(3000 + i, i) end
            ns.Settings:Open()
            return ns
        end
        local function wheel(delta)
            local list = _G.FacteurFloorList
            list.__scripts.OnMouseWheel(list, delta)
        end
        local function drawn()
            local ids, rows = {}, {}
            for _, row in ipairs(settingsRows()) do
                if rawget(row, "__shown") then
                    ids[#ids + 1] = row.__id
                    rows[#rows + 1] = row
                end
            end
            return ids, rows
        end
        local function idsText(ids) return table.concat(ids, ",") end
        local function anyText(needle)
            for _, t in ipairs(settingsText()) do
                if has(t.text, needle) then return true end
            end
            return false
        end
        local function findText(want)
            for _, t in ipairs(settingsText()) do
                if t.text == want then return t.fs end
            end
        end
        local function anchorsOf(w)
            local parts = {}
            for _, p in ipairs(ptsOf(w)) do
                local bits = {}
                for _, v in ipairs(p) do bits[#bits + 1] = type(v) == "table" and "frame" or tostring(v) end
                parts[#parts + 1] = table.concat(bits, ",")
            end
            return table.concat(parts, ";")
        end
        local function hairline()
            local found
            walk(_G.FacteurSettings, function(w)
                if rawget(w, "__kind") == "Texture" then
                    local p = ptsOf(w)[1]
                    if p and p[4] == 318 and p[5] == -40 then found = w end
                end
            end)
            return found
        end

        -- 1: the shape at twelve floors
        local ns = floorsWorld(12)
        local ids, rows = drawn()
        local title = findText("Everyone needs")
        check("[17] 12 floors: exactly FLOOR_VISIBLE (5) rows are drawn", #ids == V, idsText(ids))
        check("[17] 12 floors: the header count reads '" .. DOT .. " 12'", textExact(DOT .. " 12"))
        check("[17] ...and the title is still exactly 'Everyone needs'", title ~= nil)
        local cp = title and findText(DOT .. " 12") and ptsOf(findText(DOT .. " 12"))[1]
        check("[17] ...the count sits at LEFT of the title's RIGHT, 8 px off",
            cp ~= nil and cp[1] == "LEFT" and cp[2] == title and cp[3] == "RIGHT" and cp[4] == 8 and cp[5] == 0,
            cp and anchorsOf(findText(DOT .. " 12")))
        check("[17] no text on the page says 'see the next' (or '+N more')",
            not anyText("see the next") and not anyText("more -"))
        local list, rail, thumb = _G.FacteurFloorList, _G.FacteurFloorRail, _G.FacteurFloorThumb
        check("[17] the container is 290x100 at (20, -324), the rail 2x100 at (314, -324)",
            list ~= nil and rawget(list, "__w") == 290 and rawget(list, "__h") == 100
            and anchorsOf(list) == "TOPLEFT,20,-324"
            and rail ~= nil and rawget(rail, "__w") == 2 and rawget(rail, "__h") == 100
            and anchorsOf(rail) == "TOPLEFT,314,-324",
            list and (anchorsOf(list) .. " | " .. tostring(rail and anchorsOf(rail))))
        local stepsOK = #rows == V
        for i, row in ipairs(rows) do
            stepsOK = stepsOK and rawget(row, "__parent") == list
                and anchorsOf(row) == ("TOPLEFT,0,%d"):format(-(i - 1) * 20)
        end
        check("[17] the five rows are children of the container, 20 px apart from y 0", stepsOK)
        check("[17] 12 floors: the rail is up, the thumb is 41 px (floor(100 * 5 / 12)) at the top",
            rawget(rail, "__shown") == true and rawget(thumb, "__w") == 2 and rawget(thumb, "__h") == 41
            and ptsOf(thumb)[1] and ptsOf(thumb)[1][5] == 0, tostring(rawget(thumb, "__h")))

        -- 2: the wheel
        capture()
        wheel(-1)
        local off, vis, total, maxOff = ns.Settings.FloorView()
        check("[17] wheel: one notch down moves exactly one row", off == 1, tostring(off))
        check("[17] FloorView answers offset, visible, total, max offset", vis == V and total == 12 and maxOff == 7,
            ("%s/%s/%s/%s"):format(tostring(off), tostring(vis), tostring(total), tostring(maxOff)))
        for _ = 1, 19 do wheel(-1) end
        off, vis, total, maxOff = ns.Settings.FloorView()
        ids = drawn()
        check("[17] wheel: 20 notches down stop at offset 12 - 5 = 7", off == 7 and maxOff == 7, tostring(off))
        check("[17] ...the first drawn row is list[8], the fifth list[12] (the last row is visible)",
            ids[1] == 3008 and ids[5] == 3012 and #ids == V, idsText(ids))
        check("[17] ...no chat line at the bottom end (silent)", #chat == 0, table.concat(chat, " / "))
        check("[17] ...the thumb sits at the foot of the rail (y = 59)",
            ptsOf(thumb)[1] and ptsOf(thumb)[1][5] == -59, ptsOf(thumb)[1] and tostring(ptsOf(thumb)[1][5]))
        for _ = 1, 20 do wheel(1) end
        off = ns.Settings.FloorView()
        ids = drawn()
        check("[17] wheel: 20 notches up return to offset 0, the first row list[1]",
            off == 0 and ids[1] == 3001 and ids[5] == 3005, off .. " " .. idsText(ids))
        check("[17] ...no chat line at the top end either (silent)", #chat == 0, table.concat(chat, " / "))

        -- the thumb: latch on mouse down, follow the cursor, let go on mouse up
        rawset(rail, "GetTop", function() return 500 end)
        local function cursorAt(y) override("GetCursorPosition", function() return 0, y end) end
        thumb.__scripts.OnMouseDown(thumb)
        check("[17] thumb: mouse down latches an OnUpdate", type(thumb.__scripts.OnUpdate) == "function")
        cursorAt(400)                                   -- the rail's foot (and below)
        thumb.__scripts.OnUpdate(thumb)
        check("[17] thumb: dragged to the rail's foot -> the last offset (7)", (ns.Settings.FloorView()) == 7)
        cursorAt(450)                                   -- travel 59, thumb 41: centre 50 px down = 0.5
        thumb.__scripts.OnUpdate(thumb)
        check("[17] thumb: dragged to the middle -> offset 4", (ns.Settings.FloorView()) == 4,
            tostring((ns.Settings.FloorView())))
        cursorAt(900)                                   -- far above the rail
        thumb.__scripts.OnUpdate(thumb)
        check("[17] thumb: dragged above the rail clamps at 0", (ns.Settings.FloorView()) == 0)
        thumb.__scripts.OnMouseUp(thumb)
        check("[17] thumb: mouse up clears the OnUpdate", thumb.__scripts.OnUpdate == nil)

        -- 3: a clear after a scroll
        for _ = 1, 20 do wheel(-1) end
        capture()
        ids, rows = drawn()
        local last = rows[#rows]
        check("[17] clear: scrolled to the end, the last drawn row is item 3012", last and last.__id == 3012,
            tostring(last and last.__id))
        last.clear.__scripts.OnClick(last.clear)
        off, vis, total, maxOff = ns.Settings.FloorView()
        check("[17] clear: the total drops 12 -> 11", total == 11 and ns.Judge:MinimumCount() == 11,
            tostring(total) .. "/" .. tostring(ns.Judge:MinimumCount()))
        check("[17] clear: the offset re-clamps to 11 - 5 = 6", off == 6 and maxOff == 6, tostring(off))
        ids, rows = drawn()
        check("[17] clear: the five drawn rows are exactly list[7..11] (3007..3011)",
            #ids == V and idsText(ids) == "3007,3008,3009,3010,3011", idsText(ids))
        local stale = false
        for _, row in ipairs(settingsRows()) do
            if row.__id == 3012 then stale = true end
        end
        check("[17] clear: no row, drawn or hidden, still holds the cleared item", not stale)
        wheel(-1)
        check("[17] clear: the new bottom holds (one more notch stays at 6)", (ns.Settings.FloorView()) == 6)

        -- 4: the shortfall column on a scrolled row. Eleven floors are fully
        -- stocked (every short toon at its own 20-floor, QM-129), the twelfth,
        -- Light Leather, sorts last ("item ..." < "light leather") and is the
        -- [13] fixture: 26 on the bank alt -> 6 routable of 60 demanded.
        do
            local floors = { [2318] = 20 }
            for i = 1, 11 do floors[3000 + i] = 20 end
            local sw = stockWorld(files, nil, { floors = floors, rows = function(id)
                if id == 2318 then
                    return { person("Brinwen", 0), person("Amelia", 0),
                        person("Demetrius", 0), person("Thessaly", 26) }
                end
                return evenlyHeld(20)()
            end })
            sw.Settings:Open()
            for _ = 1, 20 do wheel(-1) end
            local _, srows = drawn()
            local row = srows[#srows]
            local sp = row and ptsOf(row.short)[1]
            check("[17] shortfall: the scrolled-in last row is Light Leather", row and text(row.name) == "Light Leather",
                row and tostring(text(row.name)))
            check("[17] shortfall: that row shows -54 after the scroll", shortOf(row) == "-54", tostring(shortOf(row)))
            check("[17] shortfall: its box is the 34-wide right-aligned one at x=194",
                sp ~= nil and sp[1] == "LEFT" and sp[2] == 194 and sp[3] == 0
                and rawget(row.short, "__w") == 34 and rawget(row.short, "__justifyH") == "RIGHT",
                sp and anchorsOf(row.short))
            local firstRow = srows[1]
            check("[17] shortfall: a fully stocked row at the top of the window shows no column",
                firstRow ~= nil and shortOf(firstRow) == nil, tostring(firstRow and shortOf(firstRow)))
            wheel(1)
            local _, up = drawn()
            check("[17] shortfall: scrolled back up one row, Light Leather is no longer drawn at row 5",
                up[#up] and text(up[#up].name) ~= "Light Leather" and shortOf(up[#up]) == nil,
                up[#up] and tostring(text(up[#up].name)))
        end

        -- 5: nothing below or beside the section moved
        do
            local empty = floorsWorld(0)
            local whoE = findText("WHO IS WHO")
            local hairE, ordE = hairline(), _G.FacteurOrdersToggle
            local sigE = {
                who = whoE and anchorsOf(whoE), hair = hairE and anchorsOf(hairE),
                ord = ordE and anchorsOf(ordE),
            }
            floorsWorld(12)
            local who, hair, ord = findText("WHO IS WHO"), hairline(), _G.FacteurOrdersToggle
            check("[17] nothing moves: the gold hairline keeps its rect (x 318, from -40 to the footer's top)",
                hair ~= nil and anchorsOf(hair) == sigE.hair and #ptsOf(hair) == 2
                and ptsOf(hair)[1][4] == 318 and ptsOf(hair)[1][5] == -40, hair and anchorsOf(hair))
            check("[17] nothing moves: WHO IS WHO keeps its place (20, -48), empty list or twelve",
                who ~= nil and anchorsOf(who) == sigE.who and ptsOf(who)[1][2] == 20 and ptsOf(who)[1][3] == -48,
                who and anchorsOf(who))
            check("[17] nothing moves: the Orders switch keeps its top at 396 (the same as with no floors)",
                ord ~= nil and ptsOf(ord)[1] ~= nil and ptsOf(ord)[1][3] == -396 and anchorsOf(ord) == sigE.ord,
                ord and anchorsOf(ord))
            local tip = _G.FacteurTooltipToggle
            check("[17] the item-tooltip switch moved into the gold column, under the AXIS hint (x 330, y 282)",
                tip ~= nil and ptsOf(tip)[1] ~= nil and ptsOf(tip)[1][2] == 330 and ptsOf(tip)[1][3] == -282,
                tip and anchorsOf(tip))
            local pageH, listP = rawget(_G.FacteurSettings, "__h"), ptsOf(_G.FacteurFloorList)[1]
            local listBottom = listP and (-listP[3] + rawget(_G.FacteurFloorList, "__h"))
            check("[17] the list ends 9 px or more above the footer band (page 497 - 64 = 433; list 324..424)",
                pageH ~= nil and listBottom ~= nil and listBottom == 424 and pageH - 64 - listBottom >= 9,
                tostring(pageH) .. " / " .. tostring(listBottom))
        end

        -- 6: no overlap inside a row, at both scales
        for _, scale in ipairs({ 1.0, 0.7 }) do
            local tag = ("[17] scale %s"):format(scale)
            floorsWorld(12, scale)
            local _, srows = drawn()
            local want = {
                { "name", 0, 116 }, { "count", 120, 190 }, { "short", 194, 228 }, { "clear", 230, 290 },
            }
            local okBoxes, prevRight, why = #srows == V, -1, ""
            for _, row in ipairs(srows) do
                prevRight = -1
                for _, w in ipairs(want) do
                    local box = row[w[1]]
                    local p = box and ptsOf(box)[1]
                    local left = p and p[1] == "LEFT" and p[2]
                    local right = left and rawget(box, "__w") and (left + rawget(box, "__w"))
                    if not (left == w[2] and right == w[3] and left >= prevRight) then
                        okBoxes = false
                        why = ("%s: left %s right %s want %d..%d prev %d"):format(w[1], tostring(left),
                            tostring(right), w[2], w[3], prevRight)
                    end
                    prevRight = right or prevRight
                end
                if rawget(row, "__w") ~= 290 or prevRight > 290 then okBoxes = false; why = why .. " row width" end
            end
            check(tag .. ": name 0..116, count 120..190, short 194..228, clear 230..290, row 290, no overlap",
                okBoxes, why)
        end
    end

    out((("\n%d passed, %d failure(s)"):format(passes, failures)))
    if failures > 0 then error("ux4 failures: " .. failures) end
end

_G.RUN = run
