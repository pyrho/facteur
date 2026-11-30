-- harness.lua -- runs the Quartermaster files in a Lua VM against a stub of
-- the WoW API. The stub is deliberately STRICT: a widget only exposes the
-- methods the real client has, so `frame:CreateFrame(...)` (a global called
-- as a method) fails here exactly as it does in game.

unpack = unpack or table.unpack   -- WoW runs 5.1; fengari runs 5.3

local timers = {}
_G.C_Timer = { After = function(delay, fn) timers[#timers + 1] = { delay, fn } end }
function _G.RUN_TIMERS(maxPass)
    for _ = 1, (maxPass or 20) do
        local t = table.remove(timers, 1)
        if not t then return end
        t[2]()
    end
end

-- ---------------------------------------------------------------- widgets
local WIDGET_METHODS = {}
local function M(...)
    for _, name in ipairs({ ... }) do WIDGET_METHODS[name] = true end
end
M("SetPoint", "SetAllPoints", "ClearAllPoints", "SetSize", "SetWidth", "SetHeight",
    "SetParent", "Show", "Hide", "IsShown", "IsVisible", "SetAlpha", "GetAlpha",
    "SetScale", "GetName", "SetScript", "GetScript", "HookScript", "RegisterEvent",
    "UnregisterEvent", "RegisterForDrag", "SetMovable", "EnableMouse", "SetFrameStrata",
    "SetFrameLevel", "SetToplevel", "SetClampedToScreen", "SetHitRectInsets",
    "CreateFontString", "CreateTexture", "SetJustifyH", "SetJustifyV", "SetTextColor",
    "SetText", "GetText", "SetAutoFocus", "SetMaxLetters", "ClearFocus", "SetEnabled",
    "IsEnabled", "Enable", "Disable", "Click", "EnableKeyboard", "SetPropagateKeyboardInput",
    "SetBackdrop", "SetBackdropColor", "SetScrollChild", "GetScrollChild", "SetID",
    "GetParent", "SetFrameStrata", "Raise", "SetFrameLevel", "EnableMouseWheel",
    "SetHyperlink", "SetShadowColor", "SetShadowOffset", "SetVertexColor", "SetDrawLayer",
    "SetWordWrap", "SetNonSpaceWrap", "SetTexCoord", "SetTexture", "SetColorTexture",
    "IsMouseOver", "HasFocus", "SetFocus", "SetCursorPosition", "GetCursorPosition",
    "GetVerticalScroll", "GetVerticalScrollRange", "SetVerticalScroll",
    "AddLine", "SetOwner", "SetShown", "SetDrawLayer", "SetColorTexture",
    "GetFrameLevel", "SetFrameLevel", "GetTop", "GetBottom", "GetLeft", "GetRight", "GetHeight",
    "RegisterForClicks", "SetHighlightTexture", "GetEffectiveScale", "GetCenter",
    "SetBackdropBorderColor", "HighlightText", "SetTextInsets",
    -- QM-006 (copy window): both are real EditBox methods on 16001
    -- (SimpleEditBoxAPIDocumentation: SetMultiLine; Blizzard calls SetFontObject on edit boxes).
    -- QM-017: SimpleTextureBaseAPI has SetRotation(radians, normalizedRotationPoint?)
    -- on forever (wow_api_search) -- the fold caret is two turned hairlines.
    -- QM-019: RegionAPI's GetWidth is on every frame on 16001 (Blizzard's own
    -- ContainerFrame reads frame:GetWidth(); it was simply missing here) --
    -- the vendor panel measures the merchant window before choosing a side.
    "SetMultiLine", "SetFontObject", "SetRotation", "GetWidth")

local function NewWidget(kind, name, parent)
    local w = {
        __kind = kind, __name = name, __parent = parent,
        __scripts = {}, __shown = true, __enabled = true, __text = "", __children = {},
    }
    if parent and parent.__children then parent.__children[#parent.__children + 1] = w end
    local mt = {}
    mt.__index = function(self, key)
        if key == "__scripts" or key == "__kind" or key == "__name"
            or key == "__parent" or key == "__shown" or key == "__enabled" or key == "__text" then
            return rawget(self, key)
        end
        if not WIDGET_METHODS[key] then return nil end   -- strict, like the client
        if key == "SetEnabled" then return function(s, v) rawset(s, "__enabled", v and true or false) end end
        if key == "Enable" then return function(s) rawset(s, "__enabled", true) end end
        if key == "Disable" then return function(s) rawset(s, "__enabled", false) end end
        if key == "IsEnabled" then return function(s) return rawget(s, "__enabled") ~= false end end
        if key == "Show" then
            return function(s)
                rawset(s, "__shown", true)
                local cb = rawget(s, "__scripts").OnShow
                if cb then pcall(cb, s) end
            end
        end
        if key == "Hide" then
            return function(s)
                rawset(s, "__shown", false)
                local cb = rawget(s, "__scripts").OnHide
                if cb then pcall(cb, s) end
                -- the client hides every child of a hidden frame
                for _, kid in ipairs(rawget(s, "__children") or {}) do
                    local h = kid.Hide
                    if h then h(kid) end
                end
            end
        end
        if key == "IsShown" or key == "IsVisible" then return function(s) return s.__shown end end
        if key == "SetText" then return function(s, t) s.__text = t end end
        if key == "GetText" then return function(s) return s.__text end end
        if key == "SetScript" then
            return function(s, ev, fn) s.__scripts[ev] = fn end
        end
        if key == "GetScript" then return function(s, ev) return s.__scripts[ev] end end
        if key == "GetFrameLevel" then return function(s) return rawget(s, "__frameLevel") or 1 end end
        if key == "SetFrameLevel" then return function(s, l) rawset(s, "__frameLevel", l) end end
        if key == "SetRotation" then return function(s, r) rawset(s, "__rot", tonumber(r) or 0) end end
        if key == "Click" then
            return function(s, ...)
                if rawget(s, "__enabled") == false then return end
                local h = s.__scripts["OnClick"]
                if h then h(s, ...) end
            end
        end
        if key == "CreateFontString" then
            return function(s, n, layer, tmpl) return NewWidget("FontString", n, s) end
        end
        if key == "CreateTexture" then
            return function(s, n, layer, tmpl) return NewWidget("Texture", n, s) end
        end
        return function() return nil end
    end
    return setmetatable(w, mt)
end

_G.CreateFrame = function(kind, name, parent, template)
    local w = NewWidget(kind, name, parent)
    if name then rawset(_G, name, w) end
    return w
end
_G.UIParent = NewWidget("Frame", "UIParent")
_G.GameFontNormal = "GameFontNormal"
_G.GetBuildInfo = function() return "1.60.1", "16001", "Nov 20 2026", 16001 end

-- ------------------------------------------------------------- game data
local ITEMS = {
    [2318] = { name = "Light Leather", classID = 7, sub = 6, ilvl = 1, q = 1, sell = 2, bind = 0 },
    [2770] = { name = "Copper Ore", classID = 7, sub = 7, ilvl = 1, q = 1, sell = 1, bind = 0 },
    [765] = { name = "Silverleaf", classID = 7, sub = 9, ilvl = 1, q = 1, sell = 10, bind = 0 },
    [2589] = { name = "Linen Cloth", classID = 7, sub = 5, ilvl = 1, q = 1, sell = 1, bind = 0 },
    [4976] = { name = "Green Mail Vest", classID = 4, sub = 3, ilvl = 22, q = 2, sell = 40, bind = 2, equip = "INVTYPE_CHEST" },
    [3322] = { name = "Soulbound Plate", classID = 4, sub = 4, ilvl = 40, q = 2, sell = 90, bind = 1, equip = "INVTYPE_CHEST" },
    [1234] = { name = "Quest MacGuffin", classID = 12, sub = 0, ilvl = 1, q = 1, sell = 0, bind = 0 },
    [3333] = { name = "Broken Fang", classID = 15, sub = 0, ilvl = 1, q = 0, sell = 0, bind = 0 },
    [4444] = { name = "Copper Band", classID = 4, sub = 0, ilvl = 15, q = 1, sell = 5, bind = 2, equip = "INVTYPE_FINGER" },
}

local BAGS = {
    [0] = { 2318, 2770, 765, 2589, 4976, 3322, 1234, 3333 },
    [1] = { 4444, 2589 }, [2] = {}, [3] = {}, [4] = {},
}
_G.C_Container = {
    GetContainerNumSlots = function(bag) return #(BAGS[bag] or {}) end,
    GetContainerItemLink = function(bag, slot)
        local id = (BAGS[bag] or {})[slot]
        if not id then return nil end
        local it = ITEMS[id]
        return ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, it.name)
    end,
    GetContainerItemInfo = function(bag, slot)
        local id = (BAGS[bag] or {})[slot]
        if not id then return nil end
        local it = ITEMS[id]
        return { itemID = id, stackCount = (id == 2589) and 6 or 1, quality = it.q,
            isBound = (it.bind == 1), hasNoValue = (it.sell == 0), questID = (it.classID == 12) and 1 or nil }
    end,
    PickupContainerItem = function() return nil end,   -- returns nothing, like the client
}

-- The item cache, exactly where 16001 keeps it: C_Item. There is NO bare
-- GetItemInfo / GetItemInfoInstant on this client (wow_api_diff, flavor
-- forever: both NOT AVAILABLE, "Moved into a namespace: C_Item.GetItemInfo").
-- The returns below are the client's documented 18, in the client's order
-- (wow_api_search flavor forever): name, link, quality, iLevel, minLevel,
-- itemType, itemSubType, stackCount, equipLoc, texture, sellPrice, classID,
-- subclassID, bindType, expansionID, setID, isCraftingReagent, description.
local function StubItemInfo(id)
    local it = ITEMS[id]
    if not it then return nil end
    local link = ("|cff9d9d9d|Hitem:%d::::::::::|h[%s]|h|r"):format(id, it.name)
    return it.name, link, it.q, it.ilvl, 1, "Trade Goods", "x", 20,
        it.equip or "", "icon", it.sell, it.classID, it.sub, it.bind, 0, 0, false,
        "stub item"
end

local function StubItemInfoInstant(id)
    local it = ITEMS[id]
    if not it then return nil end
    return id, "x", "x", it.equip or "", "icon", it.classID, it.sub
end

_G.C_Item = {
    GetItemInfo = StubItemInfo,
    GetItemInfoInstant = StubItemInfoInstant,
}

local SLOTS = { HeadSlot = 1, NeckSlot = 2, ShoulderSlot = 3, BackSlot = 15, ChestSlot = 5,
    WaistSlot = 6, LegsSlot = 7, FeetSlot = 8, WristSlot = 9, HandsSlot = 10,
    Finger0Slot = 11, Finger1Slot = 12, Trinket0Slot = 13, Trinket1Slot = 14,
    MainHandSlot = 16, SecondaryHandSlot = 17, RangedSlot = 18, TabardSlot = 19 }
function _G.GetInventorySlotInfo(name) return SLOTS[name], "tex" end
function _G.GetInventoryItemLink(unit, id) return nil end   -- everything empty

function _G.UnitName(unit) return "Nocturne", nil end
function _G.UnitClass(unit) return "Hunter", "HUNTER", 3 end
_G.print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    io.write(table.concat(parts, " "), "\n")
end

_G.SlashCmdList = {}
_G.ATTACHMENTS_MAX_SEND = 12
_G.UISpecialFrames = {}          -- the client's own ESC-close list
-- Client-side profession read (locale-proof skillLine ids: 165 LW, 185 Cooking)
-- GetProfessionInfo's real order on 16001 (client proof: Blizzard_Professions/
-- Camelot/Blizzard_ProfessionsFrame.lua:48):
--   name, texture, rank, maxRank, numSpells, spellOffset, skillLine, ...
-- The 6th value is a spellbook offset (30), never a skill line id, so an addon
-- that unpacks only six names reads 30 as the skillLine and matches nothing.
_G.GetProfessions = function() return 1, 2 end
_G.GetProfessionInfo = function(index)
    if index == 1 then return "Leatherworking", "icon", 150, 225, 2, 30, 165 end
    if index == 2 then return "Cooking", "icon", 75, 150, 1, 60, 185 end
    return nil
