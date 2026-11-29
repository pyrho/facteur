-- Logic/Syndicator.lua
-- Destination awareness, read-only: how much of an item a mail target already
-- holds, asked of the Syndicator addon's own public API (plusmouse, v293).
--
-- This file is HINTS ONLY. It never changes a verdict, a reason or a fill, and
-- it never reads or writes SYNDICATOR_CONFIG / SYNDICATOR_DATA / SYNDICATOR_SUMMARIES
-- itself -- only Syndicator.API.GetInventoryInfoByItemID, which is documented
-- as read-only in Syndicator's API/Main.lua.
--
-- Everything here degrades to nothing:
--   * Syndicator absent (or loaded on demand later): the probe is a rawget walk
--     that costs nothing, so the hint code never runs and /qm debug's counters
--     do not move -- not one ns.Call error, not one ns.Call miss.
--   * Syndicator's API throws: the call is pcall'd AND run under ns.Silent, so
--     a broken API is a missing hint, not an error frame and not a counter.
--
-- Quartermaster can load BEFORE Syndicator (alphabetical load order), so the
-- availability answer is cached but thrown away when Syndicator finishes
-- loading (ADDON_LOADED below).

local _, ns = ...

local Synd = {}

-- The target has to already hold this many times what is being mailed before
-- the row says so. 2 = "they have twice what you are about to send".
local STOCK_SPAN = 2

-- nil = never probed, false = Syndicator's API is not on this client, table =
-- the functions that were actually found. Re-probed on ADDON_LOADED.
local api

local function Resolve(path)
    local obj = _G
    for part in tostring(path):gmatch("[^%.]+") do
        if type(obj) ~= "table" then return nil end
        obj = obj[part]
    end
    return type(obj) == "function" and obj or nil
end

local function Probe()
    if api ~= nil then return api or nil end
    local inv = Resolve("Syndicator.API.GetInventoryInfoByItemID")
    if not inv then
        api = false
        return nil
    end
    api = { ready = Resolve("Syndicator.API.IsReady") }
    return api
end

--- Forget the cached availability answer. Syndicator just finished loading, or
--- a test planted its API; the next question re-probes.
function Synd.Invalidate()
    api = nil
end

--- Is Syndicator's read-only inventory API usable right now?
function Synd.Available()
    return Probe() ~= nil
end

--- One short word for /qm debug: "off", "on", "on, data warming up".
function Synd.Status()
    if not Probe() then return "off" end
    local ready = api.ready
    if not ready then return "on" end
    local ok, isReady = ns.Silent(ready)
    if not ok then return "on" end
    return isReady and "on" or "on, data warming up"
end

--- What `toon` holds of itemID right now, in units: bags + bank + mail, summed
--- over that character's records in Syndicator's summaries. nil when Syndicator
--- cannot answer (absent, threw, or the item is a battle pet cage).
function Synd.Held(toon, itemID)
    itemID = tonumber(itemID)
    if not Probe() or not itemID or type(toon) ~= "string" or toon == "" then return nil end
    -- ns.PCall gives the pcall guard and says whether the call ran at all;
    -- ns.Silent keeps a broken or absent API out of the ns.Call counters that
    -- /qm debug prints (a hint is never worth an error count).
    local ok, called, info = ns.Silent(ns.PCall,
        "Syndicator.API.GetInventoryInfoByItemID", itemID, false, false)
    if not ok or not called or type(info) ~= "table" then return nil end
    local total
    for _, held in ipairs(type(info.characters) == "table" and info.characters or {}) do
        if type(held) == "table" and ns.SameToon(held.character, toon) then
            -- equipped/auctions/void are deliberately left out: this answers
            -- "does the toon already have spare copies of this", which is bags,
            -- bank and an incoming mail pile.
            total = (total or 0) + (tonumber(held.bags) or 0) + (tonumber(held.bank) or 0)
                + (tonumber(held.mail) or 0)
        end
    end
    return total
end

--- Add `row.stockHint` to the mail rows whose target already holds at least
--- STOCK_SPAN times the quantity being mailed: "Amelia has 40 [already stocked]".
--- Verdict, reason and `to` are left exactly as Judge wrote them -- the player
--- decides, the mail still happens. Returns how many rows were hinted (0 when
--- Syndicator is absent). One API call per (toon, item) in the scan.
function Synd:Annotate(rows)
    if type(rows) ~= "table" or not Probe() then return 0 end
    local seen, hinted = {}, 0
    for _, row in ipairs(rows) do
        local e = type(row) == "table" and row.entry
        if type(row) == "table" and row.verdict == "mail" and type(row.to) == "string"
            and type(e) == "table" and not row.questItem then
            local id = tonumber(e.itemID)
            local send = tonumber(row.sendCount) or tonumber(e.count) or 0
            if id and send > 0 then
                local key = row.to .. ":" .. id
                local held = seen[key]
                if held == nil then
                    held = Synd.Held(row.to, id) or false
                    seen[key] = held
                end
                if held and held >= send * STOCK_SPAN then
                    row.stockHint = ("%s has %d [already stocked]"):format(
                        (row.to:match("^(%S+)") or row.to), held)
                    hinted = hinted + 1
                end
            end
        end
    end
    return hinted
end

ns.Synd = Synd

-- Quartermaster loads before Syndicator, so the answer given at load time is
-- usually "off". Ask again when Syndicator's own files are in.
local watcher = CreateFrame("Frame")
watcher:RegisterEvent("ADDON_LOADED")
watcher:SetScript("OnEvent", function(_, _, addon)
    if addon == "Syndicator" then Synd.Invalidate() end
end)
