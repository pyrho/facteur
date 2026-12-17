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
-- QM-210: CONJURED goods are refused at the DECISION, not only at the gate.
--
-- The player's rule (2026-12-07, QM-159): "do not attempt to mail conjured
-- items." A conjured stack belongs to the caster's session -- mailed it is
-- waste, and some conjured items do not survive the letter at all. QM-159 put
-- the refusal inside Mail:Fill, i.e. AFTER the addon had drawn "mail 12 to
-- Amelia" and opened the Send Mail page. This module owns the decision, so the
-- refusal lives here too: the verdict never routes it (keep, never mail /
-- auction / disenchant / vendor), the cap pass never counts it as surplus, no
-- delivery -- panel, FirstDelivery, Fill -- is ever built for it, and a manual
-- override cannot write one.
--
-- Detection is NOT re-implemented here. Logic/Mail.lua's Mail:IsConjured is the
-- one authority (name-only: 16001 exposes no conjured flag, and the provenance
-- note above it in Mail.lua is the reference), and it FAILS OPEN -- nil means
-- "cannot prove", and a row it cannot prove keeps today's routing exactly.
-- Declared up here because DeliveryTo (far below) reads it too, and a local
-- declared after a function body is a GLOBAL inside that body.
Judge.CONJURED_KEEP_WHY = "Conjured - belongs to this session, never mailed"

--- True only when `entry` is PROVEN conjured; nil otherwise (an unreadable
--- name included -- never refuse on a guess). Asked through Mail:IsConjured so
--- the verdict, the skip gate, the delivery gate and the write gate can never
--- disagree about what counts as conjured. A missing/broken Mail module fails
--- OPEN (the soft-dependency rule), which is also today's answer.
local function ConjuredEntry(entry)
    if type(entry) ~= "table" then return nil end
    local mail = ns.Mail
    if type(mail) ~= "table" or type(mail.IsConjured) ~= "function" then return nil end
    local ok, answer = pcall(mail.IsConjured, mail, entry)
    if ok and answer == true then return true end
    return nil
end
Judge.ConjuredEntry = ConjuredEntry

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
    -- QM-210: ...and a conjured stack never leaves the bags. The verdict
    -- already answers `keep`; this is the second lock for a row judged before
    -- the item was known (a stale panel, a pile built earlier) -- no delivery,
    -- no panel row, no FirstDelivery entry, so Mail:Fill is never handed one.
    if entry and ConjuredEntry(entry) then return nil end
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
---   under_vendor -> "AH nets 59s 88c - under vendor 63s 72c"  (QM-208)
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
--- QM-208: `under_vendor` is a HIGH-VALUE stack (net >= HIGH_VALUE_NET) whose AH
--- net is under the stack's worth to the vendor -- the only reason a stack that
--- large is still vendored. It names both numbers, and the yardstick is ALWAYS
--- the vendor's copper: that is what the gate compared, so a Midas quick value
--- above the vendor must never show up as "under quick-sell" here (the
--- quick-sell yardstick belongs to the ratio gate below the bar, QM-172).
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
    if why == "under_vendor" then
        vendor = tonumber(vendor)
        if not net or not vendor then return nil end
        return ("AH nets %s - under vendor %s"):format(Money(net), Money(vendor))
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

--- QM-240: the PRICE gate's own answer for one item id, per pass -- the why-code
--- and the numbers RefusalText printed, so `/fac why` can quote the sentence the
--- gate wrote instead of re-deriving a second one from a market that has moved
--- since. READ-ONLY afterwards (Logic/Why.lua only reads it); reset at the start
--- of every pass, exactly like deInfo above.
local priceInfo = {}
Judge.priceInfo = priceInfo
local function RecordPrice(entry, why, net, vendor, quote)
    local id = type(entry) == "table" and tonumber(entry.itemID) or nil
    if not id or type(why) ~= "string" then return end
    priceInfo[id] = { why = why, net = tonumber(net), vendor = tonumber(vendor),
        quote = type(quote) == "table" and quote or nil }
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
    -- QM-210: a conjured stack belongs to this session -- a FLOOR, like the
    -- equipment set above. Nothing routes it: no price, no bank-alt catch-all,
    -- and no override (SetOverride refuses to write one; a call saved by an
    -- older build is inert here, the same way QM-103 treats a saved mail call
    -- on a bound item). Asked above the override on purpose.
    if ConjuredEntry(entry) then
        return "keep", Judge.CONJURED_KEEP_WHY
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
        -- QM-053: `why` names the gate ("no_quote" | "under_floor" |
        -- "under_vendor" | "thin_margin"); QM-208 added the high-value one.
        -- QM-172: the 8th value is the whole price record -- Midas's odds ride it.
        local ok, worth, net, vendor, unit, source, priceAge, why, quote =
            pcall(ns.Prices.Compare, ns.Prices, entry)
        ahNet = ok and tonumber(net) or nil
        vendor = tonumber(ok and vendor) or 0
        ahVendor = vendor
        ahWhy = ok and type(why) == "string" and why or nil
        ahQuote = ok and type(quote) == "table" and quote or nil
        -- QM-240: keep the gate's answer for `/fac why` -- the same record
        -- /fac debug reads, so the command quotes the number this pass used.
        RecordPrice(entry, ahWhy, ahNet, ahVendor, ahQuote)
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
    -- QM-240: and a fresh record of the price gate's answer (the /fac why reader).
    for id in pairs(priceInfo) do priceInfo[id] = nil end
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
    -- QM-257: and the mirror leg -- a toon that is NOT the bank alt returns the
    -- part of its own stock another toon's floor is short of to the bank alt.
    -- AFTER the delivery budget, deliberately: the budget's own unknown-holdings
    -- branch must run on its own read of the shared cache (a row this pass adds
    -- first would pre-fill that entry and the branch would never run), and the
    -- amount it carries is already the GAP -- the sink's `Keep N here` is a
    -- quantity it keeps, not a cap on what may arrive.
    self:HolderDemand(rows, heldCache)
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

