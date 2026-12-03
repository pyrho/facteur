-- qm018.lua -- QM-018 evidence: an item picked up in the INVENTORY and released
-- over a section header classifies it, through the same ns.ApplyVerdict the chip
-- clicks use (no mail, no scan, no bag write). Run AFTER harness.lua (it uses
-- that strict widget/API stub); it replaces RUN, so it runs on its own:
--
--   node run.js <addonDir> harness.lua qm018.lua
--
-- The card's cases: a cursor item parked over a header -> drop -> override
-- recorded + row re-sections; combat -> ignored; no cursor -> nothing happens.
-- Plus: the highlight only lights real drop targets, the bags are never written,
-- the poll backstop catches a drop the client did not deliver to OnReceiveDrag,
-- and /fac debug names the item the cursor holds.
--
-- API ground (wow_api_search flavor forever, cited in notes/QM-018-evidence.md):
--   * NO bare GetCursorItem(): only C_Cursor.GetCursorItem() -> ItemLocation.
--   * GetCursorInfo() exists; Blizzard's own ArtifactPerks.lua:762 reads it as
--     "type, itemID, itemLink" -- that is what Main.CursorItemID reads first.
--   * OnReceiveDrag is a frame script (not an API function): 16001's own XML
--     wires it and AzeriteRespecItemSlotMixin:OnReceiveDrag does
--     C_Cursor.GetCursorItem() + ClearCursor() -- the pattern copied here.
--   * ClearCursor() exists (GameCursor); it returns a bag item to its slot.

unpack = unpack or table.unpack

local out = print           -- harness.lua's print (io.write); scenarios capture _G.print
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

-- Cloth (6 per stack, mail-worthy), the card's Felcloth, a rag that the judge
-- sends to the vendor by itself, and a bound non-equippable "Soulbound" keep
-- (so a Keep section is on screen for the Keep drop).
local ITEMS = {
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 6 },
    [9999] = { name = "Felcloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 5, stack = 6 },
    [7001] = { name = "Tattered Rag", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 40 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
    [3333] = { name = "Broken Fang", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 0, bind = 1 },
}

-- The cursor the suite drives, and what the drop path did to it.
local cur = { id = nil, clears = 0, pickups = 0, foci = {} }
local chat = {}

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
                isBound = it.bind == 1, hasNoValue = it.sell == 0,
                questID = (it.classID == 12) and 1 or nil }
        end,
        -- A drop must never write to the bags: these counters are the proof.
        -- (The addon's own bag writes go through C_Container.*; the globals are
        -- counted too so a call to the old name cannot slip past.)
        PickupContainerItem = function() cur.pickups = cur.pickups + 1 end,
        SplitContainerItem = function() cur.pickups = cur.pickups + 1 end,
        UseContainerItem = function() cur.pickups = cur.pickups + 1 end,
    })
    for _, name in ipairs({ "PickupContainerItem", "SplitContainerItem", "UseContainerItem" }) do
        override(name, function() cur.pickups = cur.pickups + 1 end)
    end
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

--- The cursor stub: what the client reports it is carrying, and ClearCursor
--- returning it to its slot (recorded, never a Pickup).
local function installCursor()
    override("GetCursorInfo", function()
        if not cur.id then return nil end
        return "item", cur.id, ("|Hitem:%d|h"):format(cur.id)
    end)
    override("ClearCursor", function()
        cur.clears = cur.clears + 1
        cur.id = nil
    end)
    override("GetMouseFoci", function() return cur.foci end)
end

