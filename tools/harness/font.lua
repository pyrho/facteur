-- font.lua -- QM-033 evidence: Facteur's text is drawn in the face the
-- player's UI already uses. Run AFTER harness.lua (it replaces RUN):
--
--   node run.js <addonDir> harness.lua font.lua
--
-- EllesmereUI owns the game's UI font when it is installed
-- (EllesmereUI.EXPRESSWAY, EllesmereUI_Fonts.lua:410 GetFontPath), and QM
-- re-fonts the fontstrings it already owns instead of re-creating them.
--
--   [1] EUI present: EVERY fontstring the window draws reports EUI's face and
--       keeps the size its Blizzard template gave it (family only).
--   [2] a per-module override (GetFontPath("facteur")) wins over
--       EXPRESSWAY, and the key asked for is "facteur".
--   [3] no EllesmereUI at all: the template face is untouched -- the addon
--       looks exactly as it did before QM-033.
--   [4] EUI registers/re-themes after load: its skin callback re-reads the
--       face and re-applies it, sizes still intact.
--   [5] static: no shipped file creates a fontstring outside ns.FontString, so
--       surfaces this suite never builds (vendor panel, dump window, minimap)
--       are covered by construction.
--   [6] the SETTINGS and GOLD pages: still every string, after they are built.
--
-- The stub records a template's real face from Blizzard's own FontStyles
-- (harness.lua FONT_TEMPLATES), so "the size survived" is read back from the
-- widget, not from a number this suite wrote.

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

--- Wrap CreateFrame BEFORE the load so every frame (and so every fontstring
--- parented to one) is visible to the suite.
local function instrument()
    local base = _G.CreateFrame
    override("CreateFrame", function(kind, name, parent, template)
        local w = base(kind, name, parent, template)
        frames[#frames + 1] = w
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

local ITEMS = {
    [3322] = { name = "Soulbound Plate", classID = 4, sub = 4, ilvl = 40, q = 4, sell = 90, bind = 1,
        equip = "INVTYPE_CHEST" },
    [2318] = { name = "Light Leather", classID = 7, sub = 6, ilvl = 1, q = 1, sell = 2 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1 },
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, stack = 6 },
    [7001] = { name = "Tattered Rag", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 40 },
}

local function installBags()
    local function link(id)
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, ITEMS[id].name)
    end
    local contents = { [0] = { 3322, 2318, 2770, 2589, 2589, 7001 } }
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
        PickupContainerItem = function() return nil end,
        PickupInventoryItem = function() return nil end,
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

--- A fresh addon: `pre` runs BEFORE the files load (that is where EllesmereUI
--- is planted), after the bag fixture is in place.
local function world(files, pre)
    reset()
    frames = {}
    instrument()
    installBags()
    override("IsShiftKeyDown", function() return false end)
    if pre then pre() end
    local ns = loadFresh(files)
    ns.db.roles = { bank = "Coppergate" }
    ns.db.known = { Mara = true }
    return ns
end

-- ------------------------------------------------------------------- readers
local function kids(w) return rawget(w, "__children") or {} end

