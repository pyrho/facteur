-- Logic/Equip.lua
-- QM-183: the EQUIP floor. An item that belongs to one of the player's saved
-- equipment sets is NEVER handled by Facteur: it is not vendored, not posted on
-- the AH, not mailed and not counted as stock for a floor. The player asked for
-- it in those words ("a new category like keep called EQUIP") -- a set is gear
-- kept for another role, and a bag of "Vendor 3s 20c" rows is how it gets sold.
--
-- THE CLIENT OWNS THE TRUTH. Every read below is live, on demand; nothing is
-- written to SavedVariables. A set the player deletes stops protecting its items
-- on the next refresh and a new set starts protecting its items without a
-- /reload.
--
-- The API is this build's own generated documentation (shipped in
-- Interface\AddOns\Blizzard_APIDocumentationGenerated\EquipmentManagerDocumentation.lua,
-- 1.60.1.71139 mirror of Gethe/wow-ui-source@forever):
--
--   C_EquipmentSet.GetEquipmentSetIDs()        -> { setID, ... }
--   C_EquipmentSet.GetEquipmentSetInfo(setID)  -> name, iconFileID, setID, ...
--   C_EquipmentSet.GetItemIDs(setID)           -> { itemID, ... }, entries nilable
--
-- and the event that says a set was saved, renamed or deleted is
-- EQUIPMENT_SETS_CHANGED. GetItemIDs (not GetItemLocations) is the read: a set
-- ITEM is identified by itemID, so every copy in every bag qualifies, and a
-- location stops being true the moment the item moves.
--
-- Everything goes through ns.PCall, so an absent namespace leaves the feature
-- OFF and says so on /fac debug (`api=none`) instead of breaking the addon. The
-- card's `/run` probe is what turns this from source-read into fact in game.
--
-- WHAT A SET IS, HONESTLY: the client stores equipment sets per CHARACTER. The
-- snapshot is the playing toon's sets -- the membership the bags in front of the
-- player need. Another toon's set items are its own session's business; storing
-- them would need SavedVariables, which this card forbids.

local _, ns = ...

local Equip = {}

local IDS_CALL = { "C_EquipmentSet.GetEquipmentSetIDs", "GetEquipmentSetIDs" }
local INFO_CALL = { "C_EquipmentSet.GetEquipmentSetInfo", "GetEquipmentSetInfo" }
local ITEMS_CALL = { "C_EquipmentSet.GetItemIDs", "GetItemIDs" }

-- itemID -> the name of the set it belongs to. Rebuilt, never merged: a stale
-- id would protect an item the player just took out of a set.
local snapshot = {}
local setCount = 0
local idCount = 0
-- sets the ids call answered for, and sets it did NOT (a nil GetItemIDs is a
-- silent "no items" and a silent "I could not read it" at once -- /fac debug
-- must be able to tell them apart).
local setsRead = 0
-- "unknown" until the first Refresh; then "ok" | "none" (no namespace) |
-- "threw" (the call raised: one bad shape, named in `why`).
local api = "unknown"
local why

--- A text the client answered, or nil. A secret string would throw the moment a
--- verdict concatenated it ("In equipment set <name>"), so it is refused HERE
--- and the set keeps the generic label instead of taking the whole scan down.
local function PlainText(text)
    if type(text) ~= "string" or text == "" then return nil end
    local secret = rawget(_G, "issecretvalue")
    if type(secret) == "function" then
        local ok, isSecret = pcall(secret, text)
        if ok and isSecret == true then return nil end
    end
    return text
end

--- Wipe the snapshot. Called at the top of every Refresh so a failed read can
--- never leave yesterday's ids protecting items today.
local function Clear()
    snapshot = {}
    setCount, idCount, setsRead = 0, 0, 0
end

--- Re-read every saved equipment set. Cheap (a handful of sets), so it runs on
--- login and on the client's own change event; nothing polls.
function Equip.Refresh()
    Clear()
    why = nil
    local okIds, ids = ns.PCall(IDS_CALL)
    if not okIds then
        -- "missing" is the namespace being absent (the probe's NO-GO case);
        -- anything else is a real throw and its message is kept for the dump.
        api = (tostring(ids) == "missing") and "none" or "threw"
        why = tostring(ids)
        return Equip.Info()
    end
    api = "ok"
    if type(ids) ~= "table" then
        -- MayReturnNothing, and a client with no sets at all answers `nil` or an
        -- empty table. Both mean "nothing to protect", never an error.
        return Equip.Info()
    end
    -- pairs() here too: the docs type this as a plain number array, but a hole
    -- would make ipairs drop every set behind it and this is the read that
    -- decides what may not be sold.
    for _, raw in pairs(ids) do
        local setID = tonumber(raw)
        if setID then
            setCount = setCount + 1
            local name
            local okInfo, infoName = ns.PCall(INFO_CALL, setID)
            if okInfo then name = PlainText(infoName) end
            local okItems, items = ns.PCall(ITEMS_CALL, setID)
            if okItems and type(items) == "table" then
                setsRead = setsRead + 1
                -- pairs(), never ipairs(): the client's id list is an array with
                -- NIL HOLES (one entry per inventory slot, GetItemIDs'
                -- NilableContents), and ipairs would stop at the first
                -- unassigned slot and silently stop protecting the rest.
                for _, value in pairs(items) do
                    local id = tonumber(value)
                    if id and snapshot[id] == nil then
                        idCount = idCount + 1
                        -- A set whose name the client would not answer still
                        -- protects its items: the category is a floor, and a
                        -- missing label is not a reason to sell the gear.
                        snapshot[id] = name or "a saved set"
                    end
                end
            end
        end
    end
    return Equip.Info()
end

--- The set an item id belongs to, or nil. THE one reader: Judge's verdict, its
--- refusal and every panel guard ask this, so they cannot disagree.
function Equip.SetName(itemID)
    local id = tonumber(itemID)
    if not id then return nil end
    return snapshot[id]
end

--- True when the item is part of a saved equipment set.
function Equip.IsSetItem(itemID)
    return Equip.SetName(itemID) ~= nil
end

--- The refusal a set item earns anywhere a player tries to handle it:
--- "it is in equipment set <name>". nil when the item is not in a set.
function Equip.Gate(itemID)
    local name = Equip.SetName(itemID)
    if not name then return nil end
    return "it is in equipment set " .. name
end

--- What the last Refresh saw, for /fac debug. Read-only.
function Equip.Info()
    return { api = api, sets = setCount, read = setsRead, ids = idCount, why = why }
end

--- How many item ids are protected right now (0 when the client is silent).
function Equip.Count() return idCount end

-- ------------------------------------------------------------------- events
-- One frame, one handler: the client's own change event plus login. A fresh
-- membership is a fresh verdict, so the window redraws when it is up (Refresh
-- returns immediately when it is not, so this cannot cost a scan on a closed
-- window).
local watcher = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LOGIN", "EQUIPMENT_SETS_CHANGED" }) do
    pcall(watcher.RegisterEvent, watcher, event)
end
watcher:SetScript("OnEvent", function()
    Equip.Refresh()
    local main = ns.Main
    if type(main) == "table" and type(main.Refresh) == "function" then
        pcall(main.Refresh)
    end
end)

ns.Equip = Equip
