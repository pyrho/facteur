-- Logic/Judge.lua
-- One verdict per carried item, first match wins, keeping beats sending.
-- The priority order mirrors Blackthornes Butler's Verdicts engine (which we
-- reproduce cleanly, without its four sister addons):
--
--   0. A quest item                                   Keep
--   1. Soulbound, and an upgrade to wear now           Keep
--      Soulbound, and not an upgrade                   Vendor (yours to destroy)
--   2. An upgrade to wear now                         Keep
--   3. A Trade Good that a profession role uses ->    Mail to that toon
--      (and if the current toon IS that role, read again as Keep)
--   4. Disenchanting pays more than the vendor or     Mail to the enchanter
--      the AH (Disenchant Buddy's number, QM-016)      (Keep when it IS you)
--   5. A Trade Good / unloved item with a bank alt -> Mail to the bank alt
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

local function CanWear(entry)
    local cls = MyClass()
    if entry.classID == WEAPON then return true end   -- weapon skills not modelled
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

local function MyName()
    return ns.PlayerName and ns.PlayerName() or (ns.Call({ "UnitName" }, "player") or "")
end

local function InQuest(entry)
    if entry.quest == "starts" or entry.quest == "item" then return true end
    return entry.classID == QUEST
end

--- Is this gear a usable upgrade over what the toon wears now?
--- true = upgrade, false/nil = not worth keeping here.
function Judge:Upgrade(entry)
    if entry.classID ~= ARMOR and entry.classID ~= WEAPON then return nil end
    if not CanWear(entry) then return false end
    local slotNames = entry.equipLoc and EQUIPLOC_SLOTS[entry.equipLoc]
    if not slotNames then return false end
    local ilvl = tonumber(entry.iLvl)
    if not ilvl or ilvl <= 0 then return false end

    local worst = nil
    for _, slotName in ipairs(slotNames) do
        local body = ns.Call("GetInventorySlotInfo", slotName)
        if not body then return false end
        local link = ns.Call({ "GetInventoryItemLink" }, "player", body) or ""
        local wornID = tonumber(tostring(link):match("item:(%d+)"))
        if not wornID then return true end   -- empty slot: anything beats nothing
        local _, _, _, wornILvl = ns.Call("GetItemInfo", wornID)
        wornILvl = tonumber(wornILvl)
        -- Worn gear whose item data is not cached yet must not read as ilvl 0,
        -- or every carried BoE looks like a free upgrade.
        if not wornILvl then return nil end
        if not worst or wornILvl < worst then worst = wornILvl end
    end
    if not worst then return false end
    return ilvl > worst
end

--- Route a Trade Good by subclass to a profession role; nil when none.
local function TradeRoute(entry)
    if entry.classID ~= Professions.TRADE_GOODS then return nil end
    return Professions.SUBCLASS_TO_ROLE[entry.subclassID]
end

local function IsMe(name)
    return ns.SameToon(name, MyName())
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

--- The toon filling the enchanting role, or nil.
local function Enchanter()
    return ns.Alts and ns.Alts:Toon("enchanting") or nil
end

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

--- "DE ~1g 20s (vendor 40s)" -- why disenchanting is the better home.
local function DEReason(disenchant, vendor)
    return ("DE ~%s (vendor %s)"):format(Money(disenchant), Money(vendor))
end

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

--- The single verdict for one slot.
function Judge:Verdict(entry)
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
        return ov.verdict, "You set this"
    end
    -- 0. Quest item.
    if InQuest(entry) then return "keep", "Quest item" end
    -- 1-2. Soulbound: it can never leave this toon, so it either upgrades
    -- what is worn or it is vendor trash (QM-016). No mailbox move can carry
    -- a bound item, so the enchanter route only exists when the enchanter IS
    -- the toon holding it.
    if entry.bound then
        local equippable = (entry.classID == ARMOR or entry.classID == WEAPON)
            and EQUIPLOC_SLOTS[entry.equipLoc or ""] ~= nil
        if equippable then
            local upgrade = self:Upgrade(entry)
            if upgrade == true then return "keep", "Upgrade for you" end
            -- nil: the worn item's own data is not cached yet. Never destroy
            -- on a comparison that could not be made.
            if upgrade == nil then return "keep", "Soulbound" end
            local vendor = VendorValue(entry)
            local disenchant = DEValue(entry)
            if disenchant and disenchant > vendor then
                if IsMe(Enchanter()) then return "keep", DEReason(disenchant, vendor) end
                return "vendor", ("Vendor %s"):format(Money(vendor)), nil,
                    ("DE ~%s (bound: enchanter can't get it)"):format(Money(disenchant))
            end
            if vendor > 0 then return "vendor", ("Vendor %s"):format(Money(vendor)) end
            return "keep", "Vendors won't buy it"
        end
        -- Not equippable: there is nothing to compare it against, so it stays
        -- exactly as it always did.
        return "keep", "Soulbound"
    end
    -- 2. Upgrade to wear now.
    if entry.classID == ARMOR or entry.classID == WEAPON then
        if CanWear(entry) and self:Upgrade(entry) then
            return "keep", "Upgrade for you"
        end
    end
    -- 3. Trade goods routed to a profession role.
    local roleKey = TradeRoute(entry)
    if roleKey then
        local toon = ns.Alts:Toon(roleKey)
        if toon then
            if IsMe(toon) then
                -- It belongs to the toon I'm on: keep it here.
                return "keep", ("Material for your %s"):format(
                    Professions.SUBCLASS_TO_PROF[entry.subclassID] or "craft")
            end
            return "mail", ("%s (%s)"):format(toon,
                Professions.SUBCLASS_TO_PROF[entry.subclassID] or "craft"), toon
        end
    end
    -- 4. Sell it: auction house first, vendor as the fallback. This sits above
    -- the bank-alt catch-all because 40g in the post beats 40g of clutter
    -- parked in a bank. Only unbound, non-quest items can be sold.
    if entry.classID ~= QUEST and not entry.bound and ns.Prices then
        local ok, worth, net, vendor, unit = pcall(ns.Prices.Compare, ns.Prices, entry)
        local ahNet = ok and tonumber(net) or nil
        vendor = tonumber(ok and vendor) or 0
        -- 3b. Disenchanting beats both the vendor and the auction house: send
        -- it to the enchanter instead (QM-016). With no enchanter known the
        -- ordinary verdict stands and the row carries the number as a hint.
        local disenchant = DEValue(entry)
        local hint
        if disenchant and disenchant > math.max(vendor, ahNet or 0) then
            local enchanter = Enchanter()
            if enchanter then
                if IsMe(enchanter) then
                    return "keep", DEReason(disenchant, vendor)
                end
                return "mail", DEReason(disenchant, vendor), enchanter
            end
            hint = ("DE ~%s (no enchanter set)"):format(Money(disenchant))
        end
        if ok and worth and net then
            -- "AH 14s 82c (78c ea, 3h)": the net for the whole stack after the cut,
            -- then the cheapest unit buyout and the scan's age -- the numbers a
            -- manual price check on the same item has to be compared with.
            return "auction", ("AH %s%s"):format(ns.Prices.Money(net), ns.Prices.Detail(unit)),
                nil, hint
        end
        -- Trade goods keep going to the bank alt: their value is in crafting,
        -- not in the coppers a vendor pays for a stack.
        if vendor > 0 and entry.classID ~= Professions.TRADE_GOODS then
            -- When the AH had a price and still lost, say what it would have netted.
            return "vendor", ("Vendor %s%s"):format(ns.Prices.Money(vendor),
                ahNet and (" (AH %s)"):format(ns.Prices.Money(ahNet)) or ""), nil, hint
        end
    end

    -- 5. Bank alt fallback: trade goods, vendor trash, and gear the current
    -- toon can't use -- send it to whoever holds the bank.
    local bank = ns.Alts:Bank()
    if bank then
        local gearSinking = (entry.classID == ARMOR or entry.classID == WEAPON)
            and not entry.bound and not self:Upgrade(entry)
        if gearSinking or entry.classID == Professions.TRADE_GOODS or entry.noValue then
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

ns.Judge = Judge

--------------------------------------------------------------------------------
-- Aggregation used by the window and the /qm mail command
--------------------------------------------------------------------------------

--- Every filled slot judged, in bag order: { verdict, reason, to, entry }.
function Judge:Verdicts()
    local rows = {}
    local ok, slots = pcall(function() return ns.Scan:All() end)
    if not ok or type(slots) ~= "table" then return rows end
    for _, entry in ipairs(slots) do
        local verdict, reason, to, hint = self:Verdict(entry)
        rows[#rows + 1] = { verdict = verdict, reason = reason, to = to, entry = entry,
            -- QM-016: a disenchant number that the route could not use (no
            -- enchanter set, or the item is bound to this toon) rides the row
            -- as a hint, never as a verdict.
            deHint = hint,
            -- QM-016: quest items are hidden from the window by default; the
            -- flag travels with the row so one toggle decides every view.
            questItem = (verdict == "keep" and reason == "Quest item") or nil }
    end
    self:ApplyKeepCounts(rows)
    -- Destination awareness (QM-012): how much the target already holds, as a
    -- display hint only. Syndicator absent = no hint at all; the verdicts
    -- themselves are never touched (ns.Synd.Annotate only sets row.stockHint).
    if ns.Synd and ns.Synd.Annotate then ns.Synd:Annotate(rows) end
    -- Remember what was just judged: /qm debug reads this instead of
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

--- QM-020b: who gets the surplus of one floored item. Syndicator's short
--- roster is asked ONCE per pass (`state[id]`), best shortfall first, and the
--- toon you are on is dropped from it. The Nth surplus stack of that item goes
--- to the Nth short character; a used-up roster falls back to the bank alt.
--- Returns toon, hint. The hint is a row field, never a verdict, and is set
--- only for the fallback: nobody asked, or nobody is short.
local function FloorTarget(state, id, floor, me, bank)
    local route = state[id]
    if not route then
        route = {}
        state[id] = route
        -- Dot-declared on purpose: Synd.Short(itemID, minimum) takes no self.
        local asked = ns.Synd and ns.Synd.Short
        if type(asked) == "function" then
            local ok, list = pcall(asked, id, floor)
            if ok and type(list) == "table" then
                local short = {}
                for _, entry in ipairs(list) do
                    local name = type(entry) == "table" and entry.name or entry
                    if type(name) == "string" and name ~= "" and not ns.SameToon(name, me) then
                        short[#short + 1] = name
                    end
                end
                route.short = short
            end
        end
    end
    local short = route.short
    if not short then
        -- Syndicator absent or threw: the floor was never checked against the
        -- other characters, so say that instead of pretending nobody needs it.
        return bank, ("everyone needs %d (nobody checked: syndicator off)"):format(floor)
    end
    local n = (route.taken or 0) + 1
    if short[n] then
        route.taken = n
        return short[n], nil
    end
    return bank, ("everyone has %d - surplus to the bank"):format(floor)
end

--- QM-020e: rows the floor/cap pass must leave alone. A soulbound item can
--- never be mailed, a quest item has to stay, and an explicit player
--- classification must not be overruled by an automatic rule. Counted per pass
--- (same table, zeroed each time) so /qm debug can say how many it kept its
--- hands off; the kinds are kept apart for the next reader, not for display.
local skipped = { total = 0, bound = 0, quest = 0, override = 0 }
Judge.skipped = skipped

--- The rule that puts this row off limits to a cap or a floor, or nil.
local function SkipReason(row)
    local entry = type(row) == "table" and row.entry
    if type(entry) ~= "table" then return nil end
    if entry.bound == true then return "bound" end
    if row.questItem or entry.quest or entry.classID == QUEST then return "quest" end
    if PlayerOverride(entry) then return "override" end
    return nil
end

--- How many rows the last pass left alone (0 when no floor/cap is set).
function Judge.SkipCount() return skipped.total end

--- Rewrite the verdicts of a finished scan so the cap -- or the floor -- wins.
--- Walking in bag order keeps the first units up to the limit; a stack that
--- straddles it gets `sendCount` set to the surplus so Mail:Fill splits off
--- only what is over, and `keepCount` to what stays here.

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

    local seen = {}
    for _, row in ipairs(rows) do
        local id = row.entry and row.entry.itemID
        -- QM-020b/c read `row.floor` to know which rows came from a floor rule;
        -- clear it first so a second pass over the same rows cannot be stale.
        row.floor, row.floorHint = nil, nil
        -- QM-020e: a soulbound row (the mailbox refuses it), a quest row (it
        -- has to stay) and a row the PLAYER classified are off limits to both
        -- passes: their verdict, reason and destination stay exactly as
        -- Judge:Verdict wrote them. Nor do they count in `seen` -- a unit that
        -- cannot be mailed must not eat the quota the floor leaves here.
        local blocked = SkipReason(row)
        if blocked then
            skipped[blocked] = (skipped[blocked] or 0) + 1
            skipped.total = skipped.total + 1
            row.floor, row.sendCount, row.keepCount = nil, nil, nil
        end
        local cap = not blocked and id and caps and tonumber(caps[id]) or nil
        cap = cap and math.floor(cap) or nil
        if cap and cap <= 0 then cap = nil end
        local floor = not blocked and id and floors and tonumber(floors[id]) or nil
        floor = floor and math.floor(floor) or nil
        if floor and floor <= 0 then floor = nil end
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
            if onBankAlt then
                -- The bank alt holds the surplus: keep the lot, no floor here.
                row.verdict, row.reason, row.to = "keep",
                    ("Everyone needs %d (bank alt)"):format(floor), nil
                row.sendCount, row.keepCount = nil, nil
            else
                local count = tonumber(row.entry.count) or 1
                local already = seen[id] or 0
                local keepHere, send = nil, count
                if already >= floor then
                    keepHere, send = nil, count          -- whole stack is surplus
                elseif already + count > floor then
                    keepHere = floor - already           -- the stack straddles
                    send = count - keepHere
                else
                    keepHere, send = count, 0            -- whole stack stays
                end
                local parts = {}
                if keepHere and send > 0 then
                    parts[#parts + 1] = ("you keep %d"):format(keepHere)
                elseif send > 0 then
                    parts[#parts + 1] = ("send %d"):format(send)
                end
                if cap then parts[#parts + 1] = ("overrides keep %d"):format(cap) end
                local reason = ("Everyone needs %d"):format(floor)
                if #parts > 0 then reason = reason .. " (" .. table.concat(parts, ", ") .. ")" end
                if send > 0 then
                    row.verdict, row.reason, row.to = "mail", reason, bank
                    row.sendCount, row.keepCount = send, keepHere
                else
                    row.verdict, row.reason, row.to = "keep", reason, nil
                    row.sendCount, row.keepCount = nil, nil
                end
                seen[id] = already + count
            end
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
    -- QM-020b: retarget the floored rows' surplus at whoever is SHORT, and say
    -- once where the fill goes. The arithmetic above is left exactly as it was.
    self:RouteFloorSends(rows, bank, me)
end

--- QM-020b: give every floored row's surplus its real destination: the short
--- roster of that item, best shortfall first, one stack per character, then the
--- bank alt. Read-only apart from the row fields and the one chat line.
function Judge:RouteFloorSends(rows, bank, me)
    me = me or MyName()
    local routes, routed = {}, 0
    for _, row in ipairs(rows) do
        local id = tonumber(row.entry and row.entry.itemID)
        if row.floor and row.sendCount and row.verdict == "mail" and id then
            local to, hint = FloorTarget(routes, id, row.floor, me, bank)
            -- Why it had to go to the bank, when that is what happened.
            row.floorHint = hint
            if to then
                row.to = to
                routed = routed + 1
            else
                -- Nobody short, and no bank alt to fall back on: keep it here,
                -- and let the reason say why it is not on its way anywhere.
                row.verdict, row.to = "keep", nil
                row.reason = ("%s (no bank alt set)"):format(tostring(row.reason or ""))
                row.sendCount, row.keepCount = nil, nil
            end
        end
    end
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
    local me = MyName()
    local names, seen = {}, {}
    for _, row in ipairs(rows) do
        if row.verdict == "mail" and type(row.to) == "string" and row.to ~= ""
            and not ns.SameToon(row.to, me) then
            local label = ns.SameToon(row.to, bank) and "the bank alt" or ShortName(row.to)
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

--- Same, from verdict rows that are already in hand (no rescan). /qm debug
--- uses this on the last scan's rows.
function Judge:FirstDeliveryFrom(rows)
    local byToon, order = {}, {}
    for _, row in ipairs(rows) do
        if row.verdict == "mail" and row.to then
            local stackCount = tonumber(row.entry and row.entry.count) or 1
            local sendCount = tonumber(row.sendCount) or stackCount
            if sendCount > stackCount then sendCount = stackCount end
            if sendCount > 0 then
                if not byToon[row.to] then
                    byToon[row.to] = { items = {} }
                    order[#order + 1] = row.to
                end
                local list = byToon[row.to].items
                -- One entry per bag stack: Mail:Fill attaches one stack per
                -- entry, so merging same-link stacks here would silently leave
                -- the extra stacks behind in the bags.
                list[#list + 1] = {
                    link = row.entry.link,
                    itemID = row.entry.itemID,
                    count = sendCount,
                    stackCount = stackCount,
                    split = sendCount < stackCount,
                    bag = row.entry.bag,
                    slot = row.entry.slot,
                }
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
