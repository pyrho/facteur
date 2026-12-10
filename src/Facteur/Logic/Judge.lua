-- Logic/Judge.lua
-- One verdict per carried item, first match wins, keeping beats sending.
-- The priority order mirrors Blackthornes Butler's Verdicts engine (which we
-- reproduce cleanly, without its four sister addons):
--
--   0. A quest item                                   Keep
--   1. Soulbound, and an upgrade to wear now           Keep
--      Soulbound, and not an upgrade                   Vendor (yours to destroy)
--   2. An upgrade to wear now                         Keep
--   3. (QM-023: a material has NO profession destination. Trade goods are
--      sold -- auction with an Auctionator price, "look" without one.)
--   4. Disenchanting pays more than the vendor or     the number rides the row
--      the AH (Disenchant Buddy's number, QM-016)      as a hint, never a route
--   5. An unloved item with a bank alt ->             Mail to the bank alt
--      (never a trade good, QM-023)
--   6. No vendor buys it                              Keep
--   7. Anything else                                  Look (leave it)
--
-- A verdict is one of "keep", "mail", "look" with a reason and, for mail,
-- a chosen toon. The current toon never sends anything to itself.

local _, ns = ...
local Professions = ns.Professions

local Judge = {}

-- Item classes.
local ARMOR, WEAPON, QUEST = 4, 2, 12
-- QM-102: the client's bindType for "binds when picked up" -- the one bind
-- kind whose tooltip line reads BoP.
local BIND_ON_PICKUP = 1
-- Armour subclass id -> the proficiency word. Subclass 0 (rings, necks,
-- trinkets, cloaks, off-hands) is not type-gated at all; 6 is a shield and
-- 7+ are relics -- both class-gated, both must reach the upgrade check.
local ARMOR_SUBS = { [1] = "Cloth", [2] = "Leather", [3] = "Mail", [4] = "Plate" }
local SUBCLASS_SHIELD, SUBCLASS_RELIC = 6, 7
local SHIELD_CLASSES = { WARRIOR = true, PALADIN = true, SHAMAN = true }
local RELIC_CLASSES = { PALADIN = true, PRIEST = true, SHAMAN = true, DRUID = true }

-- Keyed by the class FILE name (UnitClass' second return), never the
-- localized first one, so this works on a non-English client.
local ARMOR_RANK = {
    WARRIOR = { Cloth = true, Leather = true, Mail = true, Plate = true },
    PALADIN = { Cloth = true, Leather = true, Mail = true, Plate = true },
    HUNTER = { Cloth = true, Leather = true, Mail = true },
    ROGUE = { Cloth = true, Leather = true },
    PRIEST = { Cloth = true },
    SHAMAN = { Cloth = true, Leather = true, Mail = true },
    MAGE = { Cloth = true },
    WARLOCK = { Cloth = true },
    DRUID = { Cloth = true, Leather = true },
}

local function MyClass()
    local _, classFile = ns.Call({ "UnitClass" }, "player")
    if type(classFile) ~= "string" then return "" end
    return classFile:upper()
end

--- QM-183: the equipment set an item id belongs to, or nil. ONE reader for the
--- whole addon: the verdict, the override refusal (Judge:SetOverride), the
--- fill/panel gate (Judge.DeliveryTo) and the floor pass all ask it, so no two
--- surfaces can disagree about which set an item is in. ns.Equip owns the
--- snapshot (Logic/Equip.lua); this never keeps a second copy of it.
--- Declared up here because DeliveryTo (far below) reads it too: a local
--- declared after a function body is a GLOBAL inside that body.
local function EquipSetName(itemID)
    local equip = ns.Equip
    if type(equip) ~= "table" or type(equip.SetName) ~= "function" then return nil end
    local ok, name = pcall(equip.SetName, itemID)
    if ok and type(name) == "string" and name ~= "" then return name end
    return nil
end
Judge.EquipSetName = EquipSetName

--------------------------------------------------------------------------------
-- QM-077: WEARABILITY -- the ARGUMENT SHAPE proved, and the gate NAMED.
--
-- QM-054 asked C_Item.IsUsableItem(itemID) with a BARE NUMBER and mocked that
-- answer in the suite, so neither the addon nor its tests could see whether this
-- client honours the shape. The client's index types the argument as
-- `itemInfo: ItemInfo` -- a link or an ItemInfo table -- and a hunter's bow came
-- back "can't use". So every wearability question goes through ONE probe that
-- asks the client three ways and keeps each answer:
--
--   * the raw id, then the item LINK, then the full GetItemInfo table (the order
--     /fac debug prints: `use: ... shapes id=... link=... table=...`);
--   * a shape that answers TRUE wins outright -- only a shape the client honours
--     can say yes about an item;
--   * when no shape says yes, the REFUSAL comes from the first shape in
--     PREFERENCE order (link, table, raw id). A bare id is therefore asked about
--     but can never MANUFACTURE a refusal on its own -- that was the shipped
--     bug, and the suite's stub now models the real contract (a bare number
--     answers false, a link or a table answers the fixture).
--
-- The item's own minLevel is compared with UnitLevel("player") FIRST, so
-- "requires level 45" and "a paladin cannot use daggers" are two sentences
-- instead of one "can't use".
--------------------------------------------------------------------------------

-- The weapon subclasses (ItemSubClassWeapon ids) as the row sentences say them.
-- The client's own itemSubType string is localized and may be absent on a cold
-- cache; the verdict is built on ids, so the words live here.
local WEAPON_SUBS = {
    [0] = "one-hand axes", [1] = "two-hand axes", [2] = "bows", [3] = "guns",
    [4] = "one-hand maces", [5] = "two-hand maces", [6] = "polearms",
    [7] = "one-hand swords", [8] = "two-hand swords", [10] = "staves",
    [13] = "fist weapons", [15] = "daggers", [16] = "thrown weapons",
    [18] = "crossbows", [19] = "wands", [20] = "fishing poles",
}
Judge.WEAPON_SUBS = WEAPON_SUBS

--- QM-077: the Classic weapon-skill table this fork's CONTENT was written
--- against (class file name -> the ItemSubClassWeapon ids it can train).
--- Blizzard-published for Classic era; the retail UI on top does not change who
--- may hold a bow (hunter: bows 2, guns 3, crossbows 18, and the melee list).
--- It is only ever used to LABEL a refusal the client already made -- "the
--- client says Hunter cannot use bows" is the bug made visible -- and never to
--- overrule the client. Can the client be wrong? Possibly, and /fac debug now
--- prints the contradiction one item at a time instead of this table deciding
--- behind the player's back.
local WEAPON_SKILL = {
    WARRIOR = { all = true },
    PALADIN = { [4] = true, [5] = true, [6] = true, [7] = true, [8] = true },
    HUNTER  = { [0] = true, [1] = true, [2] = true, [3] = true, [6] = true,
                [7] = true, [8] = true, [10] = true, [13] = true, [15] = true,
                [18] = true },
    ROGUE   = { [2] = true, [3] = true, [4] = true, [7] = true, [13] = true,
                [15] = true, [16] = true, [18] = true },
    PRIEST  = { [4] = true, [10] = true, [15] = true, [19] = true },
    SHAMAN  = { [0] = true, [1] = true, [4] = true, [5] = true, [10] = true,
                [13] = true, [15] = true },
    MAGE    = { [7] = true, [10] = true, [15] = true, [19] = true },
    WARLOCK = { [7] = true, [10] = true, [15] = true, [19] = true },
    DRUID   = { [4] = true, [5] = true, [6] = true, [10] = true, [13] = true,
                [15] = true },
}
Judge.WEAPON_SKILL = WEAPON_SKILL

--- Can this class train this weapon subclass, per the Classic table? nil when
--- the class is unknown (a client this addon has not met) or the subclass is
--- not a number: the caller must then claim nothing about the class.
local function ClassAllows(cls, sub)
    local skill = WEAPON_SKILL[cls]
    if type(skill) ~= "table" then return nil end
    if skill.all then return true end
    sub = tonumber(sub)
    if not sub then return nil end
    return skill[sub] == true
end
Judge.ClassAllows = ClassAllows

--- The player's level, the one number "requires level 45" is compared against.
--- Read live (never assumed): /fac debug prints the same call's answer.
local function PlayerLevel()
    return tonumber(ns.Call("UnitLevel", "player"))
end
Judge.PlayerLevel = PlayerLevel

--- QM-054's counters, and what /fac debug's `wear:` line prints:
---   usable/equippable = which of the two APIs produced the STANDING answer,
---   fallback          = neither answered (the old permissive rule stood).
--- QM-077 adds `contradiction`: the class trains the weapon and the client
--- still said no -- the count that tells us whether the call shape is the
--- problem or the client is.
local wear = { usable = 0, equippable = 0, fallback = 0, contradiction = 0 }
Judge.wear = wear
-- One probe per item per pass: Judge:Verdict asks twice for a gear row (the
-- gate note and the comparison), and the dump prints the SAME probe.
local wearSeen = {}
Judge.wearSeen = wearSeen

-- QM-077: the three argument shapes, named. Asked in this order (the order the
-- `use:` line prints them); believed in PREFER order when no shape says yes.
local WEAR_SHAPES = { "id", "link", "table" }
local WEAR_PREFER = { "link", "table", "id" }

--- Everything one shape needs, built once per item: the raw id, the item link
--- and the ItemInfo table (C_Item.GetItemInfo's own 18 returns under the field
--- names ItemInfo uses), plus the client's minLevel/class/subclass/equipLoc.
local function ShapeArgs(entry)
    local link = type(entry.link) == "string" and entry.link ~= "" and entry.link or nil
    local name, clientLink, quality, iLevel, minLevel, itemType, itemSubType,
        stackCount, equipLoc, texture, sellPrice, classID, subclassID, bindType =
        ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, entry.itemID)
    link = link or (type(clientLink) == "string" and clientLink or nil)
    return {
        id = entry.itemID,
        link = link,
        table = (type(name) == "string" and name ~= "") and {
            itemID = entry.itemID, itemLink = link, itemName = name,
            itemQuality = quality, itemLevel = iLevel, itemMinLevel = minLevel,
            itemType = itemType, itemSubType = itemSubType,
            itemStackCount = stackCount, itemEquipLoc = equipLoc,
            iconFileID = texture, itemSellPrice = sellPrice,
            itemClassID = classID, itemSubclassID = subclassID,
            itemBindType = bindType,
        } or nil,
        minLevel = tonumber(minLevel),
        equipLoc = equipLoc,
        classID = tonumber(classID),
        subclassID = tonumber(subclassID),
    }
end

--- One API asked with every shape: { id = .., link = .., table = .. } holding
--- each shape's boolean. A shape that answers nothing is simply absent. QM-083:
--- EVERY shape is asked, even after a "yes" -- the `use:` line has to print all
--- three answers, and "we stopped asking" is not evidence a player can read.
local function AskAll(api, args, quiet)
    local row = {}
    for _, shape in ipairs(WEAR_SHAPES) do
        local arg = args[shape]
        if arg ~= nil then
            local answer
            if quiet and type(ns.Silent) == "function" then
                -- Diagnostic read: never counted, never cached (see WearProbe).
                local ok, value = ns.Silent(ns.Call, api, arg)
                if ok then answer = value end
            else
                answer = ns.Call(api, arg)
            end
            if type(answer) == "boolean" then
                row[shape] = answer
            end
        end
    end
    return row
end

--- Which shape's answer stands: a TRUE wins outright, otherwise the first FALSE
--- in PREFER order. A bare id can therefore never make a refusal alone.
local function PickAnswer(row)
    for _, shape in ipairs(WEAR_SHAPES) do
        if row[shape] == true then return true, shape end
    end
    for _, shape in ipairs(WEAR_PREFER) do
        if row[shape] == false then return false, shape end
    end
    return nil, nil
end

--- QM-077: everything the client said about one item, for the VERDICT and for
--- /fac debug's `use:` line -- one function, so the dump can never print
--- something the verdict did not see. Cached per pass by item id.
---   { id, usable, equippable,   -- the standing answers (nil = no answer)
---     shape, eqShape,           -- which argument shape produced each
---     byID, byLink, byTable,    -- IsUsableItem's answer per shape
---     eqByID, eqByLink, eqByTable, -- IsEquippableItem's answer per shape
---     minLevel, playerLevel, classID, subclassID, loc,
---     answer,                   -- usable, else equippable: what the row obeys
---     allowed,                  -- the Classic skill table's opinion (nil = ?)
---     gate }                    -- nil | "requires_level" | "client_class" | "class"
--- `quiet` is for a DIAGNOSTIC probe (/fac test on the hovered item): it neither
--- counts nor caches, so looking at the dump never moves the tally it prints.
local function WearProbe(entry, quiet)
    local id = type(entry) == "table" and tonumber(entry.itemID) or nil
    if not id then return { playerLevel = PlayerLevel() } end
    local cached = (not quiet) and wearSeen[id] or nil
    if cached then return cached end
    local args = ShapeArgs(entry)
    local probe = {
        id = id,
        minLevel = args.minLevel or tonumber(entry.reqLevel),
        classID = args.classID or tonumber(entry.classID),
        subclassID = args.subclassID or tonumber(entry.subclassID),
        loc = args.equipLoc or entry.equipLoc,
        playerLevel = PlayerLevel(),
    }
    local usableRow = AskAll({ "C_Item.IsUsableItem" }, args, quiet)
    local eqRow = AskAll({ "C_Item.IsEquippableItem" }, args, quiet)
    probe.byID, probe.byLink, probe.byTable = usableRow.id, usableRow.link, usableRow.table
    probe.eqByID, probe.eqByLink, probe.eqByTable = eqRow.id, eqRow.link, eqRow.table
    probe.usable, probe.shape = PickAnswer(usableRow)
    probe.equippable, probe.eqShape = PickAnswer(eqRow)
    probe.answer = probe.usable
    if probe.answer == nil then probe.answer = probe.equippable end
    if probe.classID == WEAPON then
        probe.allowed = ClassAllows(MyClass(), probe.subclassID)
    end
    if not quiet then
        if probe.usable ~= nil then wear.usable = wear.usable + 1
        elseif probe.equippable ~= nil then wear.equippable = wear.equippable + 1
        else wear.fallback = wear.fallback + 1 end
        wearSeen[id] = probe
    end
    return probe
end
Judge.WearProbe = WearProbe

--- The item's own level requirement against UnitLevel("player"). true when it
--- passes, else false plus the code and the two numbers the sentence needs.
local function LevelGate(entry, minLevel)
    local level = PlayerLevel()
    minLevel = tonumber(minLevel) or tonumber(entry.reqLevel)
    if minLevel and level and minLevel > level then
        return false, "requires_level", { minLevel = minLevel, playerLevel = level }
    end
    return true
end

--- QM-077: the gate, decided from the probe ALONE -- pure, no counters, no
--- cache write. The row, /fac debug's `use:` line and the counters all read
--- this one rule, so a diagnostic can never disagree with the verdict.
---   ok      true / false
---   code    nil | "requires_level" | "client_class" | "class"
---   detail  { minLevel, playerLevel } | { cls, sub } | nil
local function WearGate(entry, probe)
    if type(entry) ~= "table" then return true end
    local cls = MyClass()
    if entry.classID == WEAPON then
        probe = probe or WearProbe(entry)
        -- 1. The item's own level requirement, before the client is believed:
        -- "requires level 45" and "can't use" are different answers.
        local lvlOk, code, detail = LevelGate(entry, probe.minLevel)
        if not lvlOk then return false, code, detail end
        -- 2. What the client answered. No answer at all keeps QM-054's
        -- permissive fallback (and the `wear:` fallback counter says so).
        if probe.answer == nil then return true end
        if probe.answer == true then return true end
        local sub = probe.subclassID
        -- 3. The refusal, labelled. A class that trains this weapon and is
        -- still refused is the CONTRADICTION -- WearCheck counts it.
        if probe.allowed == true then
            return false, "client_class", { cls = cls, sub = sub }
        end
        return false, "class", { cls = cls, sub = sub }
    end
    if entry.classID ~= ARMOR then return false end
    local lvlOk, code, detail = LevelGate(entry, nil)
    if not lvlOk then return false, code, detail end
    local sub = entry.subclassID
    if sub == SUBCLASS_SHIELD then return SHIELD_CLASSES[cls] == true end
    if sub and sub >= SUBCLASS_RELIC then return RELIC_CLASSES[cls] == true end
    if sub == 0 then return true end                  -- ring / neck / trinket / cloak
    local typeName = ARMOR_SUBS[sub]
    if not typeName then return false end
    local prof = ARMOR_RANK[cls] or {}
    return prof[typeName] == true
