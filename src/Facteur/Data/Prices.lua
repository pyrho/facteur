-- Data/Prices.lua
-- What the auction house thinks an item is worth, so the judge can say "put it
-- on the AH" or "just vendor it" instead of quietly leaving it in the bags.
--
-- ONE SOURCE: Auctionator's last-scanned per-item minimum (QM-124).
--   Auctionator v357 keeps a per-realm price database it deserializes at load
--   (AUCTIONATOR_PRICE_DATABASE, CBOR-packed), so its numbers only exist in
--   game -- never on disk. No other addon's saved variables are read here:
--   Crafter's Journal stays installed for the player's crafting, and Facteur
--   never looks at it.
--
-- Why Auctionator and not Crafter's Journal (QM-107): on Forever gear is filed
-- per RANDOM SUFFIX (`gr:<itemID>:<suffixLabel>`, Utilities/DBKeyFromLink.lua's
-- IsForever branch), and Auctionator's own link walk prices the exact item the
-- tooltip shows. A reader keyed on the plain item id priced "Conjurer's Mantle
-- of the Owl" from the PLAIN Mantle's row -- 22s 63c for an item the player's
-- tooltip priced at 65s 99c -- and flipped the verdict to vendor. So: ask by
-- LINK first, the bare item id as the fallback, and record which key answered.
--
-- Nothing here breaks when Auctionator is absent: every call degrades to nil
-- and the judge falls back to vendor value alone. A shaved/older Auctionator
-- (no public v1 API) is read through the Database table it wraps instead.
--
-- Prices are GROSS UNIT BUYOUT in copper: what a buyer pays for one item.
-- A sale keeps 95% of that; deposits are not modelled.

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

local AUC_CALLER = "Facteur"        -- v357's InternalVerifyID only rejects a nil
                                     -- or empty string (Source/API/Internal.lua:9):
                                     -- there is NO registration step to perform.
local AUC_STALE_DAYS = 7             -- older than a week, the row says its age

--- Is this value a usable price? Auctionator seeds an empty slot with 0 and a
--- shaved build can answer a string; neither is a price.
local function Worth(value)
    return type(value) == "number" and value == value and value > 0
end