local function ShortName(name)
    local text = tostring(name)
    return text:match("^(%S+)") or text
end

--- QM-020e: rows the floor/cap pass must leave alone. A soulbound item can
--- never be mailed, a quest item has to stay, and an explicit player
--- classification must not be overruled by an automatic rule. Counted per pass
--- (same table, zeroed each time) so /fac debug can say how many it kept its
--- hands off; the kinds are kept apart for the next reader, not for display.
local skipped = { total = 0, bound = 0, quest = 0, override = 0, equip = 0, conjured = 0 }
Judge.skipped = skipped

--- QM-255: the mailbox's PHYSICAL gates -- the kinds no floor may lift, whatever
--- the player called the item, and whatever route the row would otherwise take.
--- Split out of SkipReason so the bank alt's demand pass asks the SAME test
--- without its category half (a `keep` / `vendor` / `auction` / `bank` / `look`
--- call is a ROUTE, and on the sender side a route never blocks a short toon's
--- floor -- the player's rule: "a character being short on an item the bank alt
--- holds should ALWAYS override any other category this item belongs to").
--- The order is SkipReason's own, so every answer it printed before is unchanged:
--- equipment set (QM-183), conjured (QM-210), bound, quest.
local function HardGate(row)
    local entry = type(row) == "table" and row.entry
    if type(entry) ~= "table" then return nil end
    -- QM-183: a set item's units never become surplus, spare stock or a floor's
    -- supply. Asked before the bound rule so the dump and the row hint name the
    -- reason the player can act on ("it is in an equipment set").
    if EquipSetName(entry.itemID) then return "equip" end
    -- QM-210: a conjured stack is never surplus -- it belongs to this session
    -- and never leaves the bags. Asked before the bound/quest/override kinds so
    -- the dump's `skipped=` counts it, and so the cap pass (or the bank alt's
    -- demand pass) cannot turn it into a mail row.
    if ConjuredEntry(entry) then return "conjured" end
    if entry.bound == true then return "bound" end
    if row.questItem or entry.quest or entry.classID == QUEST then return "quest" end
    return nil
end

--- The rule that puts this row off limits to the cap pass, or nil. QM-021's
--- "a floor beats the player's MAIL override" exception went with the floor
--- model (QM-199): every ROUTE classification stands. QM-200: a `keep` call is
--- a route too, not a quantity -- with the toon's own floor for the item it is
--- capped like any other floored row (see `own` below).
--- QM-255: the hard kinds are HardGate's, above -- one rule, two callers (the
--- demand pass asks the same test without the override half).
local function SkipReason(row, own, ov)
    local entry = type(row) == "table" and row.entry
    if type(entry) ~= "table" then return nil end
    local hard = HardGate(row)
    if hard then return hard end
    ov = ov or PlayerOverride(entry)
    if ov then
        -- QM-200: the player's `keep` is a ROUTE veto ("never sell it or route it
        -- away"); the toon's own STOCK floor is the QUANTITY. They answer
        -- different questions, so with a floor for this item both apply and the
        -- row is capped below instead of skipped. Every other override -- and a
        -- `keep` with NO floor, which keeps the lot as it always did -- still
        -- owns the row outright. `own` is the pass's own per-item floor table
        -- (nil = no floor context, the answer the bank-sender pass asks for).
        if not (ov.verdict == "keep" and own and own[tonumber(entry.itemID)]) then
            return "override"
        end
    end
    return nil
end

--- How many rows the last pass left alone (0 when no floor/cap is set).
function Judge.SkipCount() return skipped.total end

