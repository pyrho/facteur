-- Logic/Scan.lua
-- Reads the current toon's bags into a flat list of slots, resolving each
-- item's game types (class/subclass/equip location/binding/sell price) once,
-- all through ns.Call so a missing API never errors the addon.
--
-- Type resolution order matters: C_Container.GetContainerItemInfo gives the
-- bag-side truth (stack size, bound flag, item id, quest id) without needing
-- the item cache, and C_Item.GetItemInfoInstant always answers class/subclass/
-- equipLoc for a valid id. C_Item.GetItemInfo only fills the cosmetic/economic
-- fields and can be nil for a moment after login.
--
-- 16001 has NO bare GetItemInfo / GetItemInfoInstant (wow_api_diff, flavor
-- forever: both NOT AVAILABLE; only C_Item.GetItemInfo exists). Every read
-- keeps the legacy name in the fallback list for other flavors, modern first.

local _, ns = ...

local Scan = {}

local BAGS = { 0, 1, 2, 3, 4 }          -- backpack + the four bag slots
local QUEST_CLASS = 12                  -- GetItemInfo's classID for quest items
-- The 5th slot (the profession/reagent bag) is bag index 5 on this client; it
-- is easy to forget and its contents then never get a verdict.
if Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag then
    BAGS[#BAGS + 1] = Enum.BagIndex.ReagentBag
end
Scan.BAGS = BAGS

local function SlotInfo(bag, slot)
    return ns.Call({ "C_Container.GetContainerItemInfo" }, bag, slot)
end

local function SlotLink(bag, slot)
    return ns.Call({ "C_Container.GetContainerItemLink" }, bag, slot)
end

local function NumSlots(bag)
    return ns.Call({ "C_Container.GetContainerNumSlots" }, bag) or 0
end

local function ItemID(link)
    if type(link) ~= "string" then return nil end
    return tonumber(link:match("item:(%d+)"))
end

-- Everything the judge reads about one item id, filled from the two calls
-- that between them always answer.
local function Info(itemID)
    local info = {}
    local name, link, quality, iLvl, reqLevel, class, subclass, maxStack,
        equipLoc, texture, sellPrice, classID, subclassID, bindType =
        ns.Call({ "C_Item.GetItemInfo", "GetItemInfo" }, itemID)
    -- GetItemInfo answers nil until the client has the item cached; /fac debug
    -- counts those as unknownItemInfo.
    info.cached = false
    if type(name) == "string" and name ~= "" then
        info.cached = true
        info.name = name
        info.link = type(link) == "string" and link or nil
        info.quality = tonumber(quality)
        info.iLvl = tonumber(iLvl)
        info.reqLevel = tonumber(reqLevel)
        info.class = class
        info.subclass = subclass
        info.equipLoc = equipLoc
        info.icon = texture
        info.sellPrice = tonumber(sellPrice)
        info.classID = tonumber(classID)
        info.subclassID = tonumber(subclassID)
        info.bindType = tonumber(bindType)
    end
    if not info.classID then
        -- itemID, itemType, itemSubType, itemEquipLoc, icon, classID, subclassID
        local iid, itemType, itemSubType, itemEquipLoc, icon, cID, sID =
            ns.Call({ "C_Item.GetItemInfoInstant", "GetItemInfoInstant" }, itemID)
        if tonumber(cID) then
            info.classID = tonumber(cID)
            info.subclassID = tonumber(sID)
            info.equipLoc = info.equipLoc or itemEquipLoc
            info.subclass = info.subclass or itemSubType
        end
    end
    if not info.name and type(link) == "string" then
        info.name = link:match("%[(.-)%]")
    end
    return info
end

--- A slot entry, or nil. `bound` true when only the wearer can use it.
function Scan.ReadSlot(bag, slot)
    local data = SlotInfo(bag, slot)
    if type(data) ~= "table" then return nil end
    local link = SlotLink(bag, slot) or data.hyperlink
    local id = ItemID(link) or tonumber(data.itemID)
    if not id then return nil end
    local count = tonumber(data.stackCount) or tonumber(data.count) or 1
    if count <= 0 then return nil end

    local info = Info(id)
    local classID = info.classID
    local subclassID = info.subclassID

    -- Quest items: the container info carries a questID when the bag item is
    -- a quest item; item class 12 is the Quest class outright.
    local quest = data.questID ~= nil or data.isQuestItem == true
        or classID == QUEST_CLASS

    -- Bound: the container flag is authoritative; the item's bindType
    -- (1 = binds on pickup) only covers what the flag misses. QM-102: the raw
    -- bindType is kept on the entry too -- the flag says "bound", only
    -- bindType says WHY (BoP vs a worn BoE), and Judge's word for the row must
    -- be the client's own word for that item.
    local bound = data.isBound == true or data.bound == true
        or (info.bindType ~= nil and info.bindType == 1) or false

    -- "Nothing here would pay for it": vendors refuse it outright.
    local noValue = data.hasNoValue == true
        or (info.sellPrice ~= nil and info.sellPrice == 0)
        or false

    return {
        bag = bag, slot = slot,
        itemID = id,
        link = link or info.link,
        name = info.name,
        count = count,
        quality = info.quality or tonumber(data.quality),
        iLvl = info.iLvl,
        reqLevel = info.reqLevel,
        icon = info.icon,
        classID = classID,
        subclassID = subclassID,
        equipLoc = info.equipLoc,
        sellPrice = info.sellPrice,
        bindType = info.bindType,
        bound = bound,
        quest = quest and "item" or nil,
        noValue = noValue,
        locked = data.isLocked == true or data.locked == true,
        infoCached = info.cached,
    }
end

--- The entry for one item id that is NOT in the bags (an item link in chat, the
--- worn piece): the same shape ReadSlot builds, from the item cache alone. QM-049
--- needs it for the tooltip's single-item evaluation; it never reads a bag slot.
--- Colon-called on the module (ns.Scan:Entry), like Judge's own readers.
function Scan:Entry(itemID, link, count)
    local id = tonumber(itemID)
    if not id then return nil end
    local info = Info(id)
    local quest = info.classID == QUEST_CLASS
    local bound = info.bindType ~= nil and info.bindType == 1 or false
    local noValue = info.sellPrice ~= nil and info.sellPrice == 0 or false
    return {
        itemID = id,
        link = (type(link) == "string" and link) or info.link,
        name = info.name,
        count = math.max(1, math.floor(tonumber(count) or 1)),
        quality = info.quality,
        iLvl = info.iLvl,
        reqLevel = info.reqLevel,
        icon = info.icon,
        classID = info.classID,
        subclassID = info.subclassID,
        equipLoc = info.equipLoc,
        sellPrice = info.sellPrice,
        bindType = info.bindType,
        bound = bound,
        quest = quest and "item" or nil,
        noValue = noValue,
        infoCached = info.cached,
    }
end

--- Every filled bag slot on this toon, in bag/slot order. Also leaves the
--- bag layout and a timestamp in Scan.last, which /fac debug reads instead of
--- touching the bags itself.
function Scan:All()
    local list = {}
    local bags, total = 0, 0
    for _, bag in ipairs(BAGS) do
        local num = NumSlots(bag)
        if num > 0 then bags = bags + 1 end
        total = total + num
        for slot = 1, num do
            local entry = Scan.ReadSlot(bag, slot)
            if entry then list[#list + 1] = entry end
        end
    end
    Scan.last = { at = ns.Now(), bags = bags, total = total, used = #list }
    return list
end

--- Carried count of an item across the bags (for the keep/share math).
function Scan:Carried(itemID)
    local total = 0
    for _, bag in ipairs(BAGS) do
        for slot = 1, NumSlots(bag) do
            local link = SlotLink(bag, slot)
            if ItemID(link) == itemID then
                local data = SlotInfo(bag, slot)
                total = total + (data and (tonumber(data.stackCount) or 1) or 1)
            end
        end
    end
    return total
end

ns.Scan = Scan
