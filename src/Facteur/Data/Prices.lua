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
--
-- QM-041: a SECOND source, as a FALLBACK only. CraftersJournal is the scan this
-- addon's AH maths trusts, so it wins whenever it has the item; only when CJ has
-- nothing does Auctionator's per-item last-seen minimum answer. The two numbers
-- are never blended or averaged: one item, one source. The source travels with
-- the price record as `source` ("CJ" | "Auctionator") and lands on the row as
-- `priceSource`, so a window row and /fac debug can both say which answered.
-- With Auctionator absent every call here degrades to nil and nothing changes.

local _, ns = ...

local Prices = {}

local AH_CUT = 0.95        -- what the seller keeps after the auction cut
local MIN_NET = 1000       -- 10s: below this the trip to the AH is not worth it
local VENDOR_RATIO = 2     -- must beat vendoring by this factor to count (user decision 2026-11-29: 3 -> 2)

-- QM-053: the three numbers are read by Logic/Judge.lua so a refusal sentence
-- speaks the SAME floor and ratio the gate used -- never a copy that drifts.
Prices.AH_CUT, Prices.MIN_NET, Prices.VENDOR_RATIO = AH_CUT, MIN_NET, VENDOR_RATIO

-- QM-053 D2: is this bag entry a trade good? A material is never sold to a
-- vendor (Judge refuses that branch), so the "beat vendoring by 2x" comparison
-- cannot apply to it -- the 10s floor still does. Data/Professions.lua loads
-- before this file (Facteur.toc), but the lookup is done per call so this module
-- keeps working in a bare test VM too.
local function IsTradeGood(entry)
    local classID = tonumber(entry and entry.classID)
    if not classID then return false end
    local prof = ns.Professions
    return classID == ((prof and prof.TRADE_GOODS) or 7)
end

local scan, scanKey, scanTime, scanHouse

-- QM-041: the fallback source. Auctionator numbers live in a per-realm table it
-- deserializes at load (AUCTIONATOR_PRICE_DATABASE, CBOR-packed), so it can only
-- be read in game -- never from disk.
local AUC_CALLER = "Facteur"        -- v357's InternalVerifyID only rejects a nil
                                     -- or empty string (Source/API/Internal.lua:9):
                                     -- there is NO registration step to perform.
local AUC_STALE_DAYS = 7             -- older than a week, the row says its age

--- Auctionator's last-scanned unit buyout for one item, plus how many DAYS old
--- that price is (nil when it cannot be told). nil price when Auctionator is
--- absent, knows nothing about the item, or throws inside either read -- a
--- broken/older Auctionator must degrade to "no price", never error the judge.
--- Read fresh on every call, not cached: a new Auctionator scan updates the
--- database under us, and a cache would hide that for the session.
local function AuctionatorUnit(itemID)
    local auc = rawget(_G, "Auctionator")
    if type(auc) ~= "table" then return nil end
    local id = tonumber(itemID)
    if not id or id <= 0 then return nil end

    local price
    -- 1. the public v1 API (Source/API/v1/GetAuctionPrice.lua:1). It ERRORS on a
    --    non-number id (ComposeError -> error), hence the check above and the
    --    pcall: a throw is "no price", not a broken judge.
    local api = rawget(auc, "API")
    local v1 = type(api) == "table" and rawget(api, "v1") or nil
    local byID = type(v1) == "table" and rawget(v1, "GetAuctionPriceByItemID") or nil
    if type(byID) == "function" then
        local ok, value = pcall(byID, AUC_CALLER, id)
        if ok then price = value end
    end
    -- 2. the database read the API wraps: no caller id, and it still answers
    --    when an older/shaved Auctionator has no public v1 table.
    local db = rawget(auc, "Database")
    if type(price) ~= "number" and type(db) == "table" then
        local get = rawget(db, "GetPrice") or db.GetPrice
        if type(get) == "function" then
            local ok, value = pcall(get, db, tostring(id))
            if ok then price = value end
        end
    end
    -- 0 is an empty slot, not a price (Auctionator seeds `.m` with 0); a string
    -- id or the like is not a price either.
    if type(price) ~= "number" or price ~= price or price <= 0 then return nil end

    local age
    if type(db) == "table" then
        local getAge = rawget(db, "GetPriceAge") or db.GetPriceAge
        if type(getAge) == "function" then
            local ok, value = pcall(getAge, db, tostring(id))
            if ok and type(value) == "number" and value == value and value >= 0 then age = value end
        end
    end
    return math.floor(price + 0.5), age
end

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

--- What /fac debug prints, WITHOUT parsing anything: the packed scan is
--- megabytes and Prices.Available()/Covered() would build the cache as a side
--- effect. { source = "CraftersJournal"|"none", parsed = bool, entries = n|nil,
--- scanAgeDays = n|nil, auctionator = bool, cj/auc/none = counts over the last
--- judged pass }.
--- `parsed` false is the cold cache.
function Prices.Status()
    local cj, auc, none = Prices.Tally()
    local out = { parsed = scan ~= nil, auctionator = Prices.AuctionatorReady(),
        cj = cj, auc = auc, none = none }
    local record = Track()
    if not record then
        out.source = "none"
        return out
    end
    out.source = "CraftersJournal"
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

-- QM-041: how many items the CURRENT pass priced from each source. Reset by
-- Judge:Verdicts so /fac debug counts the bags as they were just judged.
local tally = {}

function Prices.ResetTally()
    tally = {}
end

--- The counts behind the "cj=n auc=m none=k" part of the /fac debug line.
function Prices.Tally()
    local cj, auc, none = 0, 0, 0
    for _, source in pairs(tally) do
        if source == "CJ" then cj = cj + 1
        elseif source == "Auctionator" then auc = auc + 1
        else none = none + 1 end
    end
    return cj, auc, none