--- QM-236: the four (five, with conjured) verdict gates as ONE public answer:
--- "equip" | "conjured" | "bound" | "quest" | "override" | nil. A surface that
--- must never offer an item -- the bank panel's TAKE OUT pile -- asks THIS,
--- exactly as the bank alt's own mail pass does, instead of keeping a copy of
--- the rules. `own` is left nil on purpose: no floor context is the same
--- question BankDemand asks (QM-200).
function Judge.SkipReason(row) return SkipReason(row, false) end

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

--- QM-200: ONE composer for a floor-capped row's sentence. `mine` is the
--- player's own word, appended only where their `keep` call and the toon's
--- floor both applied -- the row, Fill's chat line and /fac debug read this
--- one string, so the same refusal can never be spelled two ways.
local function CapSentence(text, mine)
    if mine then return text .. " (you set keep)" end
    return text
end

--- The own-floor cap's last pass, read by /fac debug (read-only).
---   rows   how many bag rows it mailed
---   units  how many units those rows carry
---   items  one { id, name, cap, held, mail, to } per item it acted on
---   why    the sentence for a read that failed closed (nil when it answered)
function Judge.OwnFloorPass()
    return ownPass
end

--- QM-200: what a `keep` override leaves the toon's own floor to do, in the
--- rule's own words -- "floor 20, mail 12 above it" -- or nil when the item has
--- no floor (the override then keeps the lot and the menu entry is the plain
--- label it always had). Read where the player SET the call, so the way out of
--- it names the consequence. Same two sources as the cap pass: the toon's own
--- STOCK row (ns.Orders.Row(me, id).hold, soft) and the LOCAL scan's stacks --
--- never ns.db.sent, which says who sent what, not what is in the bags.
---
--- The note is only TRUE where `ApplyKeepCounts` actually mails, so it asks the
--- same gates that pass asks before it touches a row -- the player's call is
--- `keep` (a route override is skipped by the cap and sold), a bank alt is
--- configured (no alt = nothing to deliver to), the playing toon is not that
--- bank alt (the sink keeps the lot), and the row is not soulbound (the mailbox
--- refuses it). Where any fails the entry keeps the plain label it always had:
--- a label that promises a mail the rule does not perform is worse than none.
--- QM-204: the same holds per STACK, not just per row on screen. `held` sums
--- only the stacks of the id that the cap pass will consider -- SkipReason, the
--- pass's own gate, is asked again here -- so a soulbound sibling stack of the
--- same item cannot make the note promise a letter the pass will not send.
function Judge.FloorNote(itemID, entry)
    local id = tonumber(itemID)
    if not id then return nil end
    local ov = PlayerOverride(type(entry) == "table" and entry or { itemID = id })
    if not ov or ov.verdict ~= "keep" then return nil end
    local alts = ns.Alts
    local bank = type(alts) == "table" and alts.Bank and alts:Bank() or nil
    if type(bank) ~= "string" or bank == "" then return nil end
    if ns.SameToon(bank, MyName()) then return nil end
    if type(entry) == "table" and entry.bound == true then return nil end
    local orders = type(ns.Orders) == "table" and ns.Orders or nil
    local rowFor = type(orders) == "table" and orders.Row or nil
    if type(rowFor) ~= "function" then return nil end
    local floor
    local ok, saved = pcall(rowFor, MyName(), id)
    if ok and type(saved) == "table" then
        local n = tonumber(saved.hold)
        if n and n > 0 then floor = math.floor(n) end
    end
    if not floor then return nil end
    -- QM-204: only the stacks the cap pass will actually act on are "above the
    -- floor". A soulbound (or quest, or equipment-set, or non-keep) SIBLING stack
    -- of the same id is skipped by SkipReason and never rides a letter, so its
    -- units must not inflate the mail this entry promises. Same gate as the pass,
    -- asked with the floor this note already read -- never a second rule.
    local held = 0
    local gateOwn = { [id] = floor }
    local rows = type(Judge.last) == "table" and Judge.last.rows or nil
    for _, row in ipairs(type(rows) == "table" and rows or {}) do
        local e = type(row) == "table" and row.entry or nil
        if type(e) == "table" and tonumber(e.itemID) == id
            and not SkipReason(row, gateOwn, ov) then
            held = held + (tonumber(e.count) or 1)
        end
    end
    local mail = held - floor
    if mail < 0 then mail = 0 end
    return ("floor %d, mail %d above it"):format(floor, mail)
end

