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
--       (also in [7]: the hint names at most 3 characters; in [8]: '+1 more' at
--       exactly one floor past the rows).
--  [12] QM-030: one control, one glyph -- every close button (settings page,
--       gold graph, diagnostics menu, debug dump) exposes ONE "X" fontstring
--       and NO texture glyph, and its click still closes the window; the same
--       holds when an EllesmereUI-style skin paints the button (the skin's own
--       glyph then replaces ours, ours hides). Skin.Caret puts exactly TWO
--       textures on a header, both turned, with no third mark, and the open and
--       folded poses place the two arms on opposite sides of the apex.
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
}

local function installBags(contents)
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
    end
    override("C_Container", {
        GetContainerNumSlots = function(bag) return #(contents[bag] or {}) end,
        GetContainerItemLink = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            return id and link(id) or nil
        end,
        GetContainerItemInfo = function(bag, slot)
            local id = (contents[bag] or {})[slot]
            if not id then return nil end
            local it = ITEMS[id]
            return { itemID = id, stackCount = it.stack or 1, quality = it.q,
                isBound = false, hasNoValue = it.sell == 0 }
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
        GetInventoryInfoByItemID = function()
            return { characters = rows, guilds = {} }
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
    if opts.synd then plantSyndicator(opts.synd.rows, opts.synd.chars) end
    if opts.eui then plantEui() end
    local ns = loadFresh(files)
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

        -- More floors than rows: a "+N more" line, nothing lost.
        -- QM-020f: the edge first. Exactly one floor more than there are rows
        -- must already say '+1 more' (C6: the test moved to rows + 1).
        for i = 1, 4 do ns.Judge:SetMinimum(2318 + i, i) end
        ns.Settings:Open()
        check("[8] four floors: three rows and '+1 more'", textShown("+1 more"), "")
        for i = 1, 4 do ns.Judge:ClearMinimum(2318 + i) end
        ns.Settings:Open()
        check("[8] ...cleared again: no '+N more' left", not textShown("more -"), "")
        for i = 1, 5 do ns.Judge:SetMinimum(2318 + i, i) end
        ns.Settings:Open()
        check("[8] five floors: three rows and '+2 more'", textShown("+2 more"), "")
        -- Reopening the page redraws from saved state, not from what it drew last.
        ns.Judge:ClearMinimum(2319)
        ns.Judge:ClearMinimum(2320)
        ns.Settings:Open()
        check("[8] reopening the page redraws (no '+N more' at 3 floors)", not textShown("more -"), "")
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
        check("[12] the gold graph page has no close button of its own",
            closeOf(_G.FacteurGoldGraph) == nil)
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

        check("[12] the gold graph opens", ns.GoldGraph.Open() == true)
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

    out((("\n%d passed, %d failure(s)"):format(passes, failures)))
    if failures > 0 then error("ux4 failures: " .. failures) end
end

_G.RUN = run