end
_G.GameTooltip = NewWidget("GameTooltip", "GameTooltip")
_G.Minimap = NewWidget("Frame", "Minimap")
_G.GetCursorPosition = function() return 0, 0 end
_G.GetAutoCompleteResults = function() return {} end

-- Account-wide character list another addon already keeps, exactly like the
-- real LedgerGoblinDB.inventory the settings autocomplete reads.
_G.LedgerGoblinDB = {
    inventory = {
        ["Amelia Bankerson"] = {},
        ["Brinwen Stonecursed"] = {},
        ["Nocturne Shadowglide"] = {},
    },
}

-- ---------------------------------------------------------------- runner
local ns = {}
local failures = 0

local function loadAll(files)
    for _, f in ipairs(files) do
        local chunk, err = load(f.code, "@" .. f.name)
        if not chunk then error("SYNTAX " .. f.name .. ": " .. tostring(err)) end
        local ok, e = pcall(chunk, "Quartermaster", ns)
        if not ok then error("LOAD FAILED " .. f.name .. ": " .. tostring(e)) end
    end
    print(("loaded %d files"):format(#files))
end

local function check(name, cond, detail)
    if cond then
        print("PASS  " .. name)
    else
        failures = failures + 1
        print("FAIL  " .. name .. (detail and ("  :: " .. tostring(detail)) or ""))
    end
end

local function run(files)
    loadAll(files)

    -- Wiring.
    check("core loaded", type(ns.Call) == "function")
    check("modules wired", type(ns.Scan) == "table" and type(ns.Judge) == "table"
        and type(ns.Mail) == "table" and type(ns.Alts) == "table")

    -- Roles.
    ns.Alts:Set("leatherworking", "Zephyrine")
    ns.Alts:Set("blacksmithing", "Brigid")
    ns.Alts:Set("alchemy", "Mara")
    ns.Alts:Set("bank", "Coppergate")
    check("roles saved", ns.db.roles and ns.db.roles.blacksmithing == "Brigid",
        ns.db.roles and ns.db.roles.blacksmithing)

    -- Scan.
    local slots = ns.Scan:All()
    check("scan found 10 items", #slots == 10, #slots)
    local byName = {}
    for _, e in ipairs(slots) do
        byName[e.name or ("#" .. tostring(e.itemID))] = e
    end
    check("leather classified", byName["Light Leather"] and byName["Light Leather"].classID == 7
        and byName["Light Leather"].subclassID == 6)
    check("quest flagged", byName["Quest MacGuffin"] and byName["Quest MacGuffin"].quest == "item")
    check("bound flagged", byName["Soulbound Plate"] and byName["Soulbound Plate"].bound == true)

    -- Routing.
    local verdicts = {}
    for _, row in ipairs(ns.Judge:Verdicts()) do
        local key = row.entry.name or ("#" .. tostring(row.entry.itemID))
        verdicts[key] = row
        print(("  %-18s %-5s %-22s %s"):format(tostring(key),
            row.verdict, tostring(row.to), tostring(row.reason)))
    end
    local function v(name) return verdicts[name] or {} end

    -- QM-023: a trade good has NO profession destination any more. With no
    -- CraftersJournal price it is left alone ("No AH price yet") -- never
    -- mailed to the leatherworker/blacksmith/alchemist, never parked on the
    -- bank alt. The old checks here pinned "leather -> leatherworker" etc.
    local function soldNoPrice(name)
        local row = v(name)
        return row.verdict == "look" and row.reason == "No AH price yet" and row.to == nil,
            tostring(row.verdict) .. "/" .. tostring(row.reason) .. "/" .. tostring(row.to)
    end
    local okAll, detailAll = soldNoPrice("Light Leather")
    check("leather is not routed to a profession toon (no AH price -> look)", okAll, detailAll)
    local okOre, detailOre = soldNoPrice("Copper Ore")
    check("ore is not routed to a profession toon (no AH price -> look)", okOre, detailOre)
    local okHerb, detailHerb = soldNoPrice("Silverleaf")
    check("herb is not routed to a profession toon (no AH price -> look)", okHerb, detailHerb)
    local okCloth, detailCloth = soldNoPrice("Linen Cloth")
    check("cloth is not parked on the bank alt (no AH price -> look)", okCloth, detailCloth)
    check("wearable BoE into empty slot = upgrade", v("Green Mail Vest").verdict == "keep",
        v("Green Mail Vest").verdict .. "/" .. tostring(v("Green Mail Vest").reason))
    -- QM-016: bound and not an upgrade (a plate chest on a hunter) is vendor
    -- trash now, not a keep.
    check("soulbound non-upgrade is vendored", v("Soulbound Plate").verdict == "vendor",
        v("Soulbound Plate").verdict .. "/" .. tostring(v("Soulbound Plate").reason))
    check("quest item stays", v("Quest MacGuffin").verdict == "keep")
    check("no-value vendor trash -> bank alt", v("Broken Fang").to == "Coppergate",
        tostring(v("Broken Fang").to))
    -- Subclass 0 gear (rings, necks, trinkets) is not armour-type gated and
    -- must reach the upgrade check instead of falling through to the bank alt.
    check("ring counts as an upgrade", v("Copper Band").verdict == "keep",
        tostring(v("Copper Band").verdict) .. "/" .. tostring(v("Copper Band").reason))
    -- /qms must reach the settings handler, not the main window.
    check("/qms is bound to the settings handler",
        SLASH_QUARTERMASTERSETTINGS1 == "/qms"
        and type(SlashCmdList["QUARTERMASTERSETTINGS"]) == "function")

    -- Manual classification (right-click a row) must beat the automatic call.
    local oreEntry
    for _, e in ipairs(slots) do
        if e.itemID == 2770 then oreEntry = e end
    end
    local okOv = ns.Judge:SetOverride(2770, "keep")
    check("manual override stored", okOv == true and ns.Judge:OverrideCount() == 1,
        tostring(okOv))
    local ovV, ovReason = ns.Judge:Verdict(oreEntry)
    check("manual override beats routing", ovV == "keep" and ovReason == "You set this",
        tostring(ovV) .. "/" .. tostring(ovReason))
    local badOv = ns.Judge:SetOverride(2770, "mail", "Nocturne")
    check("override refuses mailing yourself", badOv == false, tostring(badOv))
    ns.Judge:ClearOverride(2770)
    check("override cleared", ns.Judge:OverrideCount() == 0)

    -- Per-item keep cap: stacks up to the cap stay, the tail goes to the bank
    -- alt. Two Linen Cloth stacks of 6 are in the bags.
    ns.Alts:Set("bank", "Coppergate")
    local okCap = ns.Judge:SetKeepCount(2589, 6)
    check("keep cap stored", okCap == true and ns.Judge:KeepCount(2589) == 6,
        tostring(ns.Judge:KeepCount(2589)))
    local capped = {}
    for _, capRow in ipairs(ns.Judge:Verdicts()) do
        if capRow.entry.itemID == 2589 then capped[#capped + 1] = capRow end
    end
    check("both cloth stacks are judged", #capped == 2, #capped)
    check("the stack under the cap stays", capped[1] and capped[1].verdict == "keep",
        capped[1] and capped[1].verdict)
    check("the stack past the cap goes to the bank alt",
        capped[2] and capped[2].verdict == "mail" and capped[2].to == "Coppergate",
        capped[2] and (capped[2].verdict .. "/" .. tostring(capped[2].to)))
    ns.Judge:ClearKeepCount(2589)
    check("keep cap cleared", ns.Judge:KeepCount(2589) == nil)

    -- Keep 20 of a 47 stack -> 27 mailed, 20 kept (QM-004).
    ns.Judge:SetKeepCount(2589, 20)
    local splitRows = {
        { verdict = "mail", reason = "bank alt", to = "Coppergate",
          entry = { bag = 0, slot = 1, itemID = 2589, count = 47,
              link = "|cff9d9d9d|Hitem:2589::::::::::|h[Linen Cloth]|h|r" } },
    }
    ns.Judge:ApplyKeepCounts(splitRows)
    local splitTo, splitItems = ns.Judge:FirstDeliveryFrom(splitRows)
    check("keep 20 of 47: row says mail 27, keep 20",
        splitRows[1].verdict == "mail" and splitRows[1].sendCount == 27 and splitRows[1].keepCount == 20,
        tostring(splitRows[1].verdict) .. "/" .. tostring(splitRows[1].sendCount))
    check("keep 20 of 47: delivery carries count=27 and split=true",
        splitTo == "Coppergate" and splitItems and #splitItems == 1
        and splitItems[1].count == 27 and splitItems[1].split == true,
        splitItems and splitItems[1] and (tostring(splitItems[1].count) .. "/" .. tostring(splitItems[1].split)))
    ns.Judge:ClearKeepCount(2589)

    -- First delivery is coherent.
    local to, items = ns.Judge:FirstDelivery()
    check("first delivery has a target + items", type(to) == "string" and #items >= 1,
        tostring(to) .. "/" .. tostring(items and #items))

    -- Other-toon safety.
    ns.Alts:Set("blacksmithing", "Nocturne")
    local seen = {}
    for _, row in ipairs(ns.Judge:Verdicts()) do seen[row.entry.name] = row end
    -- QM-023: there is no profession destination to redirect, so the rule that
    -- must hold is the general one -- nothing is ever mailed to the toon you
    -- are on, and a material does not become a mail at all.
    check("never routes the toon you are on (materials are not mailed)",
        seen["Copper Ore"].verdict == "look" and seen["Copper Ore"].to == nil,
        tostring(seen["Copper Ore"].verdict) .. "/" .. tostring(seen["Copper Ore"].to))

    -- Windows build (this is what the strict stub is for).
    local okMain, errMain = pcall(function() ns.Main:Build() end)
    check("main window builds", okMain, errMain)
    local okSet, errSet = pcall(function() ns.Settings:Open() end)
    check("settings window builds", okSet, errSet)
    if okMain then
        local okRef, errRef = pcall(function()
            ns.Main:Toggle()   -- show + refresh
        end)
        check("main window shows + lists rows", okRef, errRef)
    end

    -- Icons + name autocomplete. The pool must be Quartermaster's own memory:
    -- _G.LedgerGoblinDB is planted in this stub and must NOT leak into it.
    check("item icons resolved", type(slots) == "table" and slots[1] and slots[1].icon ~= nil,
        slots[1] and tostring(slots[1].icon))
    ns.Alts:Set("blacksmithing", "")           -- drop the bare "Nocturne" set above
    local cands = ns.Settings:Candidates(true)
    local leaked = false
    for _, n in ipairs(cands) do
        if n == "Amelia Bankerson" then leaked = true end
    end
    check("ignores other addons' saved variables", not leaked, table.concat(cands, ", "))
    check(("autocomplete offers your role names (%d)"):format(#cands), #cands >= 3,
        table.concat(cands, ", "))
    -- A character recorded at login is remembered and offered.
    ns.db.known = ns.db.known or {}
    ns.db.known["Nocturne Shadowglide"] = true
    local m1 = ns.Settings:Matches("shadow")
    check("typing 'shadow' finds Nocturne Shadowglide", m1[1] == "Nocturne Shadowglide",
        m1[1] and tostring(m1[1]))
    local m2 = ns.Settings:Matches("mara")
    check("typing 'mara' finds your alchemist", m2[1] == "Mara", m2[1] and tostring(m2[1]))
    local m3 = ns.Settings:Matches("")
    check(("an empty box lists your toons (%d)"):format(#m3), #m3 >= 3, #m3)

    -- Crafter's Journal is the price source now: the packed scan string below
    -- is in exactly the format its own History.EachPrice parses.
    ns.Alts:Set("blacksmithing", "Brigid")   -- cleared again after the self-mail checks
    local function entryFor(id)
        for _, e in ipairs(slots) do if e.itemID == id then return e end end
    end
    _G.Auctionator = { old = true }
    _G.CraftersJournalDB = { track = { ["gm14-Alliance"] = {
        v = 3, time = 1795821523,
        -- QM-023: ore is priced to clear the AH thresholds (20g each) so a
        -- material with a real price can be seen going to the AH, not to a
        -- profession toon.
        packed = ";2589:5:250000:?=1;2770:2:40000:?=1;3333:1:40000:?=1;",
    } } }
    check("price scan is parsed", ns.Prices.Covered() >= 2, ns.Prices.Covered())
    check("unit price = buyout / count", ns.Prices.Unit(2589) == 50000,
        tostring(ns.Prices.Unit(2589)))
    -- QM-023 acceptance: a TAILOR IS SET and the cloth is still sold, not
    -- mailed to her (the old rule sent it to the tailoring role).
    ns.Alts:Set("tailoring", "Zephyrine")
    local pricedCloth, pricedClothReason, pricedClothTo = ns.Judge:Verdict(entryFor(2589))
    check("cloth with a tailor set is sold on the AH, not mailed to the tailor",
        pricedCloth == "auction" and pricedClothTo == nil,
        tostring(pricedCloth) .. "/" .. tostring(pricedClothTo) .. "/" .. tostring(pricedClothReason))
    local pricedOre = ns.Judge:Verdict(entryFor(2770))
    -- QM-023: the old check pinned "profession routing still beats selling";
    -- there is no profession route, so a priced material is simply sold.
    check("priced ore is sold, never routed to a profession toon", pricedOre == "auction",
        tostring(pricedOre))
    local pricedJunk = ns.Judge:Verdict(entryFor(3333))
    check("verdicts come from CraftersJournal, not Auctionator", pricedJunk == "auction",
        tostring(pricedJunk))
    _G.CraftersJournalDB = nil
    _G.Auctionator = nil
    local bareCloth, bareReason, bareTo = ns.Judge:Verdict(entryFor(2589))
    check("cloth with a tailor set and no price -> look 'No AH price yet', never her",
        bareCloth == "look" and bareTo == nil and bareReason == "No AH price yet",
        tostring(bareCloth) .. "/" .. tostring(bareTo) .. "/" .. tostring(bareReason))

    -- Professions come from the client itself, never from another addon.
    local profs = ns.MyProfessions()
    check("reads this character's professions from the client",
        profs.leatherworking ~= nil and profs.cooking ~= nil,
        tostring(profs.leatherworking and profs.leatherworking.rank) .. "/"
        .. tostring(profs.cooking and profs.cooking.rank))
    ns.Alts:Set("cooking", "")
    local filledRoles = ns.FillRolesFromProfessions()
    check("fills an empty role from this character's own professions",
        ns.Alts:Toon("cooking") == "Nocturne",
        tostring(ns.Alts:Toon("cooking")) .. " (" .. table.concat(filledRoles, ",") .. ")")

    -- Mail driver refuses to mail to yourself and needs a mailbox.
    local okFill, why = ns.Mail:Fill({ to = "Nocturne", items = {} })
    check("refuses self-mail (short name)", okFill == false and tostring(why):find("yourself") ~= nil, why)
    local okFull, whyFull = ns.Mail:Fill({ to = "Nocturne Shadowglide", items = {} })
    check("refuses self-mail (full name)", okFull == false and tostring(whyFull):find("yourself") ~= nil, whyFull)
    ns.Alts:Set("bank", "Nocturne Shadowglide")
    local selfRows = ns.Judge:Verdicts()
    local mailedSelf = false
    for _, r in ipairs(selfRows) do
        if r.verdict == "mail" and r.to and r.to:lower():match("^nocturne") then mailedSelf = true end
    end
    check("routing never targets the toon you are on (full name)", not mailedSelf)
    ns.Alts:Set("bank", "Coppergate")

    print(("\n%d failure(s)"):format(failures))
    if failures > 0 then error("harness failures: " .. failures) end
end

_G.RUN = run