--- Every fontstring QM created, walked once (frames are both in the list and
--- in their parent's children, so dedupe by table identity).
local function fontStrings()
    local seen, list = {}, {}
    local function add(w)
        if type(w) ~= "table" or seen[w] then return end
        seen[w] = true
        if rawget(w, "__kind") == "FontString" then list[#list + 1] = w end
        for _, k in ipairs(kids(w)) do add(k) end
    end
    for _, f in ipairs(frames) do add(f) end
    return list
end

local function under(w)
    local list = {}
    local function add(x)
        if type(x) ~= "table" then return end
        if rawget(x, "__kind") == "FontString" then list[#list + 1] = x end
        for _, k in ipairs(kids(x)) do add(k) end
    end
    if w then add(w) end
    return list
end

-- The sizes Blizzard's templates carry (harness.lua FONT_TEMPLATES, from
-- Blizzard_Fonts_Shared/Shared/FontStyles.xml + Fonts.xml).
local TMPL = {
    GameFontNormalSmall = 10,
    GameFontNormal = 12,
    GameFontHighlight = 12,
    GameFontHighlightLarge = 16,
}
local TEMPLATE_FACE = _G.STUB_TEMPLATE_FONT   -- "Fonts\\FRIZQT__.TTF"

-- QM-037: the Fill CTA's label is the ONE string whose size is a rule of its
-- own (its size lives in Skin.ACTION, in PHYSICAL pixels since QM-061). The
-- audit recognises it by the button it labels -- that button carries __count,
-- like every other suite finds it -- and block [1] pins both the exemption and
-- the value it carries.
local function isActionLabel(fs)
    local parent = rawget(fs, "__parent")
    return type(parent) == "table" and rawget(parent, "__count") ~= nil
end
local ACTION_SIZE = 10.5    -- re-read from Skin.ACTION * PhysPx at the top of run()

--- QM-061: a string that states its size in PHYSICAL pixels records it
--- (`__qmPx`, set by Skin.TextPx); everything else keeps its template's size
--- (the SETTINGS, VENDOR and GOLD pages all state theirs since QM-061 round 2 /
--- QM-063). This fixture plants no C_CVar, so the live scale is 1 and
--- PhysPx(px) == px -- the SIZE SPREAD the checks print is the role table
--- itself: 7 meta / 8 body / 9 header / 10 title.
local function wantSize(fs)
    local px = tonumber(rawget(fs, "__qmPx"))
    if px then return px end
    return TMPL[rawget(fs, "__tmpl")] or 12
end

--- Read every fontstring back: how many, wrong face, wrong size, size spread.
--- `list` defaults to everything QM has created so far; pass a subtree to audit
--- one page (every fontstring under a frame).
local function audit(expected, list)
    local all = list or fontStrings()
    local wrongPath, wrongSize, unreadable = 0, 0, 0
    local sizes = {}
    for _, fs in ipairs(all) do
        -- QM-119: the header mark's F is BRAND ART -- the shipped EB Garamond
        -- Bold Italic, at its own physical size. It is deliberately outside the
        -- theme face (a logo that followed the player's UI font would not be the
        -- logo), so it is not part of this audit.
        if rawget(fs, "__name") ~= "FacteurHeaderInk" then
            local path, size = fs:GetFont()
            if type(path) ~= "string" then
                unreadable = unreadable + 1
            elseif path ~= expected then
                wrongPath = wrongPath + 1
            end
            local want = wantSize(fs)
            if isActionLabel(fs) then want = ACTION_SIZE end
            if size ~= want then wrongSize = wrongSize + 1 end
            local n = tonumber(size) or 0
            sizes[n] = (sizes[n] or 0) + 1
        end
    end
    local spread = {}
    for n, count in pairs(sizes) do spread[#spread + 1] = n .. "x" .. count end
    table.sort(spread)
    return #all, wrongPath, wrongSize, table.concat(spread, " "), unreadable
end

local EUI  = "Interface\\AddOns\\EllesmereUI\\Media\\fonts\\EUI Highway.ttf"
local QMF  = "Interface\\AddOns\\Facteur\\Media\\fonts\\Facteur.ttf"
local OLD  = "Interface\\AddOns\\EllesmereUI\\Media\\fonts\\EUI Highway Old.ttf"
local NEW  = "Interface\\AddOns\\EllesmereUI\\Media\\fonts\\EUI Highway New.ttf"

-- ---------------------------------------------------------------------- RUN
local function run(files)
    -- ================================================== [1] EUI's default face
    do
        local ns = world(files, function()
            override("EllesmereUI", { EXPRESSWAY = EUI })
        end)
        ACTION_SIZE = tonumber(ns.Skin and ns.Skin.ACTION and ns.Skin.ACTION.size) or ACTION_SIZE
        -- QM-061: Skin.ACTION.size is PHYSICAL pixels; the string wears size/uiScale.
        ACTION_SIZE = ns.Skin.PhysPx(ACTION_SIZE)
        local ok, err = pcall(ns.Main.Toggle, ns.Main)
        local total, wrongPath, wrongSize, spread, unreadable = audit(EUI)
        check("[1] the window builds with EllesmereUI present", ok and _G.FacteurFrame ~= nil, err)
        check("[1] it draws fontstrings to begin with (control)", total >= 20, total)
        check("[1] every fontstring carries EllesmereUI's EXPRESSWAY face", wrongPath == 0,
            ("%d of %d wrong; %s"):format(wrongPath, total, spread))
        check("[1] ...and no string was left without a readable face", unreadable == 0, unreadable)
        check("[1] ...each at its PHYSICAL-pixel size (or its template's when it states none)",
            wrongSize == 0, ("%d of %d; %s"):format(wrongSize, total, spread))
        -- QM-037: the exemption is exactly one string and it carries the rule's
        -- number -- a helper that re-sized the tree would make this wide.
        local actionStrings = 0
        for _, fs in ipairs(fontStrings()) do
            if isActionLabel(fs) then
                actionStrings = actionStrings + 1
                local _, sz = fs:GetFont()
                check("[1] the CTA label is the one string at Skin.ACTION.size",
                    math.abs((tonumber(sz) or 0) - ACTION_SIZE) < 1e-6, sz)
            end
        end
        check("[1] ...and exactly one string answers that rule (positive control)",
            actionStrings == 1, actionStrings)
        -- QM-061 re-pin: the spread is the role table (7 meta / 8 body / 9
        -- header / 10 title) on top of whatever the untouched pages still wear
        -- from their templates: a helper that forced one size would collapse it.
        local sizes, distinct = {}, 0
        for _, fs in ipairs(fontStrings()) do
            local _, size = fs:GetFont()
            if not sizes[size] then sizes[size] = true; distinct = distinct + 1 end
        end
        check("[1] the 7 / 8 / 9 / 10 role spread survives the re-font", distinct >= 3, spread)
        check("[1] the helper knows the face it resolved (Skin.FontPath)",
            ns.Skin.FontPath() == EUI, tostring(ns.Skin.FontPath()))
    end

    -- ====================================== [2] the per-module override wins
    do
        local asked = {}
        local ns = world(files, function()
            override("EllesmereUI", {
                EXPRESSWAY = EUI,
                GetFontPath = function(key)
                    asked[#asked + 1] = key
                    if key == "facteur" then return QMF end
                    return EUI
                end,
            })
        end)
        pcall(ns.Main.Toggle, ns.Main)
        local total, wrongPath, wrongSize, spread = audit(QMF)
        check("[2] GetFontPath('facteur') beats EXPRESSWAY", total >= 20 and wrongPath == 0,
            ("%d of %d wrong (wanted the override, got %s); %s"):format(
                wrongPath, total, tostring(_G.EllesmereUI.EXPRESSWAY), spread))
        check("[2] ...it is asked for THIS addon's key", asked[1] == "facteur",
            tostring(asked[1]))
        check("[2] ...and the sizes still come from the rule (or the template)", wrongSize == 0,
            ("%d of %d; %s"):format(wrongSize, total, spread))
    end

    -- ========================================== [3] no EllesmereUI: untouched
    do
        local ns = world(files)
        check("[3] the fixture really has no EllesmereUI", rawget(_G, "EllesmereUI") == nil)
        pcall(ns.Main.Toggle, ns.Main)
        local total, wrongPath, wrongSize, spread = audit(TEMPLATE_FACE)
        check("[3] without EUI every fontstring keeps the Blizzard template face",
            total >= 20 and wrongPath == 0,
            ("%d of %d wrong; %s"):format(wrongPath, total, spread))
        check("[3] ...at its recorded physical size (or its template's)", wrongSize == 0,
            ("%d of %d; %s"):format(wrongSize, total, spread))
        check("[3] ...and the helper reports no face at all", ns.Skin.FontPath() == nil,
            tostring(ns.Skin.FontPath()))
    end

    -- ================================ [4] EUI (re)registers after the window
    do
        local saved
        local ns = world(files, function()
            override("EllesmereUI", {
                EXPRESSWAY = OLD,
                RegisterSkin = function(name, cb) saved = { name = name, cb = cb } end,
            })
        end)
        pcall(ns.Main.Toggle, ns.Main)
        local before = audit(OLD)
        check("[4] the window first draws in the face EUI had at load",
            before >= 20 and select(2, audit(OLD)) == 0)
        check("[4] EUI's skin is registered under this addon's name",
            type(saved) == "table" and saved.name == "Facteur",
            saved and tostring(saved.name))
        -- The player changes the UI font, EUI re-themes and fires its callback.
        _G.EllesmereUI.EXPRESSWAY = NEW
        local cbOk = type(saved) == "table" and pcall(saved.cb, {})
        local after, wrongPath, wrongSize, spread = audit(NEW)
        check("[4] the skin callback runs", cbOk == true)
        check("[4] a later EUI skin callback re-applies the moved face", wrongPath == 0,
            ("%d of %d still stale; %s"):format(wrongPath, after, spread))
        check("[4] ...without touching a single size", wrongSize == 0,
            ("%d of %d; %s"):format(wrongSize, after, spread))
        check("[4] Skin.RefreshFonts() re-fonts the strings QM owns",
            (ns.Skin.RefreshFonts() or 0) >= 20, ns.Skin.RefreshFonts())
    end

    -- =================== [5] static: one creation path for every fontstring
    do
        local strays, factories = {}, 0
        for _, f in ipairs(files) do
            for line in (f.code .. "\n"):gmatch("([^\n]*)\n") do
                local isComment = line:match("^%s*%-%-") ~= nil
                if not isComment and line:find(":CreateFontString%(", 1) then
                    -- the factory itself is the one allowed raw creation
                    local isFactory = f.name == "Core/Core.lua"
                        and line:find("local fs = parent:CreateFontString%(", 1) ~= nil
                    -- QM-119: the header mark's F is BRAND ART and keeps the
                    -- shipped EB Garamond face, so it cannot go through
                    -- ns.FontString -- whose whole job is to apply the THEME
                    -- face. One named exception, not a loosened rule.
                    local isBrand = line:find('CreateFontString("FacteurHeaderInk"', 1, true) ~= nil
                    if not isFactory and not isBrand then
                        strays[#strays + 1] = f.name .. ": " .. line:match("^%s*(.-)%s*$")
                    end
                end
                local _, n = line:gsub("ns%.FontString%(", "")
                -- QM-061: the SETTINGS and VENDOR pages state their sizes in
                -- physical pixels through a file-local FS() wrapper that itself
                -- calls ns.FontString, so their call sites read `FS(...)` now.
                -- Count both forms: the invariant is "one creation path", not
                -- "one spelling", and the >= 68 floor stays where it was.
                local _, k = line:gsub("[^%w_%.]FS%(", "")
                factories = factories + n + k
            end
        end
        check("[5] no shipped file creates a fontstring outside ns.FontString",
            #strays == 0, table.concat(strays, " | "))
        check("[5] ...and the factory is what every site uses (>= 68)",
            factories >= 68, factories)
    end

    -- ==================================== [6] the SETTINGS and GOLD pages too
    do
        local ns = world(files, function()
            override("EllesmereUI", { EXPRESSWAY = EUI })
        end)
        pcall(ns.Main.Toggle, ns.Main)
        local okS = pcall(ns.Tabs.Select, "settings")
        local pageStrings = under(_G.FacteurSettings)
        local sTotal, sWrong, sSizes, sSpread = audit(EUI, pageStrings)
        check("[6] the SETTINGS page builds", okS == true and sTotal >= 5,
            tostring(okS) .. "/" .. sTotal)
        check("[6] ...its text is in EUI's face too", sWrong == 0 and sSizes == 0,
            ("%d wrong face, %d wrong size of %d; %s"):format(sWrong, sSizes, sTotal, sSpread))
        local okG = pcall(ns.Tabs.Select, "gold")
        local graphStrings = under(_G.FacteurGoldGraph)
        local gTotal, gWrong, gSizes, gSpread = audit(EUI, graphStrings)
        check("[6] the GOLD page builds", okG == true and gTotal >= 5,
            tostring(okG) .. "/" .. gTotal)
        check("[6] ...its text is in EUI's face too", gWrong == 0 and gSizes == 0,
            ("%d wrong face, %d wrong size of %d; %s"):format(gWrong, gSizes, gTotal, gSpread))
        -- ...and the whole window still audits clean with both pages built.
        local wTotal, wWrong, wSizes = audit(EUI)
        check("[6] the whole tree audits clean after both pages built", wWrong == 0 and wSizes == 0,
            ("%d wrong face, %d wrong size of %d"):format(wWrong, wSizes, wTotal))
    end

    out(("\n%d passed, %d failure(s)"):format(passes, failures))
    if failures > 0 then error("font failures: " .. failures) end
end

_G.RUN = run