--- Collect ns.Print's chat lines so "told once" is assertable.
local function captureChat()
    override("print", function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        local line = table.concat(parts, " ")
        chat[#chat + 1] = line
        out(line)
    end)
end

local function said(needle)
    local n = 0
    for _, line in ipairs(chat) do
        if has(line, needle) then n = n + 1 end
    end
    return n
end

-- --------------------------------------------------------------- instrument
-- The stub records nothing about colour or visibility of skin textures: wrap
-- CreateFrame AFTER the addon loads (ux1's template / qm017's instrument) so
-- only the window's own widgets are wrapped.
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        local ct = w.CreateTexture
        w.CreateTexture = function(self, ...)
            local t = ct(self, ...)
            t.SetVertexColor = function(s, r, g, b, a) rawset(s, "__vc", { r, g, b, a }) end
            t.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
            t.SetPoint = function(s, ...)
                local pts = rawget(s, "__pts") or {}
                pts[#pts + 1] = { ... }
                rawset(s, "__pts", pts)
            end
            return t
        end
        w.SetAlpha = function(s, a) rawset(s, "__alpha", a) end
        w.SetSize = function(s, ww, hh) rawset(s, "__size", { ww, hh }) end
        w.SetPoint = function(s, ...)
            local pts = rawget(s, "__pts") or {}
            pts[#pts + 1] = { ... }
            rawset(s, "__pts", pts)
        end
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
local function rowFor(name)
    for _, r in ipairs(shownRows()) do
        if has(text(r.label), name) then return r end
    end
end
local function headerFor(key)
    for _, h in ipairs(shownHeaders()) do
        if rawget(h, "__key") == key then return h end
    end
end
local function sectionKeys(ns)
    local info = ns.Main.LayoutInfo()
    local parts = {}
    for _, s in ipairs(info and info.sections or {}) do
        parts[#parts + 1] = s.key .. "=" .. s.count .. (s.collapsed and "(folded)" or "")
    end
    return table.concat(parts, " ")
end

--- Release the cursor item over a header, exactly like the client would: the
--- frame's own OnReceiveDrag script, with nothing else in between.
local function release(h)
    local fn = h and h.__scripts and h.__scripts.OnReceiveDrag
    if type(fn) ~= "function" then return nil end
    return fn(h)
end

local function installPrices()
    override("CraftersJournalDB", { track = { ["gm14-Alliance"] = {
        v = 3, time = 1795821523, packed = ";2589:5:250000:?=1;" } } })
end

local function openWindow(files, contents, roles, priced)
    reset()
    cur.id, cur.clears, cur.pickups, cur.foci = nil, 0, 0, {}
    chat = {}
    installBags(contents)
    installCursor()
    if priced then installPrices() end
    local ns = loadFresh(files)
    for key, toon in pairs(roles or {}) do ns.Alts:Set(key, toon) end
    -- QM-023: a material has no automatic destination any more (no profession
    -- route, no bank-alt catch-all), so the mail section these drop tests target
    -- is the PLAYER's own classification of the fixture's cloth. Same ids the
    -- old routing used to move, so every section key below stays what it was.
    -- A PRICED world is left alone: there the linen is sold, which is what the
    -- QM-091 merge case in [4] needs (and the AH-header case uses a no-bank
    -- world, where the sold row keeps its own section).
    if not priced then
        local present = {}
        for _, list in pairs(contents or {}) do
            for _, id in ipairs(list) do present[id] = true end
        end
        if present[2589] then ns.Judge:SetOverride(2589, "mail", "Amelia Bankerson") end
        if present[2770] then ns.Judge:SetOverride(2770, "mail", "Amelia Bankerson") end
    end
    instrument()
    captureChat()
    ns.Main:Toggle()
    OpenEverySection(ns)        -- QM-088: the window opens folded except LOOK
    return ns
end

-- ---------------------------------------------------------------------- RUN
local function run(files)
    local ROLES = { bank = "Amelia Bankerson" }
    -- Two Linen stacks (one grouped row) and the rag the judge vendors.
    local BAGS = { [0] = { 2589, 2589, 7001, 3333 } }

    -- ============================================ 1 the drop script is wired
    do
        local ns = openWindow(files, BAGS, ROLES)
        check("[1] the window builds with a mail-to-Amelia section",
            sectionKeys(ns) == "keep=1 mail:Amelia Bankerson=1 vendor=1", sectionKeys(ns))
        local mail = headerFor("mail:Amelia Bankerson")
        local keep = headerFor("keep")
        check("[1] the headers carry the stock OnReceiveDrag drop script",
            mail and keep and type(mail.__scripts.OnReceiveDrag) == "function"
            and type(keep.__scripts.OnReceiveDrag) == "function",
            mail and tostring(mail.__scripts and mail.__scripts.OnReceiveDrag))
        -- Positive control: same access path finds the real handler, so a
        -- "nothing happened" below cannot be a walker over an empty pool.
        check("[1] ...and the handler is Main.HeaderDrop",
            ns.Main.HeaderDrop ~= nil and type(ns.Main.HeaderDrop) == "function")
        check("[1] no cursor means nothing to drop", ns.Main.CursorItemID() == nil)
    end

    -- ==================== 2 drop the vendor item on the Mail-to header: the
    --                          override is written and the row re-sections
    do
        local ns = openWindow(files, BAGS, ROLES)
        cur.id = 7001
        local mail = headerFor("mail:Amelia Bankerson")
        check("[2] the item is on the cursor", ns.Main.CursorItemID() == 7001)
        release(mail)
        local ov = ns.db.overrides and ns.db.overrides[7001]
        check("[2] the drop writes the header's verdict as an override",
            type(ov) == "table" and ov.verdict == "mail" and ov.to == "Amelia Bankerson",
            ov and tostring(ov.verdict) .. "/" .. tostring(ov.to))
        check("[2] ...and the row re-sections into her section",
            sectionKeys(ns) == "keep=1 mail:Amelia Bankerson=2", sectionKeys(ns))
        check("[2] ...with the rag's row now inside it",
            rowFor("Tattered Rag") ~= nil and headerFor("mail:Amelia Bankerson").count:GetText() == "(2)",
            headerFor("mail:Amelia Bankerson").count:GetText())
        check("[2] the cursor item went back to its slot (ClearCursor once)", cur.clears == 1, cur.clears)
        check("[2] ...and the bags were never written", cur.pickups == 0, cur.pickups)
        check("[2] one chat line says what happened",
            said("Tattered Rag") == 1 and said("MAIL Amelia Bankerson") == 1, said("Tattered Rag"))
        check("[2] the same write the chip makes (Judge override pipeline)",
            ns.Judge.OverrideCount() == 2, ns.Judge.OverrideCount())   -- fixture's cloth + this drop
    end

    -- =============== 3 Keep header: the grouped Linen row moves as one row
    do
        local ns = openWindow(files, BAGS, ROLES)
        cur.id = 2589
        local keep = headerFor("keep")
        check("[3] the grouped Linen row starts in the mail section",
            has(text(rowFor("Linen Cloth").label), "x12"), text(rowFor("Linen Cloth").label))
        release(keep)
        local ov = ns.db.overrides and ns.db.overrides[2589]
        check("[3] dropping on Keep overrides the item to keep",
            type(ov) == "table" and ov.verdict == "keep" and ov.to == nil,
            ov and tostring(ov.verdict))
        check("[3] ...both Linen stacks move as the ONE grouped row (QM-017)",
            sectionKeys(ns) == "keep=2 vendor=1", sectionKeys(ns))
        check("[3] ...still reading Linen Cloth x12 with its stack subtext",
            has(text(rowFor("Linen Cloth").label), "x12")
            and has(text(rowFor("Linen Cloth").hint), "12 total in 2 stacks"),
            text(rowFor("Linen Cloth").hint))
        check("[3] the keeps take the same Judge override the chip writes",
            ns.db.overrides[2589].verdict == "keep")
    end

    -- ==================================== 4 AH / Vendor / Look / Muted headers
    do
        local ns = openWindow(files, BAGS, ROLES)
        -- Mute the vendor verdict so a Muted section exists on screen.
        ns.Main.filterChips.vendor.__scripts.OnClick(ns.Main.filterChips.vendor, "LeftButton")
        check("[4] muting vendor draws a Muted section", sectionKeys(ns) == "keep=1 mail:Amelia Bankerson=1 muted=1",
            sectionKeys(ns))
        local muted = headerFor("muted")
        check("[4] ...and Muted is NOT a drop target",
            muted ~= nil and ns.Main.DropVerdict(muted) == nil, muted and tostring(muted.__verdict))
        -- QM-023: the fixture's own classification is already stored, so the
        -- rule to pin is "a Muted drop writes NOTHING NEW".
        local stored = ns.Judge.OverrideCount()
        cur.id = 7001
        release(muted)
        check("[4] a drop on Muted writes nothing", ns.Judge.OverrideCount() == stored,
            ns.Judge.OverrideCount() .. " was " .. stored)
        check("[4] ...says so once, and still hands the item back",
            said("can't take a drop") == 1 and cur.clears == 1, said("can't take a drop"))
        release(muted)
        check("[4] ...without nagging a second time", said("can't take a drop") == 1)

        -- The AH header takes a drop like any other verdict. Priced Linen is an
        -- auction row: on a regular toon with a bank alt QM-091 merges it into
        -- that toon's Mail header, so the AH header itself is proved on a toon
        -- the bank-alt rule cannot route (no bank alt, the row stays local).
        local ns2 = openWindow(files, BAGS, ROLES, true)
        check("[4] priced Linen lands in the bank alt's Mail section on a regular toon",
            sectionKeys(ns2) == "keep=1 mail:Amelia Bankerson=1 vendor=1", sectionKeys(ns2))
        local ns3 = openWindow(files, BAGS, {}, true)
        check("[4] with no bank alt the same priced Linen is a real AH section",
            sectionKeys(ns3) == "keep=1 auction=1 vendor=1", sectionKeys(ns3))
        cur.id = 7001
        local ah = headerFor("auction")
        check("[4] the AH header is a drop target", ns3.Main.DropVerdict(ah) == "auction")
        release(ah)
        check("[4] ...and writes auction", ns3.db.overrides[7001].verdict == "auction",
            ns3.db.overrides[7001] and ns3.db.overrides[7001].verdict)
        check("[4] ...re-sectioning the rag under AH", sectionKeys(ns3) == "keep=1 auction=2",
            sectionKeys(ns3))
        -- Piggy-backed rows: a header record is only a target when SetOverride
        -- would accept its verdict (Look included, Muted and a toonless Mail out).
        check("[4] Look is a drop target, Muted and toonless Mail are not",
            ns2.Main.DropVerdict({ __verdict = "look" }) == "look"
            and ns2.Main.DropVerdict({ __verdict = "muted" }) == nil
            and ns2.Main.DropVerdict({ __verdict = "mail", __to = "?" }) == nil
            and ns2.Main.DropVerdict({ __verdict = "mail", __to = "Nocturne" }) == nil
            and ns2.Main.DropVerdict({ __verdict = "mail", __to = "Amelia Bankerson" }) == "mail")
    end

    -- ================================================= 5 the highlight state
    do
        local ns = openWindow(files, BAGS, ROLES)
        ns.Main.filterChips.vendor.__scripts.OnClick(ns.Main.filterChips.vendor, "LeftButton")
        local mail, keep, muted = headerFor("mail:Amelia Bankerson"), headerFor("keep"), headerFor("muted")
        ns.Main.SyncDropTargets()
        check("[5] with no cursor nothing is highlighted",
            mail.__dropOn == false and keep.__dropOn == false and muted.__dropOn == false,
            tostring(mail.__dropOn) .. "/" .. tostring(keep.__dropOn))
        cur.id = 9999
        local able = ns.Main.SyncDropTargets()
        check("[5] an item on the cursor makes the drop targets light up",
            able == true and mail.__dropOn == true and keep.__dropOn == true,
            tostring(able) .. "/" .. tostring(mail.__dropOn))
        check("[5] ...and the Muted header stays dark", muted.__dropOn == false, tostring(muted.__dropOn))
        local box = rawget(keep, "__qmDropBox")
        check("[5] the outline is drawn from the skin's accent token",
            box and box.edges and #box.edges == 4 and box.edges[1].__vc
            and math.abs(box.edges[1].__vc[1] - ns.Skin.T.accent[1]) < 0.001
            and math.abs(box.edges[1].__vc[4] - ns.Skin.T.accent[4]) < 0.001,
            box and box.edges and box.edges[1].__vc and tostring(box.edges[1].__vc[1]))
        check("[5] ...the edges are shown while the cursor holds an item",
            box and box.edges[1].__shown == true, box and tostring(box.edges[1].__shown))
        cur.id = nil
        ns.Main.SyncDropTargets()
        check("[5] clearing the cursor takes every highlight away",
            mail.__dropOn == false and keep.__dropOn == false
            and box.edges[1].__shown == false, tostring(mail.__dropOn))
        -- The poll does the same by itself when what the cursor holds changes.
        cur.id = 9999
        local watch = ns.Main.DropWatch()
        check("[5] the window owns a cursor poll frame", watch ~= nil and type(watch.__scripts.OnUpdate) == "function")
        watch.__scripts.OnUpdate(watch, 0.2)
        check("[5] the poll lights the headers as soon as an item is picked up",
            keep.__dropOn == true, tostring(keep.__dropOn))
        cur.id = nil
        watch.__scripts.OnUpdate(watch, 0.2)
        check("[5] ...and clears them when it is put down", keep.__dropOn == false, tostring(keep.__dropOn))
    end

    -- ==================================================== 6 combat is ignored
    do
        local ns = openWindow(files, BAGS, ROLES)
        override("InCombatLockdown", function() return true end)
        cur.id = 7001
        local keep = headerFor("keep")
        check("[6] in combat no header lights up", ns.Main.SyncDropTargets() == false
            and keep.__dropOn == false, tostring(keep.__dropOn))
        release(keep)
        check("[6] a drop in combat writes no override",
            ns.db.overrides[7001] == nil,
            ns.db.overrides[7001] and tostring(ns.db.overrides[7001].verdict))
        check("[6] ...and the row stays where it was", sectionKeys(ns) == "keep=1 mail:Amelia Bankerson=1 vendor=1",
            sectionKeys(ns))
        check("[6] ...the item still goes back to its slot", cur.clears == 1, cur.clears)
        check("[6] ...and the player is told once", said("combat") == 1, said("combat"))
        cur.id = 7001
        release(headerFor("vendor"))
        check("[6] a second combat drop does not nag again", said("combat") == 1, said("combat"))
        -- Out of combat the same drop works.
        override("InCombatLockdown", function() return false end)
        cur.id = 7001
        release(headerFor("keep"))
        check("[6] out of combat the drop lands", ns.db.overrides[7001] ~= nil
            and ns.db.overrides[7001].verdict == "keep",
            ns.db.overrides[7001] and ns.db.overrides[7001].verdict)
    end

    -- ================================================= 7 no cursor, no effect
    do
        local ns = openWindow(files, BAGS, ROLES)
        local before = sectionKeys(ns)
        release(headerFor("mail:Amelia Bankerson"))
        check("[7] a release with an empty cursor writes nothing",
            ns.db.overrides[7001] == nil and ns.Judge.OverrideCount() == 1)
        check("[7] ...and changes nothing on screen", sectionKeys(ns) == before, sectionKeys(ns))
        check("[7] ...and prints nothing", #chat == 0, #chat)
        check("[7] /fac debug says the cursor was empty", has(ns.Debug.Build(), "curs=none"),
            ns.Debug.Build():match("curs=[^\n]*"))
        -- A spell on the cursor is not a bag item: it is never classified.
        override("GetCursorInfo", function() return "spell", 133 end)
        release(headerFor("keep"))
        check("[7] a spell on the cursor is not an item drop",
            ns.db.overrides[133] == nil and ns.Judge.OverrideCount() == 1)
    end

    -- ============================ 8 the poll backstop catches an undelivered drop
    do
        local ns = openWindow(files, BAGS, ROLES)
        local mail = headerFor("mail:Amelia Bankerson")
        local watch = ns.Main.DropWatch()
        cur.id = 7001
        watch.__scripts.OnUpdate(watch, 0.2)      -- the pickup is seen
        check("[8] the poll remembers an item being picked up",
            ns.Main.Drop.seen == 7001 and ns.Main.Drop.armed == true,
            tostring(ns.Main.Drop.seen) .. "/" .. tostring(ns.Main.Drop.armed))
        cur.id = nil                              -- released, but no OnReceiveDrag
        cur.foci = { mail }
        watch.__scripts.OnUpdate(watch, 0.2)
        check("[8] ...and resolves the header under the mouse when it goes",
            type(ns.db.overrides) == "table" and ns.db.overrides[7001] ~= nil
            and ns.db.overrides[7001].verdict == "mail",
            ns.db.overrides and ns.db.overrides[7001] and ns.db.overrides[7001].verdict)
        check("[8] ...naming the backstop in /fac debug",
            has(ns.Main.DropInfo(), "(poll)"), ns.Main.DropInfo())
        check("[8] ...and the row moved", sectionKeys(ns) == "keep=1 mail:Amelia Bankerson=2", sectionKeys(ns))

        -- A drop handled by the drop script must NOT be applied twice: the poll
        -- sees the same pickup go away with nothing armed.
        local ns2 = openWindow(files, BAGS, ROLES)
        local mail2 = headerFor("mail:Amelia Bankerson")
        local watch2 = ns2.Main.DropWatch()
        cur.id = 7001
        watch2.__scripts.OnUpdate(watch2, 0.2)
        local glass = ns2.Judge.SetOverride
        local writes = 0
        ns2.Judge.SetOverride = function(self, id, verdict, to)
            writes = writes + 1
            return glass(self, id, verdict, to)
        end
        cur.foci = { mail2 }
        release(mail2)                            -- the script handles it
        watch2.__scripts.OnUpdate(watch2, 0.2)    -- the poll sees it gone
        check("[8] a delivered drop is written once, the poll does not repeat it",
            writes == 1, writes)
    end

    -- ================================ 9 the Felcloth case from the card, in game
    do
        -- QM-023: Threadbare is still the tailor and the Felcloth is STILL not
        -- routed to her -- that is the rule now. Amelia's section exists because
        -- the ore is the player's own classification (see openWindow); the
        -- card's acceptance (a row that really moves) is what this block drives.
        -- QM-091: no bank alt here on purpose. The mail:Amelia section comes
        -- from the player's own classification of the ore (see openWindow), and
        -- with nowhere to route the Felcloth keeps its own AH section -- so the
        -- drop below still MOVES a row instead of re-filing it in place.
        local roles9 = { tailoring = "Threadbare" }
        local ns = openWindow(files, { [0] = { 9999, 2770, 7001, 3333 } }, roles9)
        check("[9] Felcloth starts as an AH row with no price (QM-079: reagents go to the AH), tailor set or not",
            sectionKeys(ns) == "keep=1 mail:Amelia Bankerson=1 auction=1 vendor=1",
            sectionKeys(ns))
        -- Exactly the acceptance: drag the Felcloth onto Mail-to-Amelia Bankerson.
        cur.id = 9999
        release(headerFor("mail:Amelia Bankerson"))
        local dbg = ns.Debug.Build()
        check("[9] the override shows in /fac debug's overrides block",
            has(dbg, "overrides  :") and has(dbg, "9999 -> mail [Amelia Bankerson]"),
            dbg:match("overrides[^\n]*"))
        check("[9] ...and the debug line names the drop and the cursor",
            has(dbg, "drop=Felcloth -> mail Amelia Bankerson via header mail:Amelia Bankerson")
            and has(dbg, "curs=none"), dbg:match("folded=[^\n]*"))
        check("[9] the row leaves Look for her section",
            sectionKeys(ns) == "keep=1 mail:Amelia Bankerson=2 vendor=1", sectionKeys(ns))
        check("[9] ...the drop is the only override it wrote, no bag write",
            ns.Judge.OverrideCount() == 2 and cur.pickups == 0,
            ns.Judge.OverrideCount() .. "/" .. cur.pickups)
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("qm018 failures: " .. failures) end
end

_G.RUN = run