end

--- The unit price for ONE item and where it came from, or nil when no source has
--- one: { unit = copper, source = "CJ"|"Auctionator", ageDays = days|nil }.
--- PRIORITY (QM-041): CraftersJournal first -- it is the scan this addon's AH
--- maths trusts -- and Auctionator only when CJ has nothing. The two numbers are
--- never blended: one item, one source, one number.
function Prices.Quote(itemID)
    local id = tonumber(itemID)
    if not id then return nil end
    local entry = Prices.Stats(id)
    if entry and entry.minUnit then
        tally[id] = "CJ"
        return { unit = math.floor(entry.minUnit + 0.5), source = "CJ" }
    end
    local unit, age = AuctionatorUnit(id)
    if unit then
        tally[id] = "Auctionator"
        return { unit = unit, source = "Auctionator", ageDays = age }
    end
    tally[id] = "none"
    return nil
end

--- Which source priced one item, or nil: "CJ" | "Auctionator".
function Prices.Provenance(itemID)
    local quote = Prices.Quote(itemID)
    if not quote then return nil end
    return quote.source
end

--- The sources QM actually asks, and which answered, for the "no price" reason:
--- " (CJ -, Auctionator -)" / " (CJ 12c, Auctionator -)". A source that HAS a
--- price but lost the AH rule still shows its number -- the row then says why it
--- was left alone instead of pretending nothing was ever priced.
function Prices.TriedText(itemID)
    local id = tonumber(itemID)
    local cj
    local entry = id and Prices.Stats(id)
    if entry and entry.minUnit then cj = Prices.Money(math.floor(entry.minUnit + 0.5)) end
    local unit = id and AuctionatorUnit(id)
    return (" (CJ %s, Auctionator %s)"):format(cj or "-", unit and Prices.Money(unit) or "-")
end

--- Whether Auctionator's price database is readable right now (it only becomes
--- readable in game: the saved table is CBOR-packed per realm). Display only.
function Prices.AuctionatorReady()
    local auc = rawget(_G, "Auctionator")
    if type(auc) ~= "table" then return false end
    local ok, db = pcall(function() return auc.Database end)
    return ok and type(db) == "table"
end

--- Copper buyout for ONE item, or nil when nothing is known.
function Prices.Unit(itemID)
    local quote = Prices.Quote(itemID)
    if not quote then return nil end
    return quote.unit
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
--- returns worth(bool), netCopper, vendorCopper, unitCopper, source, ageDays, why
--- (unit = the cheapest AH buyout for ONE item, nil when NO source has one;
--- the verdict text shows it so a manual price check reads the same number).
--- QM-041: `source` is "CJ" | "Auctionator" and rides through to the row, so the
--- verdict never has to guess where its number came from.
--- QM-053: the 7th value is the WHY-CODE -- "ok" when it is worth the AH,
--- otherwise "no_quote" | "under_floor" | "thin_margin" -- so the row can name
--- the gate that refused instead of blaming a missing price it plainly has.
--- D2: a trade good skips the vendor-ratio gate (Judge never vendors a
--- material, so "2x vendor" is not a comparison that can apply); MIN_NET holds.
function Prices:Compare(entry)
    local count = tonumber(entry.count) or 1
    local unitVendor = tonumber(entry.sellPrice) or 0
    local vendor = unitVendor * count
    local tradeGood = IsTradeGood(entry)

    local quote = Prices.Quote(entry.itemID)
    if not quote then return false, nil, vendor, nil, nil, nil, "no_quote" end
    local unit, source, ageDays = quote.unit, quote.source, quote.ageDays

    local net = math.floor(unit * count * AH_CUT)
    if net < MIN_NET then return false, net, vendor, unit, source, ageDays, "under_floor" end
    if not tradeGood and vendor > 0 and net < vendor * VENDOR_RATIO then
        return false, net, vendor, unit, source, ageDays, "thin_margin"
    end
    return true, net, vendor, unit, source, ageDays, "ok"
end

--- "3h" / "2d": how old the scan is, for the verdict text. nil when unknown.
function Prices.AgeText()
    local ok, days = pcall(Prices.AgeDays)
    if not ok or type(days) ~= "number" then return nil end
    if days < 0 then days = 0 end
    if days < 1 then return ("%dh"):format(math.floor(days * 24)) end
    return ("%dd"):format(math.floor(days))
end

--- The tail of an AH verdict: " (78c ea, 3h)" = cheapest unit buyout and how old
--- that price is; ", other AH" is added when CJ has no scan for this client's
--- own house and the prices are borrowed from another one.
--- QM-041: an Auctionator price ages in DAYS (Auctionator.Database:GetPriceAge,
--- Source/Database/Mixin.lua:183) and only says so past a week -- " (12s 34c ea,
--- 9d old)". CJ's age display is untouched. "" when there is no unit price.
function Prices.Detail(unit, source, ageDays)
    if type(unit) ~= "number" then return "" end
    local parts = { Prices.Money(unit) .. " ea" }
    if source == "Auctionator" then
        if type(ageDays) == "number" and ageDays > AUC_STALE_DAYS then
            parts[#parts + 1] = ("%dd old"):format(math.floor(ageDays))
        end
    else
        local age = Prices.AgeText()
        if age then parts[#parts + 1] = age end
        local ok, src = pcall(Prices.Source)
        if ok and type(src) == "table" and src.wanted and not src.exact then
            parts[#parts + 1] = "other AH"
        end
    end
    return " (" .. table.concat(parts, ", ") .. ")"
end

ns.Prices = Prices
