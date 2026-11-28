-- Data/Prices.lua
-- What the auction house thinks an item is worth, so the judge can say "put it
-- on the AH" or "just vendor it" instead of quietly leaving it in the bags.
--
-- Source: Crafter's Journal (CraftersJournalDB), when it is loaded.
--   DB.track[<realm key>].packed = ";itemID:count:buyout:sig=packed;..."
-- -- the auctions of its last scan, in exactly the format its own
-- History.EachPrice parses (CraftersJournal/History.lua:210). One listing's
-- unit price is buyout/count; the per-item figure used here is the CHEAPEST
-- unit price seen, which is what you have to beat to sell.
--
-- Nothing here breaks when Crafter's Journal is absent: every call degrades to
-- nil and the judge falls back to vendor value alone. The scan is parsed once
-- per save (keyed on its timestamp + length) and cached, because the packed
-- string is megabytes.
--
-- Prices are GROSS UNIT BUYOUT in copper: what a buyer pays for one item.
-- A sale keeps 95% of that; deposits are not modelled.

local _, ns = ...

local Prices = {}

local AH_CUT = 0.95        -- what the seller keeps after the auction cut
local MIN_NET = 1000       -- 10s: below this the trip to the AH is not worth it
local VENDOR_RATIO = 3     -- must beat vendoring by this factor to count

local scan, scanKey, scanTime

--- The newest scan record across all realms/factions CJ has stored.
local function Track()
    local db = rawget(_G, "CraftersJournalDB")
    if type(db) ~= "table" or type(db.track) ~= "table" then return nil end
    local best
    for _, record in pairs(db.track) do
        if type(record) == "table" and type(record.packed) == "string" then
            local when = tonumber(record.time) or 0
            if not best or when > (tonumber(best.time) or 0) then best = record end
        end
    end
    return best
end

--- Parse the last scan into { [itemID] = { minUnit, listings, quantity, avgUnit } }.
local function EnsureScan()
    local record = Track()
    if not record then return nil end
    local key = tostring(record.time) .. ":" .. #record.packed
    if scan and scanKey == key then return scan end

    local out = {}
    -- ;itemID:count:buyout:<signature junk>=<packed>
    for item, count, buyout in record.packed:gmatch(";(%d+):(%d+):(%d+):[^;=]*=") do
        local id = tonumber(item)
        local qty = tonumber(count)
        local total = tonumber(buyout)
        if id and qty and qty > 0 and total and total > 0 then
            local unit = total / qty
            local entry = out[id]
            if not entry then
                out[id] = { minUnit = unit, listings = 1, quantity = qty, sumUnit = unit }
            else
                if unit < entry.minUnit then entry.minUnit = unit end
                entry.listings = entry.listings + 1
                entry.quantity = entry.quantity + qty
                entry.sumUnit = entry.sumUnit + unit
            end
        end
    end
    for _, entry in pairs(out) do
        entry.avgUnit = entry.sumUnit / entry.listings
        entry.sumUnit = nil
    end

    scan, scanKey = out, key
    scanTime = tonumber(record.time)
    return out
end

--- Is a scan available right now?
function Prices.Available()
    return EnsureScan() ~= nil
end

--- How old the scan is, in days (nil when there is none).
function Prices.AgeDays()
    EnsureScan()
    if not scanTime then return nil end
    local now = (type(time) == "function") and time() or nil
    if not now then return nil end
    return (now - scanTime) / 86400
end

--- Everything known about one item, or nil.
function Prices.Stats(itemID)
    local data = EnsureScan()
    if not data then return nil end
    return data[tonumber(itemID)]
end

--- Copper buyout for ONE item, or nil when nothing is known.
function Prices.Unit(itemID)
    local entry = Prices.Stats(itemID)
    if not entry or not entry.minUnit then return nil end
    return math.floor(entry.minUnit + 0.5)
end

--- How many items the last scan covered (for the test line).
function Prices.Covered()
    local data = EnsureScan()
    local n = 0
    if data then for _ in pairs(data) do n = n + 1 end end
    return n
end

--- "1g 23s 45c" / "23s 45c" / "45c"
function Prices.Money(copper)
    copper = math.floor(tonumber(copper) or 0)
    if copper < 0 then copper = 0 end
    local gold = math.floor(copper / 10000)
    local silver = math.floor(copper / 100) % 100
    local cop = copper % 100
    if gold > 0 then return ("%dg %ds"):format(gold, silver) end
    if silver > 0 then return ("%ds %dc"):format(silver, cop) end
    return ("%dc"):format(cop)
end

--- Worth the AH rather than the vendor?
--- returns worth(bool), netCopper, vendorCopper
function Prices:Compare(entry)
    local count = tonumber(entry.count) or 1
    local unitVendor = tonumber(entry.sellPrice) or 0
    local vendor = unitVendor * count

    local unit = Prices.Unit(entry.itemID)
    if not unit then return false, nil, vendor end

    local net = math.floor(unit * count * AH_CUT)
    if net < MIN_NET then return false, net, vendor end
    if vendor > 0 and net < vendor * VENDOR_RATIO then return false, net, vendor end
    return true, net, vendor
end

ns.Prices = Prices