--- The dbKeys Auctionator itself would walk for this link, in ITS order
--- (`gr:<itemID>:<suffixLabel>` first, the bare item id as the fallback --
--- Utilities/DBKeyFromLink.lua's IsForever branch). nil when its utilities are
--- absent or the answer is asynchronous (the item's data is not cached yet).
---
--- QM-107: this is used for the AGE only. The price comes from Auctionator's own
--- GetFirstPrice walk inside GetAuctionPriceByItemLink, so this file never
--- re-implements that walk -- it only needs to know WHICH key answered.
local function LinkKeys(auc, link)
    local utils = rawget(auc, "Utilities")
    local fn = type(utils) == "table" and rawget(utils, "DBKeyFromLink") or nil
    if type(fn) ~= "function" then return nil end
    local keys
    local ok = pcall(fn, link, function(list) keys = list end)
    if ok and type(keys) == "table" and type(keys[1]) == "string" then return keys end
    return nil
end

--- Auctionator's last-scanned unit buyout for one item, plus how many DAYS old
--- that price is (nil when it cannot be told) and which KEY answered
--- ("link" | "id", nil with no price). nil price when Auctionator is absent,
--- knows nothing about the item, or throws inside any read -- a broken/older
--- Auctionator must degrade to "no price", never error the judge.
--- Read fresh on every call, not cached: a new Auctionator scan updates the
--- database under us, and a cache would hide that for the session.
---
--- QM-107: THE LINK FIRST. On Forever, gear is priced per random suffix: the
--- item is filed under `gr:<itemID>:<suffixLabel>` and the bare item id is only
--- the fallback key of that list.
local function AuctionatorUnit(itemID, link)
    local auc = rawget(_G, "Auctionator")
    if type(auc) ~= "table" then return nil end
    local id = tonumber(itemID)
    if not id or id <= 0 then return nil end

    local api = rawget(auc, "API")
    local v1 = type(api) == "table" and rawget(api, "v1") or nil
    local db = rawget(auc, "Database")

    local price, via, answered, keys
    -- 1. the suffix-aware key, through the public v1 API (Source/API/v1/
    --    GetAuctionPrice.lua:24). It ERRORS on a non-string link (ComposeError
    --    -> error), hence the shape check and the pcall: a throw is "no price",
    --    not a broken judge.
    local byLink = type(v1) == "table" and rawget(v1, "GetAuctionPriceByItemLink") or nil
    if type(byLink) == "function" and type(link) == "string" and link ~= "" then
        local ok, value = pcall(byLink, AUC_CALLER, link)
        -- A NUMBER is an answer, 0 included: Auctionator seeds an unscanned slot
        -- with 0 (`Database:GetFirstPrice` stops at the first non-nil `.m`), and
        -- that means "this exact item had nothing listed". Falling through to
        -- the bare id there would price the suffix off the PLAIN item again.
        if ok and type(value) == "number" and value == value then
            price, via, answered = value, "link", true
            keys = LinkKeys(auc, link)
        end
    end
    -- 2. the bare id, through the public v1 API (GetAuctionPrice.lua:1) when the
    --    item has no link (a chat link already carries one, Scan:Entry has none
    --    when the cache is cold) or Auctionator has no v1 link reader.
    if not answered then
        local byID = type(v1) == "table" and rawget(v1, "GetAuctionPriceByItemID") or nil
        if type(byID) == "function" then
            local ok, value = pcall(byID, AUC_CALLER, id)
            if ok and type(value) == "number" and value == value then
                price, via, answered = value, "id", true
            end
        end
    end
    -- 3. the database read the API wraps: no caller id, and it still answers
    --    when an older/shaved Auctionator has no public v1 table.
    if not answered and type(db) == "table" then
        local get = rawget(db, "GetPrice") or db.GetPrice
        if type(get) == "function" then
            local ok, value = pcall(get, db, tostring(id))
            if ok and type(value) == "number" and value == value then
                price, via, answered = value, "id", true
            end
        end
    end
    -- 0 is an empty slot, not a price (Auctionator seeds `.m` with 0); a string
    -- or a NaN is not a price either.
    if not answered or not Worth(price) then return nil end

    local age
    if type(db) == "table" then
        local getAge = rawget(db, "GetPriceAge") or db.GetPriceAge
        if type(getAge) == "function" then
            -- The key that answered. For a link answer that is the link's FIRST
            -- dbKey (the suffix row); when Auctionator's key list is not
            -- available the age is asked by the item id, as it always was -- the
            -- age is a display tail, never part of the price.
            local ageKey = tostring(id)
            if via == "link" and keys and keys[1] then ageKey = keys[1] end
            local ok, value = pcall(getAge, db, ageKey)
            if ok and type(value) == "number" and value == value and value >= 0 then age = value end
        end
    end
    return math.floor(price + 0.5), age, via
end

--- The auction-house key this client files scans under:
--- "gm<GetCurrentGameModeRecordID>-<UnitFactionGroup>", or nil when the client
--- will not say yet (no game mode / no faction). Auctionator keys its own
--- database the same way; the market recorder (QM-125) reuses this.
function Prices.HouseKey()
    local mode = ns.Call("C_GameRules.GetCurrentGameModeRecordID")
    local faction = ns.Call({ "UnitFactionGroup" }, "player")
    if type(mode) == "number" and mode > 0 and type(faction) == "string" and faction ~= "" then
        return "gm" .. mode .. "-" .. faction
    end
    return nil
end

-- QM-041/QM-124: how many items the CURRENT pass asked a price for, keyed by
-- item id so a second read of the same item in one pass cannot double it.
-- Reset by Judge:Verdicts so /fac debug counts the bags as they were just judged.
-- QM-107: `viaTally` is the same keyed-by-item map for the answers that DID
-- arrive, recording WHICH Auctionator key answered ("link" = the suffix-aware
-- gr key, "id" = the bare item id).
local tally, viaTally = {}, {}

function Prices.ResetTally()
    tally, viaTally = {}, {}
end

--- The counts behind the "auc=m none=k" part of the /fac debug line: how many
--- distinct items of the last pass Auctionator priced, and how many it did not.
function Prices.Tally()
    local auc, none = 0, 0
    for _, source in pairs(tally) do
        if source == "Auctionator" then auc = auc + 1
        else none = none + 1 end
    end
    return auc, none
end

--- How many Auctionator-priced items of the last pass answered through each
--- key (QM-107): link = the suffix-aware key the player's tooltip also shows,
--- id = the bare item id (no link, or an Auctionator without the v1 link API).
function Prices.ViaTally()
    local link, id = 0, 0
    for _, via in pairs(viaTally) do
        if via == "link" then link = link + 1
        elseif via == "id" then id = id + 1 end
    end
    return link, id
end

--- The unit price for ONE item and where it came from, or nil when Auctionator
--- has none: { unit = copper, source = "Auctionator", ageDays = days|nil,
--- via = "link"|"id"|nil }.
--- QM-107: `link` is the row's own item link. On Forever a random-suffix item is
--- priced under `gr:<id>:<suffix>`, so Auctionator is asked by LINK first; the id
--- stays the fallback. `via` says which key answered, so a mismatch is visible
--- in /fac debug instead of only in a screenshot.
function Prices.Quote(itemID, link)
    local id = tonumber(itemID)
    if not id then return nil end
    local unit, age, via = AuctionatorUnit(id, link)
    if unit then
        tally[id] = "Auctionator"
        viaTally[id] = via
        return { unit = unit, source = "Auctionator", ageDays = age, via = via }
    end
    tally[id] = "none"
    viaTally[id] = nil
    return nil
end

--- Which source priced one item, or nil: always "Auctionator". `link` is the
--- row's own link (QM-107): passing it keeps the answer -- and the `via` tally --
--- on the suffix-aware key the row actually asked with.
function Prices.Provenance(itemID, link)
    local quote = Prices.Quote(itemID, link)
    if not quote then return nil end
    return quote.source
end

--- The source QM asks, and what it answered, for a "no price" reason:
--- " (Auctionator 12c)" / " (Auctionator -)". A source that HAS a price but lost
--- the AH rule still shows its number -- the row then says why it was left alone
--- instead of pretending nothing was ever priced.
--- Reads AuctionatorUnit directly (never Quote): a diagnostic must not move the
--- tally it is read beside.
function Prices.TriedText(itemID, link)
    local id = tonumber(itemID)
    local unit = id and AuctionatorUnit(id, link)
    return " (Auctionator " .. (unit and Prices.Money(unit) or "-") .. ")"
end

--- Whether Auctionator can answer a price right now (it only becomes readable in
--- game: the saved table is CBOR-packed per realm). True for the full addon
--- (Database) and for a shaved one that only ships the public v1 API. Display
--- and refusal-wording only -- the price path never depends on it.
function Prices.AuctionatorReady()
    local auc = rawget(_G, "Auctionator")
    if type(auc) ~= "table" then return false end
    local okDb, db = pcall(function() return auc.Database end)
    if okDb and type(db) == "table" then return true end
    local okApi, api = pcall(function() return auc.API end)
    return okApi and type(api) == "table" and type(rawget(api, "v1")) == "table"
end

--- Copper buyout for ONE item, or nil when nothing is known. `link` (QM-107) is
--- the row's own link when it has one: the suffix-aware Auctionator key.
function Prices.Unit(itemID, link)
    local quote = Prices.Quote(itemID, link)
    if not quote then return nil end
    return quote.unit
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
--- (unit = the cheapest AH buyout for ONE item, nil when Auctionator has none;
--- the verdict text shows it so a manual price check reads the same number).
--- QM-124: `source` is always "Auctionator" and rides through to the row, so the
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

    -- QM-107: the row's own link, so a random-suffix item is priced off ITS
    -- Auctionator row (`gr:<id>:<suffix>`) and not the plain item's.
    local quote = Prices.Quote(entry.itemID, entry.link)
    if not quote then return false, nil, vendor, nil, nil, nil, "no_quote" end
    local unit, source, ageDays = quote.unit, quote.source, quote.ageDays

    local net = math.floor(unit * count * AH_CUT)
    if net < MIN_NET then return false, net, vendor, unit, source, ageDays, "under_floor" end
    if not tradeGood and vendor > 0 and net < vendor * VENDOR_RATIO then
        return false, net, vendor, unit, source, ageDays, "thin_margin"
    end
    return true, net, vendor, unit, source, ageDays, "ok"
end

--- The tail of an AH verdict: " (78c ea, 3h)" = cheapest unit buyout and how old
--- that price is. QM-124: one source, so the age is Auctionator's, in DAYS
--- (Auctionator.Database:GetPriceAge, Source/Database/Mixin.lua:183), and it is
--- only said once the price is past a week -- " (12s 34c ea, 9d old)". "" when
--- there is no unit price.
function Prices.Detail(unit, ageDays)
    if type(unit) ~= "number" then return "" end
    local parts = { Prices.Money(unit) .. " ea" }
    if type(ageDays) == "number" and ageDays > AUC_STALE_DAYS then
        parts[#parts + 1] = ("%dd old"):format(math.floor(ageDays))
    end
    return " (" .. table.concat(parts, ", ") .. ")"
end

--- What /fac debug prints, without asking a price: whether Auctionator can
--- answer (`auctionator`), the last judged pass counted per distinct item
--- (`auc`/`none`), how many distinct items were asked and how many got a number
--- (`seen`/`priced`), and which Auctionator KEY answered those (`viaLink`/`viaID`).
function Prices.Status()
    local auc, none = Prices.Tally()
    local viaLink, viaID = Prices.ViaTally()
    local seen, priced = 0, 0
    for _, source in pairs(tally) do
        seen = seen + 1
        if source == "Auctionator" then priced = priced + 1 end
    end
    return { auctionator = Prices.AuctionatorReady(),
        auc = auc, none = none, seen = seen, priced = priced,
        viaLink = viaLink, viaID = viaID }
end

ns.Prices = Prices
