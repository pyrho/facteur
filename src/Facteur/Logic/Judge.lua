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
--      sold -- auction with a CraftersJournal price, "look" without one.)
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

--- QM-054 D1: what the client said about weapons this pass. A weapon is
--- wearable when C_Item.IsUsableItem says so -- that is the call Blizzard
--- itself colours quest-reward icons with, so it already knows class and
--- weapon-skill rules (`C_Item.IsUsableItem(itemID)`,
--- Blizzard_UIPanels_Game/Camelot/PaperDollFrame.lua:1845). Both the bare
--- globals are absent on 16001 (wow_api_diff): the namespaced pair is the API.
--- The counters are read by /fac debug's `wear:` line, so a permissive answer
--- is visible instead of silent.
local wear = { usable = 0, equippable = 0, fallback = 0 }
Judge.wear = wear
-- One answer per item per pass: Judge:Verdict asks twice for a gear row (the
-- "can't use" note and the comparison), and the dump should count items.
local wearSeen = {}
Judge.wearSeen = wearSeen

--- The client's wearability answer for one item id: true/false, or nil when
--- neither API answers (then the caller keeps the old permissive behaviour).
local function ClientUsable(itemID)
    if not itemID then return nil end
    local seen = wearSeen[itemID]
    if seen ~= nil then return seen end
    local answer = ns.Call({ "C_Item.IsUsableItem" }, itemID)
    if type(answer) == "boolean" then
        wear.usable = wear.usable + 1
    else
        answer = ns.Call({ "C_Item.IsEquippableItem" }, itemID)
        if type(answer) == "boolean" then
            wear.equippable = wear.equippable + 1
        end
    end
    if type(answer) ~= "boolean" then
        -- Not cached: an answer that may arrive once the item is in the cache
        -- (or once C_Item exists at all) must not be frozen for the session.
        wear.fallback = wear.fallback + 1
        return nil
    end
    wearSeen[itemID] = answer
    return answer
end

local function CanWear(entry)
    local cls = MyClass()
    if entry.classID == WEAPON then
        -- QM-054: no hand-built weapon-skill table -- ask the client, and fall
        -- back to the old "assume wearable" only when it cannot answer.
        local usable = ClientUsable(entry.itemID)
        if usable ~= nil then return usable end
        return true
    end
    if entry.classID ~= ARMOR then return false end
    local sub = entry.subclassID
    if sub == SUBCLASS_SHIELD then return SHIELD_CLASSES[cls] == true end
    if sub and sub >= SUBCLASS_RELIC then return RELIC_CLASSES[cls] == true end
    if sub == 0 then return true end                  -- ring / neck / trinket / cloak
    local typeName = ARMOR_SUBS[sub]
    if not typeName then return false end
    local prof = ARMOR_RANK[cls] or {}
    return prof[typeName] == true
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
    local verdict = row.verdict
    if verdict ~= "mail" and verdict ~= "auction" then return nil end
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

--- QM-053 D1: the sentence for an AH price the gate REFUSED, keyed on the
--- why-code Prices:Compare returns. A row with a price on it may never say
--- "No AH price yet", so each gate says its own name:
---   under_floor -> "AH 6s 46c for this stack - under the 10s floor"
---   thin_margin -> "AH nets 18s 52c - under 2x vendor (30s)"
--- nil for "no_quote" (the caller has its own "asked CJ and Auctionator" line)
--- and for anything unrecognised, so an unknown code never invents a sentence.
--- The floor and the ratio are READ from Data/Prices.lua, never copied here
--- (the literals are only a guard for a VM that loaded Judge without Prices).
function Judge.RefusalText(why, net, vendor)
    local floor = tonumber(ns.Prices and ns.Prices.MIN_NET) or 1000
    local ratio = tonumber(ns.Prices and ns.Prices.VENDOR_RATIO) or 2
    net = tonumber(net)
    if why == "under_floor" then
        if not net then return nil end
        return ("AH %s for this stack - under the %s floor"):format(Money(net), ShortMoney(floor))
    end
    if why == "thin_margin" then
        vendor = tonumber(vendor)
        if not net or not vendor then return nil end
        return ("AH nets %s - under %dx vendor (%s)"):format(Money(net), ratio,
            ShortMoney(vendor * ratio))
    end
    return nil
