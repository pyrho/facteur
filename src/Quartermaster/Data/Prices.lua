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
--
-- Two facts about what CJ stores, both from its own source (History.lua):
--   * It keeps only the auctions within 10% of each item's cheapest one
--     (History.NearMin, STUCK_BAND 1.10). The CHEAPEST unit price is therefore
--     exact, but `listings` / `quantity` / `avgUnit` below describe that
--     near-minimum slice, not the whole market -- never read them as depth.
--   * One signature is one (item, stack size, buyout, seller); the number after
--     "=" counts how many identical auctions share it, per time-left bucket.
-- The auction house is per game mode and faction: CJ files each scan under
-- "gm<GetCurrentGameModeRecordID>-<UnitFactionGroup>" (CraftersJournal/Keys.lua,
-- FromClient). This client's own key wins; only when CJ has no scan for it do we
-- fall back to the newest scan of any house, and Prices.Source() says so.

local _, ns = ...

local Prices = {}

local AH_CUT = 0.95        -- what the seller keeps after the auction cut
local MIN_NET = 1000       -- 10s: below this the trip to the AH is not worth it
local VENDOR_RATIO = 2     -- must beat vendoring by this factor to count (user decision 2026-11-29: 3 -> 2)

local scan, scanKey, scanTime, scanHouse

--- The key Crafter's Journal files THIS client's auction house under, or nil
--- when the client will not say (no game mode / no faction yet).
function Prices.HouseKey()
    local mode = ns.Call("C_GameRules.GetCurrentGameModeRecordID")
    local faction = ns.Call({ "UnitFactionGroup" }, "player")
    if type(mode) == "number" and mode > 0 and type(faction) == "string" and faction ~= "" then
        return "gm" .. mode .. "-" .. faction
    end
    return nil
end

--- The scan record to price from, and the house key it is filed under: this
--- client's own house when CJ has scanned it, else the newest of any house.
local function Track()
    local db = rawget(_G, "CraftersJournalDB")
    if type(db) ~= "table" or type(db.track) ~= "table" then return nil end
    local want = Prices.HouseKey()
    local own = want and db.track[want]
    if type(own) == "table" and type(own.packed) == "string" then return own, want end
    local best, bestKey
    for key, record in pairs(db.track) do
        if type(record) == "table" and type(record.packed) == "string" then
            local when = tonumber(record.time) or 0
            if not best or when > (tonumber(best.time) or 0) then best, bestKey = record, key end
        end
    end
    return best, bestKey
end

--- Parse the last scan into { [itemID] = { minUnit, listings, quantity, avgUnit } }.
local function EnsureScan()
    local record, house = Track()
    if not record then return nil end
    local key = tostring(house) .. ":" .. tostring(record.time) .. ":" .. #record.packed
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
    scanHouse = house
    return out
end

--- Is a scan available right now?
function Prices.Available()
    return EnsureScan() ~= nil
end

--- Where the prices come from, or nil with no scan:
--- { house = the key the scan is filed under, wanted = this client's own key
--- (nil when the client will not say), exact = the two agree, ageDays = n|nil }.
--- `exact` false means "another house's prices" and a verdict built on it
--- deserves a warning.
function Prices.Source()
    if not EnsureScan() then return nil end
    local wanted = Prices.HouseKey()
    return { house = scanHouse, wanted = wanted, exact = wanted ~= nil and wanted == scanHouse,
        ageDays = Prices.AgeDays() }
end

--- What /qm debug prints, WITHOUT parsing anything: the packed scan is
--- megabytes and Prices.Available()/Covered() would build the cache as a side
--- effect. { source = "CraftersJournal"|"none", parsed = bool, entries = n|nil,
--- scanAgeDays = n|nil }. `parsed` false is the cold cache.
function Prices.Status()
    local record = Track()
    if not record then return { source = "none", parsed = false } end
    local out = { source = "CraftersJournal", parsed = scan ~= nil }
    if scan then
        local n = 0
        for _ in pairs(scan) do n = n + 1 end
        out.entries = n
    end
    local when = tonumber(record.time)
    local now = (type(time) == "function") and time() or nil
    if when and now then out.scanAgeDays = (now - when) / 86400 end
    return out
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
--- returns worth(bool), netCopper, vendorCopper, unitCopper
--- (unit = the cheapest AH buyout for ONE item, nil when the scan has none;
--- the verdict text shows it so a manual price check reads the same number)
function Prices:Compare(entry)
    local count = tonumber(entry.count) or 1
    local unitVendor = tonumber(entry.sellPrice) or 0
    local vendor = unitVendor * count

    local unit = Prices.Unit(entry.itemID)
    if not unit then return false, nil, vendor, nil end

    local net = math.floor(unit * count * AH_CUT)
    if net < MIN_NET then return false, net, vendor, unit end
    if vendor > 0 and net < vendor * VENDOR_RATIO then return false, net, vendor, unit end
    return true, net, vendor, unit
end

--- "3h" / "2d": how old the scan is, for the verdict text. nil when unknown.
function Prices.AgeText()
    local ok, days = pcall(Prices.AgeDays)
    if not ok or type(days) ~= "number" then return nil end
    if days < 0 then days = 0 end
    if days < 1 then return ("%dh"):format(math.floor(days * 24)) end
    return ("%dd"):format(math.floor(days))
end

--- The tail of an AH verdict: " (78c ea, 3h)" = cheapest unit buyout in the
--- scan and how old that scan is; ", other AH" is added when CJ has no scan
--- for this client's own house and the prices are borrowed from another one.
--- "" when there is no unit price to show.
function Prices.Detail(unit)
    if type(unit) ~= "number" then return "" end
    local parts = { Prices.Money(unit) .. " ea" }
    local age = Prices.AgeText()
    if age then parts[#parts + 1] = age end
    local ok, source = pcall(Prices.Source)
    if ok and type(source) == "table" and source.wanted and not source.exact then
        parts[#parts + 1] = "other AH"
    end
    return " (" .. table.concat(parts, ", ") .. ")"
end

ns.Prices = Prices