end
Judge.WearGate = WearGate

--- WearGate plus the bookkeeping: the contradiction is named in the row and
--- counted ONCE per item per pass (a gear row is judged twice: the gate note and
--- the comparison), and the probe remembers the gate /fac debug prints.
local function WearCheck(entry)
    local probe = (type(entry) == "table" and entry.classID == WEAPON)
        and WearProbe(entry) or nil
    local ok, code, detail = WearGate(entry, probe)
    if probe then
        if ok == false and code == "client_class" and not probe.contradiction then
            probe.contradiction = true
            wear.contradiction = wear.contradiction + 1
        end
        probe.gate = (ok == false) and code or nil
    end
    return ok, code, detail
end
Judge.WearCheck = WearCheck

local function CanWear(entry)
    return (WearCheck(entry))
end

-- GetItemInfo's equipLoc is an INVTYPE_* token; GetInventorySlotInfo wants
-- the slot NAME ("HeadSlot"). Without this map every worn-slot lookup returns
-- nil and no item is ever an upgrade.
local EQUIPLOC_SLOTS = {
    INVTYPE_HEAD = { "HeadSlot" },
    INVTYPE_NECK = { "NeckSlot" },
    INVTYPE_SHOULDER = { "ShoulderSlot" },
    INVTYPE_CLOAK = { "BackSlot" },
    INVTYPE_CHEST = { "ChestSlot" },
    INVTYPE_ROBE = { "ChestSlot" },
    INVTYPE_TABARD = { "TabardSlot" },
    INVTYPE_WRIST = { "WristSlot" },
    INVTYPE_HAND = { "HandsSlot" },
    INVTYPE_WAIST = { "WaistSlot" },
    INVTYPE_LEGS = { "LegsSlot" },
    INVTYPE_FEET = { "FeetSlot" },
    INVTYPE_FINGER = { "Finger0Slot", "Finger1Slot" },
    INVTYPE_TRINKET = { "Trinket0Slot", "Trinket1Slot" },
    INVTYPE_WEAPON = { "MainHandSlot", "SecondaryHandSlot" },
    INVTYPE_WEAPONMAINHAND = { "MainHandSlot" },
    INVTYPE_WEAPONOFFHAND = { "SecondaryHandSlot" },
    INVTYPE_2HWEAPON = { "MainHandSlot" },
    INVTYPE_HOLDABLE = { "SecondaryHandSlot" },
    INVTYPE_SHIELD = { "SecondaryHandSlot" },
    INVTYPE_RANGED = { "RangedSlot" },
    INVTYPE_RANGEDRIGHT = { "RangedSlot" },
    INVTYPE_THROWN = { "RangedSlot" },
    INVTYPE_RELIC = { "RangedSlot" },
}
Judge.EQUIPLOC_SLOTS = EQUIPLOC_SLOTS

--- QM-029: the current toon's name, read once per scan. DeliveryTo runs per
--- row (MailTargets, the summary, Fill), and UnitName is not cached by the
--- client: without this every draw made one call per row.
local myName

--- QM-098: the account-wide stock pass (Judge.StockPass), memoised for one scan.
--- Declared up here because Verdicts, SetMinimum and ClearMinimum -- all above
--- the function that fills it -- must be able to throw it away.
local stockPass

local function MyName()
    if myName == nil then
        myName = ns.PlayerName and ns.PlayerName() or (ns.Call({ "UnitName" }, "player") or "")
    end
    return myName
end

local function InQuest(entry)
    if entry.quest == "starts" or entry.quest == "item" then return true end
    return entry.classID == QUEST
end

--- QM-054 D2: which worn items a candidate may honestly be compared against.
--- The three one-hand weapon locations are one family (a one-hand sword and a
--- one-hand mace both go in the main hand); a two-hander, a shield, a holdable
--- and every armour location are their own. Anything else is never "a free
--- upgrade" -- it is simply not comparable.
local WEAR_FAMILY = {
    INVTYPE_WEAPON = "onehand",
    INVTYPE_WEAPONMAINHAND = "onehand",
    INVTYPE_WEAPONOFFHAND = "onehand",
    INVTYPE_2HWEAPON = "twohand",
}
local function WearFamily(loc)
    return WEAR_FAMILY[loc] or loc
end

--- QM-054 D2: is the main hand filled by a two-hander? The off hand is then
--- occupied by definition, whatever the secondary slot reports.
local function MainHandIsTwoHander()
    local body = ns.Call("GetInventorySlotInfo", "MainHandSlot")
    if not body then return false end
    local link = ns.Call({ "GetInventoryItemLink" }, "player", body) or ""
    local wornID = tonumber(tostring(link):match("item:(%d+)"))
    if not wornID then return false end
    local _, _, _, _, _, _, _, _, loc =
        ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, wornID)
    return loc == "INVTYPE_2HWEAPON"
end