end

--- QM-023: no Enchanter() any more -- the enchanting role is not a mail
--- destination, so the verdict never asks who fills it.

--- What Disenchant Buddy says the stack is worth disenchanted, or nil when it
--- has no answer (absent addon, no price data, bracket still probing). Read
--- only: Logic/Disenchant.lua never touches the addon's tables.
local function DEValue(entry)
    local de = ns.DE
    if type(de) ~= "table" or type(de.Value) ~= "function" then return nil end
    local ok, copper = pcall(de.Value, entry)
    if not ok then return nil end
    return tonumber(copper)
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

--- The single verdict for one slot. QM-054 renamed this to VerdictOf: the
--- public Judge:Verdict below wraps it with the "can't use" note.
local function VerdictOf(self, entry)
    -- The player's own call beats everything: right-click a row and set it.
    local ov = PlayerOverride(entry)
    if ov then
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
        return ov.verdict, "You set this"
    end
    -- 0. Quest item.
    if InQuest(entry) then return "keep", "Quest item" end
    -- 1-2. Soulbound: it can never leave this toon, so it either upgrades
    -- what is worn or it is vendor trash (QM-016). QM-023: a disenchant number
    -- is only a HINT on the row now -- a bound item is never mailed anywhere,
    -- and there is no enchanter destination left to consider.
    if entry.bound then
        local equippable = (entry.classID == ARMOR or entry.classID == WEAPON)
            and EQUIPLOC_SLOTS[entry.equipLoc or ""] ~= nil
        if equippable then
            local upgrade, detail = self:Upgrade(entry)
            if upgrade == true then return "keep", UpgradeReason(detail) end
            -- nil: the worn item's own data is not cached yet. Never destroy
            -- on a comparison that could not be made.
            if upgrade == nil then return "keep", "Soulbound" end
            local vendor = VendorValue(entry)
            local disenchant = DEValue(entry)
            local hint
            if disenchant and disenchant > vendor then
                hint = ("DE ~%s"):format(Money(disenchant))
            end
            if vendor > 0 then
                return "vendor", ("Vendor %s"):format(Money(vendor)), nil, hint
            end
            return "keep", "Vendors won't buy it", nil, hint
        end
        -- Not equippable: there is nothing to compare it against, so it stays
        -- exactly as it always did.
        return "keep", "Soulbound"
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
    -- mailed to the tailor/blacksmith/... and never parked on the bank alt.
    local tradeGood = entry.classID == Professions.TRADE_GOODS
    -- 4. Sell it: auction house first, vendor as the fallback. This sits above
    -- the bank-alt catch-all because 40g in the post beats 40g of clutter
    -- parked in a bank. Only unbound, non-quest items can be sold.
    local hint
    local ahNet, ahVendor, ahWhy        -- QM-053: the price the gate saw, and the gate that refused
    if entry.classID ~= QUEST and not entry.bound and ns.Prices then
        -- QM-041: `source` is "CJ" | "Auctionator" -- which of the two sources
        -- priced this item -- and it rides to the row so the tooltip-free window
        -- can say where its AH number came from.
        -- QM-053: `why` names the gate ("no_quote" | "under_floor" | "thin_margin").
        local ok, worth, net, vendor, unit, source, priceAge, why =
            pcall(ns.Prices.Compare, ns.Prices, entry)
        ahNet = ok and tonumber(net) or nil
        vendor = tonumber(ok and vendor) or 0
        ahVendor = vendor
        ahWhy = ok and type(why) == "string" and why or nil
        -- 3b. Disenchanting beats both the vendor and the auction house: the
        -- number rides the row as a hint (QM-016), it never picks a toon.
        local disenchant = DEValue(entry)
        if disenchant and disenchant > math.max(vendor, ahNet or 0) then
            hint = ("DE ~%s"):format(Money(disenchant))
        end
        if ok and worth and net then
            -- "AH 14s 82c (78c ea, 3h)": the net for the whole stack after the cut,
            -- then the cheapest unit buyout and the scan's age -- the numbers a
            -- manual price check on the same item has to be compared with.
            -- QM-041: an Auctionator price shows its own age once it is past a
            -- week, so a stale number cannot read as live.
            -- QM-029: on any toon but the bank alt this row is mailed there; on
            -- the bank alt, and with no bank alt set, it stays right here.
            return AuctionVerdict(("AH %s%s"):format(ns.Prices.Money(net),
                ns.Prices.Detail(unit, source, priceAge)), hint)
        end
        -- A trade good never takes the vendor branch: its value is on the AH,
        -- and the coppers a vendor pays for a stack are not what the player
        -- asked for ("I want to sell all my mats on the AH").
        if vendor > 0 and not tradeGood then
            -- When the AH had a price and still lost, say what it would have netted.
            return "vendor", ("Vendor %s%s"):format(ns.Prices.Money(vendor),
                ahNet and (" (AH %s)"):format(ns.Prices.Money(ahNet)) or ""), nil, hint
        end
    end
    -- 3b. QM-023: a material with no price to sell it on is LEFT ALONE -- the
    -- player sells it once the scan has a price, and it is never parked on the
    -- bank alt in the meantime.
    -- QM-041: say which sources were asked, so "no AH price" names the two QM
    -- actually reads instead of implying the market is empty.
    if tradeGood then
        -- QM-053 D1: a quote the gate REFUSED is not a missing price. Say which
        -- gate refused and with what number: "AH 6s 46c for this stack - under
        -- the 10s floor". Only a row with NO quote at all may say it has none.
        local refused = ahWhy and Judge.RefusalText(ahWhy, ahNet, ahVendor)
        if refused then return "look", refused, nil, hint end
        local tried = ""
        if ns.Prices and ns.Prices.TriedText then
            local okTried, text = pcall(ns.Prices.TriedText, entry.itemID)
            if okTried and type(text) == "string" then tried = text end
        end
        return "look", "No AH price yet" .. tried, nil, hint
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
--- has to say why instead of leaving the player to guess. One sentence, added
--- in one place, so no branch can forget it.
function Judge:Verdict(entry)
    local verdict, reason, to, hint = VerdictOf(self, entry)
    local gear = type(entry) == "table"
        and (entry.classID == ARMOR or entry.classID == WEAPON)
        and EQUIPLOC_SLOTS[entry.equipLoc or ""] ~= nil
    -- A quest item and the player's own classification keep their own sentence.
    if gear and type(reason) == "string"
        and not PlayerOverride(entry) and not InQuest(entry)
        and CanWear(entry) == false then
        reason = reason .. " (can't use)"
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
    -- `wear:` line, and a fresh per-item answer cache.
    wear.usable, wear.equippable, wear.fallback = 0, 0, 0
    for id in pairs(wearSeen) do wearSeen[id] = nil end
    -- QM-055: and a fresh count of which authority decided each upgrade.
    upgrade.pawn, upgrade.ilvl, upgrade.none, upgrade.noLink = 0, 0, 0, 0
    -- QM-041: a fresh pass is a fresh per-source count for /fac debug.
    if ns.Prices and ns.Prices.ResetTally then ns.Prices.ResetTally() end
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
        -- QM-041: which price source produced this row's AH number -- "CJ" or
        -- "Auctionator", nil when no source priced it. Display only.
        if verdict == "auction" and ns.Prices and ns.Prices.Provenance then
            local okSource, source = pcall(ns.Prices.Provenance, entry.itemID)
            if okSource then row.priceSource = source end
        end
        -- QM-029: an auction row the bank-alt rule routed carries its whole
        -- stack the way a mail row does, so Fill, MailTargets and the /fac debug
        -- column all read the same number off the row.
        if verdict == "auction" and to then
            row.sendCount = tonumber(entry.count) or 1
            row.keepCount = nil
        end
        rows[#rows + 1] = row
    end
    self:ApplyKeepCounts(rows)
    -- Destination awareness (QM-012): how much the target already holds, as a
    -- display hint only. Syndicator absent = no hint at all; the verdicts
    -- themselves are never touched (ns.Synd.Annotate only sets row.stockHint).
    if ns.Synd and ns.Synd.Annotate then ns.Synd:Annotate(rows) end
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
    return true
end

function Judge:ClearMinimum(itemID)
    local id = tonumber(itemID)
    if not id then return false, "no item" end
    if type(ns.db.minPerToon) == "table" then ns.db.minPerToon[id] = nil end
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
            short[#short + 1] = { name = name, need = math.floor(need) }
        end
    end
    route.short = short
    return short
end

--- QM-021: pour the surplus into the short characters IN ORDER, each capped at
--- its own shortfall. `pieces` is the surplus per bag stack, smallest first
--- (so whole stacks go out whole and the fewest stacks are split); every piece
--- carries `left`, the units nobody has claimed yet. Returns the grants, one per
--- recipient that got something: { to, units, parts = { {entry, count} } }.
local function Allocate(pieces, shorts)
    local grants, p = {}, 1
    for _, s in ipairs(shorts or {}) do
        if not pieces[p] then break end
        local need, parts, units = s.need, {}, 0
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
    return grants
end

--- QM-020e: rows the floor/cap pass must leave alone. A soulbound item can
--- never be mailed, a quest item has to stay, and an explicit player
--- classification must not be overruled by an automatic rule. Counted per pass
--- (same table, zeroed each time) so /fac debug can say how many it kept its
--- hands off; the kinds are kept apart for the next reader, not for display.
local skipped = { total = 0, bound = 0, quest = 0, override = 0 }
Judge.skipped = skipped

--- The rule that puts this row off limits to a cap or a floor, or nil.
--- QM-021: an item that HAS a floor lets the floor beat the player's MAIL
--- override (the override alone sent every unit to one toon, whatever it
--- needed); the player's keep/vendor/auction/look calls still stand.
local function SkipReason(row, floored)
    local entry = type(row) == "table" and row.entry
    if type(entry) ~= "table" then return nil end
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

--- "Everyone needs 20 (send 14, overrides keep 5)".
local function FloorReason(floor, cap, detail)
    local parts = {}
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
--- and is poured into the short characters in order, each capped at its
--- shortfall. QM-022: the floor means the same thing ON THE BANK ALT -- keep N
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
    local grants = Allocate(pieces, shorts)
    -- 3. what nobody claimed: the player's own mail target when the item carries
    -- a `mail` override (QM-022: the floor owns the local amount, the override
    -- owns the fallback destination), else the bank alt -- unless it IS the bank
    -- alt, where the surplus simply stays.
    local left = 0
    for _, pc in ipairs(pieces) do left = left + pc.left end
    local ovTo = g.override and type(g.override.to) == "string" and g.override.to or nil
    local sink = ovTo or (not onBank and st.bank) or nil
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
                reason = reason .. (onBank and " (stays here)" or " (no bank alt set)")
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
            reason = FloorReason(floor, capShown, ("send %d"):format(grant.units)),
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

--- Rewrite the verdicts of a finished scan so the cap -- or the floor -- wins.
--- Walking in bag order keeps the first units up to the limit; a stack that
--- straddles it gets `sendCount` set to the surplus so Mail:Fill splits off
--- only what is over, and `keepCount` to what stays here. A FLOOR works per
--- item, not per stack (QM-021): see FloorRows.

function Judge:ApplyKeepCounts(rows)
    local caps = type(ns.db.keepCounts) == "table" and ns.db.keepCounts or nil
    local floors = type(ns.db.minPerToon) == "table" and ns.db.minPerToon or nil
    skipped.total, skipped.bound, skipped.quest, skipped.override = 0, 0, 0, 0
    if not caps and not floors then return end
    local bank = ns.Alts and ns.Alts:Bank()
    if type(bank) ~= "string" or bank == "" then bank = nil end
    -- QM-020b: a floored surplus can go to a character who is SHORT, so the
    -- floor pass runs without a bank alt; the keep cap has no other
    -- destination, so without a bank alt it has nothing to apply.
    if not bank then
        if not floors then return end
        caps = nil
    end
    local me = MyName()
    local onBankAlt = bank ~= nil and ns.SameToon(bank, me)

    local seen, groups, order = {}, {}, {}
    for _, row in ipairs(rows) do
        local id = row.entry and row.entry.itemID
        -- QM-020b/c read `row.floor` to know which rows came from a floor rule;
        -- clear it first so a second pass over the same rows cannot be stale.
        row.floor, row.floorHint = nil, nil
        local floor = id and floors and tonumber(floors[id]) or nil
        floor = floor and math.floor(floor) or nil
        if floor and floor <= 0 then floor = nil end
        -- QM-020e: a soulbound row (the mailbox refuses it), a quest row (it
        -- has to stay) and a row the PLAYER classified are off limits to both
        -- passes: their verdict, reason and destination stay exactly as
        -- Judge:Verdict wrote them. Nor do they count in `seen` -- a unit that
        -- cannot be mailed must not eat the quota the floor leaves here.
        -- QM-021: ...except that a floor beats the player's MAIL override.
        local blocked = SkipReason(row, floor ~= nil)
        if blocked then
            skipped[blocked] = (skipped[blocked] or 0) + 1
            skipped.total = skipped.total + 1
            row.floor, row.sendCount, row.keepCount = nil, nil, nil
            floor = nil
        end
        local cap = not blocked and id and caps and tonumber(caps[id]) or nil
        cap = cap and math.floor(cap) or nil
        if cap and cap <= 0 then cap = nil end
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
            if onBankAlt then
                -- The bank alt is where the surplus lands: keep the lot.
                row.verdict, row.reason, row.to = "keep", ("Keep %d here (bank alt)"):format(cap), nil
                row.sendCount, row.keepCount = nil, nil
            else
                local count = tonumber(row.entry.count) or 1
                local already = seen[id] or 0
                if already >= cap then
                    row.verdict, row.reason, row.to = "mail",
                        ("Keep %d, send the rest"):format(cap), bank
                    row.sendCount, row.keepCount = count, nil
                elseif already + count > cap then
                    local keepHere = cap - already
                    local send = count - keepHere
                    row.verdict, row.reason, row.to = "mail",
                        ("Keep %d, mail %d"):format(cap, send), bank
                    row.sendCount, row.keepCount = send, keepHere
                else
                    row.verdict, row.reason, row.to = "keep",
                        ("Keep %d here"):format(cap), nil
                    row.sendCount, row.keepCount = nil, nil
                end
                seen[id] = already + count
            end
        end
    end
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
-- Player overrides: "this item is not going where you think"
--------------------------------------------------------------------------------

--- Force one item id to a verdict. verdict = "keep" | "mail" | "look";
--- `to` is required for "mail" and is refused when it names the toon you are on.
function Judge:SetOverride(itemID, verdict, to)
    itemID = tonumber(itemID)
    if not itemID then return false, "no item" end
    if verdict ~= "keep" and verdict ~= "mail" and verdict ~= "look"
        and verdict ~= "auction" and verdict ~= "vendor" then
        return false, "unknown verdict"
    end
    if verdict == "mail" then
        if type(to) ~= "string" or to == "" then return false, "no toon to mail to" end
        if ns.SameToon(to, MyName()) then return false, "that's you" end
    else
        to = nil
    end
    if type(ns.db.overrides) ~= "table" then ns.db.overrides = {} end
    ns.db.overrides[itemID] = {
        verdict = verdict, to = to,
        at = (type(time) == "function") and time() or true,
    }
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