--- Rewrite the verdicts of a finished scan so the cap wins.
--- Walking in bag order keeps the first units up to the limit; a stack that
--- straddles it gets `sendCount` set to the surplus so Mail:Fill splits off
--- only what is over, and `keepCount` to what stays here. QM-199: the
--- account-wide floor that used to run beside the cap is gone; the two cap
--- sources below ("Keep N here" and the toon's own STOCK hold) ARE the rule.

function Judge:ApplyKeepCounts(rows)
    local caps = type(ns.db.keepCounts) == "table" and ns.db.keepCounts or nil
    skipped.total, skipped.bound, skipped.quest, skipped.override = 0, 0, 0, 0
    -- QM-210: the conjured kind is per pass too, or a second pass would keep
    -- adding to the first one's count.
    skipped.conjured = 0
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
    if not caps and not anyOwn then return end
    local bank = ns.Alts and ns.Alts:Bank()
    if type(bank) ~= "string" or bank == "" then bank = nil end
    -- The keep cap and the own-floor cap deliver to the bank alt and nowhere
    -- else, so without one they have nothing to apply.
    if not bank then return end
    local me = preMe or MyName()
    local onBankAlt = bank ~= nil and ns.SameToon(bank, me)
    -- QM-200: the floor table the skip gate may read. On the bank alt it stays
    -- nil -- the sink keeps the lot, so lifting its `keep` override would only
    -- rewrite a reason ("Keep N here (bank alt)") the sink does not honour.
    local ownForCap = (not onBankAlt) and own or nil

    local seen = {}
    for _, row in ipairs(rows) do
        local id = row.entry and row.entry.itemID
        -- QM-020e: a soulbound row (the mailbox refuses it), a quest row (it
        -- has to stay) and a row the PLAYER classified are off limits to the
        -- cap pass: their verdict, reason and destination stay exactly as
        -- Judge:Verdict wrote them. Nor do they count in `seen` -- a unit that
        -- cannot be mailed must not eat the quota the cap leaves here.
        -- QM-200: the player's call is read ONCE here and handed to the gate,
        -- which reads it again only when a caller did not have it.
        local ov = PlayerOverride(row.entry)
        local blocked = SkipReason(row, ownForCap, ov)
        if blocked then
            skipped[blocked] = (skipped[blocked] or 0) + 1
            skipped.total = skipped.total + 1
            row.sendCount, row.keepCount = nil, nil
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
        if cap then
            -- QM-100: the bank alt mailed this item here -- it is not where the
            -- surplus goes back to. QM-194: ...unless the toon holds its OWN
            -- stock floor for the item: then the floor's units stay and only
            -- the surplus above it goes back, so the floor-capped row can never
            -- bounce itself below the floor.
            local sentBy = (not onBankAlt) and SentByBank(id, bank) or nil
            if onBankAlt then
                -- The bank alt is where the surplus lands: keep the lot.
                -- QM-255: ...and that is a QUANTITY the player set on the sink
                -- itself, not a category, so the demand pass must not hand it to
                -- a short toon either. The mark travels on the row; SkipReason
                -- answers "override" here for a `keep` call, which the demand
                -- pass is no longer allowed to read as a veto.
                row.verdict, row.reason, row.to = "keep", ("Keep %d here (bank alt)"):format(cap), nil
                row.sinkKeep = true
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
                -- QM-200: the row the player classified says so too, once.
                local mine = capOwn and ov ~= nil
                if already >= cap then
                    -- QM-256: a BANK row must say WHY it banks. A STOCK-hold
                    -- cap is "the surplus above your stock", so the sentence
                    -- names that quantity instead of the old "Keep 20, mail 12"
                    -- -- which read as a keep the player never asked for now
                    -- that the chip says BANK. CapSentence stays the ONE
                    -- composer (the `(you set keep)` tail rides it); the
                    -- keep-cap sentence is untouched (no stock number in it).
                    row.verdict, row.reason, row.to = "mail",
                        CapSentence(capOwn
                            and (("Mail %d above your stock of %d"):format(count, cap) .. dest)
                            or ("Keep %d, send the rest"):format(cap), mine), bank
                    row.sendCount, row.keepCount = count, nil
                elseif already + count > cap then
                    local keepHere = cap - already
                    local send = count - keepHere
                    row.verdict, row.reason, row.to = "mail",
                        CapSentence(capOwn
                            and (("Mail %d above your stock of %d"):format(send, cap) .. dest)
                            or ("Keep %d, mail %d"):format(cap, send), mine), bank
                    row.sendCount, row.keepCount = send, keepHere
                else
                    row.verdict, row.reason, row.to = "keep",
                        CapSentence(("Keep %d here"):format(cap), mine), nil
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
    -- QM-194: the dump's per-item records, in bag order.
    for _, id in ipairs(ownOrder) do ownPass.items[#ownPass.items + 1] = ownItems[id] end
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
-- (ns.Orders.Row(to,id).hold). Never O.Hold's "*" fallback: inventing a hold
-- here would cap a mail the player asked for on a rule nobody set for that
-- toon. (QM-199: Judge's own account-wide floor, the other such rule, is gone.)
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

--- QM-199: the account's STOCK demand -- every (toon, item) whose own STOCK
--- book carries a positive `hold` and whose holdings are below it. This is
--- QM-196's step 1+2 lifted out of Judge:BankDemand when the account-wide
--- "Everyone needs" floor was retired, so the BUY list (Logic/Buy.lua) and the
--- bank alt's mail pass ask ONE question: "who wants what, and how far short is
--- he?". No floor is read: `ns.db.stock[toonKey][itemKey].hold` is the model.
---
--- Returns:
---   list    one { toon, itemID, floor, key, held, gap } per (toon, item), book
---           order. `held`/`gap` are nil when Syndicator could not answer for
---           the pair -- labelled in `unknown`, NEVER read as a zero (a zero
---           would fabricate a shortfall and mail stock nobody asked for).
---           `key` is the cache key CapDeliveries/Annotate use for that row.
---   byItem  itemID -> its entries, biggest gap first then name (O.Rows walks a
---           hash book, so the order has to be decided here or the same fill
---           moves between scans)
---   order   the item ids, in first-seen order
---   unknown one CapWord sentence per unreadable pair
--- `heldCache` is shared with ns.Synd:Annotate and Judge:CapDeliveries, so one
--- (toon, item) costs one API call per pass. `skipName` leaves one toon out --
--- the bank alt that would be sending to itself. READ-ONLY: no write, no order.
function Judge.Demand(heldCache, skipName)
    local out = { list = {}, byItem = {}, order = {}, unknown = {} }
    local orders = type(ns.Orders) == "table" and ns.Orders or nil
    local rowsFor = type(orders) == "table" and orders.Rows or nil
    if type(rowsFor) ~= "function" then return out end
    local okRows, saved = pcall(rowsFor)
    if not okRows or type(saved) ~= "table" then return out end
    local synd = type(ns.Synd) == "table" and ns.Synd or nil
    local read = type(synd) == "table" and synd.Held or nil
    local seen = type(heldCache) == "table" and heldCache or {}
    local byKey = {}
    for _, rec in ipairs(saved) do
        local toonKey = type(rec) == "table" and rec.toonKey or nil
        local savedRow = type(rec) == "table" and rec.row or nil
        local id = type(rec) == "table" and tonumber(rec.itemID) or nil
        local hold = type(savedRow) == "table" and tonumber(savedRow.hold) or nil
        if toonKey and toonKey ~= "*" and id and hold and math.floor(hold) > 0 then
            local name = type(savedRow.toon) == "string" and savedRow.toon
                or (type(rec.toon) == "string" and rec.toon or nil)
            if type(name) == "string" and name ~= ""
                and not (skipName and ns.SameToon(name, skipName)) then
                local key = toonKey .. ":" .. id
                if not byKey[key] then
                    local d = { toon = name, itemID = id, floor = math.floor(hold),
                        -- the cache key CapDeliveries and Annotate will use for
                        -- THIS row: the destination name as the row spells it.
                        key = name .. ":" .. id }
                    byKey[key] = d
                    out.list[#out.list + 1] = d
                    local list = out.byItem[id]
                    if not list then
                        list = {}
                        out.byItem[id] = list
                        out.order[#out.order + 1] = id
                    end
                    list[#list + 1] = d
                end
            end
        end
    end
    for _, id in ipairs(out.order) do
        local list = out.byItem[id]
        for _, d in ipairs(list) do
            local h = false
            if type(read) == "function" then
                h = seen[d.key]
                if h == nil then
                    local okHeld, got = pcall(read, d.toon, id)
                    h = okHeld and math.floor(tonumber(got) or -1) or -1
                    if h < 0 then h = false end
                    seen[d.key] = h
                end
            end
            if h == false then
                out.unknown[#out.unknown + 1] = CapWord(ShortName(d.toon), d.floor, nil, 0)
            else
                d.held = h
                d.gap = math.max(0, d.floor - h)
                -- QM-236: the row's OWN sentence, composed here so every surface
                -- that shows the gap prints the words the demand pass puts on its
                -- mail row. ONE composer (CapWord), never a copy of the phrasing.
                d.reason = CapWord(ShortName(d.toon), d.floor, h, d.gap)
            end
        end
        table.sort(list, function(a, b)
            local ga, gb = a.gap or 0, b.gap or 0
            if ga ~= gb then return ga > gb end
            return a.toon:lower() < b.toon:lower()
        end)
    end
    if #out.unknown > 0 then out.why = "syndicator off" end
    return out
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
-- Never O.Hold's "*" fallback: the account row is the STOCK page's shared
-- default, not a demand of its own. (QM-199: Judge's account-wide "Everyone
-- needs" floor, the other such rule, is gone.) Floors never create ORDERS
-- either -- `ns.db.stock[*].order` is the explicit-request store, not read here.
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

    -- 1+2. the demand and the holdings, from the ONE reader both this pass and
    -- the BUY list use (QM-199). It leaves THIS toon out: the bank alt is the
    -- sender, never its own recipient.
    local got = Judge.Demand(heldCache, me)
    local byItem, itemOrder, unknown = got.byItem, got.order, got.unknown
    if #itemOrder == 0 then return 0 end

    -- 3. what the bank alt can still send: every judged row nobody has CLAIMED.
    -- QM-255, the player's rule verbatim: "a character being short on an item the
    -- bank alt holds should ALWAYS override any other category this item belongs
    -- to." So `claimed` is a NAMED recipient (a `mail` / `disenchant` override
    -- that names a toon, `DeliveryTo`'s own answer), a floor's `parts`, or the
    -- quantity the player set on the sink itself (`sinkKeep`, written by
    -- ApplyKeepCounts' onBankAlt branch). It is NEVER the row's category: the
    -- route an auction / vendor / keep / look / recipientless-disenchant row
    -- would otherwise take is exactly what the floor may override. What still
    -- blocks is the mailbox's physical gate (HardGate: equipment set, conjured,
    -- bound, quest) -- conjured and set items can never be sent, and a set item
    -- never leaves its toon.
    local free, dropped, newRows = {}, {}, {}
    for _, row in ipairs(rows) do
        local e = type(row) == "table" and row.entry or nil
        local id = type(e) == "table" and tonumber(e.itemID) or nil
        if id and byItem[id] and not row.floor then
            local claimed = Judge.DeliveryTo(row) ~= nil
                or row.sinkKeep == true
                or (type(row.parts) == "table" and #row.parts > 0)
            if not claimed and HardGate(row) == nil then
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
-- QM-257: the HOLDER side of the same demand -- the far half of the player's own
-- sentence (2026-12-17): "toons mail to the bank alt: whatever is a stock surplus
-- they have, things to sell on the AH, things other toons need but they don't."
--
-- QM-194 mails a toon's surplus above its OWN floor to the bank alt, and QM-255
-- (the pass above) has the bank alt send a short toon's gap back out. Nothing on a
-- normal toon's side ever read ANOTHER toon's floor, so Brinwen holding 200
-- Mageweave Bandages while Nocturne wants 20 mailed nothing: the bank alt had to
-- already own the stack for QM-255 to forward it.
--
-- On every toon that is NOT the bank alt, for each item some other toon is short
-- of, the part of this toon's stock ABOVE its own floor -- at most the total gap
-- -- becomes a `mail` row to the bank alt. Never to the short toon directly: STOCK
-- and ORDERS stay the only legs that move stock OFF the bank alt (the player's
-- ruling, "Make it go to the bank alt for now, it's a simpler model").
--
-- The amount is `min(held - own floor, total known gap)` and the units already
-- going to the bank alt are subtracted, so the pass adds nothing on an item
-- `ApplyKeepCounts` already returns -- it fills the rows nothing was routing
-- (vendor / look / keep, and the auction rows with no destination). A toon with
-- no floor of its own therefore mails at most the gap, never its whole stock:
-- postage is 30 copper an attachment and the player's rule is "send only what is
-- worth it". `0` is never a row.
--
-- The gates are the SAME functions the other passes ask, never a copy: `HardGate`
-- (equipment set, conjured, bound, quest -- the kinds no floor may lift) plus the
-- `claimed` test QM-255 introduced, because a NAMED recipient, a floor's `parts`
-- and the sink's own `sinkKeep` are people and quantities, not categories. A
-- category (`keep` / `vendor` / `auction` / `look`) does NOT veto the demand --
-- the same rule as QM-255, read in the other direction.
--
-- `held` counts ROUTABLE BAG units only: a bound/set/conjured stack can never be
-- the supply, so it is not in the number either, and the bank's own stock is not
-- this toon's to give away. An item the bank alt SENT here stays (QM-100), unless
-- the toon holds its own floor for it -- then the surplus above the floor is
-- already QM-194's row.
--
-- One click, one mail: this pass only rewrites verdicts. Mail:Fill still needs
-- the player's press and keeps every guard (mailbox, combat, cursor, bound,
-- conjured) -- and `Mail`'s own gates still run downstream.
local holderPass = { rows = 0, units = 0, items = {}, why = nil }

--- The holder-side demand pass's last run, read by /fac debug (read-only).
---   rows   how many bag rows became mail rows
---   units  how many units those rows carry
---   items  one { id, name, toon, floor, held, send, to, word } per item acted on
---   why    the sentence for a read that failed closed (nil when it answered)
function Judge.HolderDemandPass()
    return holderPass
end

--- ONE composer for a holder-side demand sentence -- CapWord's sibling, so the
--- row, Fill's chat line and /fac debug can never spell the same request two
--- ways. `more` counts the other short toons the same stack also answers.
---   Nocturne has 0, floor 20 - send 20 to the bank alt
---   Nocturne has 0, floor 20 (+1 more) - send 50 to the bank alt
local function HolderWord(d, send, more)
    local extra = (more and more > 0) and ((" (+%d more)"):format(more)) or ""
    return ("%s has %d, floor %d%s - send %d to the bank alt"):format(
        ShortName(d.toon), d.held, d.floor, extra, send)
end

--- Turn this toon's bag stacks of an item ANOTHER toon's floor is short of into
--- `mail` rows for the bank alt. Mutates `rows` in place (the table Judge.last
--- keeps): a stack that gives everything changes verdict, a straddled one carries
--- `sendCount`/`keepCount` exactly as ApplyKeepCounts does, so Mail:Fill splits
--- instead of moving the whole stack. Returns how many rows it rewrote.
--- READ-ONLY from the neighbours' point of view: no write, no order, and the
--- short toon's `held` comes from the ONE reader (Judge.Demand) the BUY list and
--- the bank alt's own pass use, through the same shared heldCache.
function Judge:HolderDemand(rows, heldCache)
    holderPass.rows, holderPass.units, holderPass.items, holderPass.why = 0, 0, {}, nil
    if type(rows) ~= "table" then return 0 end
    local orders = type(ns.Orders) == "table" and ns.Orders or nil
    local rowsFor = type(orders) == "table" and orders.Rows or nil
    if type(rowsFor) ~= "function" then return 0 end
    -- The bank alt is the DESTINATION. Its own client runs QM-255's pass instead,
    -- and that pass owns the whole question there -- one reader, one direction.
    local bank = ns.Alts and ns.Alts:Bank()
    if type(bank) ~= "string" or bank == "" then return 0 end
    local me = MyName()
    if me == "" or ns.SameToon(bank, me) then return 0 end

    -- 1. who is short of what, from the ONE reader (QM-199). It leaves THIS toon
    -- out: a toon that is short of its own floor cannot supply it, and that floor
    -- is QM-194's cap, not a request here.
    -- No work, no reads: is there ANY floored item in the book that this toon's
    -- bags can supply for somebody else? This walk reads the SAME book (no
    -- Syndicator answer), so a toon holding none of the demanded items never pays
    -- for the holdings read at all. It decides nothing else -- Demand below is
    -- still the ONE reader of who is short and by how much.
    local mine, anyMine = {}, false
    for _, row in ipairs(rows) do
        local e = type(row) == "table" and row.entry or nil
        local id = type(e) == "table" and tonumber(e.itemID) or nil
        if id and not mine[id] then
            mine[id], anyMine = true, true
        end
    end
    if not anyMine then return 0 end
    local wanted = false
    local okBook, book = pcall(rowsFor)
    if okBook and type(book) == "table" then
        for _, rec in ipairs(book) do
            local savedRow = type(rec) == "table" and rec.row or nil
            local id = type(rec) == "table" and tonumber(rec.itemID) or nil
            -- NOT named `hold`: an 8-space anchor for Demand's own line would
            -- match inside this deeper one (a substring, not a line), and a
            -- mutant that cannot be applied reads as a red sweep.
            local wantHold = type(savedRow) == "table" and tonumber(savedRow.hold) or nil
            if id and mine[id] and wantHold and math.floor(wantHold) > 0
                and type(rec) == "table" and rec.toonKey ~= "*" then
                local name = type(savedRow) == "table" and savedRow.toon or rec.toon
                if type(name) == "string" and name ~= ""
                    and not ns.SameToon(name, me) and not ns.SameToon(name, bank) then
                    wanted = true
                    break
                end
            end
        end
    end
    if not wanted then return 0 end
    -- The SHARED held cache (Verdicts hands the same table to CapDeliveries and
    -- Annotate), so one (toon, item) still costs ONE Syndicator answer per pass.
    local got = Judge.Demand(heldCache, me)
    local byItem, itemOrder = got.byItem, got.order
    -- 2. which of those requests this side answers: a KNOWN positive gap only.
    -- The bank alt's own floor is the sink's `Keep N here` (QM-255), never a
    -- demand to drain the account into.
    local gap, first, more = {}, {}, {}
    for _, id in ipairs(itemOrder) do
        local want, top, extra = 0, nil, 0
        for _, d in ipairs(byItem[id]) do
            if not ns.SameToon(d.toon, bank) and d.gap and d.gap > 0 then
                if top == nil then top = d else extra = extra + 1 end
                want = want + d.gap
            end
        end
        if top then gap[id], first[id], more[id] = want, top, extra end
    end
    -- "unknown" is never a zero: a pair Syndicator could not answer is left out
    -- of the sum and NAMED, so it can neither fabricate a request nor hide one.
    if #got.unknown > 0 then holderPass.why = table.concat(got.unknown, "; ") end
    local any = false
    for _ in pairs(gap) do any = true break end
    if not any then return 0 end

    -- 3. what this toon can give: its own BAG stacks of the demanded items.
    -- A row a PERSON routed (`Judge.DeliveryTo`) or a QUANTITY already owns (a
    -- floor's parts, the sink's sinkKeep) is not a source; a row already going to
    -- the bank alt counts as held AND as done, so nothing is mailed twice.
    local pool, heldById, routedById = {}, {}, {}
    for _, row in ipairs(rows) do
        local e = type(row) == "table" and row.entry or nil
        local id = type(e) == "table" and tonumber(e.itemID) or nil
        if id and gap[id] and HardGate(row) == nil then
            local n = math.max(1, math.floor(tonumber(e.count) or 1))
            local to = Judge.DeliveryTo(row)
            if to and ns.SameToon(to, bank) then
                heldById[id] = (heldById[id] or 0) + n
                routedById[id] = (routedById[id] or 0) + (tonumber(row.sendCount) or n)
            elseif not (to or row.sinkKeep == true
                or (type(row.parts) == "table" and #row.parts > 0)) then
                heldById[id] = (heldById[id] or 0) + n
                local list = pool[id]
                if not list then list = {}; pool[id] = list end
                list[#list + 1] = { row = row, was = n, left = n }
            end
        end
    end

    -- 4. one shippable number per item: what is above this toon's own floor, at
    -- most the account's remaining gap, minus what is already on its way.
    for _, id in ipairs(itemOrder) do
        local list = pool[id]
        if gap[id] and list then
            -- the toon's own floor, read through the SAME book QM-194 reads;
            -- soft: a missing/throwing Orders module or a non-numeric hold
            -- leaves no floor (today's behaviour), never a broken scan.
            local floorDo = 0
            local rowFor = orders.Row
            if type(rowFor) == "function" then
                local okRow, saved = pcall(rowFor, me, id)
                if okRow and type(saved) == "table" then
                    local hold = math.floor(tonumber(saved.hold) or 0)
                    if hold > 0 then floorDo = hold end
                elseif not okRow then
                    holderPass.why = holderPass.why or ("orders threw: " .. tostring(saved))
                end
            end
            local surplus = (heldById[id] or 0) - floorDo
            local send = math.min(surplus, gap[id]) - (routedById[id] or 0)
            if surplus > 0 and send > 0 then
                local left, name = send, nil
                for _, pc in ipairs(list) do
                    if left <= 0 then break end
                    -- NOT `take`: CapDeliveries' own line is anchored by a mutant
                    -- at this same indent, and a duplicated anchor reads as a red
                    -- sweep (a substring match, not a line match).
                    local give = math.min(pc.left, left)
                    if give > 0 then
                        local row, count = pc.row, pc.was
                        -- QM-100: an item the bank alt SENT here stays -- unless
                        -- the toon holds its own floor for it, in which case the
                        -- surplus above that floor is QM-194's row already. A
                        -- letter the bank just sent is never bounced here.
                        local bounce = floorDo == 0 and SentByBank(id, bank) ~= nil
                        if not bounce then
                            name = name or (type(row.entry) == "table" and row.entry.name) or nil
                            row.verdict, row.to = "mail", bank
                            row.reason = HolderWord(first[id], give, more[id])
                            row.sendCount = give
                            row.keepCount = (give < count) and (count - give) or nil
                            pc.left = pc.left - give
                            left = left - give
                            holderPass.rows = holderPass.rows + 1
                            holderPass.units = holderPass.units + give
                        end
                    end
                end
                local used = send - math.max(0, left)
                if used > 0 then
                    holderPass.items[#holderPass.items + 1] = {
                        id = id, name = name, toon = first[id].toon,
                        floor = first[id].floor, held = first[id].held,
                        send = used, to = bank,
                        -- ONE composer again, with the item's whole number: the
                        -- record is per item, the rows carry their own slice.
                        word = HolderWord(first[id], used, more[id]) }
                end
            end
        end
    end
    return holderPass.rows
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
    -- QM-210: a conjured item has no destination -- it belongs to the caster's
    -- session. A `mail` call is refused here with the sentence the row itself
    -- shows; `auction` and a targeted `disenchant` are mails too (both attach a
    -- letter). keep / vendor / look stay writable: they never leave the bags.
    if entry and ConjuredEntry(entry) and (verdict == "mail" or verdict == "auction"
        or (verdict == "disenchant" and to ~= nil)) then
        return false, Judge.CONJURED_KEEP_WHY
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