--------------------------------------------------------------------------------
-- QM-055: Pawn's own rating, when it has one.
--
-- Pawn scores an item against the player's own scales, so its answer is better
-- evidence than a raw iLvl comparison -- but only where it HAS an answer. The
-- installed Pawn (2.14.10, ## Interface: 16001) publishes:
--
--   PawnIsItemDefinitivelyAnUpgrade(ItemLink, CheckLevel)      Pawn.lua:965
--       true  = an upgrade, false = definitively not,
--       nil   = "we're not sure or don't care because it isn't gear" (no stats,
--               no min level, below the player's level). CheckLevel = true is
--               what makes a too-high-level item answer nil instead of false,
--               so QM keeps judging it by ilvl.
--   PawnGetItemData(ItemLink) / PawnIsItemAnUpgrade(Item)     Pawn.lua:1398
--       the UpgradeInfo list whose entries carry { ScaleName, LocalizedScaleName,
--       PercentUpgrade, ExistingItem } -- the scale and the percentage the row
--       prints. Read through Pawn's own functions; PawnCommon is Pawn's save
--       file and is never touched here.
--
-- PawnIsInitialized is a LOCAL in Pawn, so there is no global to test: before
-- Pawn's init the upgrade call raises through VgerCore.Fail, and a pcall is the
-- only honest guard. An absent Pawn, a throw, a non-boolean answer and a missing
-- item link all mean "no opinion", and the ilvl rule decides instead -- Pawn is
-- an OptionalDep (Facteur.toc), never a requirement.
local upgrade = { pawn = 0, ilvl = 0, none = 0, noLink = 0 }
Judge.upgrade = upgrade

local function PawnFunction(name)
    local fn = rawget(_G, name)
    if type(fn) ~= "function" then return nil end
    return fn
end

--- The scale and percentage a Pawn upgrade carries, or nil. Never throws: a
--- probe that fails costs the row its percentage, never its verdict.
local function PawnEvidence(link)
    local getData = PawnFunction("PawnGetItemData")
    local isUpgrade = PawnFunction("PawnIsItemAnUpgrade")
    if not getData or not isUpgrade then return nil end
    local ok, info = pcall(function()
        local item = getData(link)
        if type(item) ~= "table" then return nil end
        -- DoNotRescan: the definitive answer above already paid for any scan.
        local list = isUpgrade(item, true)
        if type(list) ~= "table" then return nil end
        for _, one in ipairs(list) do
            if type(one) == "table" then return one end
        end
        return nil
    end)
    if not ok or type(info) ~= "table" then return nil end
    local scale = info.LocalizedScaleName
    if type(scale) ~= "string" or scale == "" then scale = info.ScaleName end
    return {
        scale = (type(scale) == "string" and scale ~= "") and scale or nil,
        percent = tonumber(info.PercentUpgrade),
    }
end

--- Pawn's answer for one item: true / false when it has an opinion, nil when it
--- has none (Pawn absent, Pawn uninitialised, a throw, or no link yet). The
--- second return is the row's evidence on a true answer; the third says Pawn was
--- skipped because the client has no item link for it yet (cold cache).
local function PawnOpinion(entry)
    local definitive = PawnFunction("PawnIsItemDefinitivelyAnUpgrade")
    if not definitive then return nil end
    -- Pawn needs an item LINK, not an id: PawnGetItemData rejects anything else.
    local _, link = ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, entry.itemID)
    if type(link) ~= "string" or link == "" then return nil, nil, true end
    local ok, answer = pcall(definitive, link, true)
    if not ok or type(answer) ~= "boolean" then return nil end
    if answer ~= true then return false end
    return true, PawnEvidence(link)
end

--- QM-054's rule, unchanged: the ilvl comparison and its pair-slot correction.
--- true = upgrade, false = not an upgrade, nil = the comparison could not be
--- made (a worn item's data is not cached yet) and nothing may be destroyed on it.
local function IlvlUpgrade(entry, slotNames)
    local ilvl = tonumber(entry.iLvl)
    if not ilvl or ilvl <= 0 then return false end

    local family = WearFamily(entry.equipLoc)
    -- Which halves of the weapon pair this candidate touches.
    local pairHasMain, pairHasOff = false, false
    for _, slotName in ipairs(slotNames) do
        if slotName == "MainHandSlot" then pairHasMain = true end
        if slotName == "SecondaryHandSlot" then pairHasOff = true end
    end
    -- QM-054 D2: a two-hander leaves the off hand EMPTY BY DEFINITION, so an
    -- off-hand-only candidate (shield, holdable, off-hand weapon) is not a free
    -- upgrade while one is worn -- that is the "Painwalker Buckler" row.
    if pairHasOff and not pairHasMain and MainHandIsTwoHander() then return false end
    local filled, twoHand = 0, false
    local worst, comparable = nil, 0
    for _, slotName in ipairs(slotNames) do
        local body = ns.Call("GetInventorySlotInfo", slotName)
        if not body then return false end
        local link = ns.Call({ "GetInventoryItemLink" }, "player", body) or ""
        local wornID = tonumber(tostring(link):match("item:(%d+)"))
        if wornID then
            filled = filled + 1
            -- 16001 has no bare GetItemInfo (wow_api_diff): C_Item carries it.
            -- The 9th return is equipLoc (Scan.lua:50-52 unpacks the same order).
            local _, _, _, wornILvl, _, _, _, _, wornLoc =
                ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, wornID)
            wornILvl = tonumber(wornILvl)
            -- Worn gear whose item data is not cached yet must not read as
            -- ilvl 0, or every carried BoE looks like a free upgrade.
            if not wornILvl then return nil end
            if wornLoc == "INVTYPE_2HWEAPON" then twoHand = true end
            local wornFamily = WearFamily(wornLoc)
            -- A worn item with no location is compared anyway: the client
            -- always answers one, and the pre-QM-054 rule compared it.
            if wornFamily == nil or wornFamily == "" or wornFamily == family then
                comparable = comparable + 1
                if not worst or wornILvl < worst then worst = wornILvl end
            end
        end
    end
    -- QM-054 D2: EVERY slot of the pair empty is the one free upgrade. A filled
    -- sibling slot never makes the pair free (this used to early-return true).
    if filled == 0 then return true, { ilvl = ilvl, worn = nil } end
    -- A two-hander fills the main hand and leaves the off hand EMPTY BY
    -- DEFINITION, so no one-hander or shield beats it on ilvl alone.
    if twoHand and family ~= "twohand" then return false end
    -- Nothing of the same kind is worn: not comparable, so not an upgrade.
    if comparable == 0 then return false end
    return ilvl > worst, { ilvl = ilvl, worn = worst }
end

--- Is this gear a usable upgrade over what the toon wears now?
--- true = upgrade, false/nil = not worth keeping here. The second return is the
--- comparison the row prints (QM-054 D3, QM-055 for Pawn's own number), or nil
--- when there was none.
function Judge:Upgrade(entry)
    if entry.classID ~= ARMOR and entry.classID ~= WEAPON then return nil end
    -- 1. Usability first (QM-054): the client says this toon cannot wear it, so
    -- it is not an upgrade -- Pawn never overrides that, however well the item
    -- scores (a dagger can score on a scale a paladin still cannot wield).
    if not CanWear(entry) then return false end
    local loc = entry.equipLoc
    local slotNames = loc and EQUIPLOC_SLOTS[loc]
    if not slotNames then return false end

    -- 2. Pawn when it has an opinion (QM-055): its scale score outranks raw iLvl.
    local opinion, evidence, noLink = PawnOpinion(entry)
    if noLink then upgrade.noLink = upgrade.noLink + 1 end
    if opinion ~= nil then
        upgrade.pawn = upgrade.pawn + 1
        if opinion then
            return true, { ilvl = tonumber(entry.iLvl), source = "pawn",
                scale = evidence and evidence.scale or nil,
                percent = evidence and evidence.percent or nil }
        end
        return false
    end

    -- 3. The ilvl fallback, unchanged -- QM-054's pair-slot correction included.
    local answer, detail = IlvlUpgrade(entry, slotNames)
    if answer == nil then
        upgrade.none = upgrade.none + 1
    else
        upgrade.ilvl = upgrade.ilvl + 1
    end
    return answer, detail
end

--- QM-054 D3: the row's evidence. "Upgrade for you" was a conclusion with no
--- number behind it, which is what made the player ask "how is this an upgrade".
--- QM-055: the line names its AUTHORITY -- Pawn's scale and percentage when Pawn
--- decided (and gave us one), the ilvl comparison otherwise.
local function UpgradeReason(detail)
    if type(detail) ~= "table" then return "Upgrade for you" end
    if detail.source == "pawn" then
        if type(detail.scale) == "string" and detail.scale ~= ""
            and type(detail.percent) == "number" then
            return ("Upgrade: Pawn %s +%d%%"):format(detail.scale,
                math.floor(detail.percent * 100 + 0.5))
        end
        return "Upgrade: Pawn"
    end
    if type(detail.worn) ~= "number" then
        return ("Upgrade: iLvl %d (slot empty)"):format(detail.ilvl)
    end
    return ("Upgrade: iLvl %d vs %d worn"):format(detail.ilvl, detail.worn)
end

--- QM-023 DELETED the trade-good -> profession route; QM-031 deleted the
--- profession roles themselves: the player ruled "drop the professions affinity
--- entirely -- I want to sell all my mats on the AH", and the who-is-who is the
--- bank alt alone. Data/Professions.lua keeps only TRADE_GOODS (item class ids)
--- and the bank role; nothing routes a material anywhere.

local function IsMe(name)
    return ns.SameToon(name, MyName())
end

--------------------------------------------------------------------------------
-- QM-029: the AH category is stock for the bank alt. On every other toon an
-- auction-verdict item is MAILED there; on the bank alt itself (and when no
-- bank alt is set) it stays local. The verdict never changes -- the row keeps
-- being drawn in the AH section -- only the destination and the reason change.
--------------------------------------------------------------------------------

--- The row hint when there is nowhere to send an AH item.
local NO_BANK_HINT = "no bank alt set - AH items stay here"

--- Where an auction item goes: the bank alt's name, or nil plus the hint that
--- says why it stays. Never the toon you are on (no self-mail, ever).
local function AuctionDestination()
    local bank = (ns.Alts and ns.Alts.Bank) and ns.Alts:Bank() or nil
    if type(bank) ~= "string" or bank == "" then return nil, NO_BANK_HINT end
    if IsMe(bank) then return nil end
    return bank
end

--- The auction verdict with the destination QM-029 asks for: the value text
--- verbatim, then " -> bank alt" when the item rides the mail. A row that stays
--- local carries the no-bank-alt note -- but only when nothing else claimed the
--- one hint slot (QM-016's disenchant number keeps it; "nothing else moves").
local function AuctionVerdict(reason, hint)
    local bank, why = AuctionDestination()
    if not bank then
        if why and (type(hint) ~= "string" or hint == "") then hint = why end
        return "auction", reason, nil, hint
    end
    return "auction", reason .. " -> bank alt", bank, hint
end

--- A row the Fill button carries: a mail row, or an auction row QM-029 routed
--- to the bank alt. Dot function taking the row (Main calls it this way too).
function Judge.DeliveryTo(row)
    if type(row) ~= "table" then return nil end
    -- QM-103: the mailbox is the boundary, not the verdict. A soulbound item can
    -- never be attached to a letter -- for ANY verdict. QM-092 knew this for
    -- `disenchant` only, so a hand-set mail/auction override on a bound item
    -- walked straight through to the attach click.
    local entry = type(row.entry) == "table" and row.entry or nil
    if entry and entry.bound then return nil end
    -- QM-183: ... and a set item never rides the mailbox or the AH pile. The
    -- verdict already answers `equip`; this is the second lock, for a row judged
    -- before the item joined a set (a stale row keeps its old verdict until the
    -- next scan, and the panels read rows, not the judge).
    if entry and EquipSetName(entry.itemID) then return nil end
    -- QM-189: BANK is not a delivery. It carries no `to` in any state, so a
    -- bank row (or a stale record that names one) never reaches Fill or a panel
    -- -- the whitelist below is the gate, and it is asked for every row.
    local verdict = row.verdict
    if verdict ~= "mail" and verdict ~= "auction" and verdict ~= "disenchant" then return nil end
    local to = row.to
    if type(to) ~= "string" or to == "" then return nil end
    if IsMe(to) then return nil end        -- defence in depth: never self-mail
    return to
end

--------------------------------------------------------------------------------
-- QM-016: what the vendor pays, and what disenchanting pays
--------------------------------------------------------------------------------

--- Copper the vendor pays for the whole stack.
local function VendorValue(entry)
    return (tonumber(entry.sellPrice) or 0) * (tonumber(entry.count) or 1)
end

--- "1g 20s" -- the same formatter the verdicts already speak (Prices.Money),
--- so a DE line and a vendor line can be compared by eye.
local function Money(copper)
    if ns.Prices and ns.Prices.Money then return ns.Prices.Money(copper) end
    return tostring(math.floor(tonumber(copper) or 0)) .. "c"
end

--- QM-053: "10s" for 1000 -- Money() says "10s 0c", and a gate sentence reads
--- better without the empty copper tail.
local function ShortMoney(copper)
    return (Money(copper):gsub(" 0c$", ""))
end

--- The localised class name ("Hunter") for a sentence; the file name when the
--- client has not got one (never a blank).
local function ClassName(file)
    local localised = ns.Call({ "UnitClass" }, "player")
    if type(localised) == "string" and localised ~= "" then return localised end
    return tostring(file or "")
end

--- QM-077: the sentence a refused GEAR row carries, keyed on the code
--- WearCheck returns -- the same rule as QM-053's price gates: a refusal names
--- its gate, in one sentence, with the number behind it.
---   requires_level -> "requires level 45"          (the item's own gate)
---   client_class   -> "the client says Hunter cannot use bows"
---                     (the class trains it and the client refuses it anyway:
---                      the bug is visible in the row instead of absorbed)
---   class          -> "a paladin cannot use daggers"   (genuinely foreign type)
--- nil for anything unrecognised, so an unknown code never invents a sentence.
function Judge.WearRefusalText(code, detail)
    if type(detail) ~= "table" then return nil end
    if code == "requires_level" then
        local level = tonumber(detail.minLevel)
        if not level then return nil end
        return ("requires level %d"):format(math.floor(level))
    end
    if code ~= "client_class" and code ~= "class" then return nil end
    local cls = type(detail.cls) == "string" and detail.cls or ""
    local words = WEAPON_SUBS[tonumber(detail.sub) or -1]
    if not words then return nil end
    if code == "client_class" then
        return ("the client says %s cannot use %s"):format(ClassName(cls), words)
    end
    return ("a %s cannot use %s"):format(cls:lower(), words)
end

--- QM-053 D1: the sentence for an AH price the gate REFUSED, keyed on the
--- why-code Prices:Compare returns. A row with a price on it may never say
--- "No AH price yet", so each gate says its own name:
---   under_floor -> "AH 6s 46c for this stack - under the 10s floor"
---   thin_margin -> "AH nets 18s 52c - under 2x vendor (30s)"
--- nil for "no_quote" (the caller has its own "asked Auctionator" lines, one
--- per blocker: the addon missing vs the item not scanned)
--- and for anything unrecognised, so an unknown code never invents a sentence.
--- The floor and the ratio are READ from Data/Prices.lua, never copied here
--- (the literals are only a guard for a VM that loaded Judge without Prices).
--- QM-077: the weapon gates answer through this same entry point (one rule for
--- every refusal). For a wear code the `net` slot carries WearCheck's detail
--- table instead of copper.
--- QM-053: the yardstick a thin-margin refusal used. With `quote` (QM-172) the
--- sentence names the QUICK-SELL value when that is what the gate compared
--- against -- "under 2x quick-sell (80s)" -- instead of printing the vendor's
--- 2x and contradicting the number it just refused.
function Judge.RefusalText(why, net, vendor, quote)
    if why == "requires_level" or why == "client_class" or why == "class" then
        return Judge.WearRefusalText(why, type(net) == "table" and net or nil)
    end
    local floor = tonumber(ns.Prices and ns.Prices.MIN_NET) or 1000
    local ratio = tonumber(ns.Prices and ns.Prices.VENDOR_RATIO) or 2
    net = tonumber(net)
    if why == "under_floor" then
        if not net then return nil end
        return ("AH %s for this stack - under the %s floor"):format(Money(net), ShortMoney(floor))
    end
    if why == "thin_margin" then
        vendor = tonumber(vendor)
        local base, word = vendor, "vendor"
        local liquid = type(quote) == "table" and tonumber(quote.liquid) or nil
        if liquid and quote.liquidKind == "quick" and (not vendor or liquid > vendor) then
            base, word = liquid, "quick-sell"
        end
        if not net or not base then return nil end
        return ("AH nets %s - under %dx %s (%s)"):format(Money(net), ratio, word,
            ShortMoney(base * ratio))
    end
    return nil
end

--- QM-023 removed the enchanter route with the profession roles; QM-092 brings
--- back exactly ONE role and a route: the DE number stops being hint-only when
--- an enchanter is set (see DEEstimate / EnchanterRoute below).

--- QM-092: the numbers behind each item's disenchant estimate, per item id,
--- filled during a pass and cleared at its start. /fac debug walks THIS table
--- instead of asking again, so the dump cannot move the numbers it prints.
local deInfo = {}
Judge.deInfo = deInfo

--- QM-092: what the stack is worth disenchanted, and WHICH source answered.
--- Auctionator's own estimate first (its Enchant source loads on this client);
--- Disenchant Buddy's tooltip probe only when Auctionator has no answer.
--- nil when neither does. Both readers live in Logic/Disenchant.lua and touch
--- no other addon's tables.
local function DEEstimate(entry)
    local de = ns.DE
    if type(de) ~= "table" then return nil, nil end
    if type(de.AuctionatorValue) == "function" then
        local ok, copper = pcall(de.AuctionatorValue, entry)
        copper = ok and tonumber(copper) or nil
        if copper and copper > 0 then return copper, "Auctionator" end
    end
    if type(de.Value) == "function" then
        local ok, copper = pcall(de.Value, entry)
        copper = ok and tonumber(copper) or nil
        if copper and copper > 0 then return copper, "probe" end
    end
    return nil, nil
end

--- QM-092: remember one item's estimate for /fac debug (read-only afterwards).
local function RecordDE(entry, copper, source, ah, vendor)
    local id = type(entry) == "table" and tonumber(entry.itemID) or nil
    if not id then return end
    deInfo[id] = { copper = tonumber(copper), source = source,
        ah = tonumber(ah), vendor = tonumber(vendor) or 0 }
end

--- QM-092: who disenchants. Returns the mail destination (nil when the toon
--- playing IS the enchanter), the state ("none" | "me" | "other") and the name.
--- The toon playing is never a destination: no self-mail, ever (same rule as
--- the bank alt).
local function EnchanterRoute()
    local name
    if ns.Alts and type(ns.Alts.Enchanter) == "function" then
        local ok, got = pcall(ns.Alts.Enchanter, ns.Alts)
        name = ok and got or nil
    end
    if type(name) ~= "string" or name == "" then return nil, "none", nil end
    if IsMe(name) then return nil, "me", name end
    return name, "other", name
end

--- QM-092: "DE 1g 20s (Auctionator) > AH 90s" -- both numbers and the source
--- that answered. The right-hand side is whichever of the AH net and the vendor
--- pays more (the same max the route gate uses); "nothing" when neither pays.
local function DEWhy(copper, source, rivalWord, rival)
    local why = ("DE %s (%s)"):format(Money(copper),
        source == "Auctionator" and "Auctionator" or "disenchant probe")
    rival = tonumber(rival)
    if rivalWord and rival and rival > 0 then
        return why .. (" > %s %s"):format(rivalWord, Money(rival))
    end
    return why .. " > nothing"
end

--- QM-023: the DE line above the vendor/AH value is only ever a row HINT
--- ("DE ~1g 20s"). There is no mail-to-the-enchanter route any more, so the
--- "why the better home" sentence (DEReason) is gone with it.

--- QM-020e: the player's own classification for this item id, or nil. Read
--- through ONE function so Judge:Verdict and the floor/cap pass can never
--- disagree about what counts as "the player set this".
local function PlayerOverride(entry)
    local overrides = ns.db and ns.db.overrides
    if type(overrides) ~= "table" or type(entry) ~= "table" then return nil end
    local ov = overrides[entry.itemID]
    if type(ov) == "table" and ov.verdict then return ov end
    return nil
end

--- QM-100: the record saying the toon PLAYING was mailed this item id (by whom,
--- when), or nil. Logic/Mail.lua owns the ledger (it also prunes an expired row
--- it meets); this is only the read, and it answers nil when the module is not
--- there. The ledger is per item ID, not per stack -- see Mail.lua.
local function SentHere(id)
    local mail = ns.Mail
    if type(mail) ~= "table" or type(mail.Sent) ~= "function" then return nil end
    local ok, rec = pcall(mail.Sent, mail, id)
    if ok and type(rec) == "table" then return rec end
    return nil
end

--- QM-100: SentHere, but only when the sender IS the bank alt -- the one case
--- where the bank-alt sink would bounce the item straight back to where it came
--- from. nil when there is no bank alt or somebody else sent it.
local function SentByBank(id, bank)
    if type(bank) ~= "string" or bank == "" then return nil end
    local sent = SentHere(id)
    if sent and ns.SameToon(sent.from, bank) then return sent end
    return nil
end

--- QM-102: the word for a BOUND row -- the client's own word, so the row and
--- the item's tooltip cannot disagree. The client builds its bind line from
--- the item's static bindType and we cannot change that line: bindType 1
--- ("binds when picked up") is what it prints as BoP, so that is our word for
--- exactly those items. Anything else bound -- an equipped BoE (bindType 2/3),
--- the container flag alone, or a nil bindType the client never answered -- is
--- "Soulbound": the tooltip shows no BoP line there, and claiming one would be
--- a lie. Called for a bound entry only; an unbound item has no word.
local function BindWord(entry)
    if type(entry) == "table" and tonumber(entry.bindType) == BIND_ON_PICKUP then
        return "BoP"
    end
    return "Soulbound"
end
Judge.BindWord = BindWord

--- QM-183: the EQUIP row's sentence. "Equip beats every other verdict except
--- BoP" is honoured by the WORD, never by the route: a bound set item prints the
--- client's own binding first ("BoP - In equipment set PVP") because that is the
--- fact the item's tooltip shows, while the verdict stays `equip` -- letting the
--- bound ladder decide is exactly how a BoP set piece reaches "Vendor 3s 20c".
local function EquipReason(entry, setName)
    local reason = "In equipment set " .. tostring(setName)
    if type(entry) == "table" and entry.bound then
        reason = BindWord(entry) .. " - " .. reason
    end
    return reason
end
Judge.EquipReason = EquipReason

--------------------------------------------------------------------------------
-- QM-189: the BANK category's one feature switch -- ns.db.flags.bank, absent =
-- OFF (the Orders/recorder shape). ONE reader for every consumer: this module's
-- verdict and override gates, UI/Main.lua's chip cycle and QM-190's panel all
-- ask here, and none of them reads db.flags.bank itself. Read from the saved
-- table on every call so a switch flipped in Settings cannot go stale.
local function BankOn()
    local db = ns.db
    local flags = type(db) == "table" and db.flags
    return type(flags) == "table" and flags.bank == true
end
Judge.BankOn = BankOn

--- QM-189: the one sentence a bank call on a bound item carries -- the write
--- gate (SetOverride) and the read guard (VerdictOf) both print THIS, so the
--- chat refusal and the row can never spell the same gate two ways.
local function BankBoundWhy(entry)
    return BindWord(entry) .. " - a bank row stages stock for another toon"
end

--- Flip the bank switch (QM-190's Settings button is the only caller). Kept
--- beside the reader so there is one key and one shape, never a second copy.
--- Returns the new state; false when there is no saved table yet.
function Judge.SetBankFlag(on)
    local db = ns.db
    if type(db) ~= "table" then return false end
    if type(db.flags) ~= "table" then db.flags = {} end
    db.flags.bank = on and true or nil
    return BankOn()
end

--- The single verdict for one slot. QM-054 renamed this to VerdictOf: the
--- public Judge:Verdict below wraps it with the "can't use" note.
local function VerdictOf(self, entry)
    -- QM-183: EQUIP is a FLOOR and it is asked FIRST -- above the player's own
    -- override, the quest rule, the bound ladder and every price. A set item is
    -- gear kept for another role; nothing may route it, and an override saved
    -- before the item joined a set must not resurrect a handled row. The
    -- category never carries a destination, so nothing can carry it away.
    local setName = EquipSetName(entry.itemID)
    if setName then
        return "equip", EquipReason(entry, setName)
    end
    -- The player's own call beats everything: right-click a row and set it.
    local ov = PlayerOverride(entry)
    -- QM-189: a `bank` call is the feature's own verdict and dies with the
    -- feature. With the switch off the saved call reads as no call at all -- a
    -- row (or a panel) can never carry a category the player turned off.
    if ov and ov.verdict == "bank" and not BankOn() then ov = nil end
    if ov then
        -- QM-103: the mailbox is the boundary. A bound item can never leave this
        -- toon, so a saved mail/auction override -- or a DE one with a mail
        -- target -- is inert: the row keeps the item and says why. The override
        -- stays in the save; Judge:SetOverride refuses new ones.
        if entry.bound and (ov.verdict == "mail" or ov.verdict == "auction"
            or (ov.verdict == "disenchant" and ov.to ~= nil
                and not ns.SameToon(ov.to, MyName()))) then
            return "keep", BindWord(entry) .. " - the mailbox refuses it"
        end
        -- QM-189: a bank call saved before this gate existed is inert on a bound
        -- item too -- the same rule SetOverride refuses at write time.
        if entry.bound and ov.verdict == "bank" then
            return "keep", BankBoundWhy(entry)
        end
        if ov.verdict == "mail" then
            local to = ov.to
            if not to then
                return "look", "You set this (no target)"
            end
            if ns.SameToon(to, MyName()) then
                return "keep", "You set this (your own toon)"
            end
            return "mail", "You set this", to
        end
        -- QM-029: an override TO the AH category follows the category's own
        -- rule -- it is mailed to the bank alt on any other toon.
        if ov.verdict == "auction" then return AuctionVerdict("You set this") end
        -- QM-092: the player's own DE call. `to` is the enchanter (SetOverride
        -- refuses the toon playing); nil means "disenchant here".
        if ov.verdict == "disenchant" then
            local to = ov.to
            if type(to) == "string" and ns.SameToon(to, MyName()) then to = nil end
            return "disenchant", "You set this", to
        end
        -- QM-189: BANK is a call with NO destination, always -- a stale record
        -- that names a `to` cannot turn the row into a mail. DeliveryTo refuses
        -- the verdict outright; this is the write side of the same rule.
        if ov.verdict == "bank" then return "bank", "You set this", nil end
        return ov.verdict, "You set this"
    end
    -- QM-100: never send back. The bank alt mailed this item here, so it stays:
    -- the bank-alt / auction catch-alls below would only mail it home again. The
    -- rule sits directly below the player's own call (which clears the record,
    -- Judge:SetOverride) and never carries a `to` -- it produces no mail in any
    -- arrangement of state. A soulbound copy is left to the ladder below: it can
    -- never be mailed, and what the ladder says about it (upgrade / vendor) is
    -- still true.
    if not entry.bound then
        local sent = SentHere(entry.itemID)
        if sent then return "keep", ("Sent here by %s"):format(tostring(sent.from)) end
    end
    -- 0. Quest item.
    if InQuest(entry) then return "keep", "Quest item" end
    -- 1-2. Bound: it can never leave this toon, so it either upgrades
    -- what is worn or it is vendor trash (QM-016). QM-023: a disenchant number
    -- is only a HINT on the row now -- a bound item is never mailed anywhere,
    -- and there is no enchanter destination left to consider. QM-102: the word
    -- on the row is the client's word for that item (Judge.BindWord).
    if entry.bound then
        local equippable = (entry.classID == ARMOR or entry.classID == WEAPON)
            and EQUIPLOC_SLOTS[entry.equipLoc or ""] ~= nil
        if equippable then
            local upgrade, detail = self:Upgrade(entry)
            if upgrade == true then return "keep", UpgradeReason(detail) end
            -- nil: the worn item's own data is not cached yet. Never destroy
            -- on a comparison that could not be made.
            if upgrade == nil then return "keep", BindWord(entry) end
            local vendor = VendorValue(entry)
            local disenchant, deSource = DEEstimate(entry)
            RecordDE(entry, disenchant, deSource, nil, vendor)
            local beats = disenchant ~= nil and disenchant > vendor
            local hint
            if beats then
                hint = ("DE ~%s"):format(Money(disenchant))
            end
            -- QM-092: a soulbound item stays on this toon -- the mailbox refuses
            -- it -- so the route exists only when the toon holding it IS the
            -- enchanter. For anyone else this is today's vendor/keep + hint.
            if beats and select(2, EnchanterRoute()) == "me" then
                return "disenchant",
                    "Disenchant here: " .. DEWhy(disenchant, deSource, "vendor", vendor), nil
            end
            if vendor > 0 then
                return "vendor", ("Vendor %s"):format(Money(vendor)), nil, hint
            end
            return "keep", "Vendors won't buy it", nil, hint
        end
        -- Not equippable: there is nothing to compare it against, so it stays
        -- exactly as it always did -- only the word follows the client now.
        return "keep", BindWord(entry)
    end
    -- 2. Upgrade to wear now.
    if entry.classID == ARMOR or entry.classID == WEAPON then
        -- QM-054: the comparison rides the reason ("iLvl 34 vs 27 worn"), so a
        -- keep row never reads as an opinion without evidence. CanWear is part
        -- of Upgrade, so this is one wearability question per row.
        local upgrade, detail = self:Upgrade(entry)
        if upgrade then return "keep", UpgradeReason(detail) end
    end
    -- 3. QM-023: no profession route. A trade good is SOLD (below) -- never
    -- mailed to the tailor/blacksmith/...
    -- QM-023's "a material with no price is left alone and never parked on the bank alt" is superseded for reagents by the player's "always send reagents to AH" (2026-12-01) -- the bank alt is who posts them.
    local tradeGood = entry.classID == Professions.TRADE_GOODS
    -- 4. Sell it: auction house first, vendor as the fallback. This sits above
    -- the bank-alt catch-all because 40g in the post beats 40g of clutter
    -- parked in a bank. Only unbound, non-quest items can be sold.
    local hint
    local ahNet, ahVendor, ahWhy        -- QM-053: the price the gate saw, and the gate that refused
    local ahQuote                       -- QM-172: the whole price record (odds, the gate's yardstick)
    if entry.classID ~= QUEST and not entry.bound and ns.Prices then
        -- QM-124: `source` rides to the row so the tooltip-free window can say
        -- where its AH number came from -- "Midas" now, "Auctionator" as the
        -- fallback (QM-172). Display only.
        -- QM-053: `why` names the gate ("no_quote" | "under_floor" | "thin_margin").
        -- QM-172: the 8th value is the whole price record -- Midas's odds ride it.
        local ok, worth, net, vendor, unit, source, priceAge, why, quote =
            pcall(ns.Prices.Compare, ns.Prices, entry)
        ahNet = ok and tonumber(net) or nil
        vendor = tonumber(ok and vendor) or 0
        ahVendor = vendor
        ahWhy = ok and type(why) == "string" and why or nil
        ahQuote = ok and type(quote) == "table" and quote or nil
        -- 3b. Disenchanting beats both the vendor and the auction house: the
        -- number rides the row as a hint (QM-016). QM-092: with an enchanter
        -- set, the SAME comparison becomes the route -- the row is mailed to
        -- that toon, or (when it IS the toon playing) disenchanted here -- and
        -- the reason names both numbers and the source that answered.
        local disenchant, deSource = DEEstimate(entry)
        RecordDE(entry, disenchant, deSource, ahNet, vendor)
        local rival, rivalWord = 0, nil
        if ahNet and ahNet >= vendor then
            rival, rivalWord = ahNet, "AH"
        elseif vendor > 0 then
            rival, rivalWord = vendor, "vendor"
        end
        if disenchant and disenchant > rival then
            hint = ("DE ~%s"):format(Money(disenchant))
            -- Only armour and weapons disenchant; a trade good never takes this
            -- route (QM-079 keeps reagents on the AH).
            local disenchantable = entry.classID == ARMOR or entry.classID == WEAPON
            local to, state = EnchanterRoute()
            if disenchantable and state ~= "none" then
                local why = DEWhy(disenchant, deSource, rivalWord, rival)
                if state == "me" then
                    return "disenchant", "Disenchant here: " .. why, nil
                end
                return "disenchant", why, to
            end
        end
        if ok and worth and net then
            -- "AH 14s 82c (78c ea, 3h)": the net for the whole stack after the cut,
            -- then the cheapest unit buyout and the price's age -- the numbers a
            -- manual price check on the same item has to be compared with.
            -- QM-124: an Auctionator price shows its own age once it is past a
            -- week, so a stale number cannot read as live.
            -- QM-029: on any toon but the bank alt this row is mailed there; on
            -- the bank alt, and with no bank alt set, it stays right here.
            -- QM-172: the tail may also carry Midas's sell odds ("sell 62%") --
            -- a SECONDARY signal beside the price, never a verdict change.
            local odds = ok and type(quote) == "table" and quote.odds or nil
            return AuctionVerdict((("AH %s%s"):format(ns.Prices.Money(net),
                ns.Prices.Detail(unit, priceAge, odds))), hint)
        end
        -- A trade good never takes the vendor branch: its value is on the AH,
        -- and the coppers a vendor pays for a stack are not what the player
        -- asked for ("I want to sell all my mats on the AH").
        if vendor > 0 and not tradeGood then
            -- QM-145: when a gate refused the AH quote, the parenthetical is the
            -- gate's OWN sentence (QM-053's rule: a row with a price on it names
            -- the gate that refused it). "Vendor 1c (AH 3s 7c)" read as "the
            -- vendor beat the AH" on a 307x gap, when the real blocker was the
            -- 10s floor. RefusalText answers nil for no_quote and for an
            -- unrecognised code, so the bare net stays the fallback and a row
            -- with no quote at all keeps exactly "Vendor <money>".
            local refused = ahWhy and Judge.RefusalText(ahWhy, ahNet, ahVendor, ahQuote)
            local tail = ""
            if refused then
                tail = (" (%s)"):format(refused)
            elseif ahNet then
                tail = (" (AH %s)"):format(ns.Prices.Money(ahNet))
            end
            return "vendor", ("Vendor %s%s"):format(ns.Prices.Money(vendor), tail), nil, hint
        end
    end
    -- 3b. QM-023: a material with no price to sell it on is LEFT ALONE -- the
    -- player sells it once the scan has a price, and it is never parked on the
    -- bank alt in the meantime.
    -- QM-023's "a material with no price is left alone and never parked on the bank alt" is superseded for reagents by the player's "always send reagents to AH" (2026-12-01) -- the bank alt is who posts them.
    -- QM-079: that is no longer true. The player's rule is "always send regents
    -- to the AH": a trade good ALWAYS routes to the auction house, and the
    -- price gates above may only WARN. They used to park a refused or unpriced
    -- reagent in `look` forever -- that pile is what the player was staring at.
    -- The reason keeps the gate's own sentence and its number, then names the
    -- override, so a skimming player never thinks the floor was dropped
    -- silently. A floor ("Everyone needs 20") is applied later by
    -- Judge:ApplyKeepCounts and still WINS over this route.
    if tradeGood then
        local refused = ahWhy and Judge.RefusalText(ahWhy, ahNet, ahVendor, ahQuote)
        if refused then
            return AuctionVerdict(refused .. "; reagent, posting anyway", hint)
        end
        -- QM-124: name WHICH blocker. "Auctionator is not loaded" and "it has no
        -- price for this item" are different problems with different fixes (the
        -- addon is off / has never scanned), and the QM-053 rule is that a
        -- refusal names its gate -- never one generic "no price" for both.
        if ns.Prices and ns.Prices.AuctionatorReady and not ns.Prices.AuctionatorReady() then
            return AuctionVerdict("reagent -> AH (Auctionator not loaded)", hint)
        end
        return AuctionVerdict("reagent -> AH (no Auctionator price yet)", hint)
    end

    -- 5. Bank alt fallback: vendor trash and gear the current toon can't use --
    -- send it to whoever holds the bank. QM-023: never a trade good.
    local bank = ns.Alts:Bank()
    if bank then
        local gearSinking = (entry.classID == ARMOR or entry.classID == WEAPON)
            and not entry.bound and not self:Upgrade(entry)
        if gearSinking or entry.noValue then
            if IsMe(bank) then
                return "keep", "For your bank alt"   -- already on the bank alt
            end
            return "mail", "bank alt", bank
        end
    end
    -- 6. Nothing here would pay for it.
    if entry.noValue then return "keep", "Vendors won't buy it" end
    -- 7. Leave it.
    return "look", "Leave it"
end

--- QM-054 D1, second half: gear the client refuses keeps its normal route (sell
--- / bank alt / look) -- it only must never read as an upgrade, and the reason
--- has to say WHY instead of leaving the player to guess. QM-077: the sentence
--- names the gate ("requires level 45", "the client says Hunter cannot use
--- bows", "a paladin cannot use daggers"), added in one place so no branch can
--- forget it; a refusal with no code keeps QM-054's generic note.
function Judge:Verdict(entry)
    local verdict, reason, to, hint = VerdictOf(self, entry)
    local gear = type(entry) == "table"
        and (entry.classID == ARMOR or entry.classID == WEAPON)
        and EQUIPLOC_SLOTS[entry.equipLoc or ""] ~= nil
    -- A quest item and the player's own classification keep their own sentence.
    if gear and type(reason) == "string"
        and not PlayerOverride(entry) and not InQuest(entry) then
        local ok, code, detail = WearCheck(entry)
        if ok == false then
            local why = code and Judge.RefusalText(code, detail) or nil
            reason = reason .. " (" .. (why or "can't use") .. ")"
        end
    end
    return verdict, reason, to, hint
end

ns.Judge = Judge

--------------------------------------------------------------------------------
-- Aggregation used by the window and the /fac mail command
--------------------------------------------------------------------------------

--- Every filled slot judged, in bag order: { verdict, reason, to, entry }.
function Judge:Verdicts()
    local rows = {}
    -- QM-029: a fresh pass re-reads the toon's name (the cache MyName keeps).
    myName = nil
    -- QM-098: and a fresh stock pass (bags, the bank alt and the floors may all
    -- have moved since the last one).
    stockPass = nil
    -- QM-054: a fresh pass is a fresh wearability count for /fac debug's
    -- `wear:` line, and a fresh per-item probe cache (QM-077: the probe holds
    -- every argument shape's answer, so it must not survive the pass).
    wear.usable, wear.equippable, wear.fallback = 0, 0, 0
    wear.contradiction = 0
    for id in pairs(wearSeen) do wearSeen[id] = nil end
    -- QM-055: and a fresh count of which authority decided each upgrade.
    upgrade.pawn, upgrade.ilvl, upgrade.none, upgrade.noLink = 0, 0, 0, 0
    -- QM-041: a fresh pass is a fresh per-source count for /fac debug.
    if ns.Prices and ns.Prices.ResetTally then ns.Prices.ResetTally() end
    -- QM-092: and a fresh record of the DE estimate behind each item.
    for id in pairs(deInfo) do deInfo[id] = nil end
    local ok, slots = pcall(function() return ns.Scan:All() end)
    if not ok or type(slots) ~= "table" then return rows end
    for _, entry in ipairs(slots) do
        local verdict, reason, to, hint = self:Verdict(entry)
        local row = { verdict = verdict, reason = reason, to = to, entry = entry,
            -- QM-016: a disenchant number that the route could not use (no
            -- enchanter set, or the item is bound to this toon) rides the row
            -- as a hint, never as a verdict.
            deHint = hint,
            -- QM-016: quest items are hidden from the window by default; the
            -- flag travels with the row so one toggle decides every view.
            questItem = (verdict == "keep" and reason == "Quest item") or nil }
        -- QM-124: which price source produced this row's AH number --
        -- "Midas" or "Auctionator" (QM-172: Midas answers first). Display only.
        -- QM-172: the sell odds ride the row as a SECONDARY signal; no rule
        -- reads them (a rules change is its own card).
        if verdict == "auction" and ns.Prices and ns.Prices.Provenance then
            local okSource, source = pcall(ns.Prices.Provenance, entry.itemID, entry.link)
            if okSource then row.priceSource = source end
        end
        if verdict == "auction" and ns.Prices and ns.Prices.Odds then
            local okOdds, odds = pcall(ns.Prices.Odds, entry.itemID, entry.link)
            if okOdds and tonumber(odds) then row.sellOdds = odds end
        end
        -- QM-029: an auction row the bank-alt rule routed carries its whole
        -- stack the way a mail row does, so Fill, MailTargets and the /fac debug
        -- column all read the same number off the row.
        -- QM-092: a `disenchant` row mailed to the enchanter is the same shape.
        if (verdict == "auction" or verdict == "disenchant") and to then
            row.sendCount = tonumber(entry.count) or 1
            row.keepCount = nil
        end
        rows[#rows + 1] = row
    end
    self:ApplyKeepCounts(rows)
    -- Destination awareness (QM-012) and the delivery budget (QM-193) share ONE
    -- held cache, so a pass asks Syndicator once per (toon, item) no matter how
    -- many stacks point at it. QM-193: the destination's own per-character floor
    -- caps how much may still ride a mail row -- a hint alone sent 2x20 to a toon
    -- holding 47 against a floor of 20.
    local heldCache = {}
    -- QM-196: a destination's own STOCK floor is DEMAND from the bank alt, so
    -- the bank alt's stacks of a short toon's floor become mail rows BEFORE the
    -- cap runs -- the cap then confirms the same gap (floor - held is exactly
    -- what this pass sends) instead of re-deriving a second number.
    self:BankDemand(rows, heldCache)
    self:CapDeliveries(rows, heldCache)
    -- Verdict and reason stay Judge's own; the hint pass only adds display text
    -- (and now skips the rows the cap already labelled).
    if ns.Synd and ns.Synd.Annotate then ns.Synd:Annotate(rows, heldCache) end
    -- Remember what was just judged: /fac debug reads this instead of
    -- rescanning (the dump must not touch the bags itself).
    Judge.last = { rows = rows, at = ns.Now(), layout = ns.Scan and ns.Scan.last }
    return rows
end

--- Judge + report the count to the window title.
function Judge:ScanAndReport()
    return #self:Verdicts()
end

--------------------------------------------------------------------------------
-- "Keep N on this character": a per-item cap. Units beyond the cap go to the
-- bank alt. Stacks that straddle the cap carry `sendCount` so Mail:Fill splits
-- off only what is over the cap and leaves `cap` behind.
--------------------------------------------------------------------------------

--- The cap set for this item id, or nil.
function Judge:KeepCount(itemID)
    local caps = ns.db.keepCounts
    if type(caps) ~= "table" then return nil end
    return tonumber(caps[tonumber(itemID) or -1])
end

--- Set (or clear, with 0/nil) the cap for one item id.
function Judge:SetKeepCount(itemID, count)
    itemID = tonumber(itemID)
    if not itemID then return false end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return self:ClearKeepCount(itemID) end
    if type(ns.db.keepCounts) ~= "table" then ns.db.keepCounts = {} end
    ns.db.keepCounts[itemID] = count
    return true
end

function Judge:ClearKeepCount(itemID)
    itemID = tonumber(itemID)
    if not itemID then return false end
    if type(ns.db.keepCounts) == "table" then ns.db.keepCounts[itemID] = nil end
    return true
end

--- How many caps are set (the window and the test report it).
function Judge:KeepCountTotal()
    local n = 0
    if type(ns.db.keepCounts) == "table" then
        for _ in pairs(ns.db.keepCounts) do n = n + 1 end
    end
    return n
end

--- QM-020a: "every character should hold at least X of this item". Stored
--- account-wide next to the cap, same shape: ns.db.minPerToon = { [itemID] = N }.
--- Units, never money.
--- The floor set for this item id, or nil.
function Judge:Minimum(itemID)
    local floors = ns.db.minPerToon
    if type(floors) ~= "table" then return nil end
    local n = tonumber(floors[tonumber(itemID) or -1])
    return n and math.floor(n) or nil
end

--- Set (or clear, with 0/nil) the floor for one item id. A non-numeric item
--- id or count is refused with a reason: nothing is written on a guess.
function Judge:SetMinimum(itemID, count)
    local id = tonumber(itemID)
    if not id then return false, "no item" end
    local n = tonumber(count)
    if not n then return false, "not a number" end
    n = math.floor(n)
    if n <= 0 then return self:ClearMinimum(id) end
    if type(ns.db.minPerToon) ~= "table" then ns.db.minPerToon = {} end
    ns.db.minPerToon[id] = n
    -- QM-098: the settings list asks for the stock pass between scans; a floor
    -- that just changed must not be answered from the previous floor's numbers.
    stockPass = nil
    return true
end

function Judge:ClearMinimum(itemID)
    local id = tonumber(itemID)
    if not id then return false, "no item" end
    if type(ns.db.minPerToon) == "table" then ns.db.minPerToon[id] = nil end
    stockPass = nil
    return true
end

--- How many floors are set (the window and the test report it).
function Judge:MinimumCount()
    local n = 0
    if type(ns.db.minPerToon) == "table" then
        for _ in pairs(ns.db.minPerToon) do n = n + 1 end
    end
    return n
end

--- Print the floor-beats-cap notice once per item per session, never per row.
local floorWarned = {}

--- QM-020b: the last fill plan printed this session. A rescan of the same plan
--- says nothing; the recipients are announced once per plan, never per row.
local lastFillLine

--- "Brigid Lightbane" -> "Brigid", the way the rows and the summary bar say it.
local function ShortName(name)
    local text = tostring(name)
    return text:match("^(%S+)") or text
end

--- QM-021: the short roster of one floored item, asked ONCE per pass
--- (`st.rosters[id]`): Syndicator's list, best shortfall first, as
--- { name, need } with the toon you are on AND the bank alt left out. The bank
--- alt is the source (and the fallback sink), never a competing recipient, or a
--- big bank shortfall would starve the characters that really are short.
--- nil when Syndicator cannot answer (absent or it threw): the floor was never
--- checked against the other characters, and the caller says so.
local function FloorRoster(st, id, floor)
    local route = st.rosters[id]
    if route then return route.short end
    route = {}
    st.rosters[id] = route
    -- Dot-declared on purpose: Synd.Short(itemID, minimum) takes no self.
    local asked = ns.Synd and ns.Synd.Short
    if type(asked) ~= "function" then return nil end
    local ok, list = pcall(asked, id, floor)
    if not ok or type(list) ~= "table" then return nil end
    local short = {}
    for _, entry in ipairs(list) do
        local name = type(entry) == "table" and entry.name or entry
        local need = type(entry) == "table" and tonumber(entry.short) or floor
        if type(name) == "string" and name ~= "" and need and need >= 1
            and not ns.SameToon(name, st.me)
            and not (st.bank and ns.SameToon(name, st.bank)) then
            local owed = math.floor(need)
            -- QM-097: `held` rides along so the fair split never re-derives it.
            short[#short + 1] = { name = name, need = owed, held = floor - owed }
        end
    end
    route.short = short
    return short
end

--- QM-129: how many of ONE holder's units can actually be ROUTED to a short
--- character: the surplus above that holder's own floor. `held` is bags + bank
--- + mail (Synd.Held), so an incoming mail pile counts like any other unit --
--- for the toon that will RECEIVE it, never as a unit the sender can move.
--- A toon under its own floor offers nothing; it does not owe. A holder with no
--- floor (or a floor of 0) routes everything it holds.
function Judge.RoutableShare(held, floor)
    local n = tonumber(held) or 0
    if n <= 0 then return 0 end
    local f = tonumber(floor)
    if not f or f <= 0 then return n end
    return math.max(0, n - f)
end

--- QM-129: is this character one of the short ones the roster already answered
--- for? A short toon's bags are below its floor by definition, so `RoutableShare`
--- would score it 0 anyway -- it is skipped so the pass never reads its record
--- twice. Names compare on the first word (`ns.SameToon`), like every other
--- roster in the addon.
local function InRoster(roster, name)
    for _, who in ipairs(roster) do
        if ns.SameToon(who.name, name) then return true end
    end
    return false
end

--- QM-098: is the ACCOUNT short of the stock its floors ask for? One pass over
--- the floors (ns.db.minPerToon, NOT the scan rows: an item floored with none in
--- the bags is exactly the one worth reporting), memoised until the next scan /
--- floor edit. Per floored item:
---   demand   = what the short characters need, summed off the SAME roster the
---              allocator uses (FloorRoster -- no second "who is short" rule)
---   onHand   = what the whole account holds (Synd.Stock: bank alt included)
---   routable = QM-129: the units that can actually REACH the short toons --
---              every holder's surplus above its own floor, plus mail. The short
---              toons' own bags never count (they are under that floor) and the
---              bank alt's stock under ITS floor is not spare either. It is the
---              sink: its units leave one mailed bag at a time.
---   missing  = max(0, demand - routable), low = routable < demand
--- An item Syndicator cannot answer for is `unknown`, never "fine" and never
--- "0 short". `missing` on the pass is UNITS (the sum over the low items), so
--- the window, the settings list and /fac debug say one number.
function Judge.StockPass()
    if stockPass then return stockPass end
    local pass = { items = {}, byID = {}, low = 0, missing = 0, unknown = 0, total = 0 }
    stockPass = pass
    local floors = type(ns.db) == "table" and type(ns.db.minPerToon) == "table"
        and ns.db.minPerToon or {}
    local ids = {}
    for key in pairs(floors) do
        local id = tonumber(key)
        if id and Judge:Minimum(id) and Judge:Minimum(id) > 0 then ids[#ids + 1] = id end
    end
    table.sort(ids)
    local bank = ns.Alts and type(ns.Alts.Bank) == "function" and ns.Alts:Bank() or nil
    if type(bank) ~= "string" or bank == "" then bank = nil end
    local me = MyName()
    local st = { me = me, bank = bank, onBank = bank ~= nil and ns.SameToon(bank, me),
        rosters = {} }
    -- Dot-declared on purpose: Synd.Stock(itemID) takes no self.
    local ask = ns.Synd and ns.Synd.Stock
    -- QM-129: the per-holder reads. Synd.Names is the roster every other reader
    -- uses; Synd.Held is the only reader that answers ONE toon (bags + bank +
    -- mail), so the routable sum costs one call per (item, toon). Both are
    -- memoised with the pass, so the cost is paid once per scan or floor edit.
    -- Without them the honest answer is `unknown`, never "0 routable".
    local holds = ns.Synd and ns.Synd.Held
    if type(holds) ~= "function" then holds = nil end
    local holders
    if ns.Synd and type(ns.Synd.Names) == "function" then
        local okNames, list = pcall(ns.Synd.Names)
        if okNames and type(list) == "table" then holders = list end
    end
    for _, id in ipairs(ids) do
        local floor = Judge:Minimum(id)
        pass.total = pass.total + 1
        local ok, stock = false, nil
        if type(ask) == "function" then ok, stock = pcall(ask, id) end
        local roster = ok and type(stock) == "table" and FloorRoster(st, id, floor) or nil
        local item
        if roster ~= nil and holds ~= nil and holders ~= nil then
            local demand = 0
            for _, who in ipairs(roster) do demand = demand + who.need end
            -- QM-129: only the units ABOVE each holder's own floor can be sent.
            -- The short toons are skipped (their share is 0 by construction);
            -- the bank alt's surplus over its OWN floor does count, it is a
            -- source. A record Syndicator cannot see contributes 0 (`held` nil).
            local routable, broke = 0, false
            for _, name in ipairs(holders) do
                if not InRoster(roster, name) then
                    local okHeld, held = pcall(holds, name, id)
                    if okHeld then
                        routable = routable + Judge.RoutableShare(held, floor)
                    else
                        broke = true
                    end
                end
            end
            -- A holder that could not be READ is "don't know", not 0: counting
            -- it as spare would invent stock, counting it as none would invent a
            -- shortfall. The item goes to `unknown` like an unreadable roster.
            if not broke then
                item = { id = id, floor = floor,
                    -- onHand stays "the whole account holds" (the Dump's number);
                    -- `routable` is what can reach the short toons, and it is
                    -- what `missing` and `low` are measured against.
                    onHand = tonumber(stock.onHand) or 0, routable = routable,
                    demand = demand, missing = math.max(0, demand - routable),
                    low = routable < demand,
                    -- QM-130: the per-toon breakdown the Orders page words as
                    -- "(Brinwen 20, Nocturne 4)". It is the SAME roster demand
                    -- is summed from (`FloorRoster` -> {name, need, held}),
                    -- carried out instead of re-queried by the reader. Additive:
                    -- `missing`/`low` still come from `routable` alone.
                    roster = roster }
            end
        end
        if item == nil then
            pass.unknown = pass.unknown + 1
        else
            pass.items[#pass.items + 1] = item
            pass.byID[id] = item
            if item.low then
                pass.low = pass.low + 1
                pass.missing = pass.missing + item.missing
            end
        end
    end
    if pass.unknown > 0 then pass.why = "syndicator off" end
    return pass
end

--- QM-098: one floored item's stock, or nil when it has no floor or Syndicator
--- cannot answer -- a caller can always tell "unknown" from "fine".
function Judge.Stock(itemID)
    return Judge.StockPass().byID[tonumber(itemID) or -1]
end

--- QM-097: how many units each short character gets when the surplus cannot
--- fill every shortfall (supply < demand). Water-fill: hand out ONE unit at a
--- time to the recipient whose FINAL holding (`held + granted`) is lowest, so
--- the holdings end as equal as the stock allows. A tie goes to the bigger
--- need, then to the name, so the same bag always yields the same grants. A
--- recipient is never offered more than its own need (the cap). Returns
--- `give[i]` for `shorts[i]`.
local function WaterFill(shorts, supply)
    local give = {}
    for i = 1, #shorts do give[i] = 0 end
    while supply > 0 do
        local best
        for i, s in ipairs(shorts) do
            if give[i] < s.need then
                if best == nil then
                    best = i
                else
                    local b = shorts[best]
                    local mine, theirs = s.held + give[i], b.held + give[best]
                    if mine < theirs
                        or (mine == theirs and (s.need > b.need
                            or (s.need == b.need and s.name < b.name))) then
                        best = i
                    end
                end
            end
        end
        if best == nil then break end      -- everybody is full
        give[best] = give[best] + 1
        supply = supply - 1
    end
    return give
end

--- QM-021: pour the surplus into the short characters, each capped at its own
--- shortfall. `pieces` is the surplus per bag stack, smallest first (so whole
--- stacks go out whole and the fewest stacks are split); every piece carries
--- `left`, the units nobody has claimed yet. `shorts` is { name, need, held },
--- best shortfall first. QM-097: when the stock covers every shortfall each
--- gets its full need in that order (as before); when it does NOT, WaterFill
--- decides how many units each gets (the fair split) and the same packing runs
--- on those quotas. Returns the grants, one per recipient that got something:
--- { to, units, parts = { {entry, count} } }, and the units the floor stays
--- short by (0 when the stock covered it).
local function Allocate(pieces, shorts)
    shorts = shorts or {}
    local supply, demand = 0, 0
    for _, pc in ipairs(pieces) do supply = supply + pc.left end
    for _, s in ipairs(shorts) do demand = demand + s.need end
    local quota = {}
    if supply >= demand then
        for i, s in ipairs(shorts) do quota[i] = s.need end
    else
        quota = WaterFill(shorts, supply)
    end
    local grants, p = {}, 1
    for i, s in ipairs(shorts) do
        if not pieces[p] then break end
        local need, parts, units = quota[i], {}, 0
        while need > 0 and pieces[p] do
            local pc = pieces[p]
            local take = math.min(need, pc.left)
            parts[#parts + 1] = { entry = pc.entry, count = take }
            pc.left = pc.left - take
            need = need - take
            units = units + take
            if pc.left <= 0 then p = p + 1 end
        end
        if units > 0 then grants[#grants + 1] = { to = s.name, units = units, parts = parts } end
    end
    return grants, math.max(0, demand - supply)
end

--- QM-020e: rows the floor/cap pass must leave alone. A soulbound item can
--- never be mailed, a quest item has to stay, and an explicit player
--- classification must not be overruled by an automatic rule. Counted per pass
--- (same table, zeroed each time) so /fac debug can say how many it kept its
--- hands off; the kinds are kept apart for the next reader, not for display.
local skipped = { total = 0, bound = 0, quest = 0, override = 0, equip = 0 }
Judge.skipped = skipped

--- The rule that puts this row off limits to a cap or a floor, or nil.
--- QM-021: an item that HAS a floor lets the floor beat the player's MAIL
--- override (the override alone sent every unit to one toon, whatever it
--- needed); the player's keep/vendor/auction/look calls still stand.
local function SkipReason(row, floored)
    local entry = type(row) == "table" and row.entry
    if type(entry) ~= "table" then return nil end
    -- QM-183: a set item's units never become surplus, spare stock or a floor's
    -- supply. Asked before the bound rule so the dump and the row hint name the
    -- reason the player can act on ("it is in an equipment set").
    if EquipSetName(entry.itemID) then return "equip" end
    if entry.bound == true then return "bound" end
    if row.questItem or entry.quest or entry.classID == QUEST then return "quest" end
    local ov = PlayerOverride(entry)
    if ov then
        if floored and ov.verdict == "mail" then return nil end
        return "override"
    end
    return nil
end

--- How many rows the last pass left alone (0 when no floor/cap is set).
function Judge.SkipCount() return skipped.total end

--- QM-101: the floors the last pass could not act on, id -> { why, word }. When
--- EVERY bag row of a floored item is off limits to the pass (soulbound, a quest
--- item, the player's own keep/vendor call) the floor can never be filled and
--- nobody can be reported short for it: Fill would carry nothing. Reset by every
--- ApplyKeepCounts pass. Absent = the floor can act.
local floorBlocked = {}

--- QM-101: everything the app knows about one floor, from ONE place:
---   floor   the "everyone needs N" number; nil when the item has no floor
---   short   Syndicator's roster of toons below it (nil when it cannot answer)
---   blocked "override" | "bound" | "quest" when every bag row was skipped
---   blockedWord  QM-106: the ITEM's bind word (Judge.BindWord), recorded by the
---           pass for a "bound" blocker and nil for the two that have no
---           per-item word. This is the only place BoP/Soulbound is chosen for a
---           hint -- a UI must print the answer, never compose its own.
--- The row hint (UI/Main), the Settings shortfall column and /fac debug's
--- `minimums` line all read THIS -- nothing re-derives it, so the three
--- surfaces cannot disagree. A blocked floor is never a shortfall.
function Judge.FloorStatus(itemID)
    local id = tonumber(itemID)
    if not id then return nil end
    local n = Judge:Minimum(id)
    if not n or n <= 0 then return nil end
    local short
    -- Dot-declared on purpose: Synd.Short(itemID, minimum) takes no self.
    local asked = ns.Synd and ns.Synd.Short
    if type(asked) == "function" then
        local ok, list = pcall(asked, id, n)
        if ok and type(list) == "table" then short = list end
    end
    local block = floorBlocked[id]
    return { floor = n, short = short,
        blocked = block and block.why or nil,
        blockedWord = block and block.word or nil }
end


--- "Everyone needs 20 (30 short of what's needed, send 14, overrides keep 5)".
local function FloorReason(floor, cap, detail, shortBy)
    local parts = {}
    -- QM-097: the stock could not fill the floor; a half-filled floor must not
    -- read like a satisfied one. First, so the row's 36-char reason column
    -- still shows it.
    if shortBy then parts[#parts + 1] = shortBy end
    if detail then parts[#parts + 1] = detail end
    if cap then parts[#parts + 1] = ("overrides keep %d"):format(cap) end
    local reason = ("Everyone needs %d"):format(floor)
    if #parts > 0 then reason = reason .. " (" .. table.concat(parts, ", ") .. ")" end
    return reason
end

--- Once per item per session: the player's mail override just yielded.
local overrideWarned = {}

--- QM-021: what one floored ITEM becomes on this toon. `g.rows` are its bag
--- stacks in bag order. The first `floor` units stay here; the rest is surplus
--- and is poured into the short characters, each capped at its shortfall: in
--- order when the stock covers every shortfall, split FAIRLY (QM-097, see
--- Allocate) when it does not, and the mail rows then say how far short the
--- floor stays. QM-022: the floor means the same thing ON THE BANK ALT -- keep N
--- there too, send the surplus (the GOLD rule's bank-alt exemption is another
--- rule and stays). What nobody claims goes to the player's own mail target when
--- the item carries one, else to the bank alt, else (on the bank alt, or with
--- neither) it stays. Returns the rows that replace the item's stack rows
--- (stack order), plus how many of them are mail; nil leaves the rows alone.
local function FloorRows(g, id, st)
    local floor, stacks = g.floor, g.rows
    local onBank = st.onBank
    -- QM-020a: a floor set on the same item as a cap WINS; the cap is only
    -- named in the reason (QM-022: on the bank alt too, where the floor now runs).
    local capShown = g.cap
    -- 1. which units stay, in bag order; the rest of each stack is surplus
    local budget = floor
    local stays, pieces = {}, {}
    for i, row in ipairs(stacks) do
        local count = math.max(1, math.floor(tonumber(row.entry.count) or 1))
        local keep = math.min(budget, count)
        budget = budget - keep
        stays[i] = keep
        if count > keep then
            pieces[#pieces + 1] = { i = i, entry = row.entry, row = row,
                qty = count - keep, left = count - keep }
        end
    end
    local shorts = #pieces > 0 and FloorRoster(st, id, floor) or nil
    if #pieces > 0 and shorts == nil and g.override then
        -- Nobody could check the floor: the player's own mail call stands.
        for _, row in ipairs(stacks) do
            row.floor = nil
            row.floorHint = "your mail override stands (floor not checked: syndicator off)"
        end
        return nil
    end
    table.sort(pieces, function(a, b)
        if a.qty ~= b.qty then return a.qty < b.qty end
        return a.i < b.i
    end)
    -- 2. the short characters, in order, each up to its shortfall
    local grants, shortBy = Allocate(pieces, shorts)
    -- 3. what nobody claimed: the player's own mail target when the item carries
    -- a `mail` override (QM-022: the floor owns the local amount, the override
    -- owns the fallback destination), else the bank alt -- unless it IS the bank
    -- alt, where the surplus simply stays.
    local left = 0
    for _, pc in ipairs(pieces) do left = left + pc.left end
    local ovTo = g.override and type(g.override.to) == "string" and g.override.to or nil
    -- QM-100: never send back. When the bank alt is the one who mailed this item
    -- here it is not a sink for it: the surplus nobody claims stays on this toon.
    local sentBy = (not onBank) and SentByBank(id, st.bank) or nil
    local sink = ovTo or (not onBank and not sentBy and st.bank) or nil
    if left > 0 and sink and not ns.SameToon(sink, st.me) then
        local rest = {}
        for _, pc in ipairs(pieces) do
            if pc.left > 0 then rest[#rest + 1] = pc end
        end
        table.sort(rest, function(a, b) return a.i < b.i end)
        local parts = {}
        for _, pc in ipairs(rest) do
            parts[#parts + 1] = { entry = pc.entry, count = pc.left }
            pc.left = 0
        end
        local hint
        if ovTo then
            -- QM-022: the player's own target is the fallback now.
            hint = shorts == nil
                and "nobody checked: the surplus goes to your mail target"
                or (("everyone has %d - surplus to your mail target"):format(floor))
        else
            hint = shorts == nil
                and (("everyone needs %d (nobody checked: syndicator off)"):format(floor))
                or (("everyone has %d - surplus to the bank"):format(floor))
        end
        grants[#grants + 1] = { to = sink, units = left, parts = parts, hint = hint }
        left = 0
    end
    -- 4. units that stay (the first `floor`, and anything nobody could take)
    local made, seq = {}, 0
    local stuck = {}
    for _, pc in ipairs(pieces) do if pc.left > 0 then stuck[pc.i] = pc.left end end
    for i, row in ipairs(stacks) do
        local count = math.max(1, math.floor(tonumber(row.entry.count) or 1))
        local kept = stays[i] + (stuck[i] or 0)
        if kept > 0 then
            local detail = kept < count and ("you keep %d"):format(kept) or nil
            local reason = FloorReason(floor, capShown, detail)
            -- QM-022: units nobody could take stay where they are; say why
            -- instead of pretending the floor was met and the rest left.
            if stuck[i] then
                if onBank then
                    reason = reason .. " (stays here)"
                elseif sentBy and not ovTo then
                    -- QM-100: the bank alt exists, it just sent this here
                    reason = reason .. (" (sent here by %s)"):format(ShortName(sentBy.from))
                else
                    reason = reason .. " (no bank alt set)"
                end
            end
            row.verdict, row.reason, row.to = "keep", reason, nil
            row.sendCount, row.floorHint, row.parts, row.fillRank = nil, nil, nil, nil
            row.keepCount = kept < count and kept or nil
            row.units = kept < count and kept or nil
            seq = seq + 1
            made[#made + 1] = { row = row, at = i, seq = seq }
        end
    end
    -- 5. one mail row per recipient, in allocation order
    for k, grant in ipairs(grants) do
        local first = grant.parts[1]
        local at = #stacks + 1
        for _, part in ipairs(grant.parts) do
            for i, row in ipairs(stacks) do
                if row.entry == part.entry and i < at then at = i end
            end
        end
        local source
        for _, row in ipairs(stacks) do if row.entry == first.entry then source = row end end
        seq = seq + 1
        made[#made + 1] = { at = at, seq = seq, row = {
            verdict = "mail", to = grant.to, entry = first.entry,
            reason = FloorReason(floor, capShown, ("send %d"):format(grant.units),
                shortBy > 0 and ("%d short of what's needed"):format(shortBy) or nil),
            deHint = source and source.deHint or nil,
            floor = floor, floorHint = grant.hint,
            sendCount = grant.units, units = grant.units, parts = grant.parts,
            fillRank = k } }
    end
    table.sort(made, function(a, b)
        if a.at ~= b.at then return a.at < b.at end
        return a.seq < b.seq
    end)
    local out = {}
    for _, m in ipairs(made) do out[#out + 1] = m.row end
    if g.override and #grants > 0 and not overrideWarned[id] then
        overrideWarned[id] = true
        ns.Print(("Everyone needs %d %s - your mail override yields to the floor"):format(
            floor, tostring(stacks[1].entry.name or id)))
    end
    return out, #grants
end

--------------------------------------------------------------------------------
-- QM-194: the toon's OWN per-character floor (ns.db.stock[toonKey][itemKey].hold,
-- the STOCK page's rule) is a cap too.
--
-- The field case: Brinwen holds 47 Nightfin Soup against her own floor of 20, so
-- her client must keep 20 and mail the other 27 back to the bank alt. The number
-- is the HOLDER's floor, the mirror of QM-193's delivery budget (which is the
-- DESTINATION's floor): one budget per direction, both read from
-- ns.Orders.Row(toon, id).hold.
--
-- The floor WINS over QM-100's "never send back" ledger for the units above the
-- floor only. A letter the bank just sent cannot bounce straight back -- those
-- units are inside the floor -- but a toon holding 47 against a floor of 20
-- returns 27. A row with no per-toon floor keeps today's "Keep %d here (sent
-- here by <bank>)" answer exactly.
--
-- The read is SOFT (the player's standing neighbour rule): Orders absent,
-- throwing, or answering a shape that is not a positive `hold` leaves no cap
-- (today's behaviour) and records the reason for /fac debug. No new
-- SavedVariables key and no second ledger: the quantity comes from the LOCAL
-- scan's stacks, never from ns.db.sent (that book says who sent what, not what
-- is in the bags).
local ownPass = { rows = 0, units = 0, items = {}, why = nil }

--- The own-floor cap's last pass, read by /fac debug (read-only).
---   rows   how many bag rows it mailed
---   units  how many units those rows carry
---   items  one { id, name, cap, held, mail, to } per item it acted on
---   why    the sentence for a read that failed closed (nil when it answered)
function Judge.OwnFloorPass()
    return ownPass
end

--- Rewrite the verdicts of a finished scan so the cap -- or the floor -- wins.
--- Walking in bag order keeps the first units up to the limit; a stack that
--- straddles it gets `sendCount` set to the surplus so Mail:Fill splits off
--- only what is over, and `keepCount` to what stays here. A FLOOR works per
--- item, not per stack (QM-021): see FloorRows.

function Judge:ApplyKeepCounts(rows)
    local caps = type(ns.db.keepCounts) == "table" and ns.db.keepCounts or nil
    local floors = type(ns.db.minPerToon) == "table" and ns.db.minPerToon or nil
    skipped.total, skipped.bound, skipped.quest, skipped.override = 0, 0, 0, 0
    -- QM-101: this pass re-derives the blocked floors from ITS rows.
    floorBlocked = {}
    ownPass.rows, ownPass.units, ownPass.items, ownPass.why = 0, 0, {}, nil
    -- QM-194: is there ANY per-toon floor to honour? Read only to decide whether
    -- the pass has work -- the NUMBER still comes from ns.Orders.Row below.
    -- With no book the pass asks for no player name either, so a plain bag moves
    -- no ns.Call counter (qm016 pins that).
    local dbStock = type(ns.db.stock) == "table" and ns.db.stock or nil
    local anyStock = false
    if dbStock then
        for _, book in pairs(dbStock) do
            if not anyStock and type(book) == "table" then
                for _, saved in pairs(book) do
                    if type(saved) == "table" and saved.hold ~= nil then anyStock = true break end
                end
            end
        end
    end
    -- One read per item id, before the pass decides whether it has any work.
    -- `own[id]` is a NUMBER or false -- "not read yet" is nil, so a second row
    -- of the same item never re-reads the book.
    local own, ownHeld, ownName, ownOrder = {}, {}, {}, {}
    local ownItems = {}
    local preMe
    if anyStock then
        local orders = type(ns.Orders) == "table" and ns.Orders or nil
        local rowFor = type(orders) == "table" and orders.Row or nil
        if type(rowFor) ~= "function" then
            ownPass.why = "orders module missing"
        else
            preMe = MyName()
            for _, row in ipairs(rows) do
                local e = type(row) == "table" and row.entry or nil
                local id = type(e) == "table" and tonumber(e.itemID) or nil
                if id then
                    if own[id] == nil then
                        own[id] = false
                        local okRow, saved = pcall(rowFor, preMe, id)
                        if not okRow then
                            ownPass.why = ownPass.why or ("orders threw: " .. tostring(saved))
                        elseif type(saved) == "table" then
                            local n = tonumber(saved.hold)
                            if n and n > 0 then
                                own[id] = math.floor(n)
                            elseif saved.hold ~= nil then
                                ownPass.why = ownPass.why
                                    or ("hold is not a number: " .. tostring(saved.hold))
                            end
                        end
                    end
                    ownHeld[id] = (ownHeld[id] or 0) + (tonumber(e.count) or 1)
                    if ownName[id] == nil then ownName[id] = e.name end
                end
            end
        end
    end
    local anyOwn = false
    for _, n in pairs(own) do if n then anyOwn = true end end
    if not caps and not floors and not anyOwn then return end
    local bank = ns.Alts and ns.Alts:Bank()
    if type(bank) ~= "string" or bank == "" then bank = nil end
    -- QM-020b: a floored surplus can go to a character who is SHORT, so the
    -- floor pass runs without a bank alt; the keep cap and the own-floor cap
    -- have no other destination, so without a bank alt they have nothing to
    -- apply.
    if not bank then
        if not floors then return end
        caps, own, anyOwn = nil, {}, false
    end
    local me = preMe or MyName()
    local onBankAlt = bank ~= nil and ns.SameToon(bank, me)

    local seen, groups, order = {}, {}, {}
    -- QM-101: per floored item, how many of its bag rows this pass saw and how
    -- many of them were off limits, plus the FIRST reason that fired. A floor
    -- blocked only when EVERY row is skipped (a free row still carries it).
    -- QM-106: the record also carries the bind WORD for a "bound" blocker,
    -- chosen here, once, from the same entry the reason came from -- so the row
    -- and the hint cannot spell the same item differently.
    local floorRows, floorSkipped, floorWhy = {}, {}, {}
    for _, row in ipairs(rows) do
        local id = row.entry and row.entry.itemID
        -- QM-020b/c read `row.floor` to know which rows came from a floor rule;
        -- clear it first so a second pass over the same rows cannot be stale.
        row.floor, row.floorHint = nil, nil
        local floor = id and floors and tonumber(floors[id]) or nil
        floor = floor and math.floor(floor) or nil
        if floor and floor <= 0 then floor = nil end
        local floored = floor ~= nil
        if id and floored then floorRows[id] = (floorRows[id] or 0) + 1 end
        -- QM-020e: a soulbound row (the mailbox refuses it), a quest row (it
        -- has to stay) and a row the PLAYER classified are off limits to both
        -- passes: their verdict, reason and destination stay exactly as
        -- Judge:Verdict wrote them. Nor do they count in `seen` -- a unit that
        -- cannot be mailed must not eat the quota the floor leaves here.
        -- QM-021: ...except that a floor beats the player's MAIL override.
        local blocked = SkipReason(row, floored)
        if blocked then
            skipped[blocked] = (skipped[blocked] or 0) + 1
            skipped.total = skipped.total + 1
            if id and floored then
                floorSkipped[id] = (floorSkipped[id] or 0) + 1
                if floorWhy[id] == nil then
                    -- QM-106: one record, written once -- the reason AND, when
                    -- the blocker is the item's binding, the word BindWord gave
                    -- it. A later row's word never overwrites the first
                    -- blocker's, so a `your keep holds it` hint cannot end up
                    -- carrying a bind word.
                    floorWhy[id] = { why = blocked,
                        word = (blocked == "bound") and BindWord(row.entry) or nil }
                end
            end
            row.floor, row.sendCount, row.keepCount = nil, nil, nil
            floor = nil
        end
        local cap = not blocked and id and caps and tonumber(caps[id]) or nil
        cap = cap and math.floor(cap) or nil
        if cap and cap <= 0 then cap = nil end
        -- QM-194: the toon's own floor is the SECOND cap source. Read for a
        -- non-bank toon only (the bank alt is the sink and keeps the lot). When
        -- both bounds exist the tighter one wins: the floor says "exactly N",
        -- the keep cap says "at most M", and neither may be exceeded.
        local ownFloor = (not blocked and not onBankAlt and id) and own[id] or nil
        local capOwn = false
        if ownFloor then
            cap = cap and math.min(cap, ownFloor) or ownFloor
            capOwn = true
        end
        if floor then
            -- QM-020b/c read this to know the row came from a floor rule.
            row.floor = floor
            -- QM-020a: "everyone needs at least X of these". A floor set on the
            -- same item as a cap WINS; say so once per item, never per row.
            if cap and not floorWarned[id] then
                floorWarned[id] = true
                ns.Print(("Everyone needs %d %s - the keep cap %d is ignored"):format(
                    floor, tostring(row.entry.name or id), cap))
            end
            local g = groups[id]
            if not g then
                g = { floor = floor, cap = cap, rows = {} }
                groups[id] = g
                order[#order + 1] = id
            end
            g.rows[#g.rows + 1] = row
            g.override = g.override or PlayerOverride(row.entry)
        elseif cap then
            -- QM-100: the bank alt mailed this item here -- it is not where the
            -- surplus goes back to. QM-194: ...unless the toon holds its OWN
            -- stock floor for the item: then the floor's units stay and only
            -- the surplus above it goes back, so the floor-capped row can never
            -- bounce itself below the floor.
            local sentBy = (not onBankAlt) and SentByBank(id, bank) or nil
            if onBankAlt then
                -- The bank alt is where the surplus lands: keep the lot.
                row.verdict, row.reason, row.to = "keep", ("Keep %d here (bank alt)"):format(cap), nil
                row.sendCount, row.keepCount = nil, nil
            elseif sentBy and not capOwn then
                -- Same shape: keep the lot, and say who sent it.
                row.verdict, row.reason, row.to = "keep",
                    ("Keep %d here (sent here by %s)"):format(cap, ShortName(sentBy.from)), nil
                row.sendCount, row.keepCount = nil, nil
            else
                local count = tonumber(row.entry.count) or 1
                local already = seen[id] or 0
                -- QM-194: a floor-capped row says where the surplus goes. The
                -- keep-cap sentences stay exactly as they were.
                local dest = capOwn and (" to " .. ShortName(bank)) or nil
                if already >= cap then
                    row.verdict, row.reason, row.to = "mail",
                        (capOwn and ("Keep %d, mail %d%s"):format(cap, count, dest)
                            or ("Keep %d, send the rest"):format(cap)), bank
                    row.sendCount, row.keepCount = count, nil
                elseif already + count > cap then
                    local keepHere = cap - already
                    local send = count - keepHere
                    row.verdict, row.reason, row.to = "mail",
                        (capOwn and ("Keep %d, mail %d%s"):format(cap, send, dest)
                            or ("Keep %d, mail %d"):format(cap, send)), bank
                    row.sendCount, row.keepCount = send, keepHere
                else
                    row.verdict, row.reason, row.to = "keep",
                        ("Keep %d here"):format(cap), nil
                    row.sendCount, row.keepCount = nil, nil
                end
                seen[id] = already + count
                -- QM-194: the dump's record -- the item's whole surplus in ONE
                -- line, built from the LOCAL stacks (ownHeld), never from the
                -- sent ledger.
                if capOwn and row.verdict == "mail" then
                    local rec = ownItems[id]
                    if not rec then
                        rec = { id = id, name = ownName[id], cap = cap,
                            held = ownHeld[id], mail = 0, to = bank }
                        ownItems[id] = rec
                        ownOrder[#ownOrder + 1] = id
                    end
                    rec.mail = rec.mail + (row.sendCount or 0)
                    ownPass.rows = ownPass.rows + 1
                    ownPass.units = ownPass.units + (row.sendCount or 0)
                end
            end
        end
    end
    -- QM-101: the floor of an item every one of whose rows was skipped can
    -- never act -- record it once (first blocker wins) so the reporting never
    -- promises a shortfall Fill will not carry. A free row means not blocked.
    for id, n in pairs(floorRows) do
        if n > 0 and floorSkipped[id] == n then floorBlocked[id] = floorWhy[id] end
    end
    -- QM-194: the dump's per-item records, in bag order.
    for _, id in ipairs(ownOrder) do ownPass.items[#ownPass.items + 1] = ownItems[id] end
    if #order > 0 then self:ApplyFloors(rows, groups, order, bank, me, onBankAlt) end
end

--- QM-021: swap every floored item's stack rows for the rows FloorRows made,
--- in place (`rows` is the table Judge.last keeps), then say once where the
--- fill goes. Returns how many mail rows the floors produced.
function Judge:ApplyFloors(rows, groups, order, bank, me, onBankAlt)
    local st = { me = me, bank = bank, onBank = onBankAlt, rosters = {} }
    local swap, drop, routed = {}, {}, 0
    for _, id in ipairs(order) do
        local g = groups[id]
        local made, n = FloorRows(g, id, st)
        if made then
            swap[g.rows[1]] = made
            for i = 2, #g.rows do drop[g.rows[i]] = true end
            routed = routed + (n or 0)
        end
    end
    local out = {}
    for _, row in ipairs(rows) do
        local rep = swap[row]
        if rep then
            for _, r in ipairs(rep) do out[#out + 1] = r end
        elseif not drop[row] then
            out[#out + 1] = row
        end
    end
    for i = #rows, 1, -1 do rows[i] = nil end
    for i, r in ipairs(out) do rows[i] = r end
    if routed > 0 then
        local line = self:FillLine(rows)
        if line and line ~= lastFillLine then
            lastFillLine = line
            ns.Print(line)
        end
    end
    return routed
end

--- QM-020b: the recipients of one fill, in pile order, as one sentence:
--- "Fill goes to Brigid, Zephyrine and the bank alt". The bank alt is spelled
--- that way, the toon you are on never appears. nil when nothing is queued.
function Judge:FillLine(rows)
    local bank = ns.Alts and ns.Alts:Bank()
    local names, seen = {}, {}
    for _, row in ipairs(rows) do
        -- QM-029: the bank-alt rule puts auction rows on the same Fill, so the
        -- line names the bank alt for those too.
        local to = Judge.DeliveryTo(row)
        if to then
            local label = ns.SameToon(to, bank) and "the bank alt" or ShortName(to)
            if not seen[label] then
                seen[label] = true
                names[#names + 1] = label
            end
        end
    end
    if #names == 0 then return nil end
    if #names == 1 then return ("Fill goes to %s"):format(names[1]) end
    return ("Fill goes to %s and %s"):format(
        table.concat(names, ", ", 1, #names - 1), names[#names])
end

--- The first toon with items to mail, and those items as
--- { { link, itemID, count, stackCount, split, bag, slot } }.
function Judge:FirstDelivery()
    return self:FirstDeliveryFrom(self:Verdicts())
end

--- Same, from verdict rows that are already in hand (no rescan). /fac debug
--- uses this on the last scan's rows.
function Judge:FirstDeliveryFrom(rows)
    local byToon, order = {}, {}
    --- One delivery entry: `sendCount` units off the bag stack `entry`.
    local function Add(to, entry, sendCount)
        if type(entry) ~= "table" then return end
        local stackCount = tonumber(entry and entry.count) or 1
        sendCount = tonumber(sendCount) or stackCount
        if sendCount > stackCount then sendCount = stackCount end
        if sendCount <= 0 then return end
        if not byToon[to] then
            byToon[to] = { items = {} }
            order[#order + 1] = to
        end
        local list = byToon[to].items
        -- One entry per bag stack: Mail:Fill attaches one stack per
        -- entry, so merging same-link stacks here would silently leave
        -- the extra stacks behind in the bags.
        list[#list + 1] = {
            link = entry.link,
            itemID = entry.itemID,
            count = sendCount,
            stackCount = stackCount,
            split = sendCount < stackCount,
            bag = entry.bag,
            slot = entry.slot,
            -- QM-103: the bind state rides the delivery, so Mail:Fill can refuse
            -- a soulbound stack BEFORE it clicks an attach slot.
            bound = entry.bound and true or nil,
            bindType = entry.bindType,
        }
    end
    for _, row in ipairs(rows) do
        -- QM-029: an auction row the bank-alt rule routed is delivered exactly
        -- like a mail row (weight `#row.parts` when a floor part, else 1 unit
        -- per Fill row).
        local to = Judge.DeliveryTo(row)
        if to then
            if type(row.parts) == "table" and #row.parts > 0 then
                -- QM-021: a floor row is ONE recipient's share of an item, which
                -- may be drawn from several bag stacks (and part of the last).
                for _, part in ipairs(row.parts) do
                    if type(part.entry) == "table" then Add(to, part.entry, part.count) end
                end
            else
                Add(to, row.entry, row.sendCount)
            end
        end
    end
    for _, to in ipairs(order) do
        if #byToon[to].items > 0 then return to, byToon[to].items end
    end
    return nil
end

--------------------------------------------------------------------------------
-- QM-193: the delivery budget -- how many units a mail row may still attach.
--
-- A per-character floor (ns.db.stock[toon][item].hold, the STOCK page's own
-- rule) says how many units a toon should HOLD. Once the destination already
-- holds that many, a Fill must not attach more: the field report was the bank
-- alt attaching 2x20 Nightfin Soup to Brinwen, who held 47 against a floor of
-- 20. QM-012 computed that number for display (row.stockHint, "already
-- stocked") and its contract said the delivery still happened. ApplyKeepCounts
-- never caps a player-override row, so nothing bounded the delivery itself.
--
-- The player's `mail` override still chooses WHO; the destination's own floor
-- chooses HOW MUCH ("one switch per DECISION"). A floor is item-level, so the
-- budget is ONE number per (toon, item) consumed in row order, never per stack:
-- two stacks, one floor.
--
-- The floor read is the destination's OWN per-character hold
-- (ns.Orders.Row(to,id).hold). Never ns.db.minPerToon and never O.Hold's "*"
-- fallback: those are the everyone-floor, and inventing one here would cap a
-- mail the player asked for on a rule nobody set for that toon.
--
-- Nil is not zero: Syndicator absent, off, throwing or still warming up leaves
-- `held` unknown, so nothing is capped (the override stands, as the player's
-- soft-dependency rule requires) and the row says so instead of reading as a
-- satisfied floor.

--- The gate sentence a capped row carries. ONE composer: the row's hint, Fill's
--- chat line and /fac debug all print what this returns, so one refusal can
--- never be spelled two ways.
---   held = nil  the floor is known, the destination's holdings are not
---   send = 0    nothing rides on this row; `spent` = an earlier row of THIS
---               fill used the budget up
local function CapWord(name, floor, held, send, spent)
    if held == nil then
        return ("%s: floor %d, held unknown"):format(name, floor)
    end
    if send <= 0 then
        if spent then
            return ("%s has %d, floor %d - covered by this fill"):format(name, held, floor)
        end
        return ("%s has %d, floor %d - nothing to send"):format(name, held, floor)
    end
    return ("%s has %d, floor %d - send %d"):format(name, held, floor, send)
end

--- The sentences the last CapDeliveries pass refused or trimmed with, in row
--- order. Read-only; Main.FillMail's chat line and /fac debug print them.
local deliveryCaps = {}
function Judge.DeliveryCaps()
    return deliveryCaps
end

--- Cap every mail row's delivery at max(0, floor - held) for its (toon, item),
--- consuming one budget in row order. Mutates only `sendCount`/`units`/`parts`
--- (the delivery) plus the row's display hint (`stockHint`, `capWhy`): verdict,
--- reason, `to` and the section order stay exactly as Judge wrote them, so a
--- capped row is still drawn and never silently vanishes. A stack straddling
--- the budget gets `sendCount < stackCount`, which Mail:Fill splits.
--- `heldCache` is shared with ns.Synd:Annotate, so one (toon, item) costs one
--- Syndicator call per pass. Returns how many rows the budget trimmed.
function Judge:CapDeliveries(rows, heldCache)
    deliveryCaps = {}
    if type(rows) ~= "table" then return 0 end
    local synd = type(ns.Synd) == "table" and ns.Synd or nil
    local held = synd and synd.Held or nil
    local orders = type(ns.Orders) == "table" and ns.Orders or nil
    local rowFor = orders and orders.Row or nil
    -- Both neighbours are SOFT: no floor store or no Syndicator means no budget,
    -- never a broken scan and never a fabricated shortfall.
    if type(held) ~= "function" or type(rowFor) ~= "function" then return 0 end
    local seen = type(heldCache) == "table" and heldCache or {}
    local budget, trimmed = {}, 0
    for _, row in ipairs(rows) do
        if type(row) == "table" and row.verdict == "mail" then
            local e = type(row.entry) == "table" and row.entry or nil
            local to = Judge.DeliveryTo(row)
            local id = e and tonumber(e.itemID)
            if to and id then
                local key = to .. ":" .. id
                local b = budget[key]
                if b == nil then
                    local floorDo = 0
                    local okRow, saved = pcall(rowFor, to, id)
                    if okRow and type(saved) == "table" then
                        floorDo = math.floor(tonumber(saved.hold) or 0)
                    end
                    if floorDo > 0 then
                        local h = seen[key]
                        if h == nil then
                            local okHeld, got = pcall(held, to, id)
                            h = (okHeld and math.floor(tonumber(got) or -1)) or -1
                            if h < 0 then h = false end
                            seen[key] = h
                        end
                        b = { floor = floorDo, held = (h ~= false) and h or nil }
                    end
                    budget[key] = b or false
                end
                if b then
                    local name = ShortName(to)
                    local pieces, want = {}, 0
                    if type(row.parts) == "table" and #row.parts > 0 then
                        for _, part in ipairs(row.parts) do
                            local n = type(part) == "table" and tonumber(part.count) or nil
                            if n and n > 0 and type(part.entry) == "table" then
                                pieces[#pieces + 1] = { entry = part.entry, count = n }
                                want = want + n
                            end
                        end
                    else
                        want = tonumber(row.sendCount) or tonumber(e.count) or 1
                        if want > 0 then pieces[1] = { entry = e, count = want } end
                    end
                    if b.held == nil then
                        row.capWhy = CapWord(name, b.floor, nil, want)
                        row.stockHint = row.capWhy
                    elseif want > 0 then
                        b.left = b.left or math.max(0, b.floor - b.held)
                        local kept, take = {}, 0
                        for _, piece in ipairs(pieces) do
                            local n = piece.count
                            if b.left < n then n = b.left end
                            if n > 0 then
                                kept[#kept + 1] = { entry = piece.entry, count = n }
                                take = take + n
                                b.left = b.left - n
                                b.used = true
                            end
                        end
                        if take < want then
                            row.capWhy = CapWord(name, b.floor, b.held, take,
                                take <= 0 and b.used)
                            row.stockHint = row.capWhy
                            deliveryCaps[#deliveryCaps + 1] = row.capWhy
                            trimmed = trimmed + 1
                            if type(row.parts) == "table" and #row.parts > 0 then
                                row.parts = #kept > 0 and kept or nil
                                row.units = take
                            end
                            row.sendCount = take
                        end
                    end
                end
            end
        end
    end
    return trimmed
end

--------------------------------------------------------------------------------
-- QM-196: a per-toon STOCK floor is DEMAND, not only a display rule.
--
-- The field report: Brinwen's STOCK row says floor 20 of 16971 (Clamlette
-- Surprise) and she holds none; the bank alt Amelia held two 20x stacks of it
-- and FILL MAIL sent nothing -- nothing in Judge turned
-- `ns.db.stock[toon][item].hold` into a row. QM-193 caps a delivery at the
-- DESTINATION's floor and QM-194 returns a HOLDER's surplus above its own
-- floor; this is the third side of the same number -- the bank alt sending the
-- shortfall UP to the floor.
--
-- On the bank alt, for every (toon, item) whose own book carries a positive
-- `hold` and whose `held` is below it, mail `hold - held` units to that toon
-- out of the bank alt's own bag stacks. ONE gap per (toon, item), never per
-- stack, and one held read per (toon, item) through the cache QM-193/QM-195
-- already share, so the cap and this demand cannot disagree.
--
-- Not the everyone-floor: `ns.db.minPerToon` (and O.Hold's "*" fallback) is
-- Judge's own floor and is already routed by ApplyKeepCounts/FloorRows, so an
-- item that carries one keeps that answer. Floors never create ORDERS either --
-- `ns.db.stock[*].order` is the explicit-request store and is not read here.
--
-- One click, one mail: this pass only rewrites verdicts. Mail:Fill still needs
-- the player's press and keeps every guard (mailbox, combat, cursor, bound,
-- conjured).
local bankPass = { rows = 0, units = 0, items = {}, why = nil }

--- The demand pass's last run, read by /fac debug (read-only).
---   rows   how many bag rows became mail rows
---   units  how many units those rows carry
---   items  one { id, name, toon, floor, held, send } per (toon, item) acted on
---   why    the sentence for a read that failed closed (nil when it answered)
function Judge.BankDemandPass()
    return bankPass
end

--- Turn the bank alt's bag stacks of a demanded item into `mail` rows for the
--- toon whose own floor is short. Mutates `rows` in place (the table Judge.last
--- keeps): a fully used stack disappears, a straddled one keeps its verdict and
--- carries `units` = what is left, and one mail row per (toon, item) carries the
--- gap in `parts`. `heldCache` is shared with CapDeliveries/Annotate, so one
--- (toon, item) costs one Syndicator call per pass. Returns how many rows it
--- made. Read-only from the neighbours' point of view: no write, no order.
function Judge:BankDemand(rows, heldCache)
    bankPass.rows, bankPass.units, bankPass.items, bankPass.why = 0, 0, {}, nil
    if type(rows) ~= "table" then return 0 end
    local orders = type(ns.Orders) == "table" and ns.Orders or nil
    local rowsFor = orders and orders.Rows or nil
    if type(rowsFor) ~= "function" then return 0 end
    -- No per-toon book at all -> no demand, and the pass asks for no player name
    -- either (a plain bag must move no ns.Call counter; qm016 pins that -- the
    -- same discipline QM-194's own-floor read keeps).
    local dbStock = type(ns.db.stock) == "table" and ns.db.stock or nil
    local anyBook = false
    if dbStock then
        for key, book in pairs(dbStock) do
            if not anyBook and key ~= "*" and type(book) == "table" then
                for _, savedRow in pairs(book) do
                    if type(savedRow) == "table" and tonumber(savedRow.hold)
                        and math.floor(tonumber(savedRow.hold)) > 0 then
                        anyBook = true
                        break
                    end
                end
            end
        end
    end
    if not anyBook then return 0 end
    local me = MyName()
    local bank = ns.Alts and ns.Alts:Bank()
    if type(bank) ~= "string" or bank == "" then bank = nil end
    -- The bank alt is the SENDER. On every other toon this pass has nothing to
    -- send: the same floor is that toon's own cap (QM-193) or its own surplus
    -- rule (QM-194), never a delivery from here.
    if not (bank and me ~= "" and ns.SameToon(bank, me)) then return 0 end

    local okRows, saved = pcall(rowsFor)
    if not okRows then
        bankPass.why = "orders threw"
        return 0
    end
    if type(saved) ~= "table" then return 0 end
    local floors = type(ns.db.minPerToon) == "table" and ns.db.minPerToon or nil

    -- 1. the demand: each per-toon book's OWN positive hold. The "*" account
    -- row is the everyone-floor (ApplyKeepCounts/FloorRows own it), this toon is
    -- the sender, and an item with a minPerToon floor keeps that answer: a
    -- demand never outranks a floor the player set for everybody.
    local demand, byItem, itemOrder = {}, {}, {}
    for _, rec in ipairs(saved) do
        local toonKey = type(rec) == "table" and rec.toonKey or nil
        local savedRow = type(rec) == "table" and rec.row or nil
        local id = type(rec) == "table" and tonumber(rec.itemID) or nil
        local hold = type(savedRow) == "table" and tonumber(savedRow.hold) or nil
        if toonKey and toonKey ~= "*" and id and hold and math.floor(hold) > 0 then
            local name = type(savedRow.toon) == "string" and savedRow.toon
                or (type(rec.toon) == "string" and rec.toon or nil)
            local everyone = floors and math.floor(tonumber(floors[id]) or 0) or 0
            if type(name) == "string" and name ~= "" and everyone <= 0
                and not ns.SameToon(name, me) then
                local key = toonKey .. ":" .. id
                local d = demand[key]
                if not d then
                    d = { toon = name, itemID = id, floor = math.floor(hold),
                        -- the cache key CapDeliveries and Annotate will use for
                        -- THIS row: the destination name as the row spells it.
                        key = name .. ":" .. id }
                    demand[key] = d
                    local list = byItem[id]
                    if not list then
                        list = {}
                        byItem[id] = list
                        itemOrder[#itemOrder + 1] = id
                    end
                    list[#list + 1] = d
                end
            end
        end
    end
    if #itemOrder == 0 then return 0 end

    -- 2. how much each destination already holds, from the ONE shared cache.
    -- false = Syndicator could not answer: labelled, and NEVER read as a zero
    -- (that would fabricate a shortfall and mail a floor nobody asked for).
    local synd = type(ns.Synd) == "table" and ns.Synd or nil
    local held = synd and synd.Held or nil
    local seen = type(heldCache) == "table" and heldCache or {}
    local unknown = {}
    for _, id in ipairs(itemOrder) do
        for _, d in ipairs(byItem[id]) do
            local h
            if type(held) == "function" then
                h = seen[d.key]
                if h == nil then
                    local okHeld, got = pcall(held, d.toon, id)
                    h = okHeld and math.floor(tonumber(got) or -1) or -1
                    if h < 0 then h = false end
                    seen[d.key] = h
                end
            else
                h = false
                seen[d.key] = false
            end
            if h == false then
                unknown[#unknown + 1] = CapWord(ShortName(d.toon), d.floor, nil, 0)
            else
                d.held = h
                d.gap = math.max(0, d.floor - h)
            end
        end
        -- O.Rows() walks a hash book, so allocation order must be decided here:
        -- biggest gap first, then name, or the same fill moves between scans.
        table.sort(byItem[id], function(a, b)
            local ga, gb = a.gap or 0, b.gap or 0
            if ga ~= gb then return ga > gb end
            return a.toon:lower() < b.toon:lower()
        end)
    end

    -- 3. what the bank alt can still send: every judged row nobody has claimed.
    -- A row already going somewhere (mail/auction/DE, or a floor's `parts`) is
    -- not stock, and SkipReason's four gates (bound, quest, equipment set,
    -- player override) keep the mailbox's own rules.
    local free, dropped, newRows = {}, {}, {}
    for _, row in ipairs(rows) do
        local e = type(row) == "table" and row.entry or nil
        local id = type(e) == "table" and tonumber(e.itemID) or nil
        if id and byItem[id] and not row.floor then
            local verdict = row.verdict
            local claimed = Judge.DeliveryTo(row) ~= nil
                or verdict == "mail" or verdict == "auction" or verdict == "disenchant"
                or (type(row.parts) == "table" and #row.parts > 0)
            if not claimed and SkipReason(row, false) == nil then
                local list = free[id]
                if not list then list = {}; free[id] = list end
                local n = math.max(1, math.floor(tonumber(e.count) or 1))
                list[#list + 1] = { row = row, was = n, left = n }
            end
        end
    end

    -- 4. one mail row per (toon, item), filled from its item's pool in bag order
    for _, id in ipairs(itemOrder) do
        local pool = free[id]
        if pool and #pool > 0 then
            for _, d in ipairs(byItem[id]) do
                local gap = d.gap or 0
                if gap > 0 then
                    local pieces, want = {}, 0
                    for _, pc in ipairs(pool) do
                        if want >= gap then break end
                        local take = math.min(pc.left, gap - want)
                        if take > 0 then
                            pieces[#pieces + 1] = { entry = pc.row.entry, count = take }
                            pc.left = pc.left - take
                            want = want + take
                        end
                    end
                    if want > 0 then
                        -- ONE composer for "has N, floor M - send K": a demand
                        -- row and a QM-193-capped row are the same sentence, so
                        -- the row, Fill's chat line and /fac debug cannot spell
                        -- the same refusal two ways.
                        newRows[#newRows + 1] = {
                            verdict = "mail", to = d.toon, entry = pieces[1].entry,
                            reason = CapWord(ShortName(d.toon), d.floor, d.held, want),
                            sendCount = want, units = want, parts = pieces,
                        }
                        bankPass.rows = bankPass.rows + 1
                        bankPass.units = bankPass.units + want
                        local e = pieces[1].entry
                        bankPass.items[#bankPass.items + 1] = {
                            id = id, name = type(e) == "table" and e.name or nil,
                            toon = d.toon, floor = d.floor, held = d.held, send = want }
                    end
                end
            end
            -- what the pool gave up stays under its own verdict, and a stack
            -- that gave everything is gone from the list (never drawn twice).
            for _, pc in ipairs(pool) do
                if pc.left < pc.was then
                    if pc.left <= 0 then
                        dropped[pc.row] = true
                    else
                        pc.row.units = pc.left
                    end
                end
            end
        end
    end
    if #unknown > 0 then bankPass.why = table.concat(unknown, "; ") end
    if #newRows == 0 then return 0 end
    local out = {}
    for _, row in ipairs(rows) do
        if not dropped[row] then out[#out + 1] = row end
    end
    for _, row in ipairs(newRows) do out[#out + 1] = row end
    for i = #rows, 1, -1 do rows[i] = nil end
    for i, row in ipairs(out) do rows[i] = row end
    return #newRows
end

--------------------------------------------------------------------------------
-- Player overrides: "this item is not going where you think"
--------------------------------------------------------------------------------

--- QM-103: the scanned entry for an item id, from the LAST pass (Judge.last),
--- when that pass saw it. The write-time bound check needs the container flag,
--- and only the scan has it; an item the bags do not hold (a chat link) answers
--- nil here and is left to the read-side guard in VerdictOf.
local function ScannedEntry(itemID)
    local rows = type(Judge.last) == "table" and Judge.last.rows or nil
    for _, row in ipairs(type(rows) == "table" and rows or {}) do
        local entry = type(row) == "table" and row.entry or nil
        if type(entry) == "table" and tonumber(entry.itemID) == itemID then return entry end
        local parts = type(row) == "table" and row.parts or nil
        if type(parts) == "table" then
            for _, part in ipairs(parts) do
                local pe = type(part) == "table" and part.entry or nil
                if type(pe) == "table" and tonumber(pe.itemID) == itemID then return pe end
            end
        end
    end
    return nil
end

--- Force one item id to a verdict. verdict = "keep" | "mail" | "look";
--- `to` is required for "mail" and is refused when it names the toon you are on.
function Judge:SetOverride(itemID, verdict, to)
    itemID = tonumber(itemID)
    if not itemID then return false, "no item" end
    -- QM-183: EQUIP is a floor, not a suggestion. A manual vendor/keep/mail call
    -- on a set item is refused with the gate that refuses it -- the player is
    -- told WHICH set holds the item, never a generic "no". Per-item escapes are
    -- their own card if he ever wants them.
    local setName = EquipSetName(itemID)
    if setName then return false, "it is in equipment set " .. setName end
    if verdict ~= "keep" and verdict ~= "mail" and verdict ~= "look"
        and verdict ~= "auction" and verdict ~= "vendor"
        and verdict ~= "disenchant" and verdict ~= "bank" then
        return false, "unknown verdict"
    end
    -- QM-189: a bank call is refused while the category is switched off -- the
    -- chip cannot reach it, so a written call would be a row nobody can undo.
    if verdict == "bank" and not BankOn() then
        return false, "the bank category is off"
    end
    if verdict == "mail" then
        if type(to) ~= "string" or to == "" then return false, "no toon to mail to" end
        if ns.SameToon(to, MyName()) then return false, "that's you" end
    elseif verdict == "disenchant" then
        -- QM-092: `to` is optional (nil = "disenchant here"); when given it is a
        -- mail target, so the self-mail refusal applies exactly as for mail.
        if to ~= nil then
            if type(to) ~= "string" or to == "" then return false, "no toon to mail to" end
            if ns.SameToon(to, MyName()) then return false, "that's you" end
        end
    else
        to = nil
    end
    -- QM-103: a soulbound item can never ride the mailbox, so an override that
    -- would send it is refused HERE, with the same sentence the row will show.
    -- A `disenchant` with `to` is a mail too (QM-092); `disenchant` here is not.
    local entry = ScannedEntry(itemID)
    if entry and entry.bound and (verdict == "mail" or verdict == "auction"
        or (verdict == "disenchant" and to ~= nil)) then
        return false, BindWord(entry) .. " - the mailbox refuses it"
    end
    -- QM-189: ...and a bound item never becomes a bank row either (spec §6):
    -- the category stages stock another toon will use, and a soulbound item can
    -- never get there. Same sentence the read guard prints.
    if entry and entry.bound and verdict == "bank" then
        return false, BankBoundWhy(entry)
    end
    if type(ns.db.overrides) ~= "table" then ns.db.overrides = {} end
    ns.db.overrides[itemID] = {
        verdict = verdict, to = to,
        at = (type(time) == "function") and time() or true,
    }
    -- QM-100: the player changed their mind about this item, so the override owns
    -- the row again: a "sent here by ..." record must not outrank or outlive it.
    -- Any verdict clears it.
    if type(ns.db.sent) == "table" then ns.db.sent[itemID] = nil end
    return true
end

--- Drop the override on one item id ("automatic" again).
function Judge:ClearOverride(itemID)
    itemID = tonumber(itemID)
    if not itemID then return false end
    if type(ns.db.overrides) == "table" then ns.db.overrides[itemID] = nil end
    return true
end

--- How many overrides are stored (the window and the test report it).
function Judge:OverrideCount()
    local n = 0
    if type(ns.db.overrides) == "table" then
        for _ in pairs(ns.db.overrides) do n = n + 1 end
    end
    return n
end
